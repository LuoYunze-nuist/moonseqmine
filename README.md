# MoonSeqMine

MoonSeqMine 是用 MoonBit 实现的频繁序列挖掘基础库。输入是**多条有序项集序列**，输出是达到序列支持度阈值的模式及支持数。一个记录即使有多种嵌入也只计一次；同一项集中的标签表示同时出现，项集之间表示先后顺序。

行为分析系统可发现跨会话的常见路径，服务分析工具可发现请求内事件批次的重复次序，符号序列工具可发现跨记录重复的有序符号。项目提供可复用 API，不绑定某个网站、日志厂商或生物数据来源。示例均为合成数据。

## 安装与快速开始

下面的 wasm-gc 测试只需 MoonBit 工具链，主基线为 `moonc v1.0.0-rc3+59b6157b9`。已有模块可从第 2 步开始；如果只想运行仓库中的示例，直接看[三个可运行场景](#三个可运行场景)。

**1. 建立空模块。** 在空目录中新建 `moon.mod`：

```
name = "demo/seqmine"
version = "0.1.0"
```

**2. 安装依赖。** 在 `moon.mod` 所在目录运行：

```sh
moon add LuoYunze-nuist/moonseqmine@0.3.4
```

**3. 只给白盒测试导入库。** 在同一目录新建 `moon.pkg`，写入以下内容。已有包请将依赖合并到对应的导入块：

```text
import {
  "LuoYunze-nuist/moonseqmine" @seq,
} for "wbtest"
```

**4. 验证结果。** 在同一目录新建 `quickstart_wbtest.mbt`：

```moonbit
test "ordered itemsets" {
  let db = @seq.database([[[1, 2], [3]], [[1], [3]], [[2], [3]], []])
  let found = @seq.mine(db, @seq.options(2, max_items=3))
  let p = @seq.pattern([[1], [3]])
  assert_eq(@seq.supporting_ids(db, p), [0, 1])
  assert_true(found.any(fn(record) { record.pattern == p && record.support == 2 }))
}
```

```sh
moon test . --target wasm-gc --deny-warn
```

空模块应通过 1 个测试。模式 `1 → 3` 命中第 0、1 条记录，支持数为 2。空序列计入数据库大小；`[[1,2],[3]]` 与 `[[1],[2],[3]]` 不等价。

**在业务代码中使用：** 当普通 `.mbt` 文件也调用 `@seq` 时，去掉 `moon.pkg` 中的 `for "wbtest"`，改用普通导入。已有普通导入的包无需重复导入。反之，如果只有白盒测试使用该库，保留 `for "wbtest"`，否则严格检查会报未使用的包。

从 0.2.1 升级时，原有流式解析、独立编码和按支持数判断闭合的入口仍可使用。0.3.0 新增 `parse_spmf_lines`、`encode_labeled_sequences_with_dictionary`、`closed_patterns_by_ids` 和规则的 `max_steps` 参数。

## 核心 API 与约束

- `database`、`pattern` 深拷贝输入并将各项集排序去重，拒绝负 ID、空项集和空模式。空数据库/空序列有效。挖掘、匹配等可能报错的入口会重验手工构造的值。`item_count` 和 `pattern_key` 只读取存储结构，不排序、去重或验证。请先用 `pattern` 构造，或调用 `validate_pattern` 检查手工值；例如 `[[2,1,2]]` 经构造后键为 `1,2`、项数为 2。
- `mine(db, options(count, ...), constraints=...)` 同时执行项集内 I-extension 与后继项集 S-extension。`mine_with_stats` 还返回投影扫描次数、累计生成状态数、输出模式数。
- `top_k(db, k, max_items=..., max_states=..., max_steps=...)` 返回最多 `k` 个模式，按支持度降序排列。同分时先按 `pattern_key` 长度升序，再按字典序排列，例如 `2`、`10`、`1,2`、`1;2`。先排单项，再跳过不可能超过当前第 K 名的扩展。`k` 必须为正，不接受 `max_gap`/`max_span`。达到 `max_items` 正常停止扩展，超过状态或扫描步数预算则抛出 `Resource`。
- `options` 默认 `max_items=8`、`max_patterns=10000`、`max_states=1000000`、`max_steps=10000000`。`max_items` 限定所声明的模式族，合法范围 1..64；其他三个预算一旦用尽就抛出 `Resource`，不会返回伪装成完整结果的截断数组。`min_support` 必须为正整数，超过数据库大小返回空结果。
- `constraints(max_gap=0)` 表示相邻匹配项集之间不能跳过项集；`max_span=2` 表示末位置减首位置最多为 2。均为零基项集位置，非时间秒数。I-extension 不增加位置差。未指定的约束不限制。
- `support` / `supporting_ids` 返回每记录一次的支持及零基序列 ID；`witnesses` 枚举完整嵌入；`verify_witness` 验证外部保存的证据。证据数量/工作超限报错，不静默截断。只有递归枚举 `witnesses` 限制为最多 64 个项集；`verify_witness` 逐项核验，不受此限制。逆向界限扫描和前向枚举都计入 `max_steps`。
- `support_index` 对数据库建隔离快照及倒排候选表；`query_ids`、`query_support` 仍做精确顺序与位置约束匹配。原数组的后续修改不影响索引。
- `closed_patterns` / `maximal_patterns` **只相对于所传入的有界模式族**定义。传入不完整列表或 `max_items` 较小，不能据此宣称在无限模式空间中全局闭合/极大。重复模式支持冲突会报错。`closed_patterns` 直接比较传入的支持数，不校验记录集合。例：两条记录 `1→2→3` 和 `1→3`，要求相邻时，长短模式各命中一条，但命中对象不同。若要保留这种差别，使用 `closed_patterns_by_ids(db, patterns, constraints=...)`，它逐模式重验支持数，仅在严格超模式覆盖相同记录时移除短模式。`max_steps` 按每次索引查询单独计。
- `compare_cohorts` 给出两组支持率、差值和可选比值；空群组支持率定义为 0，背景率为 0 时比值为 `None`。
- `sequential_rules` 只在完整项集边界拆分前缀/后缀，非空数据库重新核对无约束支持，计算 confidence 和 lift；空库在输入结构校验后返回空数组。可传 `max_steps`（默认 10000000），完整模式、前缀和后缀的每次支持查询分别计步。它不接受位置约束语义，不推断因果或显著性。
- `select_sequences` / `partition_database` 保留来源序列 ID，拒绝重复加权；`relative_min_support(N,a,b)` 用 Int64 精确计算 `ceil(N*a/b)`；空库返回 0，需要调用方先处理再传给 `options`。`summarize_database` 区分记录支持与事件出现次数。

完整公共接口见 [`src/pkg.generated.mbti`](src/pkg.generated.mbti)，实现约束见 [架构说明](docs/architecture.md)。所有错误统一为 `MiningError` 的 `Invalid`、`Parse` 或 `Resource`。

## 数据交换

`parse_database_json` / `format_database_json` 使用三层整数数组，模式 JSON 为两层数组；拒绝浮点、指数、负数、溢出、尾逗号和错误层级，避免 Double 转换损失。构造过程规范化各项集，不改变序列顺序。

`parse_spmf` / `format_spmf` 支持正整数项、`-1` 项集结束、`-2` 序列结束，以及以 `#`、`%`、`@` 开头的注释行。`parse_spmf` 是令牌流，允许跨行或同一行多条记录。若数据源约定每行一个请求，应改用 `parse_spmf_lines`：忽略空行及整行注释，逐行检查 `-2`，拒绝跨行拼接或同行多条。两种模式都拒绝文件末尾截断、0、未知负数及溢出。整数模型允许 ID 0，而 SPMF 子格式不允许；不隐式改写 ID，标签字典用户应选择 JSON 或显式采用正整数映射。

`encode_labeled_sequences` 按首次出现顺序分配从 0 开始的 ID，返回数据库和私有存储的 `LabelDictionary`；`intern_label`、`label_of`、`decode_labeled_sequences` 支持复用。字符串严格保留大小写和 Unicode，不自动归一化。应保存配套字典，不能混用不同字典解释同一 ID。数字数据库本身不带字典标识；Top-K 并列顺序只对固定的 ID 映射稳定。分批导入时复用同一字典，或先统一编码再用 `partition_database` 分组。复用字典时，非法批次不会占用新 ID。

```moonbit
test "shared labels across cohorts" {
  let (fg, dict) = @seq.encode_labeled_sequences([[["login"], ["pay"]]])
  let bg = @seq.encode_labeled_sequences_with_dictionary([[["pay"], ["login"]]], dict)
  let p = @seq.pattern([[0], [1]])
  let c = @seq.compare_cohorts(fg, bg, [p])[0]
  assert_eq((c.foreground_support, c.background_support), (1, 0))
}
```

## 三个可运行场景

在仓库根目录执行：

```sh
moon run src/examples/journeys --target wasm-gc --deny-warn
moon run src/examples/services --target wasm-gc --deny-warn
moon run src/examples/symbols --target wasm-gc --deny-warn
```

1. **行为路径**：四条客户行为序列，经标签编码、`top_k` 排行及 `supporting_ids` 核对，输出 `browse -> cart : 3/4` 等带支持数的路径。
2. **服务事件**：按行读取 SPMF 格式的请求记录。示例先打印满足邻接约束的模式总数（6）和 `1 → 2 → 4` 的完整嵌入数（2），再以 SPMF 格式打印输入记录。示例还通过断言验证该模式命中 2 条成功请求、0 条重试请求。
3. **符号序列**：对三条合成记录进行挖掘，先打印频繁模式数（9）、规则数（6）和 `A → G` 在前景组的支持数（2），再逐条列出极大模式及其支持数：`C -> G : 2` 和 `A -> G -> T : 2`。这是离散序列挖掘，不是基因比对。

也可在快速开始测试的 `db` 定义之后加入以下 Top-K 排行代码：

```moonbit
let ranked = @seq.top_k(db, 4, max_items=3)
for record in ranked {
  println("\{ @seq.pattern_key(record.pattern) }: \{ record.support }")
}
```

## 检查与测试

发布基线为 `moonc v1.0.0-rc3+59b6157b9`（`moon` / `moonrun 0.1.20261218`），CI 保留 `moonc v1.0.0-rc2+ca74ebe6d`（`moon` / `moonrun 0.1.20261207`）兼容矩阵。库原有的兼容下限为 `moonc 0.10.20`，历史上另用 `moonc 0.10.22+124d61d05` 做过回归，不代表逐版实测。JS 运行需要 Node.js，native 需要 C 编译器。

在干净的仓库根目录执行以下命令。`check_quickstart.py` 在临时空模块中用当前源码验证上述示例，不下载已发布的库。RC3 用 `moon info` 重新生成库和三个示例的接口文件，再检查是否有差异。若做 RC2 兼容检查，第一条改为 `python scripts/check_toolchain.py --rc2`，跳过 `moon info` 和 `git diff`（两版生成的文件头不同）。

```sh
python scripts/check_toolchain.py
python scripts/check_quickstart.py
moon info
git diff --exit-code -- ':(glob)src/**/pkg.generated.mbti'
moon fmt --check
moon check --deny-warn --target wasm-gc
moon build --deny-warn --target wasm-gc
moon test --deny-warn --target wasm-gc
```

将目标改为 `wasm`、`js`、`native` 可重复其他后端检查、构建及测试。CI 为四个目标配置了这些步骤和三个示例；native 实际运行结果须核对相应提交的 Ubuntu CI，不能由其他后端推断。

当前 210 个测试包括 864 组独立源序列位置/项子集穷举对照、Top-K 同分剪枝与多位 ID 排序回归，以及 128 个 Python PrefixSpan 标量序列差分用例。Top-K 在小型数据库上逐个 `k` 与独立穷举结果比较；另用一个含 `0..23` 的项集验证默认参数下第一名为单项 `0`，支持数为 1。生成的测试向量不计入生产行数。可重建参考向量：

```sh
python -m pip install -r scripts/reference-requirements.txt
python scripts/reference_vectors.py --check
moon test --deny-warn
```

发布验证和文件清单见 [验收说明](docs/competition/acceptance.md)；选题边界见 [有界查重报告](docs/competition/duplicate-check.md)。本地测试、CI 和发布验证分别记录，不把工程验收称为组委会通过。

## 已知限制

频繁模式数可能指数增长；这是有明确预算的内存型实现，不承诺 Spark 性能、分布式、GPU 或无限大数据库。工作计数度量投影扫描/匹配步骤，不是 CPU 指令或总耗时，输入校验、倒排候选交集、输出排序不计入该计数；上限不能代替进程级内存/时间隔离。公开数组是可变值，调用期间不得并发修改输入。所有闭合/极大判断限于输入模式族，规则限于无约束描述统计；Top-K 只提供无位置约束排行，不是 BIDE+ 闭合模式挖掘或分布式 Spark runtime。

不提供实时 CEP、水位线、Petri-net 流程发现、无序 FCA 引擎、序列比对或统计显著性认证。

## 许可证与来源

采用 [MIT](LICENSE)。算法参考 Apache Spark PrefixSpan，标量差分参考 PrefixSpan-py 0.5.2；生产代码以 MoonBit 独立实现，不嵌入上游引擎，不声称完整移植。版权、许可和参考边界见 [THIRD_PARTY.md](THIRD_PARTY.md)，AI 辅助范围见 [AI_USAGE.md](AI_USAGE.md)。私人中文申报材料仅在本地仓库外保存。
