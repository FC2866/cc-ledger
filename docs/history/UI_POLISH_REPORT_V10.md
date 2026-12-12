# 报告 V10 —— 备份与导入批（备份白名单补齐 / 预算两表进备份 / CSV 导入）

> 基线：`0.2.2+12`。本批前 `lib` 140 文件 36,190 行 / `test` 92 文件 24,162 行 / 995 用例 / 51 张截图；
> 本批后 `lib` 143 文件 37,629 行 / `test` 96 文件 25,145 行 / 1043 用例 / 54 张截图。
> 数据库仍是 v7（本批不加表、不加列），但备份的**表清单与列清单**变了 —— 这才是这一批的重点。

这一批回答的是另一个问题：**账本离开这台手机之后，还是不是同一本账。**

V9 做的是「回头看」，V10 做的是「搬走再搬回来」。它看起来最不像功能，实际上风险最高：
备份是用户唯一一次愿意把全部数据交出去的时刻，导出时少一列、导入时多一个默认值，
用户不会立刻发现，等到三个月后想回滚才发现负债账户变成了资产 —— 那时候已经晚了。
所以这一批的验收标准不是「能导出能导入」，而是**导出再导入之后，每一列都还在原位**。

---

## 一、总览

| 文件 | 改动 | 行数 |
| --- | --- | --- |
| `lib/core/backup/backup_data_engine.dart` | `tableOrder` 四表 → 六表（补 `budget_months` / `category_budgets`）；`_columns` 白名单补 `accounts.kind` / `accounts.subtype` / `accounts.credit_limit_cents` / `categories.is_archived` / `projects` 三列 | 539（净 +10） |
| `lib/core/export/csv_importer.dart` | 新建：纯函数 CSV 解析器。手写 RFC 4180 状态机 + 表头别名映射 + 逐字段清洗，坏行进 `issues` 不抛异常 | +354 |
| `lib/core/export/csv_import_service.dart` | 新建：预检（`plan`）与执行（`execute`）两段。名字→id 映射、分类同向校验、730 天指纹判重、缺分类补建 | +369 |
| `lib/features/settings/presentation/csv_import_screen.dart` | 新建：导入页。两个入口（粘贴 / 从导出目录选）、预检卡、坏行列表、执行按钮 | +482 |
| `lib/shared/utils/export_helper.dart` | 加 `listCsvFiles()` 与 `targetDirectory()`（按目录扫，不引 file_picker） | 59（净 +24） |
| `lib/app/providers.dart` | `csvImportServiceProvider` | 208（净 +8） |
| `lib/features/settings/presentation/ledger_settings_screen.dart` | 「整理」组加「导入 CSV」入口（在「数据管理」与「操作日志」之间） | 246（净 +9） |
| `test/core/backup_round_trip_test.dart` | 新建：往返一致性 16 例 | +378 |
| `test/core/csv_importer_test.dart` | 新建：解析器 15 例 | +180 |
| `test/core/csv_import_service_test.dart` | 新建：预检与执行 11 例 | +247 |
| `test/features/settings/csv_import_screen_test.dart` | 新建：导入页 Widget 6 例 | +170 |
| `test/release_integrity_test.dart` | 备份契约从四表改六表 | 827（净 +6） |
| `tools/ui_shots/capture_test.dart` | `pasteCsv` helper + 3 个用例（48 / 49 / 50） | 1080（净 +92） |

净增：`lib` +1,439 行、`test` +1,063 行，合计约 2,500 行（另截图脚本约 92 行）。

---

## 二、备份：白名单是账本的边界

### 2.1 三处既存缺陷，都在同一个地方

备份引擎的 `_sanitizeRow` 按一张白名单裁剪每一行 —— 白名单里没有的列，导出时被丢掉，
导入时交给 DDL 的 DEFAULT 补。这个设计本身是对的（它挡掉了 schema 演化带来的未知列），
但它有个致命的前提：**白名单必须和 DDL 同步维护**。漏一列的后果不是报错，是静默降级。

V9 之前漏了三处，全都是静默的：

| 表 | 漏的列 | 后果 |
| --- | --- | --- |
| `accounts` | `kind`（v3 就有） | 负债账户导出再导入，`kind` 落回 DEFAULT `'asset'` —— **信用卡变储蓄卡，净值凭空多出一笔** |
| `categories` | `is_archived`（v2 就有） | 归档的分类全部复活，记账下拉里突然多出十几个不用的分类 |
| `projects` | `budget_cents` / `profit_target_cents` / `break_even_basis`（v3 就有） | 项目预算与回本口径全部归零，看板从「已回本」变回「还没开始」 |

