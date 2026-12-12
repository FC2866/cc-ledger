# P3 交付报告：三口径回本、周期账单、多维筛选、复盘与快照

> 基线：P2 交付后 628 用例全绿、28 张截图。
> 本次交付：**685 用例全绿（+57）**、**31 张截图全过（+3）**、`flutter analyze` **0 error 0 warning**。
> 数据库 schema 从 v3 升到 **v5**（两段迁移），全部走 `migrationStatements` 老库可直升。

---

## 一、五个模块做了什么

### 模块一 · 项目回本三口径 + 日维度看板

**问题**：原来只有一个「回本进度条」，但它的语义是隐含的 —— 对一次性投入（摆摊设备 ￥300）成立，
对持续投入（每天进货）不成立：每天进货让 `expenseCents` 增长，进度条会因为「花的钱更多」而后退。

**做法**：把口径显式化，落库为 `projects.break_even_basis`。

| 口径 | 语义 | UI |
| --- | --- | --- |
| `fixed`（一次性投入） | 初始投入是回本线，净收益越过它就算回本 | 进度条 + 还差多少 / 已回本勋章 + ROI + 纯利润 |
| `cumulative`（持续投入） | 没有固定回本线，看每天赚没赚 | 今日投入 / 今日收入 / 当日净额 / 累计净额 + 近 14 天双柱图 |
| `mixed`（混合投入） | 有启动成本，但之后还要持续垫钱 | 同 `cumulative`，附一行口径说明 |

`cumulative` 与 `mixed` **不画进度条**，这是本次最重要的一条产品判断：
进度条的本质是「距目标的百分比」，而持续投入型项目的目标是移动的，画出来只会误导。

- `lib/core/database/ddl.dart`：`kDatabaseVersion = 4`，projects 加 `break_even_basis TEXT DEFAULT 'fixed'`（带 CHECK），
  `migrationStatements[4]` 补 ALTER。老项目默认 `fixed`，升级后行为不变。
- `lib/features/projects/data/models/project_model.dart`：`enum BreakEvenBasis`（`value` / `showsProgress` / `label` / `hint` / `fromValue`）。
- `lib/features/projects/domain/project_calculator.dart`：新增 `ProjectDailyPoint` 与 `dailyPoints`（固定 14 天、补零天）、
  `todayStartMs`、`todayExpenseCents` / `todayIncomeCents` / `todayNetCents` / `activeDayCount`。
  按天分桶用**日历运算** `_shiftDays` 而不是 `ms - n*86400000`，避免夏令时导致标签偏一小时。
- `lib/features/projects/presentation/widgets/project_daily_chart.dart`（新建 454 行）：
  `ProjectDailyChart`（CustomPainter 双柱 + 基线 + 每三槽一个日期标签）、`ProjectDailySummary`（四格数字）。
- `project_pnl_card.dart` 变成三分支：`!showsProgress` → `_DailyBlock`；否则 `earned` → `_EarnedBlock`；否则 `_PendingBlock`。
- `project_card.dart` / `create_project_dialog.dart` / `edit_project_dialog.dart` / `segmented_field.dart`（新建）：
  口径选择用三张卡（`basis-option-fixed` / `-cumulative` / `-mixed`），每张带一行解释 —— 单选按钮说不清这三个词的差别。

### 模块二 · 快捷模板、周期账单、备注联想

**周期账单 → 待确认草稿**是本次最大的一块。关键决策：**草稿单独建表，不给 `transactions` 加 status 列**。

`transactions` 的每一行都参与余额计算（`TransactionDao._applyBalance`），加一个「不算钱」的状态等于在
余额聚合、月度汇总、项目指标里到处加 `WHERE status = 'confirmed'` —— 漏一处就是静默错账。
草稿表不碰 `accounts.balance`，确认时才走一次正常的 `insertTransaction`，余额逻辑一行都不用改。

- DDL v5：`recurring_drafts`（9 张表），`status` 只有 `pending` / `ignored`；
  确认后草稿**直接删除**（真相在 `transactions`，留一份 confirmed 副本迟早对不上）。
  索引 `idx_drafts_status_due(status, due_at)`。
- `RecurringDraftModel.fromPlan` 整组拷贝计划字段；`toTransaction` 的 `date` 用 `dueAt` 而**不是**确认时刻 ——
  3 号确认的 1 号房租必须算进上个月，否则月度对比会错位。
