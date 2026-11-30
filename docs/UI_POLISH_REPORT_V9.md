# UI 精修报告 V9 —— 追溯批（排行四维度 / 操作日志 / 账户子类型）

> 基线：`0.2.2+12`。本批前 `lib` 132 文件 34,261 行 / `test` 83 文件 22,271 行 / 912 用例 / 47 张截图；
> 本批后 `lib` 140 文件 36,190 行 / `test` 92 文件 24,162 行 / 995 用例 / 51 张截图。
> 数据库 v6 → v7（`accounts` 加两列、新增 `operation_logs` 一张表 + 两条索引）。

这一批回答的是同一个问题：**账记完以后，怎么回头看。**
排行按什么维度看、谁在什么时候改了什么、这个账户到底是储蓄卡还是信用卡 —— 三件事各自独立，
但都建立在同一条前提上：能算的都用整数分算完再格式化，不能算的（比如日志文案）单独做成纯函数。

---

## 一、总览

| 文件 | 改动 | 行数 |
| --- | --- | --- |
| `lib/core/database/ddl.dart` | 版本 6→7；`accounts` 追加 `subtype` / `credit_limit_cents`；新增 `operation_logs` 表 + 两条索引；新增 `v7TableStatements` / `v7IndexStatements` / `v7ColumnStatements`；`migrationStatements[7]`；`expectedColumnTypes` 加额度列 | +52 |
| `lib/core/database/app_database.dart` | `_onUpgrade` 从「每版本一个 batch」改为逐条执行，并加可重入守卫 `_executeMigrationStatement` | +42 |
| `lib/features/transactions/domain/account_subtype.dart` | 新建：五种子类型枚举（value / label / iconKey） | +48 |
| `lib/features/transactions/data/models/account_model.dart` | 加 `subtype` / `creditLimitCents` 字段与 `availableCreditCents` / `hasCreditLimit`；`toMap` 九列 | +45 |
| `lib/core/backup/backup_data_engine.dart` | 备份白名单补列：`accounts` + `kind` / `subtype` / `credit_limit_cents`，`categories` + `is_archived`，`projects` + 三列（三处既存缺陷） | +6 |
| `lib/features/logs/data/models/operation_log_model.dart` | 新建：9 种动作 + 7 种目标类型 + 模型 | +162 |
| `lib/features/logs/data/operation_log_dao.dart` | 新建：吃 `DatabaseExecutor`（`Database` 与 `Transaction` 都实现它），write / list / listByAction / count / prune / clear | +81 |
| `lib/features/logs/data/operation_log_text.dart` | 新建：文案层，纯函数，不碰数据库 | +161 |
| `lib/features/logs/domain/log_grouper.dart` | 新建：按天分组的纯函数 + `formatLogClock` | +71 |
| `lib/features/logs/presentation/providers/log_providers.dart` | 新建：列表 Notifier + 计数 FutureProvider | +40 |
| `lib/features/logs/presentation/screens/operation_log_screen.dart` | 新建：日志查看页 | +293 |
| `lib/features/analytics/domain/analytics_ranking.dart` | 新建：四维度枚举 + `RankSlice` + `RankingCalculator.rank` | +160 |
| `lib/features/analytics/presentation/providers/analytics_providers.dart` | 加 `rankingDimensionProvider` / 账户与项目名映射 / `rankingSlicesProvider`；`categoryMapForAnalyticsProvider` 从页面搬进来 | +96 |
| `lib/features/analytics/presentation/screens/analytics_screen.dart` | 排行段标题改「支出排行」、加维度胶囊条、`_RankRow` 改吃 `RankSlice` + 维度 | +92 |
| `lib/features/transactions/data/transaction_dao.dart` | 五条写路径接日志：单笔增 / 删 / 改、批量删、批量改；新增 `_writeLog` / `_lookupName` | +128 |
| `lib/features/transactions/data/account_dao.dart` | 平账写日志；新增 `setSubtype` / `setCreditLimit` | +38 |
| `lib/features/budget/data/budget_dao.dart` | 总预算 / 分类预算 / 删分类预算三处写日志 | +62 |
| `lib/features/transactions/data/snapshot_dao.dart` | 回滚写日志 | +18 |
| `lib/app/providers.dart` | `operationLogDaoProvider` | +3 |
| `lib/features/transactions/presentation/providers/account_providers.dart` | 新增 `setSubtype` / `setCreditLimit` / `updateAccount`（后者修掉一个真缺陷） | +52 |
| `lib/features/transactions/presentation/edit_account_dialog.dart` | 五颗子类型胶囊 + 信用卡额度输入 + 弹窗顶部 padding 修复 + 改调 `updateAccount` | +96 |
| `lib/features/transactions/presentation/screens/account_list_screen.dart` | 信用卡多一行额度与可用额度 | +12 |
| `lib/features/settings/presentation/ledger_settings_screen.dart` | 「整理」组加「操作日志」入口 | +8 |
| `tools/ui_shots/capture_test.dart` | 新增 `seedLogs` / `seedCreditAccount` / `openRankingByAccount` 与 4 个用例 | +130 |