三条都不是崩溃，都是「看起来正常但数不对」。这类缺陷最贵 —— 用户不会报 bug，只会觉得这个 App 算不准。
V9 修了这三处，V10 把它们写进测试：**白名单必须和 DDL 逐列对齐**，由 `release_integrity_test` 守。

### 2.2 为什么这一批把两张预算表也带进备份

`tableOrder` 原来只有四张表：`accounts` / `categories` / `projects` / `transactions`。
预算的两张表（`budget_months` / `category_budgets`）是 v6 加的，加的时候没进备份 —— 当时的判断是
「预算是从流水算出来的，恢复流水之后重设一遍就行」。这个判断错了：

- 预算是**用户自己做的决定**，不是能从流水重算的派生量。流水只告诉你花了多少，
  不告诉你「这个月打算只花 3000」。后者只存在于用户脑子里和这张表里。
- 恢复之后重设一遍，意味着用户换机时要凭记忆把 12 个月的额度重新填一遍。没人会填。
- 两张表都是纯标量（月份 + 整数分），没有外键指向流水，加进备份不需要考虑顺序问题。

所以 `tableOrder` 变成六表，插入按此序、删除反序（`PRAGMA foreign_keys = ON` 下不能先删父表）。
`release_integrity_test` 里那条契约同步改成六表，注释写明理由。

### 2.3 往返一致性的 16 条断言

`test/core/backup_round_trip_test.dart` 不测「能不能导入」，测的是「导入之后是不是同一本账」：

| 组 | 断言 |
| --- | --- |
| 账户性质 | 负债账户往返后 `kind` 仍是 `liability`；净值正负号不变；子类型与信用额度都在 |
| 归档状态 | 归档的分类往返后仍是归档；归档账户仍是停用；`is_active` 不翻转 |
| 项目口径 | `budget_cents` / `profit_target_cents` / `break_even_basis` 三列原样；三种口径各自往返 |
| 预算两表 | 月度总额度与分类上限都回来；金额是整数分，不是 3000.0 |
| 旧备份降级 | 缺 `subtype` / `credit_limit_cents` / `is_archived` 的旧 JSON 能导入，缺列落 DEFAULT 而不是报错 |
| 版本护栏 | 来自更高 schema 版本的备份被拒（提示先升级 App），不是硬导 |

「旧备份降级」这一组是这一批最该有的测试。schema 只会往前走，但用户手上的备份文件是历史的 ——
一个 v6 时代导出的 JSON 今天必须还能导入，缺的列由 DDL 的 DEFAULT 补，而不是抛异常。

---

## 三、CSV 导入：把单向的路修成双向

### 3.1 为什么是 CSV，而不是文件选择器

导出（`CsvExporter`）早就在了，但一直是单向的：能导出，导不回来。那些文件对 App 来说
只是躺在文件夹里的附件 —— 用户拿 Excel 改了一版，没有任何办法把它读回来。

第一反应是加 `file_picker`。没加，两个原因：

1. 加一个插件只为了「选一个文件」，代价是整个 Android/iOS 构建链多一个原生依赖，
   而它带来的能力（系统文件选择器）在这个场景里并不比「粘贴」强多少。
2. 国产 ROM 上 `getDatabasesPath()` 出来的目录在部分机型被系统藏起来，
   文件选择器根本导航不到那儿 —— 用户会以为「导出的文件丢了」。

所以走两条路，都不需要新依赖：**粘贴剪贴板**（用户从 Excel / 微信 / 备忘录里复制），
**从导出目录挑**（直接扫 App 自己写出去的那个目录，列出来给用户点）。

### 3.2 三段式：解析 / 预检 / 执行

```
CsvImporter.parse(text)         纯函数，不碰数据库
        ↓  CsvParseResult{rows, issues}
CsvImportService.plan(text)     读三个 DAO 建名字→id 映射，判重，出预检
        ↓  CsvImportPlan{items, issues, pendingCategories, duplicates}
CsvImportService.execute(plan)  建缺的分类，逐条 insertTransaction
        ↓  CsvImportResult{imported, createdCategories, failed}
```

分成三段不是为了好看，是因为**每一段的失败方式不一样**：

- 解析失败是「这行字我读不懂」—— 纯字符串问题，可以逐行报，不影响别的行。
- 预检失败是「读懂了，但库里没有这个东西」—— 账户名对不上、分类方向反了。这类必须在写之前全部告诉用户，
  因为写进去之后再回滚，比不写更麻烦。
- 执行失败是「写的时候数据库拒绝了」—— 极少数（约束冲突），但必须单独记，不能整批回滚，
  否则用户改好一行重试，前面成功的全白做。

### 3.3 认表头，不认列序

