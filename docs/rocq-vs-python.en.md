# ValScope: the Rocq implementation and the original Python one

**English** · [Chinese](rocq-vs-python.zh.md) · Handbook: [handbook.en.md](handbook/handbook.en.md)

This note compares two versions of ValScope:

- the **Rocq version**, branch `feature/pipeline-dev` at `67b5482` (what this repository holds; its
  code is that of `c575961`, the later commits add only documentation, and it is described in the
  [handbook](handbook/handbook.en.md));
- the **Python version**, branch `vanilla-python` at `64eb9f7`, the original tool.

Files of the current branch are linked. Files of the Python branch are cited as
`vanilla-python:path` and can be read with `git show vanilla-python:path` without a checkout.
Every number comes from a file of one of the two branches, named next to it.

Contents

1. [Summary](#1-summary)
2. [History](#2-history)
3. [Architecture and data flow](#3-architecture-and-data-flow)
4. [What each version represents](#4-what-each-version-represents)
5. [Proved versus tested](#5-proved-versus-tested)
6. [The rules and how they map](#6-the-rules-and-how-they-map)
7. [SQL coverage and dialects](#7-sql-coverage-and-dialects)
8. [The checker: how a violation is judged](#8-the-checker-how-a-violation-is-judged)
9. [Kept, rewritten, dropped](#9-kept-rewritten-dropped)
10. [Performance and practical differences](#10-performance-and-practical-differences)
11. [What the Python version did that the Rocq version does not yet](#11-what-the-python-version-did-that-the-rocq-version-does-not-yet)
12. [State and what changes next](#12-state-and-what-changes-next)

---

## 1. Summary

| Aspect | Python version (`vanilla-python`) | Rocq version (`feature/pipeline-dev`) |
| --- | --- | --- |
| Where a rule lives | a branch of a mutator class (`vanilla-python:mutator/set_mutator.py`, `vanilla-python:mutator/value_mutator.py`) | a rewrite plus its theorem, packaged as a record ([StdRules.v](../theories/StdRules.v), [VRules.v](../theories/VRules.v)), listed in [Registry.v](../theories/Registry.v) |
| Why a mutant is right | the rule table (`vanilla-python:mutation.md`) and the polarity code | `mutate_sound`, `vmutate_sound`, ... for every lawful world ([Registry.v](../theories/Registry.v)) |
| How a mutant is placed in the query | a hand-written walk with a polarity flag (`_find_mutable_nodes`) | one generic engine proved once ([Engine.v](../theories/Engine.v)) |
| Mutants per query | one per mutable node; value rules choose a variant at random | every rule at every admissible position, deterministically |
| Query under test | rewritten first (`detailsolve` removes `GROUP BY`, `LIMIT`, windows, outer joins; `vanilla-python:changeAST.py`) | used as written, or rejected with a reason (`Unsupported`) |
| Comparison | Python values, numbers rounded (4 decimals for set rules, 2 for value rules) | modulo the server's collation per column, exact integers and decimals, documented float tolerances ([checker.py](../bridge/checker.py)) |
| Query generator | its own, with a large schema and many functions (`vanilla-python:generate_random_sql.py`, 5715 lines) | [gen_fragment.py](../bridge/gen_fragment.py) inside the fragment, plus the 870 queries of the Python generator as input ([data/python-generator-queries.sql](../data/python-generator-queries.sql)) |
| Targets | MySQL, MariaDB, TiDB, OceanBase, Percona, PolarDB (fixed ports in `vanilla-python:get_seedQuery.py`) | any MySQL-protocol server, any SQLite library ([run_on_db.py](../bridge/run_on_db.py)) |
| Results recorded | 67 bugs reported, 57 confirmed by developers (`vanilla-python:README.md`) | 64 SQLite pairs from 5 bisected bugs, 28 candidate server defects, none reported upstream ([README.md](../README.md)) |

## 2. History

- The Python tool starts with `e54934e` (2025-12-02); its authors' last commit is `e158a9d`
  (2026-04-19). The tip of `vanilla-python`, `64eb9f7`, also contains the fixes of the soundness
  audit (`3fb63db`: polarity as positive / negative / unknown, outer joins skipped, `NOT LIKE`;
  `3b0d750`: lineage analysis, column-type guard, rule 2 re-enabled) and the audit itself,
  [issues/001-mutation-soundness-audit.md](../issues/001-mutation-soundness-audit.md).
- The audit measured the value-semantic mutator on MariaDB 10.11.14 (6 seeds × 800 generated
  queries): 97 reports before its fixes, 52 after the first round, 1 after the second; the 56 reports of
  `SIN/COS/TAN/LOG(x) * k` and the others it sampled were false positives (issue 001, "Measured
  results" and "Progress"). Its problem 8 is the plan of this re-implementation: define a SQL
  fragment and its semantics in Rocq, prove a polarity theorem and one soundness lemma per rule,
  extract the mutator.
- The first Rocq commit is `9980bcb` (2026-11-19); `025e95d` (same day) made the Rocq version the
  whole repository. `vanilla-python` is the merge base of the two branches: every commit since
  belongs to the Rocq version (289 commits from `64eb9f7` to `c575961`).

## 3. Architecture and data flow

**Python version.** `vanilla-python:main.py` runs a loop for `run_hours = 20`:

```
Generate(subquery_depth=2, total_insert_statements=40, num_queries=1000)   generate_random_sql.py
   -> generated_sql/*.sql (schema, data, queries)
SeedQueryGenerator                                                          get_seedQuery.py
   -> seedQuery.sql: the queries that run without error
MutateSolve(extension=use_value_mutator).mutate_main()                      changeAST.py
   parse with sqlglot -> detailsolve (rewrite the query) ->
   SetMutator.mutate(executor)   or   ValueMutator.mutate()                   mutator/*.py
   each mutant: execute original and mutant, compare in Python,
   write invalid_mutation/<DB>/... with EXPLAIN when the expectation fails
```

One run uses one kind of mutator (`use_value_mutator`, `True` by default) and one dialect
(`dialect_str = 'mysql'`); both are constants at the top of `vanilla-python:main.py`.

**Rocq version.** The mutator is extracted from the proofs; Python is around it:

```
theories/*.v --Extract.v--> extracted/valscope_core.ml --cli/main.ml--> cli/valscope_mutate
SQL --sqlglot--> Translation (term, opaque atoms) --> valscope_mutate --> mutant terms
   --> Printer --> round trip (parse back, compare with the term) --> SQL mutants
run_on_db.py / campaign_*.py: translation validation, run mutants, checker.py, verdict
```

| Step | Python | Rocq version |
| --- | --- | --- |
| Generating queries | `vanilla-python:generate_random_sql.py` | [gen_fragment.py](../bridge/gen_fragment.py), [gen_mysql_db.py](../bridge/gen_mysql_db.py), [gen_sqlite_db.py](../bridge/gen_sqlite_db.py) |
| Reading SQL | sqlglot AST, rewritten in place | sqlglot AST translated to a term ([sql_bridge.py](../bridge/sql_bridge.py)); what is not analysed becomes an opaque atom |
| Mutating | mutator classes on the sqlglot AST | extracted engine on terms ([cli/main.ml](../cli/main.ml)) |
| Printing | `ast.sql()` | [printer.py](../bridge/printer.py), then the round trip; mutants that do not read back as their term are dropped |
| Validating the input | none (the rewritten query is the one tested) | the query as written and as re-printed from its term must give the same result |
| Executing | `SeedQueryGenerator.execute_query`, a new pymysql connection per query | [run_on_db.py](../bridge/run_on_db.py) `MySQLTarget` (one connection) or `SQLiteTarget` |
| Judging | `is_list_subset` in `SetMutator.mutate`; `compare_results` / `_compare_by_branch` in `ValueMutator` | [checker.py](../bridge/checker.py) `judge`, `check_inclusion`, `check_value` |
| After a finding | log files with `EXPLAIN` | JSON lines (`--out`), re-check, reduction re-running the verified mutator, bisection on SQLite ([handbook, 6.7](handbook/handbook.en.md#67-generators-campaigns-reduction-bisection)) |

## 4. What each version represents

### Syntax

| | Python | Rocq version |
| --- | --- | --- |
| Query | the sqlglot AST of the whole query, plus own node classes for the generator (`vanilla-python:ast_nodes/*.py`) | the term types `expr`, `pred`, `query` of [Syntax.v](../theories/Syntax.v); value queries `vquery`, `vtop`, `stop`, `wtop` ([Value.v](../theories/Value.v), [VUnion.v](../theories/VUnion.v), [VSet.v](../theories/VSet.v), [VLineage.v](../theories/VLineage.v)) |
| Columns and scopes | names and aliases, resolved by the mutator (`_build_alias_map`, `_own_scope_nodes`) | positions in the context row (`ECol i`) for the model; in practice the bridge keeps each expression as an opaque `EAtom` with its SQL text |
| What is not understood | still in the AST, mutated or not depending on the code path | an opaque atom (`EAtom`, `Atom`, `QAtom`, `AOpaque`) that no rule enters, or a rejection |

### Semantics

The Python version has no semantics of its own: the meaning of a query is what the server
returns, and the expectation comes from the rule table. The Rocq version has a semantics with
parameters ([Semantics.v](../theories/Semantics.v)): a **world** `db_t` gives the tables,
comparison, arithmetic, the collation equivalence `veq`, the text conversion and character
comparison of `LIKE` / `REGEXP`, and the meaning of opaque atoms; its laws say that every
operation respects `veq`. Theorems hold for every lawful world, so they hold for every server
that behaves as one; this is the claim the bridge cannot prove and checks in part
([collation_law.py](../bridge/collation_law.py), [determinism.py](../bridge/determinism.py)).

### Rules and mutation

| | Python | Rocq version |
| --- | --- | --- |
| Rule | `FixM*` / `RdM*` cases of `_mutate_node` (set), `_mutate_*` methods (value) | `prule`, `qrule`, `vrule` records with a soundness field ([Rule.v](../theories/Rule.v), [VEngine.v](../theories/VEngine.v)) |
| Direction | `final_direction = (direction ^ flag) ^ 1`, with a flag 1 / 0 / `None` from the walk | `dle` with `Up` / `Down`; the engine flips the direction under `NOT` and on the right of `EXCEPT` |
| Positions | `_find_mutable_nodes` skips positions of unknown polarity | the positions of the table in [handbook, 4.8](handbook/handbook.en.md#48-enginev-the-generic-engine); the skipped ones are proved non-monotone in [Counter.v](../theories/Counter.v) |
| Value relations | "increase" / "decrease", with per-row sign checks at run time (`_effective_direction`) | `Le`, `Ge`, `AwayZero`, `TowardOne`, `AwayOne`: the data-dependent case split is the relation itself ([Value.v](../theories/Value.v)) |
| Where a changed value goes | lineage (`_lineage_columns`) exact for derived tables, CTEs, `UNION ALL`, scalar sub-queries in a select list; otherwise the old heuristics, including `WHERE` / `HAVING` by comparison operator (`get_branch_type`) | the value query itself (`vmutate`), `UNION ALL` arms (`tmutate`), `DISTINCT` (cover), one derived table read by exactly one outer item (`wmutate`); nothing else |
| Adding a rule | new code in a mutator class | a rewrite, its theorem and one line in [Registry.v](../theories/Registry.v); the engine and its proof do not change |

## 5. Proved versus tested

| Claim | Python | Rocq version |
| --- | --- | --- |
| A rule's rewrite gives the stated relation | argued in `vanilla-python:mutation.md`; issue 001 found counterexamples (rule 26 for negative `c`, the type precondition of rules 3 and 4) | a theorem per rule (`f_..._sound`, `vr_sound`) |
| The relation survives the context the rule is applied in | the polarity flag; issue 001, problem 5 | `engine_sound`, `mut_q_in_sound`, `vmut_sound`, `tmut_*`, `wmut_sound` |
| No unsound rule can be built in the front end | n/a | abstract rule types in the extracted interface, `make check-abstract` ([Makefile](../Makefile)) |
| The SQL text means what the term means | n/a | tested: the round trip and translation validation; the encodings are argued in the docstring of [sql_bridge.py](../bridge/sql_bridge.py) |
| The server is a lawful world | n/a | trusted; the collation law and the determinism rules are checked statically |
| The checker decides the relation | tested on runs | tested in [test_bridge.py](../bridge/test_bridge.py); its tolerances are listed in the README ("What the checker tolerates") |
| Axioms | n/a | none for the set part; the three of the standard `Reals` library for the value part ([handbook, 4.17](handbook/handbook.en.md#417-axioms)) |

## 6. The rules and how they map

Numbering of the original table (`vanilla-python:mutation.md`, `vanilla-python:trigger bug rules.md`).
The Python column describes the code at `64eb9f7`; the Rocq column names the plug-ins of
[Registry.v](../theories/Registry.v).

| # | Original rule | Python implementation | Rocq plug-in | Notes |
| --- | --- | --- | --- | --- |
| 1 | `DISTINCT` | `FixMDistinct`: removal only | `DISTINCT-drop` / `DISTINCT-add` | the reverse was unreachable in Python ([issues/004](../issues/004-open-problems.md), A.7) |
| 2 | `UNION` ↔ `UNION ALL` | `FixMUnionAll`, toggled, polarity of its position (re-enabled in `3b0d750`) | `UNION->UNION-ALL` / `UNION-ALL->UNION` | analogues for `INTERSECT` and `EXCEPT` added ([ExtraRules.v](../theories/ExtraRules.v)) |
| 3 | `EXCEPT` → left | `FixMExcept` | `EXCEPT->left` | both versions skip a mutant whose result column types differ from the original's (problem 2 of issue 001; `type_mismatch_skipped` in [run_on_db.py](../bridge/run_on_db.py)) |
| 4 | `INTERSECT` → `UNION` | `FixMIntersect` | `INTERSECT->UNION` / `UNION->INTERSECT` | plus `INTERSECT->operand` |
| 5 | `WHERE` → `TRUE` | `FixMWhere` (`'1'='1'`) | `cond->TRUE` | one plug-in for 5, 12, 15 and every other predicate position |
| 6 | `FALSE` → condition | unreachable (direction always 1) | `cond->FALSE` (Down) | |
| 7 | `LIKE` | `RdMLike`: `_` → `%`, about 30 % of the alphanumeric characters → `_` or `%` at random | `LIKE-generalise` / `LIKE-specialise` | deterministic; generalisation lemmas in [Pattern.v](../theories/Pattern.v) |
| 8, 9, 10 | `<`, `=`, `>` | `FixMCmpOp`: `<` → `<=`, `>` → `>=`, `=` → `>=` only | `cmp-weaken` / `cmp-strengthen` | every operator, both directions (`weaker`, `stronger`) |
| 11 | `AND` | `FixMLogicalAnd`: keep the left operand | `AND-drop-operand` | either operand; `OR-drop-operand` added |
| 12 | `ON` → `TRUE` | `FixMOn`, inner joins only | `cond->TRUE` on the `ON` of an inner join | the `ON` of a `LEFT JOIN` is proved non-monotone (`left_join_on_not_monotone`) |
| 13 | `ON` `1=0` | unreachable | `cond->FALSE` | |
| 14 | `REGEXP` | `RdMRegExp`, textual edit of the pattern | `REGEXP-generalise` / `REGEXP-specialise` | only patterns of the modelled fragment (`_regex_in_fragment`) |
| 15 | `HAVING` → `TRUE` | `FixMHaving` | `cond->TRUE` at the `HAVING` position (`hmutate`, `thmutate`, `shmutate`) | |
| 16 | `HAVING` `FALSE` | unreachable | `cond->FALSE` | |
| 17 | `INNER` → `LEFT JOIN` | `FixMInnerJoin` | `INNER->LEFT-JOIN` / `LEFT->INNER-JOIN` | |
| 18 | `COUNT(DISTINCT)` | `COUNT(DISTINCT)` → `COUNT` or `COUNT` → `COUNT(DISTINCT)`, or `+ random` | `COUNT-DISTINCT->COUNT` / `COUNT->COUNT-DISTINCT` | |
| 19 | `AVG` → `MAX` | at random: `+ random`, → `MAX`, `AVG(c*3)`, `+ 2` | `AVG->MAX` | `+ k` is rule 24 |
| 20 | `MIN` ↔ `MAX` | at random: `+ random` or swap | `MIN->MAX` / `MAX->MIN` | |
| 21 | variance → standard deviation | `VARIANCE`, `VAR_POP`, `VAR_SAMP` → `STDDEV`, direction "decrease" | `VAR_SAMP->STDDEV_SAMP` (`TowardOne`) | sample forms only; the direction depends on whether the value is below 1, hence the relation |
| 22 | standard deviation → variance | `STDDEV_SAMP` → `VAR_SAMP` | `STDDEV_SAMP->VAR_SAMP` (`AwayOne`) | |
| 23 | `SUM(c*k)` | at random: `+ random` or `SUM(c*2)` | `SUM(c)->SUM(c*k)` (`AwayZero`), `k = 2` | |
| 24 | `expr + k` | random `k` in 1..10 | `expr->expr+k` (`Le`), `k = 3` | |
| 25 | `expr * k` | random choice between `+ k` and `* k`; trigonometric functions get `+ k` only (fix of issue 001) | `expr->expr*k` (`AwayZero`), `k = 2` | the sign case is the relation, not a run-time check |
| 26 | `FUNC(c*k)` | `_mutate_monotonic_multiplication` | `FUNC(a)->FUNC(a+k)`, `FUNC(c)->FUNC(c*k)` only when `nonneg c` | unsound as written for negative `c`; monotone functions are the list `MONO_FUNCS` |

Rules of a class of worlds have no Python counterpart: [Within.v](../theories/Within.v) shows one
(`r_add_swap`), and SQLMRLab plugs its own in through `mutate_within` (and `vmutate_within`,
`tmutate_within` for select items). Since its stage 9, part 2, SQLMRLab extracts those mutators
with ValScope's registry into its own program of SQL texts, also named `valscope_mutate`; before,
it ran a mutator built from `cli/main.ml` through the bridge, chosen by `VALSCOPE_MUTATE`
(handbook, [1](handbook/handbook.en.md#1-what-valscope-is)).

## 7. SQL coverage and dialects

The Python generator covers far more SQL than the Rocq model; the Rocq version accepts less and
mutates what it accepts more widely. Counts of lines of the 995 sample queries of
`vanilla-python:generated_sql/queries.sql` that contain a construct give an idea of what the
generator emits (counted with `grep`; one line is one query):

| Construct | Lines (of 995) | Python | Rocq version |
| --- | --- | --- | --- |
| `GROUP BY` | 877 | deleted in set mode (`detailsolve`) | value queries `VGroup`; in a set query only a `GROUP BY` of every column of a join (read as `DISTINCT`), otherwise an opaque arm or a rejection |
| `WITH` | 643 | kept | non-recursive CTEs inlined, mutated inside when in the fragment |
| `DISTINCT` | 607 | rule 1 | `QDistinct`, value queries under `DISTINCT` (cover) |
| `LIMIT` | 464 | removed in set mode, removed for value rules | rejected unless determined (top-level `LIMIT` not modelled; `limit_not_monotone`) |
| `OVER (` (windows) | 297 | replaced by `1` in set mode | opaque items of value queries when identical rows get identical values; otherwise rejected |
| `UNION` | 292 | rule 2 | `QUnion`, `QUnionAll`, `VUnionAll` |
| `BETWEEN` | 238 | kept as text | an opaque predicate atom (`Atom n`); texts it would misread are rejected (`_check_read_as_written`) |
| `IS NULL` | 222 | kept | `PIsNull` (root rewrites only) |
| `EXCEPT` / `INTERSECT` | 149 / 135 | rules 3, 4 | `QExcept`, `QIntersect` and the `ALL` forms; value queries: HAVING mutants only (`VSet.v`) |
| `HAVING` | 125 | rules 15, 16 | `hmutate`, `thmutate`, `shmutate` |
| `RIGHT JOIN` / `CROSS JOIN` / `LEFT JOIN` | 100 / 96 / 75 | outer joins forced to inner in set mode; skipped by polarity | first `RIGHT JOIN` swapped to `LEFT JOIN`; only the left input of a `LEFT JOIN` entered |
| `EXISTS` / ` IN (` | 54 / 47 | kept | `PExists`, `PIn`, `PInT`; entered with polarity |
| `FOR UPDATE` | 48 | kept | accepted and ignored: row locks do not change the result (`_check_clauses`) |
| `LIKE` / `REGEXP` | 44 / 14 | rules 7, 14 | analysed when the pattern is a literal of the fragment |

What the Rocq bridge does with the 870 queries that the Python generator's own filter kept
(`data/python-generator-queries.sql`, identical to `vanilla-python:generated_sql/seedQuery.sql`)
is measured in the README ("Measured", MariaDB 10.11.14): 304 supported for the set rules (3863
checks passed, 2 violations, both `BIT` candidates) and 195 for the value and HAVING rules (1903
checks passed, 0 violations); 307 of 870 are translated for the set rules and 280 for the value
rules, the rest mainly because of a `LIMIT` whose kept rows are not determined (113).

**Dialects.** The Python version has a dialect class per server
(`vanilla-python:data_structures/db_dialect.py`) used by the generator to map functions and
avoid unsupported syntax (for PolarDB-X, for example, standard deviation is mapped to `AVG`).
A PostgreSQL dialect exists there but `connect_db` raises `Unsupported database dialect` for it.
The Rocq version has no dialect in the model: every difference is a field of the world. The
bridge reads MySQL syntax with sqlglot, adapts printing to SQLite (`HAVING` without `GROUP BY`
before 3.39), reads collations per column from the server or the SQLite metadata, and falls back
to the coarsest collation where a server does not report them (TiDB, PolarDB-X). Runs and CI
cover MariaDB, MySQL, TiDB, PolarDB-X, OceanBase, Percona Server 8.4.11 (which behaves as MySQL 8.4 for issues 008 and 015) and SQLite
([handbook, 9](handbook/handbook.en.md#9-tests-and-continuous-integration)).

## 8. The checker: how a violation is judged

| | Python | Rocq version |
| --- | --- | --- |
| Set rules | `is_list_subset`: exact multiset inclusion of rows after `_normalize_value` (numbers rounded to 4 decimals, strings compared case-sensitively), column names must be equal, size check; skipped when column type categories differ (`_same_column_types`) | `check_inclusion`: bag inclusion modulo the server's string equality **per result column** (`WEIGHT_STRING` on MariaDB / MySQL, `NOCASE` / `RTRIM` on SQLite); inclusion only modulo the collation is `collation`, not a violation; integers and decimals exact, binary floats to 12 then 9 significant digits |
| Value rules | rows sorted and paired by position (issue 004, A.1); values rounded to 2 decimals, strings lower-cased in sort keys; sign checked per row | a one-to-one correspondence searched as a bipartite matching (`_perfect_matching`), rows equal outside the mutated column, the relation inside; the cover of [VDistinct.v](../theories/VDistinct.v) under `DISTINCT` |
| A failing mutant | skipped (fix of the audit) | skipped, counted as `mutant_failed`, never read as an empty result |
| Unchanged mutant | skipped (fix of the audit) | the rules are written not to return their input (`cond->TRUE` does not fire on `TRUE`, `cond->FALSE` not on `FALSE`) |
| Report | `invalid_mutation/<DB>/` with the two queries, results and `EXPLAIN` | `VIOLATION` with rule, direction, both queries and results; `--out` JSON lines; [check_violations.py](../scripts/check_violations.py) compares with baselines |
| Negative control | none | `--flip` must report violations (README: 759 on the 200 generated set queries) |

## 9. Kept, rewritten, dropped

| Part | Fate |
| --- | --- |
| The idea: set-semantic and value-semantic relations, the 26-rule table | kept; every rule is now a theorem, several in both directions, some corrected (21, 22, 25, 26) |
| sqlglot as the SQL parser | kept, pinned (`sqlglot==30.33.0`, [requirements.txt](../requirements.txt)); the Python version did not pin it (issue 004, A.6) |
| The mutators `SetMutator`, `ValueMutator` | rewritten as the extracted engines; the Python code is gone |
| Preprocessing `detailsolve`, `_preprocess_ast` | dropped: the query under test is not rewritten; what cannot be modelled is opaque or rejected |
| Polarity flag | replaced by the engine's positions and their proofs |
| Lineage heuristics | replaced by `VLineage.v` (`wmutate`); cases it does not cover are not mutated |
| Comparison in Python | rewritten as [checker.py](../bridge/checker.py) with the server's collations |
| The generator `generate_random_sql.py`, the `ast_nodes` classes, the dialect classes | dropped; the 870 queries it produced are kept as input data; the sample database `data/mariadb/` comes from it |
| `main.py` loop | replaced by [run_on_db.py](../bridge/run_on_db.py), the campaign scripts and CI jobs |
| Bug list of the README (67 / 57) | not carried over; the Rocq version records its own findings in [issues/](../issues/) and [results/](../results/) |
| New in the Rocq version | translation validation, the round trip, determinism and collation-law rejections, `INTERSECT ALL` / `EXCEPT ALL`, row `IN`, `OR-drop-operand`, value queries under `DISTINCT` and `UNION ALL`, HAVING mutants inside `INTERSECT` / `EXCEPT`, SQLite targets, reduction and bisection, six CI jobs |

## 10. Performance and practical differences

- **Mutants.** The Python mutators produce one mutant per mutable node and, for value rules, one
  random variant per aggregate per run. The extracted engine returns every rule at every
  admissible position: the README's "Measured" table reports 7718 passed set checks on 200
  generated set queries (`gen_fragment.py 200 1`) and 2697 value and HAVING checks on the 181
  supported queries of 200 generated value queries (`gen_fragment.py --value 200 2`).
- **Processes and connections.** The Python executor opens a new pymysql connection for every
  query (`SeedQueryGenerator.execute_query` calls `connect_db`). The Rocq bridge keeps one
  connection per target and one long-lived mutator process (`_cli_process`); the round trip
  caches atom syntax trees, which made it 2.7 times faster ([issues/004](../issues/004-open-problems.md), B4.2).
- **Building.** The Python version needs only Python. The Rocq version needs Coq / Rocq 8.18 or
  newer and OCaml to build `cli/valscope_mutate` (`make`, `make cli`); CI checks both Coq 8.18 and
  Rocq 9.
- **Configuration.** Python: constants in `vanilla-python:main.py` and fixed ports per dialect in
  `vanilla-python:get_seedQuery.py` (13306, 9901, 4000, 2881, 23306, 8527); `use_database_tables`
  imports a module that is not in the tree. Rocq version: command-line options of each script
  ([docs/USAGE.md](USAGE.md)).
- **After a finding.** Python leaves logs for a human. The Rocq version re-checks, reduces (after
  every step the verified mutator runs again, so the theorem still applies to the reduced pair)
  and, on SQLite, bisects to the introducing and fixing commits.

## 11. What the Python version did that the Rocq version does not yet

- **SQL breadth.** Window functions as mutation targets, `CASE`, many scalar functions (string,
  date, trigonometric, `GROUP_CONCAT`, `BIT_*`), `FULL` / `NATURAL` / `USING` joins, a `RIGHT JOIN`
  after the first join, top-level `LIMIT`, recursive CTEs, and value mutation through joins or more
  than one derived table ([issues/004](../issues/004-open-problems.md), B1; handbook,
  [13](handbook/handbook.en.md#13-state-and-what-changes-next)). In the Rocq version these are opaque or rejected.
- **Query plans.** By deleting `GROUP BY`, `LIMIT` and outer joins the Python version tested other
  queries than the ones generated, but it also ran mutants on shapes that the Rocq version rejects
  as undetermined (for example `LIMIT` without `ORDER BY` in sub-queries: 106 of the 870 sample
  queries, issue 004, B1.4), which can give false alarms there.
- **Its own generator and schema** with many column types (`DATE`, `DECIMAL`, `ENUM`, `SET`, `BIT`,
  `YEAR`, `TIME`, `GEOMETRY`, ...) in `vanilla-python:generate_random_sql.py`. The Rocq version uses
  the 870 queries and the sample database it produced, and [gen_fragment.py](../bridge/gen_fragment.py)
  generates only inside the fragment.
- **`EXPLAIN` in every report**, and dialect classes for TiDB, OceanBase, Percona and PolarDB that
  adapt the generated SQL.
- **Upstream reports.** The Python version's README lists 67 bugs with tracker links; the Rocq
  version's 28 candidates are not reported upstream (README, "Results on MariaDB and MySQL").

## 12. State and what changes next

This comparison describes `67b5482` (code of `c575961`) and `64eb9f7`; what it says about
SQLMRLab follows SQLMRLab `3167ef9`. `vanilla-python` is not developed further (SQLMRLab's
AGENTS.md), so only the Rocq column will change. SQLMRLab's move to its own mutator of SQL texts
(its stage 9, part 2) changed nothing in either column: the bridge and `cli/main.ml` remain the
Rocq version's own way to run its rules on SQL. The changes listed in the
[handbook, 13](handbook/handbook.en.md#13-state-and-what-changes-next) would affect sections 4, 6 and 7 here:
new SQL constructs paused in SQLMRLab (`IN (...)` lists, `BETWEEN`, `CASE` / `COALESCE`, scalar
sub-queries, functions, decimals, dates, windows) would close part of section 11.

Up to SQLMRLab `bed56dd` (December 2026, ValScope `a3c334d`, code still `c575961`), neither column
changed: SQLMRLab reads decimals, doubles and dates as the `VNum` rationals ValScope already had, and
`LIKE` and `REGEXP` as its `PLike` and `PRegex`, in its own front end (handbook, 13). The freeze of
version v1.0.0 (2026-12-12) keeps ValScope at `a3c334d`, so neither column changed for it either.