净增：`lib` +1,929 行、`test` +1,891 行，合计约 3,820 行（另截图脚本约 130 行）。

---

## 二、v6 → v7 的 Schema

### 2.1 为什么子类型不能从 `kind` 推

`kind` 回答的是**钱的性质**：资产还是负债。它决定净值里是加还是减，是一个会改账务口径的字段。
子类型回答的是**账户长什么样**：现金、储蓄卡、信用卡、电子钱包、投资。它决定图标、决定要不要显示额度、
决定用户在「记一笔」的下拉里怎么认它 —— 但不参与任何一次加减。

想用 `kind` 硬推的话会立刻撞墙：招商银行的储蓄卡和信用卡在 `kind` 上一个资产一个负债，可支付宝余额
（电子钱包）和微信零钱（电子钱包）都是资产；现金和储蓄卡也都是资产。**资产里至少有四种东西。**
反过来，一个信用卡如果被用户误设成资产，改 `kind` 会立刻翻转净值 —— 这个动作的风险等级跟「改个显示图标」
差着数量级。所以两列分开存，改一个不动另一个。

### 2.2 为什么信用额度要单独存，且不进净值

```sql
-- 只存额度，不存「已用」
credit_limit_cents INTEGER DEFAULT 0
```

已用额度就是 `balance` 本身（信用卡的 balance 记的是欠了多少，是个正数）。可用额度是算出来的：

```dart
// lib/features/transactions/data/models/account_model.dart:91
int? get availableCreditCents {
  if (!subtype.usesCreditLimit || creditLimitCents <= 0) return null;
  return creditLimitCents - balanceCents;   // 允许负数：超刷了就应该是负的
}
```

额度**不计入净值**，这一条写在 DDL 注释和字段注释两处。理由很直白：额度是银行愿意借你多少，
不是你手里有多少。把它算进资产，净资产会凭空多出两万块 —— 这是记账软件里最容易犯、也最伤信任的错。

`netContributionCents` 只认 `kind` 不认 `subtype`，注释里也写死了：
`isLiability ? -balanceCents : balanceCents`。

### 2.3 为什么日志不并进 `sync_logs`

库里原本有一张 `sync_logs`（坚果云同步的流水）。两张表都是「记发生过什么」，但读者不同：

| | `sync_logs` | `operation_logs` |
| --- | --- | --- |
| 谁看 | 排查同步失败的自己 | 想知道「这笔钱是谁改的」的用户 |
| 粒度 | 一次同步一行 | 一次写操作一行 |
| 生命周期 | 跟着备份走 | 只在这台手机上 |
| 内容 | 时间 / 方向 / 结果 / 错误码 | 动作 / 目标 / 人话摘要 / 金额 |

合表的话，用户打开「操作日志」会看到一堆「上传成功」「下载失败」—— 那不是操作日志，是运维日志。
所以新开一张，并且**刻意不进备份白名单**：日志记录的是「这台手机上的这次操作」，跟着账本飘到另一台机器上就失真了。

### 2.4 为什么存一段人话摘要

```sql
summary TEXT NOT NULL      -- 「改了一笔支出：￥35.00 → ￥50.00 · 餐饮 · 微信钱包」
detail  TEXT               -- JSON：改前改后的 id 与金额，给以后做对比用
```