`headerAliases` 是十一组别名：`日期` / `date` / `交易日期` 都认，`金额(元)` / `金额（元）` / `amount` 都认。
**按表头定位列，不按位置** —— 用户在 Excel 里插一列、调一下顺序，文件就不该整个作废。

只有三列是必需的：`日期` / `金额` / `类型`。缺任意一列整份拒收，并明说缺哪几列 ——
因为这三列缺了，剩下的信息凑不出一笔账。其余列缺了就按默认走（未分类 / 无归属 / 无标签）。

### 3.4 手写 RFC 4180，因为 Excel 不老实

Dart 没有内置 CSV 解析器，`String.split(',')` 在第一个带逗号的备注上就崩了。
`_splitRecords` 是一个手写状态机，认四件事：

- 引号内的逗号不切列（`"午饭,加个蛋"` 是一格）
- 引号内的换行留格（备注里换行，不是新记录）
- `""` 还原成一个 `"`（Excel 的转义方式）
- CRLF 与 LF 都认，开头有 BOM 也认（Windows 版 Excel 导出的都带 BOM）

### 3.5 日期为什么必须回读校验

`DateTime(2026, 2, 31)` 不报错，它安静地给你 `2026-03-03`。所以 `_parseDate` 拼完之后
把 `year` / `month` / `day` 回读一遍，对不上就判坏行。不这么做的话，用户在 Excel 里
把日期写成 `2026-02-31`，导进来会变成 3 月 3 日的一笔账 —— 数字对，日期错，最难查。

时间按**本地时区**拼（`DateTime(y, m, d, h, min)`），不是 UTC。导出时写的是本地时间，
导入时必须按本地时间读回来，否则每笔账都会偏 8 小时，跨零点的那几笔直接落到前一天。

### 3.6 判重为什么按分钟，不按秒

指纹是 `dateMs ~/ 60000 | amountCents | type | accountId | note`。除以 60000 是因为
CSV 里的时间列只有分钟（`08:15`），而库里的 `date` 是毫秒时间戳。不按分钟归一的话，
同一笔账导出再导入会被判成两笔，因为库里存的是 `08:15:00.000`，导入的是 `08:15` 拼出来的另一个值。

指纹只看最近 730 天。再往前的重复不管 —— 两年前同一天同一账户同一金额同一备注的两笔账，
是真的可能存在的（比如每年同一天交同一笔学费），硬判重会吃掉真账。

### 3.7 同名分类不同向不能直接挂

分类表里 `name` 不唯一 —— 「报销」可以既是收入分类又是支出分类。所以预检时除了按名字找，
还要比 `type`。对不上就按未分类导入并报一行：

> 分类「报销」是收入分类，和这一行的类型对不上，按未分类导入

这比「静默挂到同名的另一个分类上」好 —— 后者会让用户在复盘时发现支出被算进了收入分类，
而且完全不知道为什么。

---

## 四、逐项

### 4.1 备份白名单与往返测试

- `tableOrder` 六表；`_columns` 四张核心表逐列对齐 DDL（`release_integrity_test` 守着）。
- `operation_logs` **刻意不进备份**：日志记的是「这台手机上的操作」，跟着账本走到另一台机器上，
  那些「谁在什么时候改了什么」就变成了别人的历史。
- 16 条往返断言覆盖账户性质 / 归档 / 项目口径 / 预算两表 / 旧备份降级 / 版本护栏。

### 4.2 CSV 导入

- 解析器 354 行，零数据库依赖，可以单独测（15 例）。
- 服务 369 行，`plan` 只读不写，`execute` 才写；预检卡上的每个数字都来自 `plan`。
- 页面 482 行，两个入口 + 预检卡 + 坏行列表；执行后 bump 账本版本号，首页与统计一起重建。
- 设置页「整理」组：`数据管理` → `导入 CSV` → `操作日志`，三个入口的语义是「看有多少 / 往里灌 / 事后查」。

---

## 五、踩坑

### 5.1 `AppTheme.hairlineBorder` 返回的是 `BorderSide`，不是 `Border`

赋给 `BoxDecoration.border` 直接报 `The argument type 'BorderSide' can't be assigned to the parameter type 'BoxBorder?'`。
要包一层 `Border.fromBorderSide(...)`。同类坑在 V9 也踩过一次（当时的写法是 `Border.all`）。

### 5.2 `AccountDao.insert` 返回 `int`，不是模型

测试里想拿到刚插入的账户 id，得先 `AccountModel.create(...)` 自己造一个带 id 的模型再 insert。
`CategoryDao.insert` 同理；改分类要走 `CategoryDao.update(CategoryModel)`。

### 5.3 净值断言不能写死