- `RecurringDraftDao`：`existsForPlan(planId, dueAt)` 保证首页反复进入不会重复铺草稿；
  `countSimilarTransactions`（±10% + 同日 + 同项目）给「今天已有相近支出」提示用。
- `draft_providers.dart`：`syncDuePlans`（幂等铺草稿）、`confirm`（记账 → 推进到期日 → 删草稿）、`confirmMany`、`ignore`。
- `draft_review_screen.dart`（新建）：多选、全选、确认前弹合计金额、批量确认/忽略。
- `recurring_due_banner.dart`（新建）：首页横幅，`initState` 的 `addPostFrameCallback` 里跑一次同步
  （放 build 里会自己触发自己）。平时是 `SizedBox.shrink()`，不占高度。
- `project_today_hint.dart`（新建）：记一笔选中项目后显示「今日已投入 ￥x · 另有 ￥y 待确认 · 今天已有 N 笔相近支出」。
- 备注联想升级：`_suggestNotes()` 两轮扫描 —— 先按**当前分类**内出现频次取 4 条，再按最近顺序补其他分类。
  只按最近取会让分类切到「进货」时联想里还挂着「打车」，点一下就把备注填错。

### 模块三 · 流水多维筛选与批量事务冲正

筛选本身 P1/P2 已有，本次补三处：

- **归档标记**：`archivedCategoryIdsProvider` / `archivedAccountIdsProvider`（集合只算一次，不在每行里过滤）；
  `TransactionTile` 新增 `categoryArchived` / `accountArchived`，渲染成描边胶囊「已归档」——
  实心块会在深色列表里变成一格格亮点抢金额的注意力。
- **批量前余额预览**：`BatchBalancePreview` 预演「哪些账户会变成多少」，弹窗里最多列 5 行，
  正数绿负数红。用户想确认的是「A 会不会变成负数」，不是「有 20 笔」。
  符号与 `TransactionDao._applyBalance` 严格一致，算错比不给预览更糟。
- **操作后回滚入口**：批量前自动 `_snapshot()`，成功 toast 带「看快照」按钮（`AppToast.actionDuration = 5s`）。
  只给「看快照」不给「撤销」：真撤销要重放整份快照，会把别的改动一起带走。

### 模块四 · 账户净值、复盘图表、本地快照、CSV 导出

- 账户页 `_NetWorthCard` 早已拆分资产 / 负债 / 净资产，并单列「另有停用账户 ￥x（不计入净资产）」——
  本次核对后**无需改动**，只确认了归档账户不影响日常下拉。
- 复盘页新增**逐月对比**段（`month_compare_grid.dart` 新建）：每行一个月，三格收入 / 支出 / 结余，
  最新一月在最上，空月写「没有流水」。复用 `monthlyTrendProvider`，不新开 provider。
- 项目详情页新增**导出 CSV**（菜单项）：只导出该项目流水，文件名带项目名
  （`ledger-市集摆摊-20261101_20261130.csv`），项目名里的斜杠冒号等非法字符统一压成连字符、超 24 字截断。
- 快照页与 `SnapshotListNotifier` 已有，本次只是把批量操作接上入口。

### 模块五 · 测试与交付

| 新增测试文件 | 用例 |
| --- | --- |
| `test/features/projects/project_daily_test.dart` | 11 |
| `test/features/projects/project_pnl_card_test.dart` | 9 |
| `test/features/transactions/recurring_draft_dao_test.dart` | 15 |
| `test/features/transactions/draft_review_screen_test.dart` | 5 |
| `test/features/transactions/draft_providers_test.dart` | 7 |
| `test/features/analytics/month_compare_grid_test.dart` | 5 |
| `analytics_screen_test.dart` / `project_detail_screen_test.dart` 追加 | 5 |

---

## 二、验证基线

```
$ dart format --output=none --set-exit-if-changed lib test tools
Formatted 163 files (0 changed)

$ flutter analyze
262 issues found. — error 0 / warning 0（全为 info）

$ flutter test
00:21 +685: All tests passed!

$ bash tools/shots.sh
+31: All tests passed!
== PNG 张数: 31
```