只存结构化字段、渲染时再拼文案，是更「干净」的做法，但代价是：半年后分类被改名或删掉，
历史日志会跟着变成「某笔支出 · 已删除的分类」。日志的意义恰恰是**在数据已经变了之后还能说清当时是什么**，
所以文案在写入那一刻就定死，`detail` 只是补充。代价是文案改版不会影响历史行 —— 这是想要的行为。

### 2.5 迁移语句与可重入守卫

```dart
// lib/core/database/ddl.dart
const List<String> v7ColumnStatements = <String>[
  "ALTER TABLE accounts ADD COLUMN subtype TEXT DEFAULT 'cash'",
  'ALTER TABLE accounts ADD COLUMN credit_limit_cents INTEGER DEFAULT 0',
];
const List<String> v7TableStatements = <String>[_createOperationLogs];
const List<String> v7IndexStatements = <String>[
  'CREATE INDEX idx_operation_logs_time ON operation_logs(created_at DESC)',
  'CREATE INDEX idx_operation_logs_action ON operation_logs(action, created_at DESC)',
];
migrationStatements = { ... 7: [...v7ColumnStatements, ...v7TableStatements, ...v7IndexStatements] };
```

顺序是先加列、再建表、最后建索引 —— 越容易失败的先跑，出错时改动最少。

`_onUpgrade` 原来是「每版本开一个 batch，一次性 commit」。这次改成逐条执行，并加了一个守卫：

```dart
Future<void> _executeMigrationStatement(Database db, String statement) async {
  final RegExp alter = RegExp(r'^ALTER TABLE (\w+) ADD COLUMN (\w+)', caseSensitive: false);
  final RegExpMatch? m = alter.firstMatch(statement.trim());
  if (m != null) {
    final rows = await db.rawQuery('PRAGMA table_info(' + m.group(1)! + ')');
    if (rows.any((r) => r['name'] == m.group(2))) return;   // 已经加过，跳过
  }
  // CREATE TABLE / CREATE INDEX 换成 IF NOT EXISTS 再执行
}
```

理由不是洁癖。sqlite 的 `user_version` 只在事务提交时才落盘：升级跑到一半被系统杀掉（低内存、用户强杀），
下次启动会从同一个 `oldVersion` 再来一遍，`ALTER TABLE ADD COLUMN` 撞上已有列直接报
`duplicate column name: subtype`，`_onUpgrade` 抛异常 → **App 从此打不开，且用户没有任何自救手段**。
这个守卫让每一批语句都能安全地重跑一次。

---

## 三、逐项

### 3.1 排行切维度

`RankingCalculator.rank` 是纯函数（`lib/features/analytics/domain/analytics_ranking.dart`），签名：

```dart
static List<RankSlice> rank(
  List<TransactionModel> transactions, {
  required DateTime month,
  required RankingDimension dimension,
  String Function(String? key)? labelOf,
  String? Function(String? key)? iconKeyOf,
})
```

**口径四条**（跟原有收支规则逐条对齐）：

1. 只算 `TransactionType.expense`。收入与转账不进排行 —— 收入排行会让「工资」永远占 90%，没有信息量。
2. 区间左闭右开：`DateTime(month.year, month.month)` 到 `DateTime(month.year, month.month + 1)`。
   用 `month + 1` 而不是 `month` 加天数，12 月自动进位到下一年 1 月。
3. 金额全程 `int` 分累加，`share` 是最后一步才除的 `double`，只用于画条与显示百分比，不参与任何判断。
4. 排序：金额降序，同额按 key 字典序。第二条是为了稳定 —— 否则同额两行的顺序会随 Map 迭代顺序变，截图会飘。

**四个维度各自的键**：分类取 `categoryId`、项目取 `projectId`、账户取 `accountId`、标签取 `tags` 里的每一个。
名字不在这里拼，由调用方注入 `labelOf` / `iconKeyOf`。理由：分类名在 `categories` 表、项目名在 `projects` 表、
账户名在 `accounts` 表，纯函数不该认识数据库。测试里直接注入一个 `(key) => '名-' + key` 就能验聚合逻辑。

**标签维度会重复计数**，这一点必须说清楚。一笔支出挂了「进货」「摊位」两个标签，两个标签各认领一次全额，
所以四行加起来会超过本月总支出。这不是 bug，是标签的多对多本性。界面上给了一句说明：

