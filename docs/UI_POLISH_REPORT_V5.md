# UI 精修 V5 · 动线批落地报告

> 基线：0.2.2+11。本批只做**动线**（用户从哪进、下一步在哪、状态跨页怎么留），不加新功能、不动数据层。
> 前序：`docs/UI_POLISH_PLAN_V2.md`（24 条）、`docs/UI_POLISH_REPORT_V2.md`、`_V3.md`、`_V4.md`。

## 一、总览

| 编号 | 问题 | 类型 | 主要文件 |
| --- | --- | --- | --- |
| 一① | 抽屉九个入口平铺，结构配置（分类/账户/项目）和日常记账混在一起 | 信息架构 | `profile_drawer.dart` / `ledger_settings_screen.dart`（新建） |
| 一② | 周期账单页与待确认草稿页互不相通，草稿从哪来、规则在哪改，得自己找 | 导航闭环 | `recurring_plan_screen.dart` / `draft_review_screen.dart` |
| 一③ | 月份步进器只能一根一根拨，回到本月要点很多下 | 交互 | `month_stepper.dart` / `summary_card.dart` / `analytics_screen.dart` |
| 二① | 流水页顶栏挂着「N 笔」计数，一进批量态又变成「已选 N 笔」，同一位置两种语义 | 顶栏职责 | `transaction_list_screen.dart` / `batch_action_bar.dart` |
| 二② | 记账页日期在 AppBar 右上角，和金额、类型隔着整个屏幕 | 布局 | `add_transaction_screen.dart`（CRLF） |
| 二③ | 三处导出都叫「导出」，导的是筛选结果、本项目、全部账本，文案却一样 | 文案 | 三处 |
| 三① | 筛选面板的分组展开态每次重开都重置；筛选生效后只在图标上加了个 Badge 数字 | 状态保持 | `filter_providers.dart` / `transaction_filter_sheet.dart` |
| 三② | 批量条只报「已选 N 笔」，看不出列表本来只有筛出来的这些；快照回滚不告诉你笔数会怎么变 | 信息补全 | `batch_action_bar.dart` / `snapshot_screen.dart` |
| 三③ | 周期账单到期只在首页横幅 `initState` 查一次，App 从后台回来不重查 | 生命周期 | `recurring_due_sync.dart`（新建）/ `main.dart` / `recurring_due_banner.dart` |

## 二、逐项

### 一① 抽屉分组 + 账本设置二级页

**问题**：抽屉里九个 `_DrawerItem` 平铺，分类管理、账户管理、项目看板这三件事一年动不了两次，
却和「流水明细」「分析」一样占一行。要改分类时得先在一堆日常入口里找。

**改法**：分四组 —— 记账 / 账本设置 / 云同步 / 其他。三个结构入口收进新的 `LedgerSettingsScreen`
（`lib/features/settings/presentation/ledger_settings_screen.dart`），页内再分「结构」与「周期」两组。
待确认草稿从草稿页提到抽屉一级（`_DrawerDraftsItem`，`drawer-drafts`），有草稿时挂笔数角标 ——
草稿是「等你动手」的事，不该藏在二级页。

**踩坑**：`_SettingsEntry` 的 key **沿用 `drawer-categories` / `drawer-accounts` / `drawer-projects`**。
新起 `settings-categories` 之类的名字看起来更干净，但会让 `profile_drawer_test` 里按 key 找入口的断言全红，
而那些断言真正想守的是「这三个入口点得进去」。

**测试**：`profile_drawer_test` 断言八个一级 key 都在、三个结构 key 在抽屉里 `findsNothing`、
`find.text('账本设置')` 存在；`ledger_settings_screen_test`（新建 3 例）断言四个入口的纵向顺序
（`dy`: categories < accounts < projects < recurring，按「动的频率」排）、两组标题、结构组的影响提示、
点 `drawer-categories` 能进 `category-manage-screen`。

### 一② 周期页 ↔ 草稿页互通

**问题**：草稿页只说「周期账单到期时出现在这里」，不说规则在哪改；周期页也不提有草稿在等你确认。
两个页面是一条链上的两段，各自都像终点。

**改法**：周期页 AppBar 加 `_DraftEntryIcon`（key `recurring-open-drafts`，挂 `recurring-draft-badge` 角标），
草稿页 AppBar 加 `draft-open-recurring`。**没有草稿时周期页那个图标也不隐藏** —— 入口位置随数据跳动，
用户就永远学不会「它在右上角」。

**踩坑**：`recurring_plan_screen_test` 里取 dao 必须写成函数 `RecurringDraftDao draftDao() => ...`。
`group()` 的函数体在 `setUp` 之前就执行完了，写成字段会在 `database` 还是 null 时就抓住它。

**测试**：周期页三例（无草稿时入口在、无角标 / 有草稿时角标文本为 `1` / 点进去到草稿页）；草稿页一例（点回周期页）。

### 一③ 月份步进器点标签回当月

**问题**：翻到半年前想回本月，得点五下右箭头，而且得自己数点了几下。