262 条 info 的构成：174 条 `prefer_interpolation_to_compose_strings`、84 条
`deprecated_member_use`（`package:flutter/material.dart`）、2 条 `depend_on_referenced_packages`、
2 条 `unnecessary_import`。本次顺手清掉了 14 条（2 条 warning 级 unused_import + 4 条
prefer_const_constructors + unnecessary_const + prefer_final_locals + 2 条 prefer_adjacent_string_concatenation）。

---

## 三、踩坑记录

### 1. 外键让「删周期计划」直接抛异常（真 bug）

`recurring_drafts.plan_id REFERENCES recurring_plans(id)` + `PRAGMA foreign_keys = ON`，
计划一旦铺过草稿就删不掉：

```
DatabaseException(ffi sqlite_error 787: SqliteException(787):
while executing statement, FOREIGN KEY constraint failed ... DELETE FROM recurring_plans WHERE id = ?
```

用户会真踩到：首页已经显示「有 1 笔待确认」，此时删计划直接崩。
修法：`RecurringPlanDao.delete` 改成事务内先 `UPDATE recurring_drafts SET plan_id = NULL` 再删计划。
草稿不跟着消失 —— 用户可能已经看到提醒了，顺手删掉等于静默吞一条；`confirm` 里本来就有孤儿草稿分支。

### 2. DDL 注释让列名解析器把 `--` 当列名

`test/release_integrity_test.dart` 的 `_columnsOfDdl` 按行取第一个 token 当列名。
v4 给 `break_even_basis` 加了 3 行 `--` 注释，`'--'` 大写判断通不过就被当成列名混进集合。
这是**测试解析器的真 bug**，不是测试写错：加了 `if (line.startsWith('--')) continue;`。

### 3. 日图日期标签叠成「11/281/29」

原逻辑从前往后按 `i % 3 == 0` 取，14 个槽取到 12 号槽 + 必标的 13 号槽，两个标签只差一个槽，
`slot * 3` 的 `maxWidth` 装不下就直接叠字。改成**从末尾倒排**（`for (i = n-1; i >= 0; i -= 3)`），
既保证最后一天必标，又保证相邻标签至少隔 3 个槽。

### 4. `MoneyText` 的 key 挂在内部 `Text` 上

写测试时想 `tester.widget<MoneyText>(find.byKey(...)).cents`，报
`NoSuchMethodError: Class 'Text' has no instance getter 'cents'`。
`textKey` 设计上必须落在内部 `Text` 上（否则现有测试的 `tester.widget<Text>(...).data` 全废），
断言只能断字符串。

### 5. 三张口径卡把 SwitchListTile 挤出可视区

新增口径选择后，800×600 的默认测试画布放不下，`tap('project-global-switch')` 打不中、静默失败。
修法：`tester.view.physicalSize = Size(420, 1000)` + `ensureVisible`。

### 6. 懒构建的 ListView 让第四段找不到

逐月对比是复盘页第四段，600px 视口装不下，`ListView` 不构建屏幕外子项。
必须先 `tester.drag(body, Offset(0, -240))` 循环滚到它出现。

### 7. `ops_edit_file` 与行尾

同一个仓库里 LF 与 CRLF 混用。多行 `oldText` 用 `\n` 拼会报
`EDIT_CONFLICT: oldText was not found`。可靠做法：先用 `dryRun: true` 各试一遍 LF / CRLF，
哪个 `completed` 就是哪个；或直接 `lines.join('\r\n')`。

---

## 四、尚未做的事（明确留白）

1. `BackupDataEngine.tableOrder` 仍只导出 4 张表（accounts / categories / projects / transactions），
   P3 新增的 templates / recurring_plans / recurring_drafts / snapshots **不在备份里**。
   快照本身是本地回滚机制，可以不进备份；但模板与周期计划是用户手工配置，丢了要重配。
   要补就得升 `formatVersion` 并写 v1→v2 的兼容导入，属于独立一轮工作。
2. 174 条 `prefer_interpolation_to_compose_strings` 是历史文案拼接，机械替换会动 170 多行，
   风险收益比不划算，留到专门一轮清理。
3. `initialInvestmentCents` 的字段名在 `cumulative` 口径下语义已经变成「回本线」，
   UI 上已按口径切换文案，但字段名没改（改字段名要动 DDL 与所有测试），
   留作下一轮 schema 大改时一起处理。