> 一笔支出可能挂了多个标签，各标签都会认领这笔钱，所以上面几行加起来会超过本月总支出。

`RankingDimension.doubleCounts` 这个 getter 就是给这句说明开的口子 —— 只有标签维度为 true。

**维度状态用 `Notifier`，不用页面局部状态**。理由：用户切到「账户」维度、进流水页、返回，
应该还停在「账户」上。这是「我刚才在看什么」的记忆，属于会话状态，不属于某一次 build。
`RankingDimensionNotifier.select` 里同值直接 return，避免点同一颗胶囊触发重建。

**行 key 从 `analytics-rank-*` 换成了 `rank-<dimension>-<sliceId>`**。切维度等于换了一整套行，
不是改个标题 —— key 不带维度的话，Flutter 会把「餐饮」那个 Widget 复用给「支付宝」，
`_focused` 状态会跟着串过去（点开的是分类行，切到账户维度后账户行莫名其妙是展开的）。

### 3.2 操作日志

**日志必须写进调用方的事务。** 这是整个设计的地基。`OperationLogDao` 的构造函数吃的是
`DatabaseExecutor` 而不是 `Database`：

```dart
OperationLogDao({DatabaseExecutor? database}) : _injected = database;
```

`Transaction` 也实现了 `DatabaseExecutor`，所以 `TransactionDao` 可以在自己的 `db.transaction((txn) {...})`
里 `OperationLogDao(database: txn).write(row)` —— 账写成功日志才写成功，账回滚日志一起回滚。
反过来说，如果日志单独开事务，就会出现「日志里有一笔删除，但账还在」这种把用户吓死的记录。

**已接的九条写路径**：

| 动作 | 触发点 | 摘要示例 |
| --- | --- | --- |
| `create` | `insertTransaction` | 记了一笔支出 ￥35.00 · 餐饮 · 微信钱包 |
| `update` | `updateTransaction` | 改了一笔支出：￥35.00 → ￥50.00 · 餐饮 · 微信钱包 |
| `delete` | `deleteTransaction` | 删了一笔支出 ￥35.00 · 餐饮 · 微信钱包 |
| `batchDelete` | `deleteTransactions` | 批量删了 12 笔，合计 ￥420.00 |
| `batchUpdate` | `batchUpdate` | 批量改了 12 笔的账户 |
| `reconcile` | `AccountDao.reconcileBalance` | 平账 · 招商银行：￥1200.00 → ￥1150.00 |
| `budgetSet` | `BudgetDao` 三个写方法 | 设了 2026-11 的本月总额度 ￥3000.00 |
| `restore` | `SnapshotDao.restore` | 回滚到快照「11-29 手动存档」，覆盖 37 条记录 |
| `accountEdit` | 账户改名 / 改类型 / 停用 | 改了账户「招商银行」的名称、类型 |

批量操作**只写一条汇总**，不写 N 条。删 12 笔记 12 行日志，用户翻十屏都翻不到自己昨天改的那笔预算。
`detail` 里留了 `ids` 与 `count`，真要追能追。

**`prune` 的口径**：保留最近 `keep` 条，默认 2000。实现是先取第 keep 条的时间当 cutoff 再删更早的 ——
`LIMIT 1 OFFSET keep - 1` 拿到的正好是「第 keep 条」，`DELETE WHERE created_at < cutoff` 之后剩 keep 条。
这里踩过一次坑（见第四节），第一版写的是 `OFFSET keep`，删完只剩 keep - 1 条。

**文案层是纯函数**（`OperationLogText`）。所有 `created` / `updated` / `deleted` / `batchDeleted` /
`reconciled` / `budgetChanged` / `restored` / `accountChanged` 都是静态方法，只吃模型、只吐字符串。
好处是 19 条测试不用开数据库就能把「金额带不带 ￥」「备注超 20 字怎么截」「类型词对不对」全部钉死。

**页面按天分组**（`groupLogsByDay`）。日期头用「今天 / 昨天 / 11 月 28 日」，跨年才带年份 ——
日志页最常见的浏览动作是「我昨天干了什么」，让用户自己数日期是浪费。
色点按动作分三类：删除与回滚是 `error`（不可逆）、预算变更是 `tertiary`、其余是 `primary`。