**改法**：`MonthStepper` 加 `onLabelTap` / `labelTooltip`；已经在当月时传 `null`（点了没反应比点了没变化好），
否则调 `resetToToday`。`AnalyticsMonth` 新增 `resetToToday()`。key 仍挂在 `Text` 上而不是外面的 `InkWell` ——
测试按 key 取的是排版（`Text.style`），挂到 `InkWell` 上就取不到了。

**测试**：`month_stepper_test` 覆盖点击回调与 tooltip；首页与复盘页各有一处接线，由既有用例覆盖。

### 二① 流水页顶栏与批量态

**问题**：AppBar 里挂着「N 笔」计数，一进批量态同一个位置变成「已选 N 笔」——
同一个位置承载两种语义，用户在两种状态间切换时会以为自己数错了。
批量条四个动作横向排开，删除和「改账户」挨着，且删除还是不可撤销的那个。

**改法**：计数移出 AppBar，改成列表上方的 `_CountBar`（key `txlist-meta-bar`，文案 `N 笔 · 视角`）；
筛选生效时这条让位给 `_FilterSummaryBar`（筛选摘要已经把「筛出几笔」说过了，两条并列会重复）。
批量条：`BatchActionBar` 新增 `filteredCount`，在「已选 N 笔」后面补 `/ 筛出 M`；
**删除按钮从横向滚动区里移出来**，前面加 `batch-danger-divider` 竖线。理由写进了代码注释：
删除是这批动作里唯一不可撤销的，隔离是给误触加一段物理距离。

**测试**：`transaction_list_screen_test`（新建 6 例）断言 meta 条文案与位置（`metaRect.bottom <= listRect.top`）、
筛选后 meta 条消失、筛选圆点 `txlist-filter-dot` 的有无与 tooltip 切换、
`batch-filtered-hint` 文本为 `/ 筛出 1`、`dividerX > accountX && deleteX > dividerX`（用 `tester.getCenter` 比横坐标）。

### 二② 记账页日期挪位

**问题**：日期在 AppBar 右上角，而「支出/收入/转账」在内容区顶部 —— 一次记账要动的三样东西
（类型、金额、日期）分布在屏幕对角线上。

**改法**：日期做成 `_DateChip` 胶囊，塞进 `_TypeBar` 那一行右侧。`_TypeBar` 是纯展示组件，
通过 `dateSlot` 收一个 Widget，不持有日期状态。尺寸按 320 屏算过：三档类型各留 69，日期占 56。
key 仍是 `add-tx-date`，`_dateLabel` 未动。

**踩坑**：`add_transaction_screen.dart` 是 **CRLF**。`ops_replace` 的 pattern 用 LF 会静默返回 `changed:0`
而不报错 —— 改这个文件时每一处都必须显式写 `\r\n`。

**测试**：`add_transaction_rules_test` 新增「日期胶囊和类型条排在同一行，且整页只有一处」——
`add-tx-date` 与 `tx-type-{expense,income,transfer}` 三者 `getCenter().dy` 差 < 2。

### 二③ 导出文案区分三处

**改法**：流水页 `txlist-export-csv` → 「导出筛选结果」；项目详情 → 「导出本项目 CSV」；
设置页 `settings-export-json` → 「导出全部账本 JSON」。
设置页里点进去之后那个弹窗标题仍是「导出明文 JSON」—— 那是**确认步**，此时用户已经知道导的是什么，
这里该强调的是「明文」，不是范围。

**测试**：流水页断言 `find.text('导出筛选结果')` 有、`find.text('导出')` 无；
设置页断言 `settings-export-json` 文案为「导出全部账本 JSON」且「导出明文 JSON」不在设置列表里；
`project_detail_screen_test` 三处文案断言同步。

### 三① 筛选展开态跨面板保持 + 筛选标识改圆点

**问题**：面板一关，上次点开的分组全收回去了；第二次打开要重新点开同一组。
筛选生效的提示是图标上叠一个数字 Badge —— Badge 语义是「有几条新东西」，不是「这个开关开着」。

**改法**：展开态从 `_TransactionFilterSheetState` 里的 `late final Set<String> _expanded` 提到
`FilterExpandedNotifier`（`filterExpandedGroupsProvider`，默认 `{'type','date'}`）；
`reveal(Iterable)` 合并已有值分组，**长度没变就 `return`**，避免无意义的重建；
`_reset()` 只清条件不动展开态（重置的是「筛什么」，不是「你在看哪一组」）。
筛选标识改成 `Stack` + 7×7 圆点（`txlist-filter-dot`），tooltip 变「筛选（已生效）」。

**踩坑**：`initState` 里直接调 `reveal` 会抛
`Tried to modify a provider while the widget tree was building.`
（栈：`FilterExpandedNotifier.reveal` ← `_revealGroupsWithValue` ← `initState`）。
必须包一层 `WidgetsBinding.instance.addPostFrameCallback`。另外 `final Set<String> open = <String>{};`
写成 `<String>[]` 会报 `invalid_assignment`。

