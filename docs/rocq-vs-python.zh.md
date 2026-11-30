# ValScope：Rocq 实现与原 Python 实现的对比

[English](rocq-vs-python.en.md) · **中文** · 手册：[handbook.zh.md](handbook/handbook.zh.md)

本文对比 ValScope 的两个版本：

- **Rocq 版本**：`feature/pipeline-dev` 分支，提交 `67b5482`（即本仓库当前内容；其代码与 `c575961`
  相同，之后的提交只加入了文档；代码说明见 [手册](handbook/handbook.zh.md)）；
- **Python 版本**：`vanilla-python` 分支，提交 `64eb9f7`，即最初的工具。

当前分支上的文件都给出链接。Python 分支上的文件写作 `vanilla-python:路径`，无需检出即可用
`git show vanilla-python:路径` 阅读。所有数字都来自两个分支之一中的某个文件，并在旁边注明。

目录

1. [概要](#1-概要)
2. [历史](#2-历史)
3. [架构与数据流](#3-架构与数据流)
4. [两个版本各自表示了什么](#4-两个版本各自表示了什么)
5. [证明与测试](#5-证明与测试)
6. [规则及其对应关系](#6-规则及其对应关系)
7. [SQL 覆盖范围与方言](#7-sql-覆盖范围与方言)
8. [检查器 如何判定违例](#8-检查器-如何判定违例)
9. [保留 重写 舍弃](#9-保留-重写-舍弃)
10. [性能与实际使用上的差异](#10-性能与实际使用上的差异)
11. [Python 版本做了而 Rocq 版本尚未做的事](#11-python-版本做了而-rocq-版本尚未做的事)
12. [现状与后续变化](#12-现状与后续变化)

---

## 1. 概要

| 方面 | Python 版本（`vanilla-python`） | Rocq 版本（`feature/pipeline-dev`） |
| --- | --- | --- |
| 规则放在哪里 | 变异器类中的一个分支（`vanilla-python:mutator/set_mutator.py`、`vanilla-python:mutator/value_mutator.py`） | 一个改写加上它的定理，打包成记录（[StdRules.v](../theories/StdRules.v)、[VRules.v](../theories/VRules.v)），列在 [Registry.v](../theories/Registry.v) 中 |
| 变体为什么正确 | 规则表（`vanilla-python:mutation.md`）和极性代码 | 对每个合法世界成立的 `mutate_sound`、`vmutate_sound` 等（[Registry.v](../theories/Registry.v)） |
| 变体如何放进查询 | 手写的遍历，带一个极性标志（`_find_mutable_nodes`） | 一个只需证明一次的通用引擎（[Engine.v](../theories/Engine.v)） |
| 每条查询的变体 | 每个可变节点一个；值规则随机选择一种变化 | 每条规则在每个允许的位置都应用，结果确定 |
| 被测查询 | 先被改写（`detailsolve` 删除 `GROUP BY`、`LIMIT`、窗口函数、外连接；`vanilla-python:changeAST.py`） | 按原样使用，或带原因拒绝（`Unsupported`） |
| 比较方式 | Python 值，数字舍入（集合规则 4 位小数，值规则 2 位） | 逐列按服务器的排序规则比较，整数和定点小数精确比较，浮点容差有文档说明（[checker.py](../bridge/checker.py)） |
| 查询生成器 | 自带，模式庞大、函数众多（`vanilla-python:generate_random_sql.py`，5715 行） | 片段内的 [gen_fragment.py](../bridge/gen_fragment.py)，并以 Python 生成器的 870 条查询作为输入（[data/python-generator-queries.sql](../data/python-generator-queries.sql)） |
| 目标 | MySQL、MariaDB、TiDB、OceanBase、Percona、PolarDB（端口固定写在 `vanilla-python:get_seedQuery.py` 中） | 任意 MySQL 协议服务器、任意 SQLite 库（[run_on_db.py](../bridge/run_on_db.py)） |
| 已记录的结果 | 报告 67 个缺陷，57 个经开发者确认（`vanilla-python:README.md`） | 64 个 SQLite 查询对，来自 5 个已二分定位的缺陷；28 个候选服务器缺陷，均未向上游报告（[README.md](../README.md)） |

## 2. 历史

- Python 工具始于 `e54934e`（2025-12-02），其作者的最后一次提交是 `e158a9d`（2026-04-19）。
  `vanilla-python` 的末端 `64eb9f7` 还包含可靠性审计的修复（`3fb63db`：极性分为正 / 负 / 未知、跳过外连接、
  `NOT LIKE`；`3b0d750`：血缘分析、列类型守卫、重新启用规则 2）以及审计报告本身
  [issues/001-mutation-soundness-audit.md](../issues/001-mutation-soundness-audit.md)。
- 审计在 MariaDB 10.11.14 上测量了值语义变异器（6 个随机种子 × 800 条生成的查询）：修复前 97 个报告，第一轮
  修复后 52 个，第二轮后 1 个；`SIN/COS/TAN/LOG(x) * k` 的 56 个报告以及其他被抽查的报告都是误报（issue 001 的
  "Measured results" 和 "Progress"）。其中问题 8 就是这次重新实现的计划：在 Rocq 中定义一个 SQL 片段及其语义，
  证明极性定理并为每条规则证明一条可靠性引理，然后抽取出变异器。
- 第一个 Rocq 提交是 `9980bcb`（2026-11-19）；同一天的 `025e95d` 让 Rocq 版本成为整个仓库的内容。
  `vanilla-python` 是两个分支的合并基：此后的每个提交都属于 Rocq 版本（从 `64eb9f7` 到 `c575961` 共 289 个提交）。

## 3. 架构与数据流

**Python 版本。** `vanilla-python:main.py` 运行一个循环，持续 `run_hours = 20`：

```
Generate(subquery_depth=2, total_insert_statements=40, num_queries=1000)   generate_random_sql.py
   -> generated_sql/*.sql (模式、数据、查询)
SeedQueryGenerator                                                          get_seedQuery.py
   -> seedQuery.sql: 能无错执行的查询
MutateSolve(extension=use_value_mutator).mutate_main()                      changeAST.py
   用 sqlglot 解析 -> detailsolve (改写查询) ->
   SetMutator.mutate(executor)   或   ValueMutator.mutate()                    mutator/*.py
   每个变体: 执行原查询与变体, 在 Python 中比较,
   不符合预期时写入 invalid_mutation/<DB>/... 并附 EXPLAIN
```

一次运行只用一种变异器（`use_value_mutator`，默认 `True`）和一种方言（`dialect_str = 'mysql'`）；两者都是
`vanilla-python:main.py` 顶部的常量。

**Rocq 版本。** 变异器从证明中抽取而来，Python 代码围绕在它周围：

```
theories/*.v --Extract.v--> extracted/valscope_core.ml --cli/main.ml--> cli/valscope_mutate
SQL --sqlglot--> Translation (项, 不透明原子) --> valscope_mutate --> 变体项
   --> Printer --> 往返检查 (解析回来并与项比较) --> SQL 变体
run_on_db.py / campaign_*.py: 翻译验证, 执行变体, checker.py, 判定
```

| 步骤 | Python | Rocq 版本 |
| --- | --- | --- |
| 生成查询 | `vanilla-python:generate_random_sql.py` | [gen_fragment.py](../bridge/gen_fragment.py)、[gen_mysql_db.py](../bridge/gen_mysql_db.py)、[gen_sqlite_db.py](../bridge/gen_sqlite_db.py) |
| 读入 SQL | sqlglot AST，原地改写 | sqlglot AST 翻译为项（[sql_bridge.py](../bridge/sql_bridge.py)）；不分析的部分变成不透明原子 |
| 变异 | 在 sqlglot AST 上运行的变异器类 | 在项上运行的抽取引擎（[cli/main.ml](../cli/main.ml)） |
| 打印 | `ast.sql()` | [printer.py](../bridge/printer.py)，随后做往返检查；读回后与其项不符的变体被丢弃 |
| 验证输入 | 无（被测的是改写后的查询） | 原样的查询与由项重新打印的查询必须给出相同结果 |
| 执行 | `SeedQueryGenerator.execute_query`，每条查询新建一个 pymysql 连接 | [run_on_db.py](../bridge/run_on_db.py) 的 `MySQLTarget`（一个连接）或 `SQLiteTarget` |
| 判定 | `SetMutator.mutate` 中的 `is_list_subset`；`ValueMutator` 中的 `compare_results` / `_compare_by_branch` | [checker.py](../bridge/checker.py) 的 `judge`、`check_inclusion`、`check_value` |
| 发现问题之后 | 带 `EXPLAIN` 的日志文件 | JSON lines（`--out`）、复查、每步都重新运行已验证变异器的约简、SQLite 上的二分定位（[手册 6.7](handbook/handbook.zh.md#67-生成器测试活动约简二分定位)） |

## 4. 两个版本各自表示了什么

### 语法

| | Python | Rocq 版本 |
| --- | --- | --- |
| 查询 | 整条查询的 sqlglot AST，另有生成器自用的节点类（`vanilla-python:ast_nodes/*.py`） | [Syntax.v](../theories/Syntax.v) 中的项类型 `expr`、`pred`、`query`；值查询 `vquery`、`vtop`、`stop`、`wtop`（[Value.v](../theories/Value.v)、[VUnion.v](../theories/VUnion.v)、[VSet.v](../theories/VSet.v)、[VLineage.v](../theories/VLineage.v)） |
| 列与作用域 | 名字和别名，由变异器解析（`_build_alias_map`、`_own_scope_nodes`） | 模型中用上下文行中的位置（`ECol i`）；实际上桥接层把每个表达式都保存为带 SQL 文本的不透明 `EAtom` |
| 不理解的部分 | 仍留在 AST 中，是否被变异取决于代码路径 | 一个任何规则都不会进入的不透明原子（`EAtom`、`Atom`、`QAtom`、`AOpaque`），或者拒绝 |

### 语义

Python 版本没有自己的语义：查询的含义就是服务器返回的结果，预期来自规则表。Rocq 版本有一套带参数的语义
（[Semantics.v](../theories/Semantics.v)）：一个**世界** `db_t` 给出表、比较、算术、排序规则等价 `veq`、
`LIKE` / `REGEXP` 的文本转换与字符比较，以及不透明原子的含义；它的定律要求每个运算都尊重 `veq`。定理对每个
合法世界成立，因此对每个行为如同合法世界的服务器成立；这一断言桥接层无法证明，只能部分检查
（[collation_law.py](../bridge/collation_law.py)、[determinism.py](../bridge/determinism.py)）。

### 规则与变异

| | Python | Rocq 版本 |
| --- | --- | --- |
| 规则 | `_mutate_node` 中的 `FixM*` / `RdM*` 分支（集合），各个 `_mutate_*` 方法（值） | 带可靠性字段的 `prule`、`qrule`、`vrule` 记录（[Rule.v](../theories/Rule.v)、[VEngine.v](../theories/VEngine.v)） |
| 方向 | `final_direction = (direction ^ flag) ^ 1`，标志 1 / 0 / `None` 来自遍历 | 带 `Up` / `Down` 的 `dle`；引擎在 `NOT` 之下以及 `EXCEPT` 右侧翻转方向 |
| 位置 | `_find_mutable_nodes` 跳过极性未知的位置 | [手册 4.8](handbook/handbook.zh.md#48-enginev-通用引擎) 表中的位置；被跳过的位置在 [Counter.v](../theories/Counter.v) 中证明为非单调 |
| 值关系 | "增大" / "减小"，运行时逐行检查符号（`_effective_direction`） | `Le`、`Ge`、`AwayZero`、`TowardOne`、`AwayOne`：依赖数据的分情况讨论就是关系本身（[Value.v](../theories/Value.v)） |
| 被改动的值流向哪里 | 血缘分析（`_lineage_columns`）对派生表、CTE、`UNION ALL`、select 列表中的标量子查询是精确的；其余情形仍用旧的启发式方法，包括按比较运算符处理 `WHERE` / `HAVING`（`get_branch_type`） | 值查询本身（`vmutate`）、`UNION ALL` 的分支（`tmutate`）、`DISTINCT`（覆盖）、只被一个外层项读取的单个派生表（`wmutate`）；除此之外不做 |
| 添加规则 | 在变异器类中写新代码 | 一个改写、它的定理，以及 [Registry.v](../theories/Registry.v) 中的一行；引擎及其证明不变 |

## 5. 证明与测试

| 断言 | Python | Rocq 版本 |
| --- | --- | --- |
| 规则的改写给出所述关系 | 在 `vanilla-python:mutation.md` 中论证；issue 001 找到了反例（`c` 为负时的规则 26，规则 3 和 4 缺少的类型前提） | 每条规则一条定理（`f_..._sound`、`vr_sound`） |
| 关系在规则所处的上下文中保持 | 极性标志；issue 001 问题 5 | `engine_sound`、`mut_q_in_sound`、`vmut_sound`、`tmut_*`、`wmut_sound` |
| 前端无法构造不可靠的规则 | 不适用 | 抽取接口中的抽象规则类型，`make check-abstract`（[Makefile](../Makefile)） |
| SQL 文本的含义与项的含义一致 | 不适用 | 测试：往返检查与翻译验证；各编码的理由写在 [sql_bridge.py](../bridge/sql_bridge.py) 的 docstring 中 |
| 服务器是一个合法世界 | 不适用 | 可信假设；排序规则定律和确定性规则做静态检查 |
| 检查器能判定关系 | 在运行中测试 | 在 [test_bridge.py](../bridge/test_bridge.py) 中测试；容差列在 README 的 "What the checker tolerates" 中 |
| 公理 | 不适用 | 集合部分无公理；值部分用标准 `Reals` 库的三条公理（[手册 4.16](handbook/handbook.zh.md#416-公理)） |

## 6. 规则及其对应关系

编号沿用原规则表（`vanilla-python:mutation.md`、`vanilla-python:trigger bug rules.md`）。Python 一列描述
`64eb9f7` 上的代码；Rocq 一列给出 [Registry.v](../theories/Registry.v) 中的插件名。

| # | 原规则 | Python 实现 | Rocq 插件 | 说明 |
| --- | --- | --- | --- | --- |
| 1 | `DISTINCT` | `FixMDistinct`：只做删除 | `DISTINCT-drop` / `DISTINCT-add` | Python 中反方向不可达（[issues/004](../issues/004-open-problems.md) A.7） |
| 2 | `UNION` ↔ `UNION ALL` | `FixMUnionAll`，双向切换，取所在位置的极性（`3b0d750` 重新启用） | `UNION->UNION-ALL` / `UNION-ALL->UNION` | 新增 `INTERSECT` 和 `EXCEPT` 的类比规则（[ExtraRules.v](../theories/ExtraRules.v)） |
| 3 | `EXCEPT` → 左操作数 | `FixMExcept` | `EXCEPT->left` | 两个版本都跳过结果列类型与原查询不同的变体（issue 001 问题 2；[run_on_db.py](../bridge/run_on_db.py) 中的 `type_mismatch_skipped`） |
| 4 | `INTERSECT` → `UNION` | `FixMIntersect` | `INTERSECT->UNION` / `UNION->INTERSECT` | 另有 `INTERSECT->operand` |
| 5 | `WHERE` → `TRUE` | `FixMWhere`（`'1'='1'`） | `cond->TRUE` | 规则 5、12、15 以及其他所有谓词位置共用一个插件 |
| 6 | `FALSE` → 条件 | 不可达（方向恒为 1） | `cond->FALSE`（Down） | |
| 7 | `LIKE` | `RdMLike`：`_` → `%`，约 30% 的字母数字字符随机变为 `_` 或 `%` | `LIKE-generalise` / `LIKE-specialise` | 结果确定；推广引理在 [Pattern.v](../theories/Pattern.v) 中 |
| 8、9、10 | `<`、`=`、`>` | `FixMCmpOp`：`<` → `<=`、`>` → `>=`，`=` 只变为 `>=` | `cmp-weaken` / `cmp-strengthen` | 所有运算符，双向（`weaker`、`stronger`） |
| 11 | `AND` | `FixMLogicalAnd`：保留左操作数 | `AND-drop-operand` | 任一操作数；新增 `OR-drop-operand` |
| 12 | `ON` → `TRUE` | `FixMOn`，仅内连接 | 内连接 `ON` 上的 `cond->TRUE` | `LEFT JOIN` 的 `ON` 已证明非单调（`left_join_on_not_monotone`） |
| 13 | `ON` `1=0` | 不可达 | `cond->FALSE` | |
| 14 | `REGEXP` | `RdMRegExp`，对模式做文本编辑 | `REGEXP-generalise` / `REGEXP-specialise` | 只处理建模片段内的模式（`_regex_in_fragment`） |
| 15 | `HAVING` → `TRUE` | `FixMHaving` | `HAVING` 位置上的 `cond->TRUE`（`hmutate`、`thmutate`、`shmutate`） | |
| 16 | `HAVING` `FALSE` | 不可达 | `cond->FALSE` | |
| 17 | `INNER` → `LEFT JOIN` | `FixMInnerJoin` | `INNER->LEFT-JOIN` / `LEFT->INNER-JOIN` | |
| 18 | `COUNT(DISTINCT)` | `COUNT(DISTINCT)` → `COUNT` 或 `COUNT` → `COUNT(DISTINCT)`，或 `+ 随机数` | `COUNT-DISTINCT->COUNT` / `COUNT->COUNT-DISTINCT` | |
| 19 | `AVG` → `MAX` | 随机：`+ 随机数`、→ `MAX`、`AVG(c*3)`、`+ 2` | `AVG->MAX` | `+ k` 属于规则 24 |
| 20 | `MIN` ↔ `MAX` | 随机：`+ 随机数` 或互换 | `MIN->MAX` / `MAX->MIN` | |
| 21 | 方差 → 标准差 | `VARIANCE`、`VAR_POP`、`VAR_SAMP` → `STDDEV`，方向"减小" | `VAR_SAMP->STDDEV_SAMP`（`TowardOne`） | 只处理样本形式；方向取决于值是否小于 1，因此用这个关系表达 |
| 22 | 标准差 → 方差 | `STDDEV_SAMP` → `VAR_SAMP` | `STDDEV_SAMP->VAR_SAMP`（`AwayOne`） | |
| 23 | `SUM(c*k)` | 随机：`+ 随机数` 或 `SUM(c*2)` | `SUM(c)->SUM(c*k)`（`AwayZero`），`k = 2` | |
| 24 | `expr + k` | `k` 在 1..10 中随机 | `expr->expr+k`（`Le`），`k = 3` | |
| 25 | `expr * k` | 在 `+ k` 和 `* k` 之间随机选择；三角函数只做 `+ k`（issue 001 的修复） | `expr->expr*k`（`AwayZero`），`k = 2` | 符号的分情况讨论体现在关系里，而不是运行时检查 |
| 26 | `FUNC(c*k)` | `_mutate_monotonic_multiplication` | `FUNC(a)->FUNC(a+k)`，以及仅当 `nonneg c` 时的 `FUNC(c)->FUNC(c*k)` | 原写法对负的 `c` 不可靠；单调函数就是列表 `MONO_FUNCS` |

世界类上的规则在 Python 中没有对应物：[Within.v](../theories/Within.v) 给出了一个例子（`r_add_swap`），
SQLMRLab 则通过 `mutate_within`（针对 select 项还有 `vmutate_within`、`tmutate_within`）接入它自己的规则。
自其第 9 阶段第 2 部分起，SQLMRLab 把这些变异器连同 ValScope 的注册表一起抽取进它自己的 SQL 文本变异程序，
该程序也叫 `valscope_mutate`；此前它通过桥接层运行一个由 `cli/main.ml` 构建、经 `VALSCOPE_MUTATE` 选中的
变异器（见手册第 [1](handbook/handbook.zh.md#1-valscope-是什么) 节）。

## 7. SQL 覆盖范围与方言

Python 生成器覆盖的 SQL 远多于 Rocq 模型；Rocq 版本接受的更少，但对接受的查询变异得更全面。统计
`vanilla-python:generated_sql/queries.sql` 中 995 条示例查询里包含某种构造的行数，可以大致看出生成器产生什么
（用 `grep` 统计，一行即一条查询）：

| 构造 | 行数（共 995） | Python | Rocq 版本 |
| --- | --- | --- | --- |
| `GROUP BY` | 877 | 集合模式下删除（`detailsolve`） | 值查询 `VGroup`；集合查询中只接受对连接的所有列做 `GROUP BY`（读作 `DISTINCT`），否则作为不透明分支或拒绝 |
| `WITH` | 643 | 保留 | 非递归 CTE 被内联，落在片段内时在内部变异 |
| `DISTINCT` | 607 | 规则 1 | `QDistinct`，`DISTINCT` 之下的值查询（覆盖） |
| `LIMIT` | 464 | 集合模式下删除，值规则下也删除 | 除非结果确定否则拒绝（顶层 `LIMIT` 不建模；`limit_not_monotone`） |
| `OVER (`（窗口） | 297 | 集合模式下替换为 `1` | 当相同的行得到相同的值时作为值查询的不透明项；否则拒绝 |
| `UNION` | 292 | 规则 2 | `QUnion`、`QUnionAll`、`VUnionAll` |
| `BETWEEN` | 238 | 作为文本保留 | 不透明谓词原子（`Atom n`）；会被误读的文本被拒绝（`_check_read_as_written`） |
| `IS NULL` | 222 | 保留 | `PIsNull`（只做根部改写） |
| `EXCEPT` / `INTERSECT` | 149 / 135 | 规则 3、4 | `QExcept`、`QIntersect` 及其 `ALL` 形式；值查询只有 HAVING 变体（`VSet.v`） |
| `HAVING` | 125 | 规则 15、16 | `hmutate`、`thmutate`、`shmutate` |
| `RIGHT JOIN` / `CROSS JOIN` / `LEFT JOIN` | 100 / 96 / 75 | 集合模式下外连接强制改为内连接；按极性跳过 | 第一个 `RIGHT JOIN` 换成 `LEFT JOIN`；`LEFT JOIN` 只进入左输入 |
| `EXISTS` / ` IN (` | 54 / 47 | 保留 | `PExists`、`PIn`、`PInT`；按极性进入 |
| `FOR UPDATE` | 48 | 保留 | 接受并忽略：行锁不改变结果（`_check_clauses`） |
| `LIKE` / `REGEXP` | 44 / 14 | 规则 7、14 | 模式为片段内的字面量时才分析 |

Rocq 桥接层如何处理 Python 生成器自己过滤后留下的 870 条查询（`data/python-generator-queries.sql`，与
`vanilla-python:generated_sql/seedQuery.sql` 相同），README 的 "Measured" 一节有测量（MariaDB 10.11.14）：
集合规则支持 304 条（3863 次检查通过，2 个违例，都是 `BIT` 候选缺陷），值与 HAVING 规则支持 195 条（1903 次
检查通过，0 个违例）；870 条中有 307 条可翻译用于集合规则、280 条用于值规则，其余主要是因为 `LIMIT` 保留的行不确定
（113 条）。

**方言。** Python 版本为每种服务器写了一个方言类（`vanilla-python:data_structures/db_dialect.py`），生成器用它
映射函数并避开不支持的语法（例如在 PolarDB-X 上把标准差映射为 `AVG`）。那里也有 PostgreSQL 方言，但
`connect_db` 对它抛出 `Unsupported database dialect`。Rocq 版本的模型中没有方言：所有差异都是世界的字段。桥接层用
sqlglot 读 MySQL 语法，针对 SQLite 调整打印（3.39 之前没有 `GROUP BY` 的 `HAVING`），从服务器或 SQLite 元数据中
逐列读取排序规则，服务器不报告时（TiDB、PolarDB-X）退回到最粗的排序规则。运行和 CI 覆盖 MariaDB、MySQL、TiDB、
PolarDB-X、OceanBase、Percona Server 8.4.11（在问题 008 和 015 上表现与 MySQL 8.4 相同）以及 SQLite
（[手册 9](handbook/handbook.zh.md#9-测试与持续集成)）。

## 8. 检查器 如何判定违例

| | Python | Rocq 版本 |
| --- | --- | --- |
| 集合规则 | `is_list_subset`：经 `_normalize_value` 处理后（数字舍入到 4 位小数，字符串区分大小写比较）判定行的精确多重集包含，列名必须相同，并检查行数；列类型类别不同时跳过（`_same_column_types`） | `check_inclusion`：**逐个结果列**按服务器的字符串相等判定袋包含（MariaDB / MySQL 用 `WEIGHT_STRING`，SQLite 用 `NOCASE` / `RTRIM`）；只在排序规则意义下成立的包含判为 `collation` 而非违例；整数和定点小数精确比较，二进制浮点数先按 12 位、再按 9 位有效数字比较 |
| 值规则 | 行排序后按位置配对（issue 004 A.1）；值舍入到 2 位小数，排序键中字符串转小写；逐行检查符号 | 以二分图匹配（`_perfect_matching`）寻找一一对应，被变异列之外各行相等、列内满足关系；`DISTINCT` 之下检查 [VDistinct.v](../theories/VDistinct.v) 的覆盖关系 |
| 执行失败的变体 | 跳过（审计后的修复） | 跳过，计入 `mutant_failed`，绝不当作空结果 |
| 未改变的变体 | 跳过（审计后的修复） | 规则写成不返回其输入（`cond->TRUE` 不在 `TRUE` 上触发，`cond->FALSE` 不在 `FALSE` 上触发） |
| 报告 | `invalid_mutation/<DB>/`，包含两条查询、结果和 `EXPLAIN` | `VIOLATION`，包含规则、方向、两条查询及其结果；`--out` 输出 JSON lines；[check_violations.py](../scripts/check_violations.py) 与基线比较 |
| 负对照 | 无 | `--flip` 必须报告违例（README：在 200 条生成的集合查询上报告 759 个） |

## 9. 保留 重写 舍弃

| 部分 | 去向 |
| --- | --- |
| 基本思想：集合语义与值语义关系、26 条规则的规则表 | 保留；每条规则现在都是定理，其中若干条是双向的，部分规则做了修正（21、22、25、26） |
| 以 sqlglot 作为 SQL 解析器 | 保留，并固定版本（`sqlglot==30.33.0`，[requirements.txt](../requirements.txt)）；Python 版本没有固定（issue 004 A.6） |
| 变异器 `SetMutator`、`ValueMutator` | 重写为抽取出的引擎；Python 代码已移除 |
| 预处理 `detailsolve`、`_preprocess_ast` | 舍弃：不再改写被测查询；无法建模的部分作为不透明原子或拒绝 |
| 极性标志 | 由引擎的位置表及其证明取代 |
| 血缘启发式 | 由 `VLineage.v`（`wmutate`）取代；它不覆盖的情形不做变异 |
| Python 中的比较 | 重写为使用服务器排序规则的 [checker.py](../bridge/checker.py) |
| 生成器 `generate_random_sql.py`、`ast_nodes` 类、方言类 | 舍弃；它生成的 870 条查询作为输入数据保留；示例数据库 `data/mariadb/` 也来自它 |
| `main.py` 循环 | 由 [run_on_db.py](../bridge/run_on_db.py)、测试活动脚本和 CI 作业取代 |
| README 中的缺陷列表（67 / 57） | 未沿用；Rocq 版本在 [issues/](../issues/) 和 [results/](../results/) 中记录自己的发现 |
| Rocq 版本新增 | 翻译验证、往返检查、确定性与排序规则定律的拒绝、`INTERSECT ALL` / `EXCEPT ALL`、行 `IN`、`OR-drop-operand`、`DISTINCT` 和 `UNION ALL` 之下的值查询、`INTERSECT` / `EXCEPT` 内的 HAVING 变体、SQLite 目标、约简与二分定位、六个 CI 作业 |

## 10. 性能与实际使用上的差异

- **变体数量。** Python 变异器每个可变节点产生一个变体；对值规则，每次运行每个聚合只随机产生一种变化。抽取出的引擎在
  每个允许的位置返回每条规则的结果：README 的 "Measured" 表记录了 200 条生成的集合查询（`gen_fragment.py 200 1`）上
  7718 次集合检查通过，以及 200 条生成的值查询（`gen_fragment.py --value 200 2`）中被支持的 181 条上 2697 次值与
  HAVING 检查。
- **进程与连接。** Python 执行器每条查询都新建一个 pymysql 连接（`SeedQueryGenerator.execute_query` 调用
  `connect_db`）。Rocq 桥接层对每个目标只保持一个连接和一个常驻的变异器进程（`_cli_process`）；往返检查缓存原子的语法树，
  速度因此提高到 2.7 倍（[issues/004](../issues/004-open-problems.md) B4.2）。
- **构建。** Python 版本只需要 Python。Rocq 版本需要 Coq / Rocq 8.18 或更新版本以及 OCaml 来构建
  `cli/valscope_mutate`（`make`、`make cli`）；CI 同时检查 Coq 8.18 和 Rocq 9。
- **配置。** Python：`vanilla-python:main.py` 中的常量，以及 `vanilla-python:get_seedQuery.py` 中每种方言固定的端口
  （13306、9901、4000、2881、23306、8527）；`use_database_tables` 会导入一个不在代码树中的模块。Rocq 版本：每个脚本的
  命令行选项（[docs/USAGE.md](USAGE.md)）。
- **发现问题之后。** Python 留下日志供人查看。Rocq 版本会复查、约简（每一步之后都重新运行已验证的变异器，所以定理对约简后的
  查询对依然适用），在 SQLite 上还会二分定位到引入和修复缺陷的提交。

## 11. Python 版本做了而 Rocq 版本尚未做的事

- **SQL 的广度。** 以窗口函数为变异目标、`CASE`、大量标量函数（字符串、日期、三角函数、`GROUP_CONCAT`、`BIT_*`）、
  `FULL` / `NATURAL` / `USING` 连接、第一个连接之后的 `RIGHT JOIN`、顶层 `LIMIT`、递归 CTE，以及穿过连接或多个派生表的
  值变异（[issues/004](../issues/004-open-problems.md) B1；手册 [13](handbook/handbook.zh.md#13-现状与后续变化)）。在 Rocq
  版本中，这些要么是不透明的，要么被拒绝。
- **查询计划。** Python 版本删除了 `GROUP BY`、`LIMIT` 和外连接，所以测试的已不是生成的那条查询；但它也会在 Rocq 版本以
  "结果不确定"为由拒绝的形状上运行变体（例如子查询中没有 `ORDER BY` 的 `LIMIT`：870 条示例查询中有 106 条，issue 004
  B1.4），这在那里可能产生误报。
- **自带的生成器和模式**，列类型很多（`DATE`、`DECIMAL`、`ENUM`、`SET`、`BIT`、`YEAR`、`TIME`、`GEOMETRY` 等），见
  `vanilla-python:generate_random_sql.py`。Rocq 版本使用它生成的 870 条查询和示例数据库，而
  [gen_fragment.py](../bridge/gen_fragment.py) 只在片段内生成。
- **每个报告都附带 `EXPLAIN`**，以及针对 TiDB、OceanBase、Percona 和 PolarDB 调整生成 SQL 的方言类。
- **向上游报告。** Python 版本的 README 列出 67 个缺陷及其跟踪链接；Rocq 版本的 28 个候选缺陷尚未向上游报告（README
  "Results on MariaDB and MySQL"）。

## 12. 现状与后续变化

本对比描述 `67b5482`（代码与 `c575961` 相同）和 `64eb9f7`；文中关于 SQLMRLab 的说法以 SQLMRLab `3167ef9`
为准。`vanilla-python` 不再开发（SQLMRLab 的 AGENTS.md），因此只有 Rocq 一列会变化。SQLMRLab 改用它自己的
SQL 文本变异器（其第 9 阶段第 2 部分）并没有改变两列中的任何内容：桥接层和 `cli/main.ml` 仍是 Rocq 版本自己
在 SQL 上运行规则的方式。
[手册 13](handbook/handbook.zh.md#13-现状与后续变化) 中列出的变化会影响本文第 4、6、7 节：SQLMRLab 中暂停的新 SQL 构造
（`IN (...)` 列表、`BETWEEN`、`CASE` / `COALESCE`、标量子查询、函数、定点小数、日期、窗口）一旦加入，将填补第 11 节中的
一部分空白。