**入口挂在账本设置的「整理」组**（`drawer-logs`），排在「数据管理」之后。它不改任何数据，
是纯查看，所以放在最后一组、最后一项。页面底部有一句固定的说明：

> 这些记录只存在这台手机上，不会同步到坚果云；换机、清空数据或回滚快照都不会把它们带过去。

### 3.3 账户子类型

五种子类型与 `kind` 的关系见 2.1。界面上（`edit_account_dialog.dart`）是两排胶囊：

- **账户性质**（两选一）：资产 / 负债·信用。副标题直说后果 ——「余额算进净资产」/「余额算作欠款，从净资产里扣」。
- **账户类型**（五选一）：现金 / 储蓄卡 / 信用卡 / 电子钱包 / 投资，各带一个图标。

只有 `subtype.usesCreditLimit`（即信用卡）为真时，才在下方长出「信用额度」输入框，helper 写
「额度只用来算可用额度，不计入净资产」。其余四种不显示 —— 给储蓄卡一个额度框，用户会真的去填。

额度输入走 `Money.tryParseCents`，校验三条：空串通过（等于没设额度）、解析不出数字报「填一个金额，比如 20000」、
负数报「额度不能是负数」。**注意 `Money.formatCents` 输出没有千分位**，回填时显示的是 `20000.00` 而不是 `20,000.00`，
这是全项目统一的（`formatCents` 只做两位小数与负号）。

账户卡片上，只有 `hasCreditLimit` 的账户多一行：

```
额度 20000.00 · 可用 8000.00
```

样式 `labelSmall` + `onSurfaceVariant`，比余额小一档、淡一档 —— 余额是主，额度是注解。

---

## 四、四个真缺陷

### 4.1 逐项 bump 导致 ref 失效（阻断级）

`edit_account_dialog` 原来编辑账户时按顺序调五个 notifier 方法：`updateProfile` → `setKind` → `setSubtype`
→ `setCreditLimit` → `setActive`。每个方法末尾都 `ref.read(ledgerRevisionProvider.notifier).bump()`，
而 `AccountListNotifier.build()` 里 `ref.watch(ledgerRevisionProvider)`。第一次 bump 之后依赖失效、
provider 还没重建，第二次调 `ref` 直接抛：

```
'package:riverpod/src/framework/element.dart': Failed assertion: line 675 pos 7:
'!_didChangeDependency': Cannot use ref functions after the dependency of a provider
changed but before the provider rebuilt
```

界面表现是 SnackBar「保存失败：…」，**库里一行都没写**（第一次调用的那个方法其实成功了，后面全废）。
用户看到的是「改了名字没保存」，实际是名字保存了、类型没保存 —— 最坏的那种半成功。

修法是在 Notifier 上加一个批量入口，**bump 只在最后一步做**：

```dart
Future<void> updateAccount({
  required String accountId, required String name, String? icon,
  AccountKind? kind, AccountSubtype? subtype, int? creditLimitCents, bool? isActive,
}) async {
  final AccountDao dao = ref.read(accountDaoProvider);
  await dao.updateProfile(accountId, name: name, icon: icon);
  if (kind != null) await dao.setKind(accountId, kind);
  if (subtype != null) await dao.setSubtype(accountId, subtype);
  if (creditLimitCents != null) await dao.setCreditLimit(accountId, creditLimitCents);
  if (isActive != null) await dao.setActive(accountId, isActive);
  ref.read(ledgerRevisionProvider.notifier).bump();   // 从这里往后本 Notifier 会重建
}
```

原有的单列方法全部保留（别处仍在用），只是弹窗改调这一个。

### 4.2 弹窗顶部浮动 label 被裁

`AlertDialog.content` 是 `Form > SingleChildScrollView > Column`，第一个输入框用浮动 label「账户名称」。
`SingleChildScrollView` 自带 ClipRect，正好卡在输入框上沿，label 升到上方时上半截被切。探针实测（390×844、dpr 2）：

```
sv    = Rect.fromLTRB(64.0, 123.0, 326.0, 679.0)
label = Rect.fromLTRB(80.0, 117.0, 129.5, 129.0)   // 顶边比 sv 高 6 像素
title = Rect.fromLTRB(64.0, 93.0, 326.0, 107.0)
```

