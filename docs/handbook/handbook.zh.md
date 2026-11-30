# ValScope 手册

[English](handbook.en.md) · **中文** · 网页：[index.zh.html](../site/index.zh.html) · 幻灯片：[slides.zh.html](../slides/slides.zh.html) · Rocq 与 Python 对比：[rocq-vs-python.zh.md](../rocq-vs-python.zh.md)

本手册描述 ValScope 在 `feature/pipeline-dev` 分支、提交 `67b5482` 上的状态（该提交合并了
pull request #15，即本套文档的加入）。其代码与 `c575961` 相同（该提交合并了 pull request #14，其树与
`25ff5d2` "Add integer division and remainder (EDiv, EMod) to expressions" 相同）。文中关于 SQLMRLab
的说法以 SQLMRLab 的 `feature/pipeline-dev` 分支、提交 `3167ef9`（SQLMRLab pull request #48 的合并）为准。凡是谈到代码的地方都链接到对应的文件；凡是引用的数字都来自仓库中的某个文件，
并在旁边注明出处。面向使用者的分步指南是 [docs/USAGE.md](../USAGE.md)；README
（[README.md](../../README.md)）是"证明了什么、测量了什么"的权威说明。本文档讲的是各部分如何实现、
如何衔接。

目录

1. [ValScope 是什么](#1-valscope-是什么)
2. [仓库结构](#2-仓库结构)
3. [流水线与数据流](#3-流水线与数据流)
4. [Rocq 开发](#4-rocq-开发)
5. [命令行变异器 cli](#5-命令行变异器-cli)
6. [Python 桥接层 bridge](#6-python-桥接层-bridge)
7. [脚本](#7-脚本)
8. [数据与结果](#8-数据与结果)
9. [测试与持续集成](#9-测试与持续集成)
10. [构建与运行](#10-构建与运行)
11. [issues 目录 未解决的问题与服务器缺陷](#11-issues-目录-未解决的问题与服务器缺陷)
12. [可信基](#12-可信基)
13. [现状与后续变化](#13-现状与后续变化)

---

## 1. ValScope 是什么

ValScope 通过**蜕变测试**（metamorphic testing）寻找数据库系统中的逻辑错误：它把查询 Q 改写成变体
Q′，使 Q′ 的结果与 Q 的结果之间必须满足某个已知关系；两者都在数据库上执行，关系不成立时就报告。
所用的关系有两类：

- **集合语义**：变体返回原查询结果的超袋（`Up`）或子袋（`Down`）；
- **值语义**：只改动一个 select 项；两边的行仍一一对应，被改动的列按已知方向变化（`Le`、`Ge`、
  `AwayZero`、`TowardOne`、`AwayOne`）。

最初的工具用 Python 编写，保留在 `vanilla-python` 分支上。本仓库是它在 Rocq（原名 Coq）中的重新实现：
**一条变异规则就是一条定理**；一个通用引擎把任意一组规则应用到整条查询内部，并且只需对所有规则统一
证明一次可靠性；引擎再被抽取（extraction）为 OCaml。一层未经验证的 Python 代码（`bridge/`）负责把 SQL
翻译成引擎的项、再翻译回来，执行查询并检查关系。两种实现之间的差异详见
[rocq-vs-python.zh.md](../rocq-vs-python.zh.md)。

ValScope 同时也是 SQLMRLab 项目的一个库：SQLMRLab 以子模块形式引入它（`lib/dbms-fuzzers/ValScope`，
由 SQLMRLab 的 `rocq/toolchain.json` 锁定在 `67b5482`）。自 SQLMRLab 第 9 阶段第 2 部分（其 pull request
#48）起，SQLMRLab 从 ValScope 取用的是 Rocq 开发部分：

- 以逻辑名 `ValScope` 编译 `theories/`，但不包括 [Extract.v](../../theories/Extract.v)；
- 它的规范 SQL 文本前端把文本读成 [Syntax.v](../../theories/Syntax.v) 中的项，在
  [Semantics.v](../../theories/Semantics.v) 的世界中求值（`( a DIV b )` 与 `( a MOD b )` 分别读作
  `EDiv` 与 `EMod`）；
- 通过第 [4.14](#414-withinv-世界类上的规则) 节的"世界类"接口（`mutate_within`，以及针对 select 项的
  `vmutate_within`、`tmutate_within`）把针对另一套形式语义证明的规则接入引擎；
- 它的导出步骤把这些变异器连同 ValScope 自己的规则注册表一起抽取为它自己的 OCaml 核心，再用这个核心
  和它自己的文本前端构建它唯一的变异器。这个程序也叫 `valscope_mutate`，但它读的是规范 SQL 文本，而不是
  第 [5](#5-命令行变异器-cli) 节的 S 表达式；
- 它复制 [cli/](../../cli/) 中的三个 `forge_*.ml` 文件，并检查它们无法针对它的核心编译通过。

SQLMRLab 不构建 [cli/main.ml](../../cli/main.ml)，也不运行桥接层和测试活动：`cli/`、`bridge/` 和各脚本
仍是 ValScope 自己的工具。本手册只讨论 ValScope 本身。

## 2. 仓库结构

| 路径 | 内容 |
| --- | --- |
| [theories/](../../theories/) | Rocq 开发：模型、规则、引擎、证明、抽取（22 个文件，列在 [_CoqProject](../../_CoqProject) 中） |
| [cli/](../../cli/) | [main.ml](../../cli/main.ml)：抽取出的引擎的 S 表达式前端（构建为 `cli/valscope_mutate`）；以及三个必须编译失败的文件（[forge_rule.ml](../../cli/forge_rule.ml)、[forge_rule_in.ml](../../cli/forge_rule_in.ml)、[forge_vrule_in.ml](../../cli/forge_vrule_in.ml)） |
| [bridge/](../../bridge/) | Python 胶水代码：SQL ↔ 项、执行、检查器、生成器、测试活动、约简、二分定位 |
| [scripts/](../../scripts/) | 安装与演示脚本、CI 辅助脚本、分诊与复查工具 |
| [data/](../../data/) | 示例数据库和各服务器的复现脚本、原生成器产生的 870 条查询、CI 基线 |
| [results/](../../results/) | SQLite 测试活动（已确认、已约简、已二分的查询对）以及服务器测试活动 |
| [issues/](../../issues/) | 审计笔记、未解决的问题与候选服务器缺陷（仓库没有启用 issue 跟踪） |
| [docs/](../) | [USAGE.md](../USAGE.md)、[JOURNAL.md](../JOURNAL.md)（各轮工作的日志）、本手册、网页、幻灯片 |
| [.github/workflows/](../../.github/workflows/) | [ci.yml](../../.github/workflows/ci.yml)、[campaign.yml](../../.github/workflows/campaign.yml)、[sql.yml](../../.github/workflows/sql.yml) |
| [Makefile](../../Makefile) | `make`、`make cli`、`make check-abstract`、`make lint`、`make test`、`make clean` |
| [requirements.txt](../../requirements.txt) | `sqlglot==30.33.0`、`pymysql>=1.1` |

## 3. 流水线与数据流

```
                     theories/*.v  (规则 = 改写 + 定理；Engine.v 对任意规则表证明)
                          | Extract.v  (make)
                          v
                 extracted/valscope_core.ml ---- cli/main.ml (make cli) ----> cli/valscope_mutate
                                                                                   ^   |
 SQL 文本 --sqlglot--> Translation (bridge/sql_bridge.py) --项 (S 表达式)--------->|   |
     |                   无法编码的部分直接拒绝 (Unsupported)                           | 变体项
     |                                                                                  v  (Up/Down 或关系)
     |                 Printer (bridge/printer.py) <------------------------------------+
     |                   每个打印出的变体都重新解析并与其项比较 (往返检查)
     v                                v
 run_on_db.py / campaign_*.py:  执行原查询、由项重新打印的原查询 (翻译验证)、各变体
                                      |
                                      v
                 checker.py: 按服务器排序规则判定袋包含，或判定值关系
                                      |
                                      v
                 判定: ok / collation / incomparable / ... / VIOLATION  (--out: JSON lines)
```

1. 查询先由 sqlglot 解析，再由 `Translation`（[bridge/sql_bridge.py](../../bridge/sql_bridge.py)）
   翻译成 [cli/main.ml](../../cli/main.ml) 所定义文法中的项。引擎不分析的部分变成带编号的不透明原子
   （opaque atom），其 SQL 文本由桥接层保存。
2. 项以每条查询一行的方式送入常驻进程 `cli/valscope_mutate`（见
   [sql_bridge.py](../../bridge/sql_bridge.py) 中的 `_cli_process`），该进程每个变体输出一行：
   方向或值关系、规则名、变体项。
3. 桥接层把每个变体项打印为 SQL（[bridge/printer.py](../../bridge/printer.py)），再把打印结果解析
   回来；若得到的项与引擎产生的项不同，就丢弃该变体（`_roundtrip_ok`、`_validated`）。
4. 执行器（[bridge/run_on_db.py](../../bridge/run_on_db.py) 面向服务器或 SQLite 文件，
   [bridge/campaign_sqlite.py](../../bridge/campaign_sqlite.py) 与
   [bridge/campaign_mysql.py](../../bridge/campaign_mysql.py) 面向随机数据库上的测试活动）先执行原样的
   查询以及由项重新打印出的查询：两者结果不同时，这条查询不再使用（翻译验证）。然后执行每个变体。
5. [bridge/checker.py](../../bridge/checker.py) 判断两个结果是否满足该规则定理所述的关系。

## 4. Rocq 开发

文件按 [_CoqProject](../../_CoqProject) 中的顺序编译（`-R theories ValScope`）：

```
Bag  Logic3  Pattern  Syntax  Semantics  Approx  Rule  Engine  StdRules  ExtraRules
Value  VEngine  VRules  VHaving  VUnion  VDistinct  VSet  VLineage  Registry  Counter  Within  Extract
```

前十个文件是集合语义部分，接下来八个是值语义部分；最后四个负责汇总规则、给出反例、演示方言规则并
执行抽取。

### 4.1 Bag.v 模等价关系的袋

[theories/Bag.v](../../theories/Bag.v) 在一个 section 中工作，参数是类型 `A` 及其上的布尔等价
`eqb`。袋就是列表；`count x l` 统计 `l` 中与 `x` 等价的元素个数；
`bag_le l1 l2 := forall x, count x l1 <= count x l2` 是**模该等价关系**的袋包含，`bag_eq` 是双向包含。
SQL 运算都是列表函数：`dedup`（每个等价类保留最后一个）、`union`、`inter`、`exc`，以及袋形式的
`inter_all` 和 `exc_all`（借助 `remove1`）。引理给出它们的计数（`count_dedup`、`count_inter_all` =
`min`、`count_exc_all` = `a - b`）和单调性（`bag_le_union`、`bag_le_inter`、`bag_le_exc_l`、
右侧反单调的 `bag_le_exc_r`、`bag_le_inter_all`、`bag_le_exc_all_r`），另有 `union_le_union_all`、
`inter_le_union`、`inter_le_inter_all`、`exc_le_exc_all`。之所以要"模等价"：在大小写不敏感的排序规则下，
`DISTINCT` 会在 `'a'` 和 `'A'` 中保留一个，而 SQL 并不规定保留哪个，所以结果只能在排序规则意义下比较。

### 4.2 Logic3.v 值与三值逻辑

[theories/Logic3.v](../../theories/Logic3.v) 定义 `value`（`VNull`、`VInt : Z`、`VNum : Q`、
`VStr : string`；有理数可以精确表示 DECIMAL 和所有有限浮点数）、`row := list value`、`list_eqb`，
真值 `tv`（`F3 | U3 | T3`）及其序 `tv_le`（`F3 < U3 < T3`），连接词 `tv_not`（反单调）、`tv_and`、
`tv_or`（单调），比较运算符 `cmp`（`CEq | CNe | CLt | CLe | CGt | CGe`）以及关系 `cmp_weaker`
（`<` 弱于 `<=`，等等）。`WHERE` 恰好保留谓词为 `T3` 的行，因此在 `tv_le` 下更大的谓词保留更多行。

### 4.3 Pattern.v LIKE 与 REGEXP 的一个片段

[theories/Pattern.v](../../theories/Pattern.v) 对 `LIKE` 模式建模（`ltok`：`LAny` = `%`、
`LOne` = `_`、`LChar c`），用 `lmatch` 匹配，字符比较作为参数传入；对一个片段内的正则表达式建模
（`rx`：可选的锚点以及若干 `(ratom * quant)` 项，其中有 `RChar`、`RDot` 和
`QOne | QOpt | QStar | QPlus`），用 `rsearch` 匹配。模式规则所需的推广引理有：`lmatch_mono`（逐个
记号更一般的模式匹配更多字符串）、`all_one_to_any_gen`、`char_to_one_at_gen`、`all_any_to_one_spec`；
`rsearch_mono`、`rx_drop_anchors_gen`、`rx_star_all_gen`、`rx_add_anchors_spec`、`rx_plus_all_spec`。
它们对任意字符比较都成立。

### 4.4 Syntax.v 项

[theories/Syntax.v](../../theories/Syntax.v) 定义三个类型，后两个互递归：

| 类型 | 构造子 |
| --- | --- |
| `expr` | `EConst v`、`ECol i`（上下文行的第 `i` 列：当前行 ++ 外层行）、`EAdd`、`EMul`、`EDiv`（DIV）、`EMod`（取余，`%` 或 `MOD`）、`EAtom n`（不透明） |
| `pred` | `PTrue`、`PFalse`、`PCmp c a b`、`PIsNull e`、`PNot`、`PAnd`、`POr`、`PExists q`、`PIn e q`、`PInT es q`（行 `IN`）、`PLike e p`、`PRegex e r`、`PAtom n` |
| `query` | `QTable id arity`、`QProject es q`、`QWhere p q`、`QDistinct q`、`QUnionAll`、`QUnion`、`QIntersect`、`QExcept`、`QIntersectAll`、`QExceptAll`、`QInnerJoin p a b`、`QLeftJoin pad p a b`、`QNamed n q`（派生表或 CTE 主体）、`QAtom id arity`（不透明、可能相关的查询） |

相关子查询不需要名字：`ECol i` 索引的是当前行与各外层查询行拼接后的结果。`arity` 给出输出列数（用于
`QLeftJoin` 的 NULL 填充）。`pq_ind` 是谓词与查询的联合归纳原理，所有相关证明都用它。`EDiv` 和 `EMod`
是最新加入的构造子（`25ff5d2`）；没有规则检查它们，桥接层也不生成它们（见第
[6.1](#61-sql_bridgepy-从-sql-到项) 节）。它们是为 SQLMRLab 的 SQL 文本前端加入的：该前端在查询文本中
把 `( a DIV b )` 读作 `EDiv a b`，把 `( a MOD b )` 读作 `EMod a b`；MySQL 中 `MOD` 的另一种写法 `%`
在那里没有读法。

### 4.5 Semantics.v 世界与查询的含义

[theories/Semantics.v](../../theories/Semantics.v) 不固定任何方言。凡是数据库系统之间有差异的东西，
都是记录 `db_t`（一个**世界**）的字段；每条定理都对所有满足其定律的世界成立。

| 字段 | 含义 |
| --- | --- |
| `tables` | 每张表的行 |
| `atoms`、`eatoms`、`qatoms` | 不透明谓词、表达式和查询的含义，是上下文行的函数 |
| `vcmp` | 值的三值比较（类型转换、排序规则；不可比较时为 UNKNOWN） |
| `vadd`、`vmul`、`vdiv`、`vmod` | 算术 |
| `veq` | DISTINCT、集合运算和 IN 所用的**排序规则等价** |
| `to_text`、`ceq` | LIKE / REGEXP 所用的文本转换和字符比较 |

定律也是同一记录的字段：`veq_refl`、`veq_sym`、`veq_trans`；`vcmp_weaker`（比较满足弱化定律）；
`vcmp_compat`、`vadd_compat`、`vmul_compat`、`vdiv_compat`、`vmod_compat`、`null_compat`、
`like_compat`、`rx_compat`、`atoms_compat`、`eatoms_compat`、`qatoms_compat`（每个运算都尊重 `veq`）；
以及 `vmul_num`（乘以整数常量就是数的乘法，只有规则 23 用到）。如果某个世界中的运算能区分两个
`veq` 相等的值，查询结果就会取决于 `DISTINCT` 保留了哪个代表元，而这一点 SQL 并不规定；定律排除了
这样的世界，桥接层则排除这样的查询（第 [6.3](#63-collation_lawpy-与-determinismpy-模型之外的部分) 节）。

`eval_q db ctx q`（行的袋）与 `eval_p db ctx p`（真值）互递归。`in3` 在三值逻辑中把
`x IN (v1, ..., vn)` 读作 `x = v1 OR ... OR x = vn`，因此带 NULL 的 `NOT IN` 也被覆盖；`roweq3` 和
`int3` 对行做同样的事；`left_matches` 在没有右行匹配时用 `pad` 个 NULL 填充左行。近似关系为

```coq
q_le q1 q2 := forall db ctx, bag_le (req db) (eval_q db ctx q1) (eval_q db ctx q2)
p_le p1 p2 := forall db ctx, tv_le (eval_p db ctx p1) (eval_p db ctx p2)
```

其中 `req db` 是行等价（逐列 `veq`）。`q_le_at db`、`p_le_at db` 是同样的关系限定在一个世界中，
`q_le_within W`、`p_le_within W` 则限定在世界类 `W : db_t -> Prop` 中；`all_worlds` 是全体世界构成的类
（`q_le_within_all`），而类只能缩小（`q_le_within_weaken`）。

### 4.6 Approx.v 相容性与极性

[theories/Approx.v](../../theories/Approx.v) 分两部分。

- **相容性。** `compat : (forall p, CP p) /\ (forall q, CQ q)`：在 `req` 下等价的上下文给出相同的真值
  和等价的袋。正因如此，`DISTINCT` 保留哪个代表元无关紧要。
- **极性。** 每个构造子一条单调性引理，分别有单个世界（`*_at`）和全体世界两种形式：`p_le_and`、
  `p_le_or`、`p_le_not`（反单调）、`p_le_exists`、`p_le_in`、`p_le_int`、`p_le_cmp`、`p_le_like`、
  `p_le_regex`；`q_le_project`、`q_le_where`、`q_le_distinct`、`q_le_named`、`q_le_union_all`、
  `q_le_union`、`q_le_intersect`、`q_le_except`（右侧反单调）、`q_le_inner_join`、
  `q_le_left_join_left`（只对左输入）、`q_le_intersect_all`、`q_le_except_all`。规则用到的基本事实：
  `q_le_inner_left`、`q_le_distinct_base`、`q_le_union_base`、`q_le_inter_base`、`q_le_except_base`、
  `q_le_intersect_left`、`q_le_intersect_right`、`q_le_intersect_all_base`、`q_le_except_all_base`、
  `p_le_true`、`p_le_false`、`p_le_and_l`、`p_le_or_l`，以及自反性与传递性引理。

### 4.7 Rule.v 规则是一个附带定理的改写

[theories/Rule.v](../../theories/Rule.v) 定义 `dir`（`Up | Down`）、`flip` 和 `dle le d x y`（`Up` 时为
`le x y`，`Down` 时为 `le y x`）。规则是一个记录，最后一个字段就是它的证明，因此不存在没有证明的规则：

```coq
Record prule := mk_prule { pr_name : string; pr_dir : dir; pr_fun : pred -> list pred;
  pr_sound : forall p p', In p' (pr_fun p) -> dle p_le pr_dir p p' }.
Record qrule := mk_qrule { qr_name; qr_dir; qr_fun : query -> list query;
  qr_sound : forall q q', In q' (qr_fun q) -> dle q_le qr_dir q q' }.
```

`pr_fun` 只在根部改写，规则不匹配时返回空表。`prule_in W` 和 `qrule_in W` 是只在世界类 `W` 中成立的
规则所用的同类记录；`prule_at W` 和 `qrule_at W` 把对所有世界成立的规则转成 `W` 中的规则。

### 4.8 Engine.v 通用引擎

[theories/Engine.v](../../theories/Engine.v) 就是"从定理到变异器的编译器"。
`mut_p_in prs qrs d p` 和 `mut_q_in prs qrs d q` 在根部应用方向为 `d` 的每条规则（`fire_p_in`、
`fire_q_in`），并递归进入极性分析允许的位置，给每个变体标上规则名：

| 位置 | 如何进入 |
| --- | --- |
| `PNot a` | 进入 `a`，方向取反 |
| `PAnd`、`POr` | 两个操作数 |
| `PExists q`、`PIn e q`、`PInT es q` | 子查询（不进入左操作数） |
| `PCmp`、`PIsNull`、`PLike`、`PRegex`、`PAtom`、`PTrue`、`PFalse` | 只做根部改写 |
| `QProject es a` | `a`（不进入投影项） |
| `QWhere p a` | `p` 和 `a` |
| `QDistinct`、`QNamed` | 内层查询 |
| `QUnionAll`、`QUnion`、`QIntersect`、`QIntersectAll` | 两个操作数 |
| `QExcept`、`QExceptAll` | 左操作数；右操作数方向取反 |
| `QInnerJoin p a b` | `p`、`a` 和 `b` |
| `QLeftJoin pad p a b` | 只进入左输入 `a` |
| `QTable`、`QAtom` | 不进入 |

`engine_sound_at` 在类中的一个世界 `db` 里证明：每个标为 `Up` 的变体都在原查询之上
（`dle (q_le_at db)`），每个 `Down` 变体都在其下；`mut_q_in_sound` 与 `mut_p_in_sound` 把它提升到整个类。
对所有世界都成立的规则所用的引擎 `mut_p` / `mut_q` 是同一个递归；`mut_eq` 证明它**就是**取
`all_worlds` 时的 `mut_q_in`，由此得到 `mut_q_sound`、`mut_p_sound` 和 `engine_sound`。增加规则从不需要
修改这个文件。

### 4.9 StdRules.v 与 ExtraRules.v 集合语义规则

[theories/StdRules.v](../../theories/StdRules.v) 收录标准规则，
[theories/ExtraRules.v](../../theories/ExtraRules.v) 收录原规则表之外的规则（同时作为接入新规则的示例）。
每条规则由改写 `f_...`、定理 `f_..._sound` 和打包后的插件 `r_...` 组成。规则编号沿用原规则表
（`vanilla-python` 分支上的 `mutation.md`）。

| 插件（引擎输出的名字） | 方向 | 根部改写 | 定义 | 原规则 |
| --- | --- | --- | --- | --- |
| `cond->TRUE` | Up | 任何非 `TRUE` 的谓词 → `TRUE` | `r_true` | 5、12、15 |
| `cond->FALSE` | Down | 任何非 `FALSE` 的谓词 → `FALSE` | `r_false` | 6、13、16 的反向 |
| `AND-drop-operand` | Up | `a AND b` → `a`、`b` | `r_and_drop` | 11 |
| `OR-drop-operand` | Down | `a OR b` → `a`、`b` | `r_or_drop` | 不在原表中 |
| `cmp-weaken` | Up | `<` → `<=` 等（`weaker`） | `r_cmp_weaken` | 8、9、10 |
| `cmp-strengthen` | Down | `<=` → `<` 等（`stronger`） | `r_cmp_strengthen` | 8、9、10 的反向 |
| `LIKE-generalise` | Up | `_` → `%`（全部）、某个字符 → `_`（`like_gens`） | `r_like_up` | 7 |
| `LIKE-specialise` | Down | 所有 `%` → `_` | `r_like_down` | 7 的反向 |
| `REGEXP-generalise` | Up | 去掉锚点，所有 `x+` → `x*` | `r_rx_up` | 14 |
| `REGEXP-specialise` | Down | 加上两端锚点，`x*` → `x+` | `r_rx_down` | 14 的反向 |
| `DISTINCT-drop` / `DISTINCT-add` | Up / Down | `DISTINCT q` ↔ `q` | `r_distinct_drop`、`r_distinct_add` | 1 |
| `UNION->UNION-ALL` / `UNION-ALL->UNION` | Up / Down | | `r_union_all`、`r_union_distinct` | 2 |
| `EXCEPT->left` | Up | `A EXCEPT B` → `A` | `r_except_left` | 3 |
| `INTERSECT->UNION` / `UNION->INTERSECT` | Up / Down | | `r_intersect_union`、`r_union_intersect` | 4 |
| `INNER->LEFT-JOIN` / `LEFT->INNER-JOIN` | Up / Down | | `r_inner_left`、`r_left_inner` | 17 |
| `INTERSECT->operand` | Up | `A INTERSECT B` → `A`、`B` | `r_intersect_operand`（ExtraRules.v） | 不在原表中 |
| `INTERSECT->INTERSECT-ALL` / `INTERSECT-ALL->INTERSECT` | Up / Down | | `r_intersect_all`、`r_intersect_distinct`（ExtraRules.v） | 规则 2 的类比 |
| `EXCEPT->EXCEPT-ALL` / `EXCEPT-ALL->EXCEPT` | Up / Down | | `r_except_all`、`r_except_distinct`（ExtraRules.v） | 规则 2 的类比 |

规则 5、12、15（`WHERE` / `ON` / `HAVING cond → TRUE`）是同一个插件：凡有谓词的地方（`WHERE`、内连接的
`ON`、`HAVING`、子查询内部），引擎都会应用 `cond->TRUE`。该表与 README 中的 "Plugged-in rules" 一致。

### 4.10 值语义层 Value.v、VEngine.v、VRules.v

[theories/Value.v](../../theories/Value.v) 把值读作实数（`num`：整数和有理数是数，文本和 NULL 不是），
并定义：

- 五种值关系 `vrel`（`VLe | VGe | VAwayZero | VTowardOne | VAwayOne`）、其含义 `rel_R`、`rel_holds`
  （NULL 只与 NULL 相关）以及 `is_mono`（`VLe`、`VGe` 在单调上下文中保持）；
- select 项 `aexpr`：`ACol e`（分组键）、`AConst`、`ACount`、`ACountD`、`ASum`、`AMin`、`AMax`、
  `AAvg`、`AVarSamp`、`AStdSamp`、`AAdd`、`AMul`、`AMono f a`（单调不减的标量函数）、`AOpaque n`
  （原样复制，从不变异）；`aeval` 在一个分组上求值，其中 `COUNT(DISTINCT)` 统计 `veq` 等价类个数，
  少于两个值时 `var_samp` 为 NULL；
- `venv`：单调函数符号的解释（`mfn`，附 `mfn_mono`）、`HAVING` 操作数的解释（`hrow`，分组的任意函数）
  以及不透明项的解释（`magg`）；
- 值查询 `vquery`：`VProj items q`、`VGroup keys items having q`、`VGlobal items having q`；
  `all_groups`（按排序规则分组，与 select 项和 `HAVING` 无关）、`vgroups`、`veval`；`row_rel r j`
  （两行在第 `j` 列之外一致，在第 `j` 列上满足 `r`）；`v_sub`（HAVING 变体所用的子列表关系）。

[theories/VEngine.v](../../theories/VEngine.v) 是 Rule.v 与 Engine.v 在值语义上的对应：`vrule`
（`vr_name`、`vr_rel`、`vr_fun : aexpr -> list aexpr`、`vr_sound`：在每个世界的每个分组上，改写后的项与
原项满足关系）；`mut_a` 在项的根部以及单调上下文内部（`AAdd`、乘以常量 `k >= 0` 的 `AMul`、`AMono`）
应用每条规则，只保留其关系在该处满足 `is_mono` 的变体（`vctx`）；`vmut` 每次只变异值查询中的一个项
（`splits`）。`vmut_sound`：原查询与变体的行一一对应（`Forall2 (row_rel r j)`）。`vrule_in`、
`mut_a_in`、`vmut_in`、`vmut_in_sound` 是世界类上的形式。

[theories/VRules.v](../../theories/VRules.v) 包含规则 18 到 26。原规则表中依赖数据的前提（值的正负、
小于还是大于 1）被转化为关系本身，因此对数据没有任何假设：

| 插件 | 关系 | 改写 | 定义 | 原规则 |
| --- | --- | --- | --- | --- |
| `COUNT-DISTINCT->COUNT` / `COUNT->COUNT-DISTINCT` | Le / Ge | | `r_countd_count`、`r_count_countd` | 18 |
| `AVG->MAX` | Le | | `r_avg_max` | 19 |
| `MIN->MAX` / `MAX->MIN` | Le / Ge | | `r_min_max`、`r_max_min` | 20 |
| `VAR_SAMP->STDDEV_SAMP` | TowardOne | | `r_var_std` | 21 |
| `STDDEV_SAMP->VAR_SAMP` | AwayOne | | `r_std_var` | 22 |
| `SUM(c)->SUM(c*k)` | AwayZero | `k >= 1` | `r_sum_scale k` | 23 |
| `expr->expr+k` | Le | `k > 0` | `r_shift k` | 24 |
| `expr->expr*k` | AwayZero | `k >= 1` | `r_scale k` | 25 |
| `FUNC(a)->FUNC(a+k)` | Le | `k > 0`，`FUNC` 单调 | `r_mono_shift k` | 26 的可靠变体 |
| `FUNC(c)->FUNC(c*k)` | Le | `k >= 1`，仅当 `nonneg c` | `r_mono_scale k` | 26，在 `c >= 0` 可由构造保证时 |

原规则表中的规则 26（`FUNC(c * k)`，`k > 0`）对负的 `c` 不可靠；`nonneg` 接受计数、非负常量以及它们的
和与积。规则对所述范围内的每个 `k` 都有证明；[Registry.v](../../theories/Registry.v) 实例化时取
`k = 2`（缩放）和 `k = 3`（平移）。

### 4.11 HAVING、UNION ALL、DISTINCT、INTERSECT 与 EXCEPT、派生表

| 文件 | 结构 | 变异器 | 定理（文件中 / Registry.v 中） | 内容 |
| --- | --- | --- | --- | --- |
| [VHaving.v](../../theories/VHaving.v) | `vquery` | `hmut prs qrs d`（在 `HAVING` 位置使用谓词规则和 `mut_p`） | `hmut_sound` / `hmutate_sound` | `dle v_sub d`：变体输出原结果行的超列表（`Up`）或子列表（`Down`）；`HAVING` 的操作数是分组上的不透明函数，所以无论聚合是什么都成立 |
| [VUnion.v](../../theories/VUnion.v) | `vtop`（`VOne`、`VUnionAll`）、`teval`、`tarity` | `tmut`（只变异一个分支）、`thmut` | `tmut_sound` / `tmutate_sound`、`tmut_frame` / `tmutate_frame`、`thmut_sound` / `thmutate_sound`、`tmut_in_sound` / `tmutate_within_sound` | 行一一对应；值变体保持每个分支的分组键、`HAVING` 和数据源（`same_frame`），因此只由分组决定的东西（分组上的窗口）不变 |
| [VDistinct.v](../../theories/VDistinct.v) | `distinct_rows`、`covers`、`mask`（`MOne`、`MUnion`）、`meval` | （`tmut`、`thmut`） | `tmut_distinct_sound`、`thmut_distinct_sound`、`tmut_mask_sound`、`tmut_mask_plain_sound`（Registry.v 中为 `tmutate_*`） | 在 `DISTINCT` 之下（或在 `UNION ALL` 的 `DISTINCT` 部分上），两个结果互相**覆盖**：每一边的每一行都与另一边的某一行相关；`DISTINCT` 部分之外仍保持一一对应；HAVING 变体给出集合包含 |
| [VSet.v](../../theories/VSet.v) | `stop`（`SOne`、`SInter`、`SExcept`）、`seval`、`s_incl` | `shmut`（在操作数内做 HAVING 变异，在 `EXCEPT` 右操作数中方向取反） | `shmut_sound` / `shmutate_sound` | 行集合的包含；值规则在这里没有可用的关系（一个值改变后可能进入或离开交集） |
| [VLineage.v](../../theories/VLineage.v) | `outer`（`omode`：`OProj`、`OGlobal`、`OGroup`；项 `oitem`：`OCol`、`OSum`、`OMin`、`OMax`、`OAvg`、`OCount`、`OOpaque`）、`wtop`（`W outer vtop`）、`wteval` | `wmut`（外层查询会传递其列的内层变体：`wcheck`、`target`） | `weval_sound`、`wmut_sound` / `wmutate_sound`、`wmutate_distinct_sound` | 被变异的内层列若恰好只被一个外层项读取（该列本身，或在 `Le`/`Ge` 下对它取 `SUM`/`MIN`/`MAX`/`AVG`），且别处不读，则该关系传递到这个外层项 |

### 4.12 Registry.v 已接入的规则与变异器

[theories/Registry.v](../../theories/Registry.v) 是添加新规则时唯一要改的文件。它定义 `pred_rules`
（10 条谓词规则）、`query_rules`（14 条查询规则）和 `value_rules`（12 条值规则：`r_countd_count`、
`r_count_countd`、`r_avg_max`、`r_min_max`、`r_max_min`、`r_var_std`、`r_std_var`、`r_sum_scale 2`、
`r_shift 3`、`r_scale 2`、`r_mono_shift 3`、`r_mono_scale 2`），以及每个变异器和它的定理，每条定理都是
某条通用定理的实例：

| 变异器 | 输入 | 定理 | 所实例化的定理 |
| --- | --- | --- | --- |
| `mutate` | `dir`、`query` | `mutate_sound` | `mut_q_sound` |
| `mutate_within W prs qrs` | 加入注册表的某个世界类的规则 | `mutate_within_sound`、`mutate_within_all` | `mut_q_in_sound` |
| `vmutate` | `vquery` | `vmutate_sound` | `vmut_sound` |
| `vmutate_within W vrs` | | `vmutate_within_sound` | `vmut_in_sound` |
| `hmutate` | `dir`、`vquery` | `hmutate_sound` | `hmut_sound` |
| `tmutate` | `vtop` | `tmutate_sound`、`tmutate_frame`、`tmutate_distinct_sound`、`tmutate_mask_sound`、`tmutate_mask_plain_sound` | `tmut_*` |
| `tmutate_within W vrs` | | `tmutate_within_sound` | `tmut_in_sound` |
| `thmutate` | `dir`、`vtop` | `thmutate_sound`、`thmutate_distinct_sound` | `thmut_*` |
| `shmutate` | `dir`、`stop` | `shmutate_sound` | `shmut_sound` |
| `wmutate` | `wtop` | `wmutate_sound`、`wmutate_distinct_sound` | `wmut_sound` |

编译该文件时会对每条定理输出 `Print Assumptions`。它还定义前端可以看到的内容：`pred_rule_names`、
`query_rule_names`、`value_rule_names` 和 `class_rule_names`（这里为空：ValScope 自己的注册表中没有
世界类上的规则；加入这类规则的开发会把它们列出来，桥接层随后限制其变体，见
[6.3](#63-collation_lawpy-与-determinismpy-模型之外的部分)）。

### 4.13 Counter.v 为什么有些位置从不进入

[theories/Counter.v](../../theories/Counter.v) 构造了一个具体的合法世界 `ex_world`（二进制相等、整数按
数值比较、其余比较为 UNKNOWN、整数和有理数上的算术、DIV 向零取整、`%` 与被除数同号、除数为零时结果为
NULL），并用它证明引擎跳过的位置不是单调的：

- `left_join_on_not_monotone`：`ON FALSE → ON TRUE` 削弱了谓词，却会丢失 `LEFT JOIN` 中用 NULL 填充的行；
- `left_join_right_not_monotone`：增大 `LEFT JOIN` 的右输入可能使行减少；
- `limit_not_monotone`：取前缀对袋包含不是单调的；
- `up_enters_not_exists_with_false` 和 `not_exists_mutant_is_sound`：`NOT EXISTS` 下极性翻转的一个完整示例；
- `left_join_only_left_entered`：无论接入什么规则，`LEFT JOIN` 的每个变体要么是根部改写，要么只改变左输入。

### 4.14 Within.v 世界类上的规则

[theories/Within.v](../../theories/Within.v) 是"只在部分世界中成立的规则"的示例：交换比较中 `+` 的两个
操作数（`f_add_swap`、`r_add_swap`），它在类 `add_commutes`（`vadd` 在 `veq` 意义下可交换的世界）中可靠。
世界类必须附带非空的见证（`add_commutes_inhabited`，用的是 `ex_world`），因为在空类中任何规则都"可靠"。
`mutate_add_commutes := mutate_within add_commutes [r_add_swap Up; r_add_swap Down] []` 是一个封闭的变异器，
`mutate_add_commutes_sound` 是它的定理。被测 DBMS 的行为符合该类中的某个世界，这一点属于可信假设。

### 4.15 Extract.v 抽取了什么

[theories/Extract.v](../../theories/Extract.v) 生成 `extracted/valscope_core.ml`，使用 OCaml 原生字符串和
机器整数（`ExtrOcamlNatInt`、`ExtrOcamlZInt`、`ExtrOcamlNativeString`）。它抽取 `mutate`、`mut_q`、
`mut_p`、`pred_rules`、`query_rules`、`flip`、`vmutate`、`vmut`、`value_rules`、`hmutate`、`hmut`、
`tmutate`、`thmutate`、`shmutate`、`wmutate`、四个名字列表以及 `mutate_add_commutes`。证明被擦除：规则
变成由名字、方向和函数组成的记录。对世界类，只抽取封闭的变异器，从不单独抽取 `mutate_within` 或某个类的
规则，因为类本身也被擦除了，混用两个类的规则在哪个类中都不可靠。

### 4.16 公理

根据 README（"What is proved"）和 [docs/USAGE.md](../USAGE.md)（第 3 节）：集合语义定理不使用任何公理
（`Print Assumptions mutate_sound` 输出 `Closed under the global context`）；值语义定理依赖标准 `Reals`
库的三条公理（`ClassicalDedekindReals.sig_not_dec`、`sig_forall_dec`、`functional_extensionality_dep`），
因为 `AVG` 要做除法、`STDDEV` 要开平方。`theories/` 中没有 `Admitted`。

## 5. 命令行变异器 cli

[cli/main.ml](../../cli/main.ml) 只是胶水：它从标准输入逐行读入 S 表达式，调用抽取出的函数并输出结果。
文件头部完整记录了协议：

- `query`：`(T id arity)`、`(Proj (e ...) q)`、`(Where p q)`、`(Distinct q)`、`(UnionAll q q)`、
  `(Union q q)`、`(Intersect q q)`、`(Except q q)`、`(IntersectAll q q)`、`(ExceptAll q q)`、
  `(Inner p q q)`、`(Left pad p q q)`、`(Named id q)`、`(QAtom id arity)`；
- `pred`：`True`、`False`、`(Cmp op e e)`、`(IsNull e)`、`(Not p)`、`(And p p)`、`(Or p p)`、
  `(Exists q)`、`(In e q)`、`(InT (e ...) q)`、`(Atom id)`、`(Like e hex)`、`(Regex e hex)`；
- `expr`：`(Col i)`、`(Null)`、`(Int n)`、`(Num p q)`、`(Str hex)`、`(Add e e)`、`(Mul e e)`、
  `(Div e e)`、`(Mod e e)`、`(EAtom id)`；
- 值查询 `(VProj ...)`、`(VGroup ...)`、`(VGlobal ...)`、`(VUnionAll ...)`，值查询的集合运算
  `(SInter ...)`、`(SExcept ...)`，以及外层查询 `(W mode (F ...) (H ...) (oitem ...) vtop)`。

程序按项的形状分派（`is_outer_query` → `wmutate`；`is_set_value_query` → 两个方向的 `shmutate`；
`is_value_query` → `tmutate` 和 `thmutate`；其余 → `mutate Up` 与 `mutate Down`），每个变体输出一行
（`Up|Down TAB rule TAB term`，或 `relation TAB rule TAB column TAB term`），最后输出 `END`；解析出错时
输出 `ERROR TAB message`。`--rules` 列出已注册的规则，`--class-rules` 列出世界类上规则的名字。

**抽象的规则类型。** 抽取出的记录不带证明，因此 OCaml 代码原本可以构造出不可靠的规则。`make cli` 把
抽取出的接口复制到 `cli/`，用一次 `perl` 编辑把记录类型 `prule`、`qrule`、`vrule`、`prule_in`、
`qrule_in`、`vrule_in` 替换为抽象类型，替换没有发生就报错（[Makefile](../../Makefile)）；
`make check-abstract` 检查三个 `forge_*.ml` 文件（每个都手工构造一个规则记录）确实无法编译。

SQLMRLab 不构建这个程序。它称为 `valscope_mutate` 的变异器是另一个程序，由它自己的抽取结果和它自己的
SQL 文本前端构建，只复用本目录中的三个 `forge_*.ml` 文件（见第 [1](#1-valscope-是什么) 节）。

## 6. Python 桥接层 bridge

桥接层没有任何部分经过验证。它按"失败即关闭"的原则编写：凡是无法忠实编码的内容，一律以 `Unsupported`
拒绝并给出原因。

### 6.1 sql_bridge.py 从 SQL 到项

[bridge/sql_bridge.py](../../bridge/sql_bridge.py) 包含 `Translation`（`Printer` 的子类）、往返检查和
各个入口函数。模块的 docstring 对每种编码说明了为什么存在一个合法世界，使项的含义与 SQL 文本的含义一致：

- 存储表或不透明的派生表编码为 `(T i 1)`：每行是一个值，代表整个元组；
- 每个标量表达式都是一个 `(EAtom n)`（**每次出现一个原子**，见 `_expr`），每个不分析的谓词是一个
  `(Atom n)`；SQL 文本被保存下来，打印时加括号放回；
- 主体落在片段内的派生表或 CTE 引用编码为 `(Named i q)`；非递归 CTE 被内联（`_take_ctes`）；片段之外的
  分支编码为 `(QAtom i 1)`（`_arm`、`_opaque_query`）；
- 分析模式为字面量且不含转义的 `LIKE`，以及模式为片段内字面量的 `REGEXP`（`_regex_in_fragment`）；
  `NOT LIKE`、`NOT IN` 变成 `(Not ...)`；
- 第一个 `RIGHT JOIN` 翻译为左右互换的 `LEFT JOIN`；
- 值查询（`kind='value'`、`_value_top`、`_value_part`、`_value_query`、`_item`）把 select 项映射为
  `aexpr`；`MONO_FUNCS` 列出单调函数（`EXP`、`FLOOR`、`CEIL`、`ROUND`、`ATAN`、`SIGN`）；`VARIANCE`、
  `STD`、`STDDEV` 在解析前被改写为总体聚合（`_mysql_population_names`）；值查询的 `INTERSECT`/`EXCEPT`
  只产生 HAVING 变体，聚合中有浮点加法的操作数会被拒绝（舍入问题）。

`_check_read_as_written` 拒绝那些 sqlglot 的读法、或打印器写回的形式与 MySQL 的读法不一致的文本
（由审计发现，例如 `a = b < 1`）。入口函数有 `mutate_sql`（集合规则；返回重新打印的原查询、各变体，以及
无法打印的变体个数）、`mutate_value` 和 `mutate_value_sql`。环境变量 `VALSCOPE_MUTATE` 可选择另一个遵循
相同协议的变异器二进制（例如从加入了世界类规则的开发中抽取的那个）；`_class_rules` 读取它的
`--class-rules`，这些规则的变体只保留在其世界类所覆盖的片段内的查询上（`integer_fragment`、
`compared_selections`）。在其第 9 阶段第 2 部分之前，SQLMRLab 就是这样通过桥接层运行它早先那个由
`cli/main.ml` 构建的变异器的；现在它已不再运行桥接层。桥接层从不生成 `(Div ...)` 或 `(Mod ...)`：算术都保留在原子里。

### 6.2 printer.py 与往返检查

[bridge/printer.py](../../bridge/printer.py) 是项的打印器（`Printer`，含 `_e_sql`、`_p_sql`、`_q_sql`、
`_a_sql`）以及值查询的类型探测。连接外面的 `DISTINCT` 打印为派生表，这需要基表的模式信息；对 3.39 之前的
SQLite，没有 `GROUP BY` 的 `HAVING` 打印为派生表上的 `WHERE`。每个打印出的查询都会重新解析并与引擎产生的
项比较，原子按语法树比较、忽略括号（sql_bridge.py 中的 `canonical`、`_roundtrip_ok`）；不通过的变体被
丢弃并计数（`mutants_roundtrip_rejected`）。名字检查（`_same_names`、`_keeps_names`）丢弃那些名字绑定会与
原查询不同的变体。

### 6.3 collation_law.py 与 determinism.py 模型之外的部分

[bridge/collation_law.py](../../bridge/collation_law.py) 实现"每个运算都尊重排序规则等价"这条定律：
如果查询对去重的输出施加了能区分等价字符串的运算（`LENGTH`、`HEX`、`CONCAT`、`LIKE`、`BINARY` 等；在
SQLite 中还包括除法，因为 `1` 与 `1.0` 相等），`outside_collation_law` 就拒绝该查询（或丢弃该变体）。
函数只有在一份显式列表上才被视为尊重等价。例外：只读取在被测数据库上存储类唯一的列的运算
（`ExactColumns`、`_column_class`）。`changes_compound_collation` 和 `sqlite_collation_sources`
（在 sql_bridge.py 中）丢弃那些改变了复合查询列的排序规则来源的变体。`integer_fragment` 和
`compared_selections` 限制世界类规则的变体。

[bridge/determinism.py](../../bridge/determinism.py) 拒绝结果不被 SQL 确定的构造：非确定性函数和用户变量、
依赖顺序的聚合（没有按自身值 `ORDER BY` 的 `GROUP_CONCAT`、`JSON_ARRAYAGG`、`ANY_VALUE` 等）、分组查询中
的裸列、能区分并列行的窗口函数（`ROW_NUMBER`、`LAG`、`ROWS` 窗口框等），以及存在并列时的 `LIMIT`（子查询
中的 `LIMIT`，当每个输出列都是 `ORDER BY` 键或输入只有一行时才接受）。

### 6.4 lineage.py 与 common.py

[bridge/lineage.py](../../bridge/lineage.py) 为建立在一个派生值查询之上的外层查询构造 `wtop` 项
（VLineage.v）及其变体。[bridge/common.py](../../bridge/common.py) 包含 `Unsupported`、S 表达式读取器
`parse_sexp` 和一些小工具。

### 6.5 checker.py 如何判定违例

[bridge/checker.py](../../bridge/checker.py) 判断两个结果是否满足定理所述的关系：

- **集合规则**（`check_inclusion`）：按规则方向判定袋包含，**逐个结果列**模数据库的字符串相等
  （`MariaDBFold`、`MariaDBColumns`：服务器报告每一列的排序规则，用 `WEIGHT_STRING` 求键；`SQLiteFold`：
  `NOCASE`、`RTRIM`，取自列元数据）。只有在该相等意义下才包含的结果判为 `collation`，而不是违例。二进制
  浮点数先舍入到 12 位、再到 9 位有效数字后比较；整数和定点小数精确比较。
- **值规则**（`check_value`、`relation_holds`）：两个结果的行必须能建立一一对应，使对应行在被变异列之外
  一致、在该列上满足关系；检查器按其余列对行分组，并搜索二分图完美匹配（`_perfect_matching`，Kuhn 算法），
  这正是 `vmutate_sound` 对任意顺序结果的表述。在 `DISTINCT` 之下检查 VDistinct.v 的覆盖关系
  （`_check_cover`）。被变异列不是数值时判为 `incomparable`。
- `judge` 按记录的预期（`Up`、`Down`、`REL col N`、`Same`）分派。

各项容差及其代价列在 README 的 "What the checker tolerates" 表中：相对误差 1e-9（单精度时 1e-4）、最后一位
打印小数的一个单位、其余列的舍入等；每一项都是在出现误报之后加入的，每一项也都可能掩盖表中所述那一类缺陷。

### 6.6 run_on_db.py 执行一个查询文件

[bridge/run_on_db.py](../../bridge/run_on_db.py) 在目标上执行一个查询文件：`MySQLTarget`（一个 pymysql
连接；连接时检查服务器是否报告结果列的排序规则，见 `trusted_collations`，否则退回到数据库中最粗的排序规则，
TiDB 和 PolarDB-X 就是如此）或 `SQLiteTarget`（Python 自带的 SQLite，或经
[sqlite_exec.py](../../bridge/sqlite_exec.py) 加载的任意 SQLite 库）。对每条查询，它先做翻译验证，再执行各
变体，对已知的浮点和类型效应重新判定（`rejudge`、`printed_decimals`、`step_columns`、`arm_mix_verdict`），
并统计判定结果。结束时打印的计数器（`unsupported`、`TRANSLATION_MISMATCH`、`supported`、
`mutants_roundtrip_rejected`、`mutants_outside_model`、`mutant_failed`、`type_mismatch_skipped`、
`checked_ok`、`collation`、`incomparable`、`VIOLATIONS` 等）的含义见 [docs/USAGE.md](../USAGE.md) 第 10.1 节。
`--flip` 期望相反的关系（负对照）；`--out` 把违例写成 JSON lines。连接丢失时运行停止；执行失败的变体被跳过，
绝不当作空结果。

### 6.7 生成器、测试活动、约简、二分定位

| 文件 | 作用 |
| --- | --- |
| [gen_fragment.py](../../bridge/gen_fragment.py) | 在片段内为任意模式生成随机查询（`--value`、`--sqlite`、`--rich`、`--focus`、`--value-ext`、`--tidb`、`--no-set-all`、`--no-group-window`、`--mysql-seed`、`--sqlite-seed`） |
| [gen_sqlite_db.py](../../bridge/gen_sqlite_db.py)、[gen_mysql_db.py](../../bridge/gen_mysql_db.py) | 每个种子生成一个随机数据库（类型、NULL、重复值、排序规则、索引、`WITHOUT ROWID`、`ANALYZE`） |
| [campaign_sqlite.py](../../bridge/campaign_sqlite.py) | 在多个 SQLite 库上做差分测试活动；违例会在参考库上复查（`--latest`）；`--adaptive` 用基于覆盖特征的 UCB1 多臂老虎机（`Bandit`）为每个种子选择生成器设置 |
| [campaign_mysql.py](../../bridge/campaign_mysql.py)、[recheck_mysql.py](../../bridge/recheck_mysql.py) | 在 MySQL 协议的服务器上对随机数据库进行测试活动；对已记录的查询对重新判定，可选择去掉二级索引 |
| [confirm_sqlite.py](../../bridge/confirm_sqlite.py)、[sqlite_records.py](../../bridge/sqlite_records.py) | 从头复查已记录的 SQLite 查询对；记录格式 |
| [bisect_sqlite.py](../../bridge/bisect_sqlite.py)、[build_old_sqlite.sh](../../bridge/build_old_sqlite.sh) | 从 SQLite 的历史中构建，找出引入和修复每个查询对的提交；构建带列元数据的旧版本 |
| [reduce_sqlite.py](../../bridge/reduce_sqlite.py)、[reduce_mysql.py](../../bridge/reduce_mysql.py) | 约简一个查询对（查询、数据、索引）；每一步之后都重新运行已验证的变异器，所以约简后的查询对仍是引擎产生的，其定理依然适用 |
| [sqlite_exec.py](../../bridge/sqlite_exec.py) | 通过 ctypes 在任意 SQLite 共享库上执行 SQL |

## 7. 脚本

| 脚本 | 作用 |
| --- | --- |
| [setup_mariadb.sh](../../scripts/setup_mariadb.sh) | 若本地没有 MariaDB 在响应就启动一个，并从 `data/mariadb/` 加载示例数据库 `test` |
| [demo.sh](../../scripts/demo.sh) | 端到端：检查依赖、构建并检查证明（公理报告）、构建变异器、运行测试、测试 MariaDB/MySQL 或一个新的 SQLite 数据库；输出在 `out/` |
| [check_violations.py](../../scripts/check_violations.py) | 当一次运行出现基线之外的违例时失败（键：规则和两条查询的哈希，或一个具名签名） |
| [record_sqlite_pairs.py](../../scripts/record_sqlite_pairs.py)、[replay_reduced_sqlite.py](../../scripts/replay_reduced_sqlite.py) | 把新的 SQLite 查询对加入 `results/`（确认、二分、约简）；重放约简后的查询对（CI） |
| [triage_mysql.py](../../scripts/triage_mysql.py) | 服务器测试活动的分诊：重新判定、去索引、约简、按约简后查询的形状分组、按服务器系列提示已知问题 |
| [compare_campaign.py](../../scripts/compare_campaign.py) | 把重新运行的测试活动与 `results/server-campaigns.json` 中记录的查询对比较 |
| [recheck_recorded.py](../../scripts/recheck_recorded.py) | 重新判定已记录的 MariaDB 查询对：缺陷必须仍是违例，误报必须不再是违例 |
| [probe_collations.py](../../scripts/probe_collations.py)、[check_reduced_mysql.py](../../scripts/check_reduced_mysql.py) | 打印桥接层在服务器上读到的排序规则；检查约简后的脚本仍能复现违例 |

## 8. 数据与结果

- [data/mariadb/](../../data/mariadb/)：示例数据库（`schema.sql`、`indexes.sql`，由原生成器产生）和 MariaDB
  各问题的复现脚本；[data/mysql/](../../data/mysql/)、[data/tidb/](../../data/tidb/)、
  [data/polardbx/](../../data/polardbx/)、[data/oceanbase/](../../data/oceanbase/)：各服务器的复现脚本；
  [data/python-generator-queries.sql](../../data/python-generator-queries.sql)：原生成器的 870 条种子查询；
  [data/ci-baseline/](../../data/ci-baseline/)：CI 接受的已知违例。
- [results/sqlite-campaign.md](../../results/sqlite-campaign.md)：SQLite 测试活动（据其 "Campaigns at a
  glance" 表，共 64 个已确认的查询对，来自 5 个缺陷）；
  [results/sqlite-bisect.md](../../results/sqlite-bisect.md)、
  [results/sqlite-reduced.md](../../results/sqlite-reduced.md)、
  [results/sqlite-confirmed.md](../../results/sqlite-confirmed.md)、它们背后的 JSON lines 文件，以及
  [results/sqlite-repro/](../../results/sqlite-repro/)（每个查询对一个自包含脚本）。
- [results/mariadb-campaign.md](../../results/mariadb-campaign.md) 和
  [mariadb-campaign.jsonl](../../results/mariadb-campaign.jsonl)：在随机数据库上进行的 MariaDB 测试活动
  （据 README 共 207 个查询对）；[server-campaigns.json](../../results/server-campaigns.json)：其他服务器上
  测试活动的查询对。

## 9. 测试与持续集成

- `make test`（[Makefile](../../Makefile)）构建变异器，运行 `check-abstract`、`lint`（对 `bridge/*.py` 和
  `scripts/*.py` 运行 pyflakes，未安装 pyflakes 时跳过）以及
  [bridge/test_bridge.py](../../bridge/test_bridge.py)。后者不需要数据库：包括每条规则的 SQL → 变体 → SQL
  用例、各种编码、拒绝情形、往返检查必须捕获的人为注入的打印器错误，以及检查器；最后输出 `N failures`，
  `N` 不为 0 即失败。
- [bridge/test_mysql.py](../../bridge/test_mysql.py) 需要一个 MySQL 协议的服务器（复合查询的排序规则、
  解码、分组）；CI 在 MariaDB 和 MySQL 上运行它。
- [.github/workflows/ci.yml](../../.github/workflows/ci.yml) 在推送到 `main`、pull request 以及手动触发时
  运行。作业：`coq-8-18`（Ubuntu 的 Coq 8.18，`make && make cli`、旧版 SQLite、`make test`、从源码构建的
  SQLite 3.54.1 作为参考、重放约简后的 SQLite 查询对、SQLite 演示以及一次对照基线检查的小规模测试活动、
  一次约简冒烟测试）；`rocq-9`（来自 opam 的 Rocq 9，同样的构建与测试）；`mariadb`（MariaDB 10.11：对照
  基线的演示、复现脚本、已记录查询对的复查、两次约简）；`mysql`（MySQL 8.4：每类 300 条查询的演示、复现
  脚本、基线、一次测试活动）；`candidates-newer-servers`（MariaDB 11、11.4、MySQL 9：复现脚本和一次测试
  活动）；`tidb`（TiDB v8.5.3：排序规则探测、问题 016 和 019、一次测试活动）。
- [campaign.yml](../../.github/workflows/campaign.yml) 和 [sql.yml](../../.github/workflows/sql.yml) 需手动
  启动：在任意服务器镜像上进行测试活动，或在任意镜像上运行 `data/` 中的一个脚本。
- [AGENTS.md](../../AGENTS.md)：每个发布的提交都必须通过远程 CI。

## 10. 构建与运行

依赖（README "Build and test"）：Coq/Rocq 8.18 或更新版本，带 ocamlfind 的 OCaml，装有 `sqlglot` 的
Python 3（测试过 26.33 到 30.33；`requirements.txt` 固定为 30.33.0），连接服务器还需 `pymysql`。

```bash
make            # 检查全部证明并抽取 extracted/valscope_core.ml
make cli        # 构建带抽象规则类型的 cli/valscope_mutate
make test       # check-abstract、lint、bridge/test_bridge.py
./cli/valscope_mutate --rules
python3 bridge/sql_bridge.py "SELECT t.a FROM t WHERE NOT EXISTS (SELECT u.x FROM u WHERE u.x < t.a)"
echo "(Proj ((EAtom 0)) (Where (Cmp gt (EAtom 1) (Int 5)) (T 0 1)))" | ./cli/valscope_mutate
scripts/demo.sh sqlite                                  # 全流程，不需要服务器
scripts/setup_mariadb.sh && scripts/demo.sh mariadb     # 使用本地 MariaDB
python3 bridge/gen_fragment.py 400 7 > queries.sql
python3 bridge/run_on_db.py queries.sql --port 3306 --user root --password ... --database test
python3 bridge/run_on_db.py queries.sql --flip ...      # 负对照：必须报告违例
```

其余内容（其他服务器、SQLite 文件、旧版 SQLite、测试活动、约简、二分定位、计数器的解读、添加规则）都在
[docs/USAGE.md](../USAGE.md) 中。添加一条规则分三步：一个根部改写、它的定理，以及
[Registry.v](../../theories/Registry.v) 中的一行（`mk_prule` / `mk_qrule` / `mk_vrule`）；
[ExtraRules.v](../../theories/ExtraRules.v) 是示例。只适用于某种方言的规则按 [Within.v](../../theories/Within.v)
的方式经由 `mutate_within` 接入。

## 11. issues 目录 未解决的问题与服务器缺陷

仓库没有启用 issue 跟踪；[issues/](../../issues/) 目录存放相关文档。

- [001-mutation-soundness-audit.md](../../issues/001-mutation-soundness-audit.md)：对原 Python 变异器的审计
  （值语义变异器在修复前于 MariaDB 10.11.14 上报告 97 个问题；抽查的每个报告都是误报），以及促成这次重新
  实现的八个设计问题。
- [004-open-problems.md](../../issues/004-open-problems.md)：已知但未解决的问题，分为几组：Python 版本（A）；
  Rocq 版本的 SQL 覆盖（B1）、模型与真实服务器之间的差距（B2：复合查询的排序规则、逐字符的 `LIKE`、近似数、
  SQLite 的类型系统、实数公理）、可信部分（B3）和工具（B4）；真实服务器上的测试（C）以及环境（D）。
- 候选服务器缺陷，均未向上游报告（README "Results on MariaDB and MySQL"）：

| 服务器 | 问题 |
| --- | --- |
| MariaDB | [003](../../issues/003-mariadb-having-count-in-subquery.md)、[005](../../issues/005-mariadb-bit-min-max-text.md)、[006](../../issues/006-mariadb-bit-subquery-loose-scan.md)、[009](../../issues/009-mariadb-distinct-avg-last-group.md)、[010](../../issues/010-mariadb-window-distinct-aggregate-having.md)、[011](../../issues/011-mariadb-double-md-group-by.md)、[012](../../issues/012-mariadb-in-date-index-null.md)、[013](../../issues/013-mariadb-decimal-negative-zero-group.md)、[014](../../issues/014-mariadb-subquery-cache-collation.md) |
| MySQL | [008](../../issues/008-mysql-intersect-not-null-outer-join.md)、[015](../../issues/015-mysql-left-join-semijoin-antijoin.md)，以及 [025](../../issues/025-mysql-double-bang-is-one-not.md) 到 [032](../../issues/032-mysql-left-join-on-empty-in-subquery.md)（在 MySQL 8.4.13 上由对 SQLMRLab 桥接层检查器的审计发现） |
| TiDB | [016](../../issues/016-tidb-null-aware-antijoin-left-cond.md)、[017](../../issues/017-tidb-tidb-rowid-distinct-or.md)（是报错，不是错误结果）、[018](../../issues/018-tidb-union-decimal-double-rounding.md)、[019](../../issues/019-tidb-nested-intersect-date-null.md) |
| PolarDB-X | [020](../../issues/020-polardbx-setop-global-aggregate-having-false.md)、[021](../../issues/021-polardbx-correlated-in-distinct-derived-null.md)、[022](../../issues/022-polardbx-setop-distinct-left-join-where-lost.md)、[024](../../issues/024-polardbx-right-union-operand-parentheses.md) |
| OceanBase | [023](../../issues/023-oceanbase-sum-minus-constant-count-distinct.md) |
| 不计入 | [002](../../issues/002-mariadb-enum-max-having.md)（可能是有意为之）、[007](../../issues/007-sqlite-compound-collation.md)（SQLite，也许是有意为之） |

SQLite 的发现没有单独的 issue 文件：它们就是 [results/sqlite-campaign.md](../../results/sqlite-campaign.md)
中的 64 个查询对和 5 个缺陷，每个都已二分定位到引入和修复它的提交。

## 12. 可信基

依据 README（"Trusted base and caveats"）和 [issues/004](../../issues/004-open-problems.md) 的 B3：

- **已验证**：规则、引擎和注册表，相对于 [Semantics.v](../../theories/Semantics.v) 的模型，对每个合法世界成立。
- **可信但未验证**：Rocq 的内核与抽取；[cli/main.ml](../../cli/main.ml)；桥接层与 sqlglot（往返检查能捕获打印
  错误，但两侧用的是同一个解析器）；检查器及其容差；单调函数列表；"被测 DBMS 的行为是一个合法世界"这一断言
  （排序规则定律的检查是静态的，敏感函数列表由人工维护）。
- **模型之外**：近似算术、错误与溢出、依赖执行计划的行为（如按 DOUBLE 值分组）、在 `LIKE` / `REGEXP` 中带
  缩约或扩展的排序规则。

## 13. 现状与后续变化

本版本描述 `67b5482`，其代码与 `c575961` 相同；文中关于 SQLMRLab 的说法以 SQLMRLab `3167ef9` 为准。
已知会变化的内容如下，后续更新可按此清单进行：

- **SQLMRLab 对 ValScope 的使用：已完成**（SQLMRLab 第 9 阶段第 2 部分，其 pull request #48）。
  SQLMRLab 不再构建 [cli/main.ml](../../cli/main.ml) 的命令行变异器，也不再运行桥接层和测试活动。它唯一的
  变异器是它自己对 ValScope 引擎与注册表（连同它证明的规则）的抽取，外加它自己的 SQL 文本前端，名为
  `valscope_mutate`（见第 [1](#1-valscope-是什么) 节）。ValScope 本身并没有为此改动：`cli/`、`bridge/`
  和测试活动仍是 ValScope 自己的工具。是否需要一个把自然形式的 SQL 改写成规范文本的脚本，SQLMRLab
  尚未决定；ValScope 的桥接层可以作为它的起点。
- **整数除法与取余。** `EDiv`、`EMod` 以及世界字段 `vdiv`、`vmod` 及其定律是为 SQLMRLab 的 SQL 文本前端
  加入的（`25ff5d2`），该前端用它们表示查询文本中的 `DIV` 和 `MOD`；CLI 能读写 `(Div a b)`、`(Mod a b)`。
  没有任何 ValScope 规则或桥接层代码用到它们。
- **SQLMRLab 中被所有者暂停的工作**，一旦进入 ValScope，每项都会给 [Syntax.v](../../theories/Syntax.v) 增加
  构造子、给 [Semantics.v](../../theories/Semantics.v) 增加字段或定律：`IN (...)` 列表和 `BETWEEN`、文本路径上的
  `LIKE`、`CASE` / `COALESCE`、标量子查询、函数、定点小数、日期、窗口、更多方言。
- [issues/004](../../issues/004-open-problems.md) 中的**未解决问题**：经过多个派生表或连接的值变异；在世界中
  按运算表示排序规则，取代对复合查询的语法检查；PostgreSQL 目标；向上游报告候选缺陷。

这些工作落地后，需要更新的是第 [1](#1-valscope-是什么)、[4.4](#44-syntaxv-项)、[4.5](#45-semanticsv-世界与查询的含义)、
[5](#5-命令行变异器-cli)、[6.1](#61-sql_bridgepy-从-sql-到项) 和
[11](#11-issues-目录-未解决的问题与服务器缺陷) 节。