第一版写 `expect(before.liabilityCents, 120000)`，实测 116500 —— 因为那笔 35 元的支出已经从
账户余额里扣过了。改成 `expect(before.liabilityCents, card.balanceCents)` 并断言 `greaterThan(0)`，
测的是「净值口径等于账户余额」，而不是「余额恰好是多少」。

### 5.4 `expect(() => future, returnsNormally)` 在 async 场景抓不到异常

`importFromJson` 是 async 的，`returnsNormally` 拿到的是一个未 await 的 Future，永远通过。
必须直接 `await` 并断言返回值。另外 `resetForTest()` 之后库已经关了，再操作会报
`DatabaseException(error database_closed)` —— 顺序不能反。

### 5.5 截图脚本里的剪贴板要 mock

`Clipboard.getData` 走 `SystemChannels.platform`，测试环境里没有真实剪贴板。
用 `TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler`
拦下 `Clipboard.getData` 返回 `{'text': ...}`，`addTearDown` 里记得置回 null。

---

## 六、测试增量

| 文件 | 用例 | 覆盖 |
| --- | --- | --- |
| `test/core/backup_round_trip_test.dart` | 16 | 账户性质 / 归档 / 项目口径 / 预算两表 / 旧备份降级 / 版本护栏 |
| `test/core/csv_importer_test.dart` | 15 | 表头别名与列定位、RFC 4180 边界、坏行、字段清洗、与导出器互逆 |
| `test/core/csv_import_service_test.dart` | 11 | 预检六种情形、执行四种结果、透传 |
| `test/features/settings/csv_import_screen_test.dart` | 6 | 空态 / 预检数字 / 坏行不阻断 / 按钮禁用 / 真写入 / 缺分类提示 |

合计新增 48 例：995 → **1043**。

---

## 七、四件套

```
$ dart format --set-exit-if-changed lib test tools
Formatted 240 files (0 changed) in 0.51 seconds.

$ flutter analyze lib test tools
373 issues found. (ran 1.4s)   # 0 error 0 warning

$ flutter test
00:26 +1043: All tests passed!

$ bash tools/shots.sh
== PNG 张数: 54
```

373 条 info 的构成：238 `prefer_interpolation_to_compose_strings` / 131 `deprecated_member_use` /
2 `depend_on_referenced_packages` / 2 `unnecessary_import`。本批顺手清掉了自己引入的 1 条 `unused_import`
与 1 条 `unnecessary_import`。

---

## 八、截图验证（51 → 54）

### 48 导入 CSV 空态

两个入口并排（粘贴 / 从导出文件选），下面是空态。要盯的是顶部说明卡：它得在用户粘之前就把
「只认三列」「金额读成整数分」「建议先存快照」三件事说清 —— 这三句话是这一页的说明书。

### 49 预检卡

五笔全进、支出 ￥239.00、收入 ￥8200.00、「要新建分类 夜宵」。看的是**数字能否一眼对上**：
四笔支出 35 + 52 + 128 + 24 = 239，收入 8200 单独一行 —— 混成「合计 8439」等于没告诉用户钱往哪走。
按钮文案是「导入这 5 笔」，不是「确定」。

### 50 坏行列表

三条问题各自成行（日期读不出来 / 金额不是正数 / 账户不存在），第四行照进，按钮仍是「导入这 1 笔」。
这一张验的是**坏行不拖累好行** —— 一个错误的文件不该让用户整份重来。
错误块用 `errorContainer` 的 28% 淡底，不是实心红：它只是提示，不是失败。

---

## 九、没动的地方

- 数据库 schema 仍是 v7，没有新表新列，迁移脚本一行没动。
- `operation_logs` 不进备份，这条是刻意的，不是遗漏。
- 导出侧（`CsvExporter`）一行没改：它写出来的十一列就是导入侧认的表头，两边本来就是一套。
- 记账页键盘浮层、`BatchBalancePreview`、`MoneyText`、摘要卡主次分层、`EntryFade`、`AppPageRoute`
  等 V9 之前定下的东西全部原样。

## 十、遗留

- 导入目前只有 CSV。加密备份走的是另一条路（`BackupDataEngine`），两者不共用入口，
  因为一个是「人改过的表」，一个是「机器写出的快照」，混在一个按钮里会让人不敢点。
- 没有做「导入前自动存快照」。当前是在页面上写了一句建议 + 设置页就在旁边。
  真要做的话应该在 `execute` 之前自动 `snapshotDao.create(reason: beforeImport)`，
  但那会让一次导入变成两次写库，值得单独一批讨论。
- 从导出目录挑文件这条路的目录是 `getDatabasesPath()` 下的子目录，部分 ROM 会藏起来；
  真机上如果用户找不到，下一步应该给一个「复制路径」按钮。