修法是给滚动区补 `padding: EdgeInsets.only(top: 6)`。这条只有出图能看出来 —— 静态分析和测试都绿。

### 4.3 `prune` 少留一条

第一版 `LIMIT 1 OFFSET keep` 取的是第 keep+1 条的时间当 cutoff，删完只剩 keep - 1 条。
改成 `OFFSET keep - 1`，并补 `keep <= 0` 直接走 `clear()`。用 `<` 不用 `<=`：同一毫秒可能有多条。

### 4.4 备份白名单漏列（既存，V9 顺手修）

`backup_data_engine.dart` 的 `_columns` 是按表白名单裁剪的，漏掉的列在导出时被静默丢弃、
导入时交给 DDL 的 DEFAULT 补上。实测漏了三处：

| 表 | 漏的列 | 后果 |
| --- | --- | --- |
| `accounts` | `kind` | 负债账户导出再导入 → 变成资产，净资产凭空翻正 |
| `categories` | `is_archived` | 归档分类回来变成在用 |
| `projects` | `budget_cents` / `profit_target_cents` / `break_even_basis` | 项目预算、目标、回本口径全丢，回本进度条按默认口径重算 |

第一条最严重：它是个纯静默的数据损坏，用户换机恢复之后只会觉得「数字怎么不对」。
这一批把三处补齐，并顺手把 `subtype` / `credit_limit_cents` 一起加进白名单。
`operation_logs` 刻意**不加**（理由见 2.3）。

---

## 五、测试增量

912 → 995，**净增 83 例，全部是新文件**（既有测试只改断言、没加用例）：

| 文件 | 用例 | 覆盖 |
| --- | --- | --- |
| `test/core/database/migration_v7_test.dart` | 6 | v6→v7 升级后两张新列存在、`operation_logs` 建表与索引、额度列 INTEGER、重复 open 幂等、业务数据不动 |
| `test/features/analytics/analytics_ranking_test.dart` | 11 | 分类维度三例、口径三例（只算支出 / 区间左闭右开 / 跨年）、其余三维度、`labelOf` 注入 |
| `test/features/analytics/ranking_dimension_test.dart` | 5 | 维度 Notifier 默认值 / 切换 / 同值不重建 / `doubleCounts` / 行 key 换套 |
| `test/features/logs/operation_log_text_test.dart` | 19 | 八种文案的金额格式、备注截断、类型词、零额度措辞 |
| `test/features/logs/log_grouper_test.dart` | 6 | 今天 / 昨天 / 同年 / 跨年四种日期头、保序、`formatLogClock` 补零 |
| `test/features/logs/operation_log_dao_test.dart` | 15 | DAO 契约六例 + 九条业务写路径自动留痕 |
| `test/features/logs/operation_log_screen_test.dart` | 7 | 空态 / 有数据 / 清空二次确认 / 底部说明 / 日期头 |
| `test/features/transactions/account_subtype_test.dart` | 9 | 枚举三例（含 `fromValue` 只认 value 不认 label）+ 模型六例（可用额度、负额度、`hasCreditLimit`） |
| `test/features/transactions/edit_account_subtype_test.dart` | 5 | 五颗胶囊、只有信用卡出额度框、额度校验、保存一次 bump |

**改断言（不加用例）的四个文件**：

- `test/core/database/app_database_test.dart`：表清单加 `operation_logs`，`11` → `12`；`accounts` 期望列加两列。
- `test/core/database/migration_v6_test.dart`：新增 `v5AccountsDdl()` 把 v7 两列与尾逗号一起退掉（不退会 `duplicate column name`，
  只退列不退逗号会 `near ")": syntax error`）；建表循环跳过 v7 的表与索引；版本断言改 `kDatabaseVersion`。
- `test/release_integrity_test.dart`：`AccountModel` 键集合加两列、版本 6→7、迁移键集合加 `7`、表清单加 `operation_logs`、
  新增 v7 断言块（含「`migrationStatements[7]` 第一条必须是 `ADD COLUMN`」）。
- `test/features/analytics/analytics_screen_test.dart`：`categoryRankingProvider` → `rankingSlicesProvider`，
  `List<CategorySlice>` → `List<RankSlice>`。