**测试**：`transaction_filter_sheet_test` 新增两例 —— 「关掉面板再打开，上次点开的分组还开着」、
「重置只清条件，不动展开态」。

### 三② 批量态筛选提示 + 快照回滚笔数对比

**改法**：见二①的 `filteredCount`。快照回滚确认弹窗补一行 `snapshot-restore-diff`：
`流水  当前 X 笔  →  快照 Y 笔`（当前笔数实时从 `transactionDao.count()` 读，不是快照时存的）。

**测试**：`snapshot_screen_test` 新增「确认弹窗里报出「现在几笔 → 快照几笔」」——
种 3 笔 → 存快照 → 再插 1 笔 → 点回滚 → 断言弹窗文本含 `4 笔`、`3 笔`、`→`。

### 三③ resumed 触发周期到期同步 + 60s 节流

**问题**：到期检查只在横幅 `initState` 跑一次。App 常驻后台跨过零点，回到前台时横幅还是昨天的结论。

**改法**：新增 `RecurringDueSync`（`recurring_due_sync.dart`）+ `recurringDueSyncProvider`；
`main.dart` 的 `didChangeAppLifecycleState` 在 `resumed` 时调 `maybeSync().ignore()`；
横幅 `_sync()` 也改走同一个 provider，两处共用一个窗口。
节流 60 秒 —— 到期是以天为单位的事，一分钟一次足够，也挡住了「切个输入法就回来」的抖动。
**用 `Stopwatch` 不用 `DateTime`**：改系统时间会让 wall clock 回跳，把窗口算成「刚查过」。

**改这里时发现一个真缺陷**：`_since = Stopwatch()..start()` 在构造时就启动，
原实现 `if (!force && _since.elapsed < _window) return 0;` 会让 App 启动后**第一次** resumed 正好落在 60s 窗口内 ——
刚开机那一次永远不查，当天到期的账单要等用户第二次切回来才出现。
改成 `if (!force && didRun && _since.elapsed < _window)`，并写进了 doc 注释。

**测试**：`recurring_due_sync_test`（新建 3 例）—— 第一次调用就真的查（`created == 1` 且 `didRun`）、
一分钟内的第二次直接返回 0、`force: true` 绕过窗口。

## 三、测试增量

| 文件 | 变化 | 用例 |
| --- | --- | --- |
| `test/features/transactions/transaction_list_screen_test.dart` | 新建 | +6 |
| `test/features/settings/ledger_settings_screen_test.dart` | 新建 | +3 |
| `test/features/transactions/recurring_due_sync_test.dart` | 新建 | +3 |
| `test/features/transactions/recurring_plan_screen_test.dart` | 加 3 | |
| `test/features/transactions/draft_review_screen_test.dart` | 加 1 | |
| `test/features/transactions/snapshot_screen_test.dart` | 加 1 | |
| `test/features/transactions/add_transaction_rules_test.dart` | 加 1 | |
| `test/features/transactions/transaction_filter_sheet_test.dart` | 加 2 | |
| `test/features/settings/auto_backup_and_settings_test.dart` | 加 1 | |
| `test/features/dashboard/profile_drawer_test.dart` | 改写 2 + 新增 1 | |
| `test/features/projects/project_detail_screen_test.dart` | 改文案断言 3 处 | |

总用例 797 → **819**（`grep` 计数 818，有 1 条在 `for` 循环里按数据行展开）。

## 四、四件套

```
dart format --set-exit-if-changed lib test tools  → Formatted 190 files (0 changed)
flutter analyze lib test tools                     → 308 issues found. 0 error / 0 warning
flutter test                                       → 00:24 +819: All tests passed!
bash tools/shots.sh                                → 40 张全过，== PNG 张数: 40
```

规模：`lib` 118 个文件 30,822 行；`test` 71 个文件 20,207 行。

308 条 info 构成：190 `prefer_interpolation_to_compose_strings` / 111 `deprecated_member_use`（Material 拆包）/
3 `prefer_const_constructors` / 2 `depend_on_referenced_packages` / 2 `unnecessary_import`。全部是历史欠账，无 error 无 warning。

## 五、没动的地方（有意保留）

- **记账页键盘浮层**、`BatchBalancePreview` 同符号预演、`MoneyText` 滚动、摘要卡主次分层、
  `EntryFade`、`AppPageRoute`、空态策略、`Dismissible` 返回 `false`、`_handleNoteTap` 下一帧补焦点 —— 全部原样。
- **数据层一行没改**：金额仍严格 int 分，批量变更、冲正、快照回滚仍在事务里。
- **批量回滚仍是快照确认路径**，没有做「Toast 一步回滚」。
- **不加安全锁 / 生物识别**，也不往轻量化路线走。

## 六、遗留

- 版本号与 APK 未动，仍是 `0.2.2+11`。
- 流水页首次加载仍显示转圈（`txlist-loading`），没换成骨架屏 —— 本地库首帧通常 < 100ms，
  骨架屏一闪而过反而比转圈更像卡顿。
- 设置页导出弹窗标题仍是「导出明文 JSON」（见二③，刻意）。