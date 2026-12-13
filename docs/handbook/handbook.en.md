# ValScope handbook

**English** · [Chinese](handbook.zh.md) · Web page: [index.en.html](../site/index.en.html) · Slides: [slides.en.html](../slides/slides.en.html) · Rocq versus Python: [rocq-vs-python.en.md](../rocq-vs-python.en.md)

This handbook describes ValScope as it is on branch `feature/pipeline-dev` at commit `67b5482`
(the merge of pull request #15, which added this documentation). Its code is that of `c575961`
(the merge of pull request #14, whose tree is that of `25ff5d2`, "Add integer division and
remainder (EDiv, EMod) to expressions"). What it says about SQLMRLab follows SQLMRLab's branch
`feature/pipeline-dev` at `3167ef9` (the merge of SQLMRLab's pull request #48). Every statement
about the code links to the file it describes; every number is quoted from a file of the
repository, named next to it. Section [13](#13-state-and-what-changes-next) adds what changed in
SQLMRLab's use of ValScope up to SQLMRLab `bed56dd` (December 2026), which locks ValScope at `a3c334d`
(the merge of pull request #16, documentation only: the code is still that of `c575961`), and the
freeze of SQLMRLab's version **v1.0.0** (2026-12-12), whose ValScope commit is that same `a3c334d`. The step-by-step guide for users is [docs/USAGE.md](../USAGE.md); the README
([README.md](../../README.md)) is the reference for what is proved and measured. This document
explains how the parts are built and how they fit together.

Contents

1. [What ValScope is](#1-what-valscope-is)
2. [Repository map](#2-repository-map)
3. [The pipeline and its data flow](#3-the-pipeline-and-its-data-flow)
4. [The Rocq development](#4-the-rocq-development)
5. [The command-line mutator (cli/)](#5-the-command-line-mutator-cli)
6. [The Python bridge (bridge/)](#6-the-python-bridge-bridge)
7. [Scripts](#7-scripts)
8. [Data and results](#8-data-and-results)
9. [Tests and continuous integration](#9-tests-and-continuous-integration)
10. [Build and run](#10-build-and-run)
11. [Issues: open problems and server defects](#11-issues-open-problems-and-server-defects)
12. [What is trusted](#12-what-is-trusted)
13. [State and what changes next](#13-state-and-what-changes-next)

---

## 1. What ValScope is

ValScope finds logic bugs in database systems by **metamorphic testing**: it rewrites a query Q
into a mutant Q′ whose result must stand in a known relation to the result of Q, runs both on the
database, and reports when the relation does not hold. Two kinds of relation are used:

- **set-semantic**: the mutant returns a super-bag (`Up`) or a sub-bag (`Down`) of the rows of the
  original;
- **value-semantic**: one select item changes; the rows still correspond one to one and the
  changed column moves in a known direction (`Le`, `Ge`, `AwayZero`, `TowardOne`, `AwayOne`).

The original tool was written in Python and is kept on branch `vanilla-python`. This repository is
its re-implementation in Rocq (formerly Coq): **a mutation rule is a theorem**, one generic engine
applies any list of rules inside whole queries and is proved sound once for all of them, and the
engine is extracted to OCaml. A Python layer (`bridge/`, not verified) translates SQL to the
engine's terms and back, runs queries and checks the relations. The differences between the two
implementations are worked out in [rocq-vs-python.en.md](../rocq-vs-python.en.md).

ValScope is also a library of the project SQLMRLab, which includes it as a submodule
(`lib/dbms-fuzzers/ValScope`, locked at `67b5482` by SQLMRLab's `rocq/toolchain.json`). Since
SQLMRLab's stage 9, part 2 (its pull request #48), what SQLMRLab takes from ValScope is the Rocq
development:

- it compiles `theories/` under the logical name `ValScope`, without
  [Extract.v](../../theories/Extract.v);
- its front end of canonical SQL texts reads a text into the terms of
  [Syntax.v](../../theories/Syntax.v), evaluated in the worlds of
  [Semantics.v](../../theories/Semantics.v) (`( a DIV b )` and `( a MOD b )` become `EDiv` and
  `EMod`);
- it plugs rules proved against another formal semantics into the engines through the
  class-of-worlds interface of section [4.14](#414-withinv-rules-of-a-class-of-worlds)
  (`mutate_within`, and `vmutate_within` and `tmutate_within` for select items);
- its export extracts those mutators, with ValScope's own registry of rules, into an OCaml core of
  its own, and builds its only mutator from that core and its own text front end. That program is
  also called `valscope_mutate`, but it reads canonical SQL texts, not the S-expressions of
  section [5](#5-the-command-line-mutator-cli);
- it copies the three `forge_*.ml` files of [cli/](../../cli/) and checks that they fail to
  compile against its core.

SQLMRLab does not build [cli/main.ml](../../cli/main.ml) and runs neither the bridge nor the
campaigns: `cli/`, `bridge/` and the scripts stay ValScope's own tools. This handbook stays
inside ValScope.

## 2. Repository map

| Path | What it holds |
| --- | --- |
| [theories/](../../theories/) | The Rocq development: model, rules, engines, proofs, extraction (22 files, listed in [_CoqProject](../../_CoqProject)) |
| [cli/](../../cli/) | [main.ml](../../cli/main.ml), the S-expression front end of the extracted engine (built as `cli/valscope_mutate`), and three files that must not compile ([forge_rule.ml](../../cli/forge_rule.ml), [forge_rule_in.ml](../../cli/forge_rule_in.ml), [forge_vrule_in.ml](../../cli/forge_vrule_in.ml)) |
| [bridge/](../../bridge/) | Python glue: SQL ↔ terms, execution, checkers, generators, campaigns, reducers, bisection |
| [scripts/](../../scripts/) | Setup and demo scripts, CI helpers, triage and re-check tools |
| [data/](../../data/) | Sample databases and reproduction scripts per server, the 870 queries of the original generator, CI baselines |
| [results/](../../results/) | The SQLite campaigns (confirmed, reduced and bisected pairs) and the server campaigns |
| [issues/](../../issues/) | Audit notes, open problems and candidate server defects (the repository has no issue tracker) |
| [docs/](../) | [USAGE.md](../USAGE.md), [JOURNAL.md](../JOURNAL.md) (the log of work rounds), this handbook, the web page, the slides |
| [.github/workflows/](../../.github/workflows/) | [ci.yml](../../.github/workflows/ci.yml), [campaign.yml](../../.github/workflows/campaign.yml), [sql.yml](../../.github/workflows/sql.yml) |
| [Makefile](../../Makefile) | `make`, `make cli`, `make check-abstract`, `make lint`, `make test`, `make clean` |
| [requirements.txt](../../requirements.txt) | `sqlglot==30.33.0`, `pymysql>=1.1` |

## 3. The pipeline and its data flow

```
                     theories/*.v  (rules = rewrite + theorem; Engine.v proved for every rule list)
                          | Extract.v  (make)
                          v
                 extracted/valscope_core.ml ---- cli/main.ml (make cli) ----> cli/valscope_mutate
                                                                                   ^   |
 SQL text --sqlglot--> Translation (bridge/sql_bridge.py) --term (S-expression)--->|   |
     |                   rejects what it cannot encode (Unsupported)                    | mutant terms
     |                                                                                  v  (Up/Down or relation)
     |                 Printer (bridge/printer.py) <------------------------------------+
     |                   every printed mutant is parsed back and compared with its term (round trip)
     v                                v
 run_on_db.py / campaign_*.py:  run original, re-printed original (translation validation), mutants
                                      |
                                      v
                 checker.py: bag inclusion modulo the server's collation, or the value relation
                                      |
                                      v
                 verdict: ok / collation / incomparable / ... / VIOLATION  (--out: JSON lines)
```

1. A query is parsed by sqlglot and translated by `Translation`
   ([bridge/sql_bridge.py](../../bridge/sql_bridge.py)) into a term of the grammar of
   [cli/main.ml](../../cli/main.ml). What the engine does not analyse becomes a numbered opaque atom
   whose SQL text is kept by the bridge.
2. The term goes, one line per query, to the long-lived process `cli/valscope_mutate`
   (`_cli_process` in [sql_bridge.py](../../bridge/sql_bridge.py)), which prints one line per
   mutant: direction or value relation, rule name, mutant term.
3. The bridge prints each mutant term as SQL ([bridge/printer.py](../../bridge/printer.py)),
   reads the printed SQL back and drops it unless it gives the term the engine produced
   (`_roundtrip_ok`, `_validated`).
4. A runner ([bridge/run_on_db.py](../../bridge/run_on_db.py) for a server or an SQLite file,
   [bridge/campaign_sqlite.py](../../bridge/campaign_sqlite.py) and
   [bridge/campaign_mysql.py](../../bridge/campaign_mysql.py) for campaigns over random databases)
   first runs the query as written and as re-printed from its term: when they differ the query is
   not used (translation validation). Then it runs every mutant.
5. [bridge/checker.py](../../bridge/checker.py) decides whether the two results stand in the
   relation of the rule's theorem.

## 4. The Rocq development

The files are compiled in the order of [_CoqProject](../../_CoqProject) (`-R theories ValScope`):

```
Bag  Logic3  Pattern  Syntax  Semantics  Approx  Rule  Engine  StdRules  ExtraRules
Value  VEngine  VRules  VHaving  VUnion  VDistinct  VSet  VLineage  Registry  Counter  Within  Chain  Extract
```

The first ten files are the set-semantic part, the next eight the value-semantic part; the last
five put the rules together, give counterexamples, show a dialect rule, chain mutators and extract.

### 4.1 Bag.v: bags modulo an equivalence

[theories/Bag.v](../../theories/Bag.v) works in a section over a type `A` with a boolean
equivalence `eqb`. A bag is a list; `count x l` counts the elements of `l` equivalent to `x`;
`bag_le l1 l2 := forall x, count x l1 <= count x l2` is bag inclusion **modulo the equivalence**, and
`bag_eq` is inclusion both ways. The SQL operations are list functions: `dedup` (keeps the last of
each class), `union`, `inter`, `exc`, and the bag forms `inter_all` and `exc_all` (via `remove1`).
The lemmas give their counts (`count_dedup`, `count_inter_all` = `min`, `count_exc_all` = `a - b`) and
their monotonicity (`bag_le_union`, `bag_le_inter`, `bag_le_exc_l`, `bag_le_exc_r` antitone,
`bag_le_inter_all`, `bag_le_exc_all_r`), plus `union_le_union_all`, `inter_le_union`,
`inter_le_inter_all`, `exc_le_exc_all`. Why modulo an equivalence: under a case-insensitive collation
`DISTINCT` keeps one of `'a'` and `'A'`, and SQL does not say which, so results can only be
compared up to the collation.

### 4.2 Logic3.v: values and three-valued logic

[theories/Logic3.v](../../theories/Logic3.v) defines `value` (`VNull`, `VInt : Z`, `VNum : Q`,
`VStr : string`; a rational covers DECIMAL and every finite float exactly), `row := list value`,
`list_eqb`, the truth values `tv` (`F3 | U3 | T3`) ordered by `tv_le` (`F3 < U3 < T3`), the
connectives `tv_not` (antitone), `tv_and`, `tv_or` (monotone), the comparison operators
`cmp` (`CEq | CNe | CLt | CLe | CGt | CGe`) and the relation `cmp_weaker` (`<` is weaker than `<=`,
...). A `WHERE` keeps a row exactly when its predicate is `T3`, so a predicate that is larger in
`tv_le` keeps more rows.

### 4.3 Pattern.v: LIKE and a fragment of REGEXP

[theories/Pattern.v](../../theories/Pattern.v) models `LIKE` patterns (`ltok`: `LAny` = `%`,
`LOne` = `_`, `LChar c`) matched by `lmatch` with a character comparison passed as a parameter, and
regular expressions of a fragment (`rx`: optional anchors and items `(ratom * quant)` with `RChar`,
`RDot` and `QOne | QOpt | QStar | QPlus`), matched by `rsearch`. The generalisation lemmas are what
the pattern rules need: `lmatch_mono` (a token-wise more general pattern matches more strings),
`all_one_to_any_gen`, `char_to_one_at_gen`, `all_any_to_one_spec`; `rsearch_mono`,
`rx_drop_anchors_gen`, `rx_star_all_gen`, `rx_add_anchors_spec`, `rx_plus_all_spec`. They hold for any
character comparison.

### 4.4 Syntax.v: the terms

[theories/Syntax.v](../../theories/Syntax.v) defines three types, the last two mutually inductive:

| Type | Constructors |
| --- | --- |
| `expr` | `EConst v`, `ECol i` (column `i` of the context row: current row ++ outer rows), `EAdd`, `EMul`, `EDiv` (DIV), `EMod` (remainder, `%` or `MOD`), `EAtom n` (opaque) |
| `pred` | `PTrue`, `PFalse`, `PCmp c a b`, `PIsNull e`, `PNot`, `PAnd`, `POr`, `PExists q`, `PIn e q`, `PInT es q` (row `IN`), `PLike e p`, `PRegex e r`, `PAtom n` |
| `query` | `QTable id arity`, `QProject es q`, `QWhere p q`, `QDistinct q`, `QUnionAll`, `QUnion`, `QIntersect`, `QExcept`, `QIntersectAll`, `QExceptAll`, `QInnerJoin p a b`, `QLeftJoin pad p a b`, `QNamed n q` (derived table or CTE body), `QAtom id arity` (opaque, possibly correlated query) |

Correlated sub-queries need no names: `ECol i` indexes into the concatenation of the current row
and the rows of the outer queries. `arity` gives the number of output columns (used for the NULL
padding of `QLeftJoin`). `pq_ind` is the combined induction principle used by every proof over
predicates and queries. `EDiv` and `EMod` are the newest constructors (`25ff5d2`); no rule inspects
them and the bridge does not produce them (section [6.1](#61-sql_bridgepy-sql-to-term)). They were
added for SQLMRLab's front end of SQL texts, which reads `( a DIV b )` as `EDiv a b` and
`( a MOD b )` as `EMod a b` in its query texts and gives `%`, MySQL's other spelling of `MOD`, no
reading.

### 4.5 Semantics.v: worlds and the meaning of a query

[theories/Semantics.v](../../theories/Semantics.v) does not fix a dialect. Everything that differs
between database systems is a field of the record `db_t` (a **world**), and every theorem is stated
for all worlds that satisfy its laws.

| Field | Meaning |
| --- | --- |
| `tables` | the rows of each table |
| `atoms`, `eatoms`, `qatoms` | the meaning of opaque predicates, expressions and queries, as functions of the context row |
| `vcmp` | comparison of values, three-valued (type coercions, collations; UNKNOWN when incomparable) |
| `vadd`, `vmul`, `vdiv`, `vmod` | arithmetic |
| `veq` | the **collation equivalence** used by DISTINCT, the set operations and IN |
| `to_text`, `ceq` | conversion to text and character comparison for LIKE / REGEXP |

The laws are fields of the same record: `veq_refl`, `veq_sym`, `veq_trans`; `vcmp_weaker`
(comparisons satisfy the weakening laws); `vcmp_compat`, `vadd_compat`, `vmul_compat`,
`vdiv_compat`, `vmod_compat`, `null_compat`, `like_compat`, `rx_compat`, `atoms_compat`,
`eatoms_compat`, `qatoms_compat` (every operation respects `veq`); and `vmul_num` (multiplying by
an integer constant multiplies numbers; used only by rule 23). A world in which an operation tells
two `veq`-equal values apart would let a query's result depend on which representative `DISTINCT`
kept, which SQL leaves open; the laws exclude such worlds, and the bridge excludes such queries
(section [6.3](#63-collation_lawpy-and-determinismpy-what-is-outside-the-model)).

`eval_q db ctx q` (a bag of rows) and `eval_p db ctx p` (a truth value) are mutually recursive.
`in3` reads `x IN (v1, ..., vn)` as `x = v1 OR ... OR x = vn` in three-valued logic, so `NOT IN`
with NULLs is covered; `roweq3` and `int3` do the same for rows; `left_matches` pads a left row with
`pad` NULLs when no right row matches. The approximation relations are

```coq
q_le q1 q2 := forall db ctx, bag_le (req db) (eval_q db ctx q1) (eval_q db ctx q2)
p_le p1 p2 := forall db ctx, tv_le (eval_p db ctx p1) (eval_p db ctx p2)
```

with `req db` the row equivalence (column-wise `veq`). `q_le_at db`, `p_le_at db` are the same in
one world, and `q_le_within W`, `p_le_within W` in a class `W : db_t -> Prop` of worlds;
`all_worlds` is the class of all worlds (`q_le_within_all`), and a class can only be narrowed
(`q_le_within_weaken`).

### 4.6 Approx.v: compatibility and polarity

[theories/Approx.v](../../theories/Approx.v) has two parts.

- **Compatibility.** `compat : (forall p, CP p) /\ (forall q, CQ q)`: contexts that are equivalent
  under `req` give equal truth values and equivalent bags. This is what makes the representative
  that `DISTINCT` keeps irrelevant.
- **Polarity.** One monotonicity lemma per constructor, each in one world (`*_at`) and in all
  worlds: `p_le_and`, `p_le_or`, `p_le_not` (antitone), `p_le_exists`, `p_le_in`, `p_le_int`,
  `p_le_cmp`, `p_le_like`, `p_le_regex`; `q_le_project`, `q_le_where`, `q_le_distinct`,
  `q_le_named`, `q_le_union_all`, `q_le_union`, `q_le_intersect`, `q_le_except` (antitone on the
  right), `q_le_inner_join`, `q_le_left_join_left` (the left input only), `q_le_intersect_all`,
  `q_le_except_all`. Base facts used by the rules: `q_le_inner_left`, `q_le_distinct_base`,
  `q_le_union_base`, `q_le_inter_base`, `q_le_except_base`, `q_le_intersect_left`,
  `q_le_intersect_right`, `q_le_intersect_all_base`, `q_le_except_all_base`, `p_le_true`,
  `p_le_false`, `p_le_and_l`, `p_le_or_l`, and the reflexivity and transitivity lemmas.

### 4.7 Rule.v: a rule is a rewrite packaged with its theorem

[theories/Rule.v](../../theories/Rule.v) defines `dir` (`Up | Down`), `flip`, and
`dle le d x y` (`le x y` for `Up`, `le y x` for `Down`). A rule is a record whose last field is its
proof, so no rule exists without one:

```coq
Record prule := mk_prule { pr_name : string; pr_dir : dir; pr_fun : pred -> list pred;
  pr_sound : forall p p', In p' (pr_fun p) -> dle p_le pr_dir p p' }.
Record qrule := mk_qrule { qr_name; qr_dir; qr_fun : query -> list query;
  qr_sound : forall q q', In q' (qr_fun q) -> dle q_le qr_dir q q' }.
```

`pr_fun` rewrites only at the root and returns the empty list when the rule does not match.
`prule_in W` and `qrule_in W` are the same records for rules that hold in a class `W` only;
`prule_at W` and `qrule_at W` turn a rule of every world into one of `W`.

### 4.8 Engine.v: the generic engine

[theories/Engine.v](../../theories/Engine.v) is the "compiler from theorems to mutators".
`mut_p_in prs qrs d p` and `mut_q_in prs qrs d q` apply every rule of direction `d` at the root
(`fire_p_in`, `fire_q_in`) and recurse into the positions where the polarity analysis allows it,
labelling each mutant with the rule name:

| Position | Entered with |
| --- | --- |
| `PNot a` | `a` with the direction flipped |
| `PAnd`, `POr` | both operands |
| `PExists q`, `PIn e q`, `PInT es q` | the sub-query (not the left operand) |
| `PCmp`, `PIsNull`, `PLike`, `PRegex`, `PAtom`, `PTrue`, `PFalse` | root rewrites only |
| `QProject es a` | `a` (the items are not entered) |
| `QWhere p a` | `p` and `a` |
| `QDistinct`, `QNamed` | the inner query |
| `QUnionAll`, `QUnion`, `QIntersect`, `QIntersectAll` | both operands |
| `QExcept`, `QExceptAll` | the left operand; the right one with the direction flipped |
| `QInnerJoin p a b` | `p`, `a` and `b` |
| `QLeftJoin pad p a b` | the left input `a` only |
| `QTable`, `QAtom` | nothing |

`engine_sound_at` proves, in one world `db` of the class, that every mutant labelled `Up` is above
the original (`dle (q_le_at db)`) and every `Down` mutant below; `mut_q_in_sound` and
`mut_p_in_sound` lift this to the class. The engine of rules sound in every world, `mut_p` /
`mut_q`, is the same recursion; `mut_eq` shows that it **is** `mut_q_in` for `all_worlds`, from which
`mut_q_sound`, `mut_p_sound` and `engine_sound` follow. Adding a rule never touches this file.

### 4.9 StdRules.v and ExtraRules.v: the set-semantic rules

[theories/StdRules.v](../../theories/StdRules.v) holds the standard rules and
[theories/ExtraRules.v](../../theories/ExtraRules.v) the rules that are not in the original table
(and serves as the plug-in example). Each rule is a rewrite `f_...`, a theorem `f_..._sound` and a
packaged plug-in `r_...`. The rule numbers are those of the original table (`mutation.md` on branch
`vanilla-python`).

| Plug-in (name printed by the engine) | Dir | Rewrite at the root | Definition | Original rule |
| --- | --- | --- | --- | --- |
| `cond->TRUE` | Up | any predicate other than `TRUE` → `TRUE` | `r_true` | 5, 12, 15 |
| `cond->FALSE` | Down | any predicate other than `FALSE` → `FALSE` | `r_false` | 6, 13, 16 backwards |
| `AND-drop-operand` | Up | `a AND b` → `a`, `b` | `r_and_drop` | 11 |
| `OR-drop-operand` | Down | `a OR b` → `a`, `b` | `r_or_drop` | not in the table |
| `cmp-weaken` | Up | `<` → `<=`, ...  (`weaker`) | `r_cmp_weaken` | 8, 9, 10 |
| `cmp-strengthen` | Down | `<=` → `<`, ... (`stronger`) | `r_cmp_strengthen` | 8, 9, 10 backwards |
| `LIKE-generalise` | Up | `_` → `%` (all), one character → `_` (`like_gens`) | `r_like_up` | 7 |
| `LIKE-specialise` | Down | every `%` → `_` | `r_like_down` | 7 backwards |
| `REGEXP-generalise` | Up | drop the anchors, every `x+` → `x*` | `r_rx_up` | 14 |
| `REGEXP-specialise` | Down | add both anchors, `x*` → `x+` | `r_rx_down` | 14 backwards |
| `DISTINCT-drop` / `DISTINCT-add` | Up / Down | `DISTINCT q` ↔ `q` | `r_distinct_drop`, `r_distinct_add` | 1 |
| `UNION->UNION-ALL` / `UNION-ALL->UNION` | Up / Down | | `r_union_all`, `r_union_distinct` | 2 |
| `EXCEPT->left` | Up | `A EXCEPT B` → `A` | `r_except_left` | 3 |
| `INTERSECT->UNION` / `UNION->INTERSECT` | Up / Down | | `r_intersect_union`, `r_union_intersect` | 4 |
| `INNER->LEFT-JOIN` / `LEFT->INNER-JOIN` | Up / Down | | `r_inner_left`, `r_left_inner` | 17 |
| `INTERSECT->operand` | Up | `A INTERSECT B` → `A`, `B` | `r_intersect_operand` (ExtraRules.v) | not in the table |
| `INTERSECT->INTERSECT-ALL` / `INTERSECT-ALL->INTERSECT` | Up / Down | | `r_intersect_all`, `r_intersect_distinct` (ExtraRules.v) | analogue of 2 |
| `EXCEPT->EXCEPT-ALL` / `EXCEPT-ALL->EXCEPT` | Up / Down | | `r_except_all`, `r_except_distinct` (ExtraRules.v) | analogue of 2 |

Rules 5, 12, 15 (`WHERE` / `ON` / `HAVING cond → TRUE`) are one plug-in: the engine applies
`cond->TRUE` wherever a predicate sits (a `WHERE`, the `ON` of an inner join, a `HAVING`, inside a
sub-query). The table matches the README ("Plugged-in rules").

### 4.10 The value layer: Value.v, VEngine.v, VRules.v

[theories/Value.v](../../theories/Value.v) reads values as real numbers (`num`: integers and
rationals are numbers, text and NULL are not) and defines:

- the five value relations `vrel` (`VLe | VGe | VAwayZero | VTowardOne | VAwayOne`), their meaning
  `rel_R`, `rel_holds` (NULL is related to NULL only), and `is_mono` (`VLe`, `VGe` survive a
  monotone context);
- select items `aexpr`: `ACol e` (a grouping key), `AConst`, `ACount`, `ACountD`, `ASum`, `AMin`,
  `AMax`, `AAvg`, `AVarSamp`, `AStdSamp`, `AAdd`, `AMul`, `AMono f a` (a non-decreasing scalar
  function), `AOpaque n` (copied, never mutated); `aeval` evaluates an item on a group, with
  `COUNT(DISTINCT)` counting `veq` classes and `var_samp` NULL for fewer than two values;
- `venv`: the interpretation of monotone function symbols (`mfn`, with `mfn_mono`), of the operands
  of `HAVING` (`hrow`, an arbitrary function of the group) and of opaque items (`magg`);
- value queries `vquery`: `VProj items q`, `VGroup keys items having q`, `VGlobal items having q`;
  `all_groups` (grouping by the collation, independent of the items and of `HAVING`), `vgroups`,
  `veval`; `row_rel r j` (rows agree outside column `j` and are related by `r` in it); `v_sub` (a
  sub-list relation for HAVING mutants).

[theories/VEngine.v](../../theories/VEngine.v) is the value counterpart of Rule.v and Engine.v:
`vrule` (`vr_name`, `vr_rel`, `vr_fun : aexpr -> list aexpr`, `vr_sound`: on every group, in every
world, the rewritten item is related to the original); `mut_a` applies every rule at the root of an
item and inside monotone contexts (`AAdd`, `AMul` by a constant `k >= 0`, `AMono`), keeping only
mutants whose relation `is_mono` there (`vctx`); `vmut` mutates one item of a value query at a time
(`splits`). `vmut_sound`: the rows of the original and the mutant correspond one to one
(`Forall2 (row_rel r j)`). `vrule_in`, `mut_a_in`, `vmut_in`, `vmut_in_sound` are the forms for a
class of worlds.

[theories/VRules.v](../../theories/VRules.v) has rules 18 to 26. A data-dependent precondition of
the original table (sign of the value, below or above 1) is turned into the relation itself, so
nothing is assumed about the data:

| Plug-in | Relation | Rewrite | Definition | Original rule |
| --- | --- | --- | --- | --- |
| `COUNT-DISTINCT->COUNT` / `COUNT->COUNT-DISTINCT` | Le / Ge | | `r_countd_count`, `r_count_countd` | 18 |
| `AVG->MAX` | Le | | `r_avg_max` | 19 |
| `MIN->MAX` / `MAX->MIN` | Le / Ge | | `r_min_max`, `r_max_min` | 20 |
| `VAR_SAMP->STDDEV_SAMP` | TowardOne | | `r_var_std` | 21 |
| `STDDEV_SAMP->VAR_SAMP` | AwayOne | | `r_std_var` | 22 |
| `SUM(c)->SUM(c*k)` | AwayZero | `k >= 1` | `r_sum_scale k` | 23 |
| `expr->expr+k` | Le | `k > 0` | `r_shift k` | 24 |
| `expr->expr*k` | AwayZero | `k >= 1` | `r_scale k` | 25 |
| `FUNC(a)->FUNC(a+k)` | Le | `k > 0`, monotone `FUNC` | `r_mono_shift k` | 26, sound variant |
| `FUNC(c)->FUNC(c*k)` | Le | `k >= 1`, only when `nonneg c` | `r_mono_scale k` | 26 when `c >= 0` by construction |

Rule 26 as written in the original table (`FUNC(c * k)`, `k > 0`) is not sound for a negative `c`;
`nonneg` accepts counts, non-negative constants and their sums and products. The rules are proved
for every `k` in the stated range; [Registry.v](../../theories/Registry.v) instantiates them with
`k = 2` (scales) and `k = 3` (shifts).

### 4.11 HAVING, UNION ALL, DISTINCT, INTERSECT / EXCEPT, derived tables

| File | Structure | Mutator | Theorem (in the file / in Registry.v) | What it states |
| --- | --- | --- | --- | --- |
| [VHaving.v](../../theories/VHaving.v) | `vquery` | `hmut prs qrs d` (the predicate rules and `mut_p` at the `HAVING` position) | `hmut_sound` / `hmutate_sound` | `dle v_sub d`: the mutant outputs a super-list (`Up`) or a sub-list (`Down`) of the rows; the operands of `HAVING` are opaque functions of the group, so it holds whatever the aggregates are |
| [VUnion.v](../../theories/VUnion.v) | `vtop` (`VOne`, `VUnionAll`), `teval`, `tarity` | `tmut` (one arm mutated), `thmut` | `tmut_sound` / `tmutate_sound`, `tmut_frame` / `tmutate_frame`, `thmut_sound` / `thmutate_sound`, `tmut_in_sound` / `tmutate_within_sound` | rows correspond one to one; a value mutant keeps keys, `HAVING` and source of every arm (`same_frame`), so what is computed from the groups alone (a window over them) is unchanged |
| [VDistinct.v](../../theories/VDistinct.v) | `distinct_rows`, `covers`, `mask` (`MOne`, `MUnion`), `meval` | (`tmut`, `thmut`) | `tmut_distinct_sound`, `thmut_distinct_sound`, `tmut_mask_sound`, `tmut_mask_plain_sound` (`tmutate_*` in Registry.v) | under `DISTINCT` (or on the `DISTINCT` parts of a `UNION ALL`) the two results **cover** each other: every row of each is related to a row of the other; outside the `DISTINCT` parts the one-to-one correspondence stays; HAVING mutants give set inclusion |
| [VSet.v](../../theories/VSet.v) | `stop` (`SOne`, `SInter`, `SExcept`), `seval`, `s_incl` | `shmut` (HAVING mutation inside the operands, flipped in the right operand of `EXCEPT`) | `shmut_sound` / `shmutate_sound` | inclusion of the sets of rows; value rules have no relation here (a changed value can enter or leave the intersection) |
| [VLineage.v](../../theories/VLineage.v) | `outer` (`omode`: `OProj`, `OGlobal`, `OGroup`; items `oitem`: `OCol`, `OSum`, `OMin`, `OMax`, `OAvg`, `OCount`, `OOpaque`), `wtop` (`W outer vtop`), `wteval` | `wmut` (inner mutants whose column the outer query passes on: `wcheck`, `target`) | `weval_sound`, `wmut_sound` / `wmutate_sound`, `wmutate_distinct_sound` | a mutated inner column read by exactly one outer item (the column, or `SUM`/`MIN`/`MAX`/`AVG` of it for `Le`/`Ge`) and nowhere else carries the relation to that item |

### 4.12 Registry.v: the plugged-in rules and the mutators

[theories/Registry.v](../../theories/Registry.v) is the only file a new rule is added to. It
defines `pred_rules` (10 predicate rules), `query_rules` (14 query rules) and `value_rules`
(12 value rules: `r_countd_count`, `r_count_countd`, `r_avg_max`, `r_min_max`, `r_max_min`,
`r_var_std`, `r_std_var`, `r_sum_scale 2`, `r_shift 3`, `r_scale 2`, `r_mono_shift 3`,
`r_mono_scale 2`), and every mutator with its theorem, each an instance of a generic theorem:

| Mutator | Input | Theorem | Instance of |
| --- | --- | --- | --- |
| `mutate` | `dir`, `query` | `mutate_sound` | `mut_q_sound` |
| `mutate_within W prs qrs` | rules of a class added to the registry | `mutate_within_sound`, `mutate_within_all` | `mut_q_in_sound` |
| `vmutate` | `vquery` | `vmutate_sound` | `vmut_sound` |
| `vmutate_within W vrs` | | `vmutate_within_sound` | `vmut_in_sound` |
| `hmutate` | `dir`, `vquery` | `hmutate_sound` | `hmut_sound` |
| `tmutate` | `vtop` | `tmutate_sound`, `tmutate_frame`, `tmutate_distinct_sound`, `tmutate_mask_sound`, `tmutate_mask_plain_sound` | `tmut_*` |
| `tmutate_within W vrs` | | `tmutate_within_sound` | `tmut_in_sound` |
| `thmutate` | `dir`, `vtop` | `thmutate_sound`, `thmutate_distinct_sound` | `thmut_*` |
| `shmutate` | `dir`, `stop` | `shmutate_sound` | `shmut_sound` |
| `wmutate` | `wtop` | `wmutate_sound`, `wmutate_distinct_sound` | `wmut_sound` |

The file prints `Print Assumptions` for each theorem when it is compiled. It also defines what the
front end may see: `pred_rule_names`, `query_rule_names`, `value_rule_names` and
`class_rule_names` (empty here: ValScope's own registry has no rule of a class of worlds; a
development that adds such rules lists them, and the bridge then restricts their mutants, see
[6.3](#63-collation_lawpy-and-determinismpy-what-is-outside-the-model)).

### 4.13 Counter.v: why some positions are never entered

[theories/Counter.v](../../theories/Counter.v) builds a concrete lawful world `ex_world` (binary
equality, integers compared numerically, everything else UNKNOWN, arithmetic on integers and
rationals, DIV towards zero and `%` with the sign of the dividend, NULL for a zero divisor) and
proves with it that the positions the engine skips are not monotone:

- `left_join_on_not_monotone`: `ON FALSE → ON TRUE` weakens the predicate but loses the NULL-padded
  row of a `LEFT JOIN`;
- `left_join_right_not_monotone`: growing the right input of a `LEFT JOIN` can remove rows;
- `limit_not_monotone`: taking a prefix is not monotone for bag inclusion;
- `up_enters_not_exists_with_false` and `not_exists_mutant_is_sound`: a worked example of the
  polarity flip under `NOT EXISTS`;
- `left_join_only_left_entered`: whatever rules are plugged in, every mutant of a `LEFT JOIN` is a
  root rewrite or changes only the left input.

### 4.14 Within.v: rules of a class of worlds

[theories/Within.v](../../theories/Within.v) is the example of a rule that holds in some worlds
only: swapping the operands of `+` in a comparison (`f_add_swap`, `r_add_swap`), sound in the class
`add_commutes` (worlds where `vadd` commutes up to `veq`). A class must come with a witness that it
is not empty (`add_commutes_inhabited`, using `ex_world`), because every rule is sound in an empty
class. `mutate_add_commutes := mutate_within add_commutes [r_add_swap Up; r_add_swap Down] []` is a
closed mutator, and `mutate_add_commutes_sound` its theorem. That the tested DBMS behaves as a world
of the class is the claim that is trusted.

### 4.15 Chain.v: mutants of mutants

[theories/Chain.v](../../theories/Chain.v) applies a mutator again to its own mutants. A mutant of
the engine is one rule at one position; a second rule applied to that mutant **in the same
direction** gives a mutant of the original too, because the relations are transitive:
`q_le_within_trans` (and `p_le_within_trans`) in a class of worlds, and `dle_q_within_trans`,
`dle_q_trans` for a direction (two `Up` steps are one `Up` step, two `Down` steps one `Down`
step). `chain mut n d q` lists the mutants of `q` made by 1 to `n` steps of any mutator `mut`, every
step in the direction `d`; the name of a mutant of several steps is the names of its rules joined by
`chain_sep` (`" > "`, so `r1 > r2` is `r2` applied to a mutant made by `r1`), and `chain_one` says
that one step is `mut` itself. `chain_sound` is generic: whenever `mut` is sound in a class of
worlds, so is `chain mut n`, which can therefore be given to everything that takes a sound mutator.
`mutate_chain n := chain mutate n` with `mutate_chain_sound`, and `mutate_within_chain_sound` for
`mutate_within`, are the instances; both are closed under the global context.

Steps in opposite directions are never composed: `Up` then `Down` gives `q <= q1` and `q2 <= q1`,
which relate `q` and `q2` in no way, so no theorem covers such a mutant and the chain does not make
one. The flips of the polarity analysis (under `NOT`, in the right operand of `EXCEPT`) are inside
each step already, whose direction is that of the whole query. The number of mutants grows
exponentially with `n`; `chain` is not extracted, and SQLMRLab chains texts one step at a time
instead, sampling the mutants of each step (its `rocq/front/MutateText.v`, `mutate_text_chain_sound`).

### 4.16 Extract.v: what is extracted

[theories/Extract.v](../../theories/Extract.v) writes `extracted/valscope_core.ml` with OCaml
native strings and machine integers (`ExtrOcamlNatInt`, `ExtrOcamlZInt`,
`ExtrOcamlNativeString`). It extracts `mutate`, `mut_q`, `mut_p`, `pred_rules`, `query_rules`,
`flip`, `vmutate`, `vmut`, `value_rules`, `hmutate`, `hmut`, `tmutate`, `thmutate`, `shmutate`,
`wmutate`, the four name lists and `mutate_add_commutes`. Proofs are erased: a rule becomes a record
of name, direction and function. Only closed mutators of a class are extracted, never
`mutate_within` or a rule of a class alone, because the class is erased too and mixing rules of two
classes would be sound in neither.

### 4.17 Axioms

From the README ("What is proved") and [docs/USAGE.md](../USAGE.md) (section 3): the set-semantic
theorems use no axiom (`Print Assumptions mutate_sound` prints `Closed under the global context`);
the value-semantic ones depend on the three axioms of the standard `Reals` library
(`ClassicalDedekindReals.sig_not_dec`, `sig_forall_dec`, `functional_extensionality_dep`), because
`AVG` divides and `STDDEV` takes a square root. There is no `Admitted` in `theories/`.

## 5. The command-line mutator (cli/)

[cli/main.ml](../../cli/main.ml) is glue: it parses one S-expression per line on standard input,
calls the extracted functions and prints. Its header documents the whole protocol:

- `query`: `(T id arity)`, `(Proj (e ...) q)`, `(Where p q)`, `(Distinct q)`, `(UnionAll q q)`,
  `(Union q q)`, `(Intersect q q)`, `(Except q q)`, `(IntersectAll q q)`, `(ExceptAll q q)`,
  `(Inner p q q)`, `(Left pad p q q)`, `(Named id q)`, `(QAtom id arity)`;
- `pred`: `True`, `False`, `(Cmp op e e)`, `(IsNull e)`, `(Not p)`, `(And p p)`, `(Or p p)`,
  `(Exists q)`, `(In e q)`, `(InT (e ...) q)`, `(Atom id)`, `(Like e hex)`, `(Regex e hex)`;
- `expr`: `(Col i)`, `(Null)`, `(Int n)`, `(Num p q)`, `(Str hex)`, `(Add e e)`, `(Mul e e)`,
  `(Div e e)`, `(Mod e e)`, `(EAtom id)`;
- value queries `(VProj ...)`, `(VGroup ...)`, `(VGlobal ...)`, `(VUnionAll ...)`, set queries of
  value queries `(SInter ...)`, `(SExcept ...)`, and outer queries `(W mode (F ...) (H ...) (oitem ...) vtop)`.

The program dispatches on the shape of the term (`is_outer_query` → `wmutate`,
`is_set_value_query` → `shmutate` in both directions, `is_value_query` → `tmutate` and
`thmutate`, otherwise `mutate Up` and `mutate Down`), prints one line per mutant
(`Up|Down TAB rule TAB term`, or `relation TAB rule TAB column TAB term`) and `END`; a parse error
prints `ERROR TAB message`. `--rules` lists the registered rules, `--class-rules` the names of rules
of a class of worlds.

**Abstract rule types.** The extracted records carry no proof, so OCaml code could build an unsound
rule. `make cli` copies the extracted interface into `cli/`, replaces the record types `prule`,
`qrule`, `vrule`, `prule_in`, `qrule_in`, `vrule_in` by abstract types with a `perl` edit and fails if
that did not happen ([Makefile](../../Makefile)); `make check-abstract` checks that the three
`forge_*.ml` files, each of which builds a rule record by hand, fail to compile.

SQLMRLab does not build this program. The mutator it calls `valscope_mutate` is another program,
built from its own extraction and its own front end of SQL texts, that reuses only the three
`forge_*.ml` files of this folder (section [1](#1-what-valscope-is)).

## 6. The Python bridge (bridge/)

None of the bridge is verified. It is written to fail closed: what it cannot encode faithfully is
rejected with `Unsupported` and a reason.

### 6.1 sql_bridge.py: SQL to term

[bridge/sql_bridge.py](../../bridge/sql_bridge.py) holds `Translation` (a `Printer` subclass), the
round trip and the entry points. Its module docstring states, for each encoding, why a lawful world
exists in which the term means what the SQL text means:

- a stored table or an opaque derived table is `(T i 1)`: each row is one value that stands for the
  whole tuple;
- every scalar expression is an `(EAtom n)` (one atom **per occurrence**, `_expr`), every
  unanalysed predicate an `(Atom n)`; the SQL text is kept and put back in parentheses;
- a derived table or CTE reference whose body is in the fragment is `(Named i q)`; non-recursive
  CTEs are inlined (`_take_ctes`); an arm outside the fragment is `(QAtom i 1)` (`_arm`,
  `_opaque_query`);
- `LIKE` with a literal pattern without escapes and `REGEXP` with a literal pattern of the fragment
  (`_regex_in_fragment`) are analysed; `NOT LIKE`, `NOT IN` become `(Not ...)`;
- a first `RIGHT JOIN` is translated as the swapped `LEFT JOIN`;
- value queries (`kind='value'`, `_value_top`, `_value_part`, `_value_query`, `_item`) map items to
  `aexpr`; `MONO_FUNCS` lists the monotone functions (`EXP`, `FLOOR`, `CEIL`, `ROUND`, `ATAN`,
  `SIGN`); `VARIANCE`, `STD`, `STDDEV` are rewritten to the population aggregates before parsing
  (`_mysql_population_names`); `INTERSECT`/`EXCEPT` of value queries get HAVING mutants only, and
  operands whose aggregates add floats are refused (rounding).

`_check_read_as_written` refuses texts that sqlglot reads, or the printer writes back, otherwise
than MySQL reads them (found by audits; for example `a = b < 1`). The entry points are
`mutate_sql` (set rules; returns the re-printed original, the mutants, and the number of mutants it
cannot print), `mutate_value` and `mutate_value_sql`. The environment variable `VALSCOPE_MUTATE`
selects another mutator binary with the same protocol (one extracted from a development that adds
rules of a class of worlds); `_class_rules` reads its `--class-rules`, and the mutants of those
rules are kept to the queries of the fragment their class covers (`integer_fragment`,
`compared_selections`). SQLMRLab ran its earlier mutator, built from `cli/main.ml`, through the
bridge in this way until its stage 9, part 2; it no longer runs the bridge. The bridge never
produces `(Div ...)` or `(Mod ...)`: arithmetic is kept in atoms.

### 6.2 printer.py and the round trip

[bridge/printer.py](../../bridge/printer.py) is the term printer (`Printer`, with `_e_sql`,
`_p_sql`, `_q_sql`, `_a_sql`) and the type probes of value queries. `DISTINCT` around a join is
printed as a derived table, which needs the schema for base tables; SQLite before 3.39 gets a
`HAVING` without `GROUP BY` as a `WHERE` over a derived table. Every printed query is parsed again
and compared with the term the engine produced, atoms compared as syntax trees and parentheses
ignored (`canonical`, `_roundtrip_ok` in sql_bridge.py); a mutant that fails is dropped and
counted (`mutants_roundtrip_rejected`). Name checks (`_same_names`, `_keeps_names`) drop mutants
whose names would not bind as in the original.

### 6.3 collation_law.py and determinism.py: what is outside the model

[bridge/collation_law.py](../../bridge/collation_law.py) implements the law that every operation
respects the collation equivalence: `outside_collation_law` rejects a query (or drops a mutant)
that applies an operation telling equivalent strings apart (`LENGTH`, `HEX`, `CONCAT`, `LIKE`,
`BINARY`, ...; in SQLite also division, where `1` and `1.0` are equal) to the output of a
de-duplication. A function respects the equivalence only if it is on an explicit list. Exempt: an
operation that reads only columns holding one storage class on the database under test
(`ExactColumns`, `_column_class`). `changes_compound_collation` and `sqlite_collation_sources`
(in sql_bridge.py) drop mutants that change where the collation of a compound column comes from.
`integer_fragment` and `compared_selections` restrict the mutants of rules of a class.

[bridge/determinism.py](../../bridge/determinism.py) rejects constructs whose result SQL does not
determine: non-deterministic functions and user variables, order-dependent aggregates
(`GROUP_CONCAT` without an `ORDER BY` over its own values, `JSON_ARRAYAGG`, `ANY_VALUE`, ...), bare
columns of a grouped query, window functions that tell tied rows apart (`ROW_NUMBER`, `LAG`,
`ROWS` frames, ...), and `LIMIT` with ties (a `LIMIT` in a sub-query is accepted when every output
column is an `ORDER BY` key or the input has one row).

### 6.4 lineage.py and common.py

[bridge/lineage.py](../../bridge/lineage.py) builds the `wtop` term of an outer query over one
derived value query (VLineage.v) and its mutants. [bridge/common.py](../../bridge/common.py) holds
`Unsupported`, the S-expression reader `parse_sexp` and small helpers.

### 6.5 checker.py: how a violation is judged

[bridge/checker.py](../../bridge/checker.py) decides whether two results stand in the relation of
the theorem:

- **Set rules** (`check_inclusion`): bag inclusion in the direction of the rule, modulo the
  database's string equality **per result column** (`MariaDBFold`, `MariaDBColumns`: the server
  reports each column's collation and `WEIGHT_STRING` gives the key; `SQLiteFold`: `NOCASE`,
  `RTRIM`, from the column metadata). A result that is included only modulo that equality is
  `collation`, not a violation. Binary floats are compared after rounding to 12, then 9 significant
  digits; integers and decimals exactly.
- **Value rules** (`check_value`, `relation_holds`): the rows of the two results must be put in a
  one-to-one correspondence in which rows agree outside the mutated column and satisfy the
  relation inside it; the checker groups rows by the other columns and searches a bipartite
  matching (`_perfect_matching`, Kuhn's algorithm), which is exactly the statement of
  `vmutate_sound` for results in any order. Under `DISTINCT` it checks the cover of VDistinct.v
  (`_check_cover`). A non-numeric mutated column gives `incomparable`.
- `judge` dispatches on the recorded expectation (`Up`, `Down`, `REL col N`, `Same`).

The tolerances and their price are in the README table "What the checker tolerates": a relative
1e-9 (1e-4 with single precision), one unit of the last printed decimal, rounding of the other
columns, and so on; each was added after a false alarm and each can hide a defect of the kind named
there.

### 6.6 run_on_db.py: running a file of queries

[bridge/run_on_db.py](../../bridge/run_on_db.py) runs a file of queries on a target:
`MySQLTarget` (one pymysql connection; it checks at connection time that the server reports
result collations, `trusted_collations`, and otherwise falls back to the coarsest collation of the
database, as on TiDB and PolarDB-X) or `SQLiteTarget` (Python's SQLite or any library through
[sqlite_exec.py](../../bridge/sqlite_exec.py)). For each query it does translation validation, runs
the mutants, rejudges known float and type effects (`rejudge`, `printed_decimals`, `step_columns`,
`arm_mix_verdict`) and counts verdicts. The counters printed at the end (`unsupported`,
`TRANSLATION_MISMATCH`, `supported`, `mutants_roundtrip_rejected`, `mutants_outside_model`,
`mutant_failed`, `type_mismatch_skipped`, `checked_ok`, `collation`, `incomparable`, `VIOLATIONS`,
...) are explained in [docs/USAGE.md](../USAGE.md), section 10.1. `--flip` expects the opposite
relation (negative control); `--out` writes violations as JSON lines. A lost connection stops the
run; a failing mutant is skipped, never read as an empty result.

### 6.7 Generators, campaigns, reduction, bisection

| File | Role |
| --- | --- |
| [gen_fragment.py](../../bridge/gen_fragment.py) | random queries inside the fragment, for any schema (`--value`, `--sqlite`, `--rich`, `--focus`, `--value-ext`, `--tidb`, `--no-set-all`, `--no-group-window`, `--mysql-seed`, `--sqlite-seed`) |
| [gen_sqlite_db.py](../../bridge/gen_sqlite_db.py), [gen_mysql_db.py](../../bridge/gen_mysql_db.py) | one random database per seed (types, NULLs, duplicates, collations, indexes, `WITHOUT ROWID`, `ANALYZE`) |
| [campaign_sqlite.py](../../bridge/campaign_sqlite.py) | differential campaign on several SQLite libraries; a violation is re-checked on the reference library (`--latest`); `--adaptive` chooses generator settings per seed with a UCB1 bandit (`Bandit`) over coverage features |
| [campaign_mysql.py](../../bridge/campaign_mysql.py), [recheck_mysql.py](../../bridge/recheck_mysql.py) | campaign on a MySQL-protocol server over random databases; judge recorded pairs again, optionally without secondary indexes |
| [confirm_sqlite.py](../../bridge/confirm_sqlite.py), [sqlite_records.py](../../bridge/sqlite_records.py) | re-check recorded SQLite pairs from scratch; the record format |
| [bisect_sqlite.py](../../bridge/bisect_sqlite.py), [build_old_sqlite.sh](../../bridge/build_old_sqlite.sh) | build SQLite from its history and find the commits that introduced and fixed each pair; build old releases with column metadata |
| [reduce_sqlite.py](../../bridge/reduce_sqlite.py), [reduce_mysql.py](../../bridge/reduce_mysql.py) | reduce a pair (query, data, indexes); after every step the verified mutator runs again, so the reduced pair is still one the engine produced and its theorem still applies |
| [sqlite_exec.py](../../bridge/sqlite_exec.py) | SQL on any SQLite shared library through ctypes |

## 7. Scripts

| Script | Role |
| --- | --- |
| [setup_mariadb.sh](../../scripts/setup_mariadb.sh) | start a local MariaDB if none answers and load the sample database `test` from `data/mariadb/` |
| [demo.sh](../../scripts/demo.sh) | end to end: check the dependencies, build and check the proofs (axiom report), build the mutator, run the tests, test MariaDB/MySQL or a fresh SQLite database; output in `out/` |
| [check_violations.py](../../scripts/check_violations.py) | fail when a run has a violation outside a baseline (keys: rule and a hash of the two queries, or a named signature) |
| [record_sqlite_pairs.py](../../scripts/record_sqlite_pairs.py), [replay_reduced_sqlite.py](../../scripts/replay_reduced_sqlite.py) | add new SQLite pairs to `results/` (confirm, bisect, reduce); replay the reduced pairs (CI) |
| [triage_mysql.py](../../scripts/triage_mysql.py) | triage of a server campaign: judge again, without indexes, reduce, group by the shape of the reduced query, hint the known issue per server family |
| [compare_campaign.py](../../scripts/compare_campaign.py) | compare a campaign run again with the pairs recorded in `results/server-campaigns.json` |
| [recheck_recorded.py](../../scripts/recheck_recorded.py) | judge the recorded MariaDB pairs again: a defect must stay violated, a false alarm must not |
| [probe_collations.py](../../scripts/probe_collations.py), [check_reduced_mysql.py](../../scripts/check_reduced_mysql.py) | print the collations the bridge reads on a server; check that a reduced script still shows its violation |

## 8. Data and results

- [data/mariadb/](../../data/mariadb/): the sample database (`schema.sql`, `indexes.sql`, produced by
  the original generator) and reproduction scripts of the MariaDB issues;
  [data/mysql/](../../data/mysql/), [data/tidb/](../../data/tidb/),
  [data/polardbx/](../../data/polardbx/), [data/oceanbase/](../../data/oceanbase/): reproduction
  scripts per server; [data/python-generator-queries.sql](../../data/python-generator-queries.sql):
  the 870 seed queries of the original generator; [data/ci-baseline/](../../data/ci-baseline/): the
  known violations CI accepts.
- [results/sqlite-campaign.md](../../results/sqlite-campaign.md): the SQLite campaigns (64
  confirmed pairs from 5 bugs, per its "Campaigns at a glance" table);
  [results/sqlite-bisect.md](../../results/sqlite-bisect.md),
  [results/sqlite-reduced.md](../../results/sqlite-reduced.md),
  [results/sqlite-confirmed.md](../../results/sqlite-confirmed.md), the JSON lines behind them and
  [results/sqlite-repro/](../../results/sqlite-repro/) (one self-contained script per pair).
- [results/mariadb-campaign.md](../../results/mariadb-campaign.md) and
  [mariadb-campaign.jsonl](../../results/mariadb-campaign.jsonl): the MariaDB campaigns over random
  databases (207 pairs, per the README); [server-campaigns.json](../../results/server-campaigns.json):
  the pairs of the campaigns on other servers.

## 9. Tests and continuous integration

- `make test` ([Makefile](../../Makefile)) builds the mutator, runs `check-abstract`, `lint`
  (pyflakes over `bridge/*.py` and `scripts/*.py`, skipped when pyflakes is missing) and
  [bridge/test_bridge.py](../../bridge/test_bridge.py), which needs no database: SQL → mutants → SQL
  cases per rule, encodings, rejections, injected printer bugs that the round trip must catch, and
  the checkers; it ends with `N failures` and fails unless `N` is 0.
- [bridge/test_mysql.py](../../bridge/test_mysql.py) needs a MySQL-protocol server (collations of
  compounds, decoding, grouping); CI runs it on MariaDB and MySQL.
- [.github/workflows/ci.yml](../../.github/workflows/ci.yml) runs on pushes to `main`, on pull
  requests and by hand. Jobs: `coq-8-18` (Ubuntu's Coq 8.18, `make && make cli`, old SQLite
  releases, `make test`, SQLite 3.54.1 built from source as the reference, replay of the reduced
  SQLite pairs, the SQLite demo and a small campaign checked against the baselines, a reduction
  smoke test); `rocq-9` (Rocq 9 from opam, the same build and tests); `mariadb` (MariaDB 10.11: the
  demo against its baseline, the reproduction scripts, the re-check of recorded pairs, two
  reductions); `mysql` (MySQL 8.4: demo with 300 queries per kind, scripts, baseline, a campaign);
  `candidates-newer-servers` (MariaDB 11, 11.4, MySQL 9: the scripts and a campaign); `tidb` (TiDB
  v8.5.3: the collation probe, issues 016 and 019, a campaign).
- [campaign.yml](../../.github/workflows/campaign.yml) and [sql.yml](../../.github/workflows/sql.yml)
  are started by hand: a campaign on any server image, or one script of `data/` on any image.
- [AGENTS.md](../../AGENTS.md): every commit published must pass the remote CI.

## 10. Build and run

Requirements (README, "Build and test"): Coq/Rocq 8.18 or newer, OCaml with ocamlfind, Python 3
with `sqlglot` (tested 26.33 to 30.33; `requirements.txt` pins 30.33.0) and `pymysql` for servers.

```bash
make            # check every proof and extract extracted/valscope_core.ml
make cli        # build cli/valscope_mutate with abstract rule types
make test       # check-abstract, lint, bridge/test_bridge.py
./cli/valscope_mutate --rules
python3 bridge/sql_bridge.py "SELECT t.a FROM t WHERE NOT EXISTS (SELECT u.x FROM u WHERE u.x < t.a)"
echo "(Proj ((EAtom 0)) (Where (Cmp gt (EAtom 1) (Int 5)) (T 0 1)))" | ./cli/valscope_mutate
scripts/demo.sh sqlite                                  # everything, no server needed
scripts/setup_mariadb.sh && scripts/demo.sh mariadb     # with a local MariaDB
python3 bridge/gen_fragment.py 400 7 > queries.sql
python3 bridge/run_on_db.py queries.sql --port 3306 --user root --password ... --database test
python3 bridge/run_on_db.py queries.sql --flip ...      # negative control: must report violations
```

Everything else (other servers, SQLite files, old SQLite releases, campaigns, reduction,
bisection, reading the counters, adding a rule) is in [docs/USAGE.md](../USAGE.md). Adding a rule is
three steps: a root rewrite, its theorem, and one line in [Registry.v](../../theories/Registry.v)
(`mk_prule` / `mk_qrule` / `mk_vrule`); [ExtraRules.v](../../theories/ExtraRules.v) is the
example. A rule of one dialect goes through `mutate_within` as in [Within.v](../../theories/Within.v).

## 11. Issues: open problems and server defects

The repository has no issue tracker; [issues/](../../issues/) holds the documents.

- [001-mutation-soundness-audit.md](../../issues/001-mutation-soundness-audit.md): the audit of the
  original Python mutators (97 reports of the value-semantic mutator on MariaDB 10.11.14 before its
  fixes; every sampled report was a false positive) and the eight design problems that led to this
  re-implementation.
- [004-open-problems.md](../../issues/004-open-problems.md): what is known and not solved, in four
  groups: the Python version (A), the Rocq version: SQL coverage (B1), gaps between the model and
  real servers (B2: collations of compounds, character-by-character `LIKE`, approximate numbers,
  SQLite typing, the axioms of the reals), trusted parts (B3) and tooling (B4); testing real servers
  (C) and the environment (D).
- Candidate defects of servers, none reported upstream (README, "Results on MariaDB and MySQL"):

| Server | Issues |
| --- | --- |
| MariaDB | [003](../../issues/003-mariadb-having-count-in-subquery.md), [005](../../issues/005-mariadb-bit-min-max-text.md), [006](../../issues/006-mariadb-bit-subquery-loose-scan.md), [009](../../issues/009-mariadb-distinct-avg-last-group.md), [010](../../issues/010-mariadb-window-distinct-aggregate-having.md), [011](../../issues/011-mariadb-double-md-group-by.md), [012](../../issues/012-mariadb-in-date-index-null.md), [013](../../issues/013-mariadb-decimal-negative-zero-group.md), [014](../../issues/014-mariadb-subquery-cache-collation.md) |
| MySQL | [008](../../issues/008-mysql-intersect-not-null-outer-join.md), [015](../../issues/015-mysql-left-join-semijoin-antijoin.md), and [025](../../issues/025-mysql-double-bang-is-one-not.md) to [032](../../issues/032-mysql-left-join-on-empty-in-subquery.md) (found on MySQL 8.4.13 by the audits of the checker of SQLMRLab's bridge) |
| TiDB | [016](../../issues/016-tidb-null-aware-antijoin-left-cond.md), [017](../../issues/017-tidb-tidb-rowid-distinct-or.md) (an error, not a wrong result), [018](../../issues/018-tidb-union-decimal-double-rounding.md), [019](../../issues/019-tidb-nested-intersect-date-null.md) |
| PolarDB-X | [020](../../issues/020-polardbx-setop-global-aggregate-having-false.md), [021](../../issues/021-polardbx-correlated-in-distinct-derived-null.md), [022](../../issues/022-polardbx-setop-distinct-left-join-where-lost.md), [024](../../issues/024-polardbx-right-union-operand-parentheses.md) |
| OceanBase | [023](../../issues/023-oceanbase-sum-minus-constant-count-distinct.md) |
| not counted | [002](../../issues/002-mariadb-enum-max-having.md) (probably intended), [007](../../issues/007-sqlite-compound-collation.md) (SQLite, perhaps intended) |

The SQLite findings are not issues of their own: they are the 64 pairs and 5 bugs of
[results/sqlite-campaign.md](../../results/sqlite-campaign.md), each bisected to the commits that
introduced and fixed it.

## 12. What is trusted

From the README ("Trusted base and caveats") and [issues/004](../../issues/004-open-problems.md), B3:

- **Verified**: the rules, the engines and the registry, with respect to the model of
  [Semantics.v](../../theories/Semantics.v), for every lawful world.
- **Trusted, not verified**: Rocq's kernel and extraction; [cli/main.ml](../../cli/main.ml); the
  bridge and sqlglot (the round trip catches printing errors, but uses the parser on both sides);
  the checker and its tolerances; the list of monotone functions; the claim that the tested DBMS
  behaves as a lawful world (the collation-law check is static and its list of sensitive
  functions is kept by hand).
- **Outside the model**: approximate arithmetic, errors and overflow, plan-dependent behaviour such
  as grouping by DOUBLE values, collations with contractions or expansions in `LIKE` / `REGEXP`.

## 13. State and what changes next

**Version v1.0.0** (2026-12-12). SQLMRLab froze its syntax boundary and ran its experiments again from the
frozen state; the version names SQLMRLab `d7869a1`, SQLFormalSemantics `dd19df3` and ValScope `a3c334d` (code of
`c575961`), and the tag `v1.0.0` marks that commit here (made by SQLMRLab's `ops/experiments/tag-freeze.sh`, which
tags the three repositories at once). ValScope did not change for it: the run used the engine, the registry and
the rules SQLMRLab extracts from this commit as its mutator `valscope_mutate`. In that run (SQLMRLab's
`ops/results/20261212-1633-run-all`, and its `doc/experiments-2026-12.md`, "The frozen run of 2026-12-12") the
mutator produced 2.78 million mutants in phase A of E1 on MySQL 8.4.13, MariaDB 13.0.2 and TiDB 8.5.8; the 5
violations, all confirmed in Rocq, are of server defects already recorded, and phase B found no false alarm. A fuzz
of seeds 1 to 10 found a new MariaDB defect (M-IDX: an indexed integer column compared with a fractional value
matches the value truncated to an integer) through MR1005, `x IN q` against `x IN (q UNION ALL q)`. Later work goes
on `feature/pipeline-dev`.

**At SQLMRLab `bed56dd`** (December 2026; ValScope `a3c334d`, whose code is that of `c575961`).
ValScope's code has not changed since `c575961`. SQLMRLab's use of it grew, all of it in SQLMRLab's
own front end and proofs, through constructors and fields that ValScope already had:

- **Decimals, doubles and dates are `VNum` rationals.** A decimal literal `1.50` is read as
  `EConst (VNum (n / 10^k))` with the denominator not reduced, so that writing it back gives the same
  digits; a double `1.50e0` is read as `2n / (2 * 10^k)`; a `DATE'2024-01-31'` as `yyyymmdd / 1`,
  which is what MySQL 8.4 and MariaDB compare and compute with. The theorems of a text with a double
  are those of a server that rounds to binary64, under a premise on the data (`exact64`, in
  SQLMRLab's `rocq/reference/Exact64.v`). No field of [Semantics.v](../../theories/Semantics.v) was added.
- **`LIKE` and `REGEXP` on the text path** are read as ValScope's `PLike` and `PRegex` (section
  [4.3](#43-patternv-like-and-a-fragment-of-regexp)), with a literal pattern; SQLMRLab's `RxMatch.v` proves that
  ValScope's matcher and that of SQLFormalSemantics agree on the patterns its texts use (ValScope's `.`
  matches a line break, the servers' do not, so such texts are kept out).
- **More world classes.** Besides MySQL 8.4's and MariaDB's, SQLMRLab builds the classes of worlds of
  TiDB 8.5 (`TiDBWorld.v`: every TiDB world is a MySQL 8.4 world, so every exported rule holds there)
  and of SQLite (`SqliteWorld.v`: the class built the same way is empty, so the theorems do not reach
  SQLite), as in section [4.14](#414-withinv-rules-of-a-class-of-worlds).
- **Relations stated in ValScope's semantics.** SQLMRLab's `Direct.v` and `Groups.v` state relations
  between value queries directly over ValScope's worlds (`mysql_aworld`), with guards on the syntax of
  holes; they are exported with the rules of its bridge into its one mutator.

Of the constructs listed below as paused, SQLMRLab now covers decimals, dates, `LIKE` on the text path,
windows (as rules on `SqlFull.v`, not on ValScope's terms) and more dialects, without a change to
[Syntax.v](../../theories/Syntax.v). The list below is the state at `3167ef9`, as it was written.

This version describes `67b5482`, whose code is that of `c575961`; what it says about SQLMRLab
follows SQLMRLab `3167ef9`. Known to change, so that an update can follow the list:

- **SQLMRLab's use of ValScope: done** (SQLMRLab's stage 9, part 2, its pull request #48).
  SQLMRLab no longer builds the command-line mutator of [cli/main.ml](../../cli/main.ml) and no
  longer runs the bridge or the campaigns. Its only mutator is its own extraction of ValScope's
  engines and registry together with the rules it proves, behind its own front end of SQL texts,
  and it is named `valscope_mutate` (section [1](#1-what-valscope-is)). Nothing in ValScope changed
  for this: `cli/`, `bridge/` and the campaigns stay ValScope's own tools. SQLMRLab left open
  whether it wants a script that rewrites SQL in natural form into its canonical texts; ValScope's
  bridge could be the start of one.
- **Integer division and remainder.** `EDiv`, `EMod` and the world fields `vdiv`, `vmod` with their
  laws were added for SQLMRLab's front end of SQL texts (`25ff5d2`), which uses them for `DIV` and
  `MOD` in its query texts; the CLI reads and prints `(Div a b)`, `(Mod a b)`. No ValScope rule and
  no part of the bridge uses them.
- **Paused by the owner in SQLMRLab**, each of which would add constructors to
  [Syntax.v](../../theories/Syntax.v) and fields or laws to [Semantics.v](../../theories/Semantics.v)
  if it reaches ValScope: `IN (...)` lists and `BETWEEN`, `LIKE` on the text path, `CASE` /
  `COALESCE`, scalar sub-queries, functions, decimals, dates, windows, more dialects.
- **Open problems** of [issues/004](../../issues/004-open-problems.md): value mutation through more
  than one derived table or through joins; per-operation collations in the world instead of the
  syntactic check of compounds; a PostgreSQL target; reports upstream for the candidate defects.

When those land, sections [1](#1-what-valscope-is), [4.4](#44-syntaxv-the-terms), [4.5](#45-semanticsv-worlds-and-the-meaning-of-a-query),
[5](#5-the-command-line-mutator-cli), [6.1](#61-sql_bridgepy-sql-to-term) and [11](#11-issues-open-problems-and-server-defects)
are the ones to update.