**踩坑四条**：① `TransactionDao._validate` 要求非转账必须有 `accountId`，测试 seed 得给默认值；
② 排行排序断言不能用同额（同额回落按 key 字典序，`c-food` 会排在 `c-taxi` 前面）；
③ `AccountSubtype.fromValue('信用卡')` 返回 `cash`（只认 value）；
④ Widget 测试里继承 `OperationLogListNotifier` 必须 import 模型文件才能写 `build()` 的返回类型。

---

## 六、四件套

```
$ dart format --set-exit-if-changed lib test tools
Formatted 233 files (0 changed) in 0.47 seconds

$ flutter analyze lib test tools
371 issues found. (ran 1.3s)        # 0 error / 0 warning

$ flutter test
00:25 +995: All tests passed!

$ bash tools/shots.sh
== PNG 张数: 51
```

371 条 info 的构成：238 `prefer_interpolation_to_compose_strings` / 129 `deprecated_member_use` /
2 `depend_on_referenced_packages` / 2 `unnecessary_import`。比 V8 多 52 条：其中 48 条来自日志文案层
（`'a' + b` 拼金额与名字，比插值直观），2 条来自截图脚本，2 条是新增文件的 material 导入。

---

## 七、截图验证（47 → 51）

### 44 操作日志

四组日期头（今天 2 条 / 昨天 3 条 / 11 月 28 日 2 条 / 11 月 27 日 2 条），九种动作色点，行间 1px 分隔线，
底部一段「只在这台手机上」的说明。种子**不走真实写路径**，直接构造 `OperationLogModel` 落库 ——
文案层已由 19 条单测逐条验过，这张图要看的是页面本身；而且「now 减 N 小时」在凌晨跑会滑到昨天，日期分组会少一组。

### 45 排行切账户

维度条四颗胶囊，「账户」选中为主色实心；排行两行变成「支付宝 ￥2812.50 74%」「微信钱包 ￥981.00 26%」。
这张图的验收点是**名字换了**，不是标题换了。

### 46 账户页信用卡

净值卡「净资产（4 个启用账户）￥-12000.00」，资产 ￥0.00 / 负债·信用 ￥12000.00；招商银行卡多一行
「额度 20000.00 · 可用 8000.00」。第一版种子只改了 `subtype` 与额度、没改 `kind`，
结果额度行出来了但「负债 / 信用」还是 0 —— 说明 `subtype` 确实不影响净值，得两张图对照着才看得懂，所以补了 `kind: 'liability'`。

### 47 编辑账户弹窗

五颗子类型胶囊（信用卡选中）、信用卡专属额度框、helper 文案、启用开关。这张图第一次出图时
「账户名称」浮动 label 上半截被切（见 4.2），修完重出才完整。

---

## 八、没动的地方

- **记账页的键盘浮层**、`BatchBalancePreview`、`MoneyText`、摘要卡主次分层、`EntryFade`、`AppPageRoute`、
  空态策略、`Dismissible` 返回 `false`、`_handleNoteTap` 下一帧补焦点 —— 全部未改。
- **v5→v6 的两张预算表**及其搜索 / 家底 / 标签闭环未改。
- 备份 `tableOrder` 仍是四张表，`format_version` 未动 —— 补列不改格式，旧备份仍能导入（缺的列交 DEFAULT）。
- 版本号仍 `0.2.2+12`，APK 未重打。

## 九、遗留

1. **日志没有筛选**。现在只能按时间倒序看 200 条，动作类型过滤的 DAO 方法（`listByAction`）已经写好，界面还没接。
2. **日志不记分类 / 项目 / 标签的增删改**。`OperationTarget` 已经枚举了 `category` / `project` / `tag`，写路径还没挂。
3. **排行不能点进流水**。点一行只做视觉聚焦，没跳到「这个维度这个月的流水」—— 这是下一步最值钱的联动。
4. **信用卡没有账单周期**。只有额度与可用额度，没有账单日 / 还款日 / 免息期。
5. **`accountEdit` 日志只记了字段名**（「改了账户「招商银行」的名称、类型」），没记改前改后的值。
6. **家底页（数据管理）没有日志计数**。加一行「操作日志 N 条」是一行代码的事，留到下一批。
