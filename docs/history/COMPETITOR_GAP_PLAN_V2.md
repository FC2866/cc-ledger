# 对标「薄荷记账」的改进方案（V2）

> 对照对象：竞品 App（包名 `melandru.lonicera`，界面自称「薄荷」）的 16 张内部截图。
> 我们的基线：`0.2.2+14`，lib 145 文件 38,819 行，test 103 文件 1082 用例，analyze 0 error 0 warning，60 张 golden 截图。
>
> **落地状态：批 0 / 1 / 1b / 2 / 3 全部已实现**，见 `docs/UI_POLISH_REPORT_V12.md`。本文档保留为决策记录。
> 前提沿用 V1：**不做会员板块、不做付费墙、不做云账号体系**。下面所有条目都是从竞品的普通页面里挑出**功能内核**，去掉付费外壳。
> 本文件只是方案。按既有约定，等你点名做哪一批之后再动代码。

---

## 一、结论先行：如果只做四件事

| 序号 | 做什么 | 为什么是它 | 成本 |
| --- | --- | --- | --- |
| 0 | **记账页改成两级提交**（键盘展开时按钮变「确定金额」，按完自动收起） | 现在敲完金额，最显眼的那个按钮干的是「记账」，想收起得去找金额条右侧 24px 的箭头（`custom_keypad.dart:278-288`）。按钮语义和用户此刻的意图正好相反 —— 输完钱下一步九成是选分类，不是立刻落库。这一条不是「缺功能」，是「现在用着就别扭」，所以排在最前面 | 约 90 行，0 张表变更，破 4 张键盘态截图 |
| 1 | **复盘页的支出排行，点了能进「已筛好的流水」** | 现在 `_RankRowState` 的 `onTap` 是 `_toggle`（`analytics_screen.dart:446`），点一下只是本页高亮一行。用户看到「餐饮 ￥1280 · 23%」，下一个动作必然是「哪几笔」，而这一步在 App 里是死的：要回首页 → 进流水页 → 点筛选 → 展开分类组 → 勾「餐饮」→ 应用，五步。竞品每一个统计卡都能点进明细。 | 约 90 行，0 张表变更 |
| 2 | **项目看板补「已归档」分区** | `ProjectListNotifier.build()` 只取 `getActive()`（`project_providers.dart:13`），`archiveProject` 之后那个项目就**在整个 App 里消失了** —— 不能看、不能恢复、连它还有多少流水都查不到。而 `unarchiveProject()`（`:32`）早就写好了，只是没有按钮。账户页已经有「已停用（N）」折叠区（`account_list_screen.dart:116-128`），照抄即可。 | 约 120 行，0 张表变更 |
| 3 | **首页两个数字：环比与剩余日均** | `summary_card.dart` 只显示本月支出/收入的绝对值，「这个月花得比上月多还是少」要用户自己记；预算环只说「剩 ￥1200」（`budget_ring.dart:98-100`），不说「还有 12 天，一天能花 100」。数据全在库里，`dashboardTrendProvider` 已经在算 6 个月，只差一次上月汇总和两行文字。 | 约 110 行，0 张表变更 |

这四条加起来约 410 行、不动一张表、不动金额与事务口径。P0-0 补的是「交互顺序不对」，其余三条补的都是「功能已经存在、用户摸不到」的洞。

---

## 二、这一轮 16 张截图逐条判断

| 截图 | 竞品做了什么 | 我们的现状 | 判断 |
| --- | --- | --- | --- |
| 1「更多」页 | 两组四宫格：往来管理（借入/借出/报销/往来）、计划管理（周期/分期/预算/存钱），每格图标 + 标题 + 一行灰副标题 | 有周期计划、预算；无往来、无分期、无存钱目标 | **部分学**：见 P2-3 备注，本轮不做（往来要新表 + 债权口径，分期是拆分交易的变体） |
| 2 统计页 | 三张大卡（分类环 / 日趋势 / 月度收支）**各自可点进独立详情页**，底部写「17 个统计面板」 | 单页长滚动 5 段，全部展开在同一屏 | **学一半**：不做可配置面板，只做「排行点进明细」，见 P0-1 |
| 3 账户空态 | 插画 + 一句话 + 大胶囊「添加账户」 | 已有空态组件 `EmptyStateWidget` + 主按钮 | 已有，不动 |
| 4 首页 | 支出大数字带 `+0.0%` 环比、迷你折线、最近交易、11 月预算环（剩余/预算/支出/**剩余日均**）、日历视图 | 有迷你折线（`BalanceSparkline`）、最近交易、预算环；**无环比、无日均、无日历视图** | **学**：见 P1-1。日历视图不做（那是第三种列表形态，收益低） |
| 5 分类页 | 支出/收入/转账三胶囊，每行图标 + emoji + 名称 + **百分比 + 笔数徽章** + 可展开箭头 | 网格 4 列，只有图标 + 名称（`category_manage_screen.dart:432`），无笔数无占比 | **学**：见 P1-2 |
| 6 项目页 | 列表 + 底部「0 个归档项目 >」入口 + 三条操作说明 | 只有 active 列表，归档即消失（`project_providers.dart:13`） | **学，优先级高**：见 P0-2 |
| 7 标签页 | 同结构 + 「0 个归档标签 >」 | `tag_manage_screen.dart` 有笔数（`queryTagCounts`）无归档 | **不学归档**：`tags` 是 `transactions.tags` 里的逗号分隔串，没有独立表也没有 status 列，加归档要建表 + 迁移 + 改全库查询口径，为一个低价值开关不划算 |
| 8 导入页 | 四条编号说明 + 大胶囊「选择导入文件」+ 红字「智能识别，无需模板…99%」 | 已有 CSV 导入三段式（粘贴 / 从导出目录挑 / 预检 + 快照 + 写入） | 已有，不动 |
| 9 账本详情 | 封面图 + 一句话 + 总资产/总支出/总收入 + 元信息行 + 数据管理计数表 | `ledger_stats_screen.dart` 已有三组九行计数 | 已有，不动（封面图属于「漂亮主题」，不做） |
| 10 桌面小组件 | 带背景图的 widget 预览 | 无 | **不学**：要原生 Android AppWidget + 跨平台通道，与「Flutter 单栈」冲突 |
| 11 货币 | 系统/股票/商品三类，国旗 + sparkline + 汇率 + 涨跌 | 单一人民币 | **不学**：汇率表 + 每笔币种 + 换算时点口径，是另一个产品的规模 |
| 12 手册 | 12 条图文教程 + QQ 群 | 无 | **不学**：文档该在 README，不该在 App 里再写一遍 |
| 13 设置 | 账号管理 / 记账设置组（主题·暗夜·记账提醒·快捷方式·显示语言）/ 自动同步·删除账户 / 关于 | 有主题（深/浅/跟随）、同步、分类账户项目周期、数据管理 | **记账提醒不学**：要 `flutter_local_notifications` + 通知权限 + 各 ROM 白名单，本地记账的核心是「手动那一笔的自觉」 |
| 14-16 VIP | 五年 ¥99，24 项权益九宫格 | 无付费墙 | 逐条判断见 V1 第二节，本轮新增的只有「拆分交易」与「图片附件」，两者都已在 V1 判为「学但排在后面」 |

**明确不学**：会员/付费墙、多币种、桌面组件、图文手册页、底部五 tab 改版、定时通知、回收站、AI 记账、往来/分期。

---

## 三、逐条方案

### P0-0　记账页：键盘展开时底部按钮改成「确定金额」，按完自动收起

**现状（这一条是你提的，也是本轮唯一一条「现在用起来就难受」而不是「缺功能」的）**：

- 键盘展开后，底部那条常驻按钮的文案是 `action + ' · ￥' + Money.formatCents(cents)`（`add_transaction_screen.dart:867-869`，`action` 取 `_isEditing ? '保存修改' : '确定记账'`），`onPressed: (_saving || !hasAmount) ? null : _save`（`:875`）—— **它只有一个语义：记账**。用户在键盘上敲完 12.5，想让出屏幕去看分类，只能去点金额条右侧那个 24px 的箭头（`custom_keypad.dart:278-288`，`Icons.keyboard_arrow_down_rounded`），或者点内容区的空白（`add-tx-pad-scrim`，`add_transaction_screen.dart:619-626`）。
- 也就是说：**敲完钱之后，最显眼的那个按钮干的是「记账」，想「收起」得去找一个箭头。** 用户刚输完金额，下一个动作在九成情况下是「选分类 / 选账户 / 写备注」，不是「立刻落库」。按钮的语义和用户此刻的意图正好相反，这就是别扭的来源。
- 键盘主键是 `=`（`custom_keypad.dart:203-214`，`semanticLabel: '计算'`，只在 `enabled && controller.canFold` 时可按）—— 它只负责把 `12+5.5` 折成 `17.5`，不收起键盘。所以「算完」和「收起」是两件事，用户要按两次。
- 键盘四行是 `7 8 9 ⌫ / 4 5 6 C / 1 2 3 + / − 0 . =`（`custom_keypad.dart:104-131`），16 个键塞满，**没有位置再放一个「收起」键**，除非把 `+` 或 `−` 挪走 —— 那会让算式输入变残废。

**改法：一个按钮，两种语义，跟着键盘状态走。**

1. `_buildSubmitBar`（`add_transaction_screen.dart:849-889`）里按 `_padCollapsed` 分两支：
   - **键盘展开 + 金额 > 0** → 文案 `'确定金额 · ￥XX'`，`onPressed: _confirmAmount`。
   - **其余情况（键盘收起 / 金额为 0）** → 文案 `'确定记账 · ￥XX'`（编辑态 `'保存修改 · ￥XX'`），`onPressed: _save`，逻辑完全不动。
2. 新增 `_confirmAmount()`：`if (_amount.hasOperator && _amount.canFold) _amount.fold();` → `setState(() => _padCollapsed = true);` → `_scroll.animateTo(0, ...)` 把内容区拉回顶部（分类在顶部，收起后用户第一眼就该看到它，而不是停在被键盘顶上去的位置）。
3. **key 保持 `add-tx-submit` 不变**。理由很实际：现有三处测试只是 `expect(find.byKey(ValueKey('add-tx-submit')), findsOneWidget)`（`test/shared/ui_touchup_test.dart:359`、`test/stress_and_edge_cases_test.dart:513`），没有任何一处「在键盘展开时点它并期望落库」。改成两态语义不会破它们；换 key 反而要把这几处全改一遍，还得给新 key 补测试。
4. 展开态的金额条箭头从「一个 24px 图标」升级成「图标 + 文字」：`收起 ⌄`（`labelSmall` / `onSurfaceVariant`）。第一级提交已经把主路走顺了，箭头降级成**第二出口**（金额还没输完就想看下面时用），但不能再是唯一出口，也不能只有一个看不出含义的箭头。收起态保留 `展开 ⌃`。
5. 校验失败的行为不动：`_save` 里 `_validate` 返回错误时仍然 `_padCollapsed = false`（`:478-485`），红字贴在金额下面、键盘摊开 —— 这条本来就是对的，别为了「自动收起」把它一起改了。

**为什么不是「键盘上再加一个收起键」**：16 个键已经排满，硬塞第 17 个要么压扁按键（320 屏单键会掉到 46px 以下，误触率明显上升），要么挪走 `+` / `−`（算式输入是记账页的核心能力，`AmountInputController` 的 `fold` / `canFold` 全是为它写的，挪走等于自废）。而底部那条按钮本来就有 52px 高、全宽、拇指正好落在那儿 —— 把它的语义改对，比新加一个控件省事得多。

**为什么不是「敲完金额自动收起」**：那样用户就看不到自己刚敲的数字了。`12+5.5` 敲完立刻收成 `17.5` 并收起键盘，用户想改一位数就得重新展开。第一级提交是**用户主动说「我输完了」**，这个确认动作本身有价值。

**代价**：约 90 行（`_confirmAmount` 25、提交条两态 30、箭头加文字 15、滚动复位 10、注释 10）。0 张表变更。

**破哪些测试 / 截图**：

- 三处 `findsOneWidget` 断言不破（key 未变）。
- `test/features/transactions/add_transaction_rules_test.dart:122-152` 断言的是 `amount-bar` 与 `add-tx-pad-dim` 的透明度，不碰提交条，不破。
- `test/shared/widgets/custom_keypad_test.dart:42` / `:188` 测的是 `keypad-primary` 的位置与可用性，不破。
- **需要新增 4 例**：① 键盘展开且金额 > 0 时按钮文案是「确定金额」；② 点它之后 `add-tx-pad-dim` 的 opacity 回到 0、金额已折叠成结果、库里流水数**仍是 0**（最关键的一条：第一级绝不能落库）；③ 收起后再点同一个按钮才落库，且文案已变成「确定记账 · ￥XX」；④ 编辑态文案是「保存修改」。
- **golden 会破 4 张**：`04b-add-transaction-keypad.png`、`04c-add-transaction-keypad-320.png`、`16b-add-transaction-keypad-light.png`、`40-add-transaction-tag.png` —— 这四张都是键盘展开态拍的，底部按钮文案会从「确定记账 · ￥12.50」变成「确定金额 · ￥12.50」，金额条右侧还会多出「收起」两个字。`03` / `04` / `16` / `24` 是折叠态，不破。

**风险**：

1. **两级提交会不会让用户以为没记上**。第一级按完只是收起，不落库。缓解：文案写「确定金额」而不是「确定」或「完成」；收起后底部按钮立刻变成「确定记账 · ￥12.50」，同一位置、同一个按钮，用户不会找不到第二步。
2. **金额为 0 时键盘展开**：此时第一级不该亮（`hasAmount` 为假），按钮保持置灰的「确定记账」，与现在一致。
3. **转账**：`_validate` 对转账要求转出 + 转入两个账户（`:455-457`），第一级不校验这些 —— 它只管金额。这是对的：用户输完金额时还没选账户，那时候报「请选择账户」是在催一件他本来就要做的事。

### P0-1　复盘排行点进「已筛好的流水」

**现状**：

- `analytics_screen.dart:426` 的 `_RankRowState` 只有一个 `bool _focused`，`:429` `void _toggle() => setState(() => _focused = !_focused);`，`:445-446` 的 `InkWell(key: ValueKey('analytics-rank-tap-' + slice.id), onTap: _toggle)` —— 点一下只把这一行染成本分类的浅底色，不产生任何导航。
- `transaction_list_screen.dart:34` `const TransactionListScreen({super.key});`、`:36` `static Future<void> push(BuildContext context)` —— **不接受任何筛选参数**；筛选只能通过全局 `transactionFilterProvider`（`filter_providers.dart:26`）设置，而目前全项目只有一处 `setFilter` 调用（`transaction_filter_sheet.dart:137`）。
- `RankSlice` 已经带 `key`（分类/账户/项目/标签的 id）、`label`、`amountCents`、`count`、`share`（`analytics_ranking.dart:42-67`），跳转需要的 id 就在手里。

**改法**：

1. 在 `analytics_screen.dart` 里加私有方法 `_openRanked(BuildContext context, WidgetRef ref, RankSlice slice)`：按当前维度（`rankingDimensionProvider`）拼 `TransactionFilter`：
   - 分类维度 → `copyWith(categoryIds: {slice.key})`
   - 账户维度 → `copyWith(accountIds: {slice.key})`
   - 项目维度 → `copyWith(projectIds: {slice.key})`
   - **标签维度不跳**（见下）；`null` key 的「未分类 / 未归属」切片也不跳
2. 日期区间取复盘页当前正在统计的那一段（`analytics_providers` 里已有的 `startMs` / `endMs`），一起写进 filter，否则跳过去是「全时段餐饮」，和刚才看到的 ￥1280 对不上，用户会以为数字错了。
3. `ref.read(transactionFilterProvider.notifier).setFilter(filter)` 之后 `TransactionListScreen.push(context)`。
4. 行尾加一个 `Icons.chevron_right_rounded`（14px，`onSurfaceVariant`，`AppTheme.iconSm` 以下取 14）—— 现在行里只有一个百分比和一个金额，视觉上完全不像可点。
5. `_focused` 状态与 `_toggle` 保留给**标签维度**（那一维度仍然只做本页聚焦）。这不是妥协：标签筛选在 `TransactionFilter` 里没有字段（只有 `keyword`，而 keyword 是 `note OR raw_input OR tags` 三列模糊匹配，用它跳过去会带进一堆备注里恰好含该词的流水，数字对不上比不跳更糟）。

**为什么用全局 filter 而不是给 `TransactionListScreen` 加构造参数**：加参数意味着「页面自带筛选」和「全局筛选」两套来源，`_FilterSummaryBar`（`transaction_list_screen.dart:346`）、`_CountBar`（`:313`）、批量操作全都读全局那一个，两套来源迟早打架。全局 filter 本来就是「用户在会话里设的条件」，跳转只是替用户按了那五步。

**代价**：约 90 行（跳转方法 35、chevron 10、标签维度分支 15、日期区间透传 20、注释 10）。0 张表变更。

**破哪些测试 / 截图**：

- `test/features/analytics/analytics_screen_test.dart:210` 的 `expect(taxi.dy, lessThan(food.dy), reason: '花得多的排前面')` 与排序断言不受影响（不动布局顺序）。
- 需要新增用例：tap 排行行之后 `transactionFilterProvider` 的 `categoryIds` 等于该切片 id、且导航栈顶是 `TransactionListScreen`。测试里要套 `MaterialApp` + `Navigator`，否则 `Navigator.of` 抛。
- **golden 会破 2 张**：`06-analytics.png`、`17-analytics-light.png`（多一个 chevron）。`45-analytics-ranking-account.png` 也带排行行，会一起破，共 3 张。

**风险**：跳过去之后筛选是全局的。回首页不受影响（首页 `_TransactionList` 读的是 `transactionListNotifierProvider`，不吃 filter），但**再进流水页会带着这个筛选**。这一点和用户自己用筛选面板设的条件行为一致，且流水页顶部 `_FilterSummaryBar` 有清除入口，所以可接受 —— 但要在报告里写明，别当成 bug 被人踩到。

### P0-2　项目看板补「已归档」分区

**现状**：

- `project_providers.dart:13` `return ref.watch(projectDaoProvider).getActive();` —— 看板只认 active。
- `project_hub_screen.dart:125` 长按卡片 → `_confirmArchive`（`:154`，弹窗文案「「X」将从看板移除，历史流水保留。」+ key `project-archive-confirm`）。归档之后：看板里没有它、`projectMetricsAllProvider` 只算 active、设置里的「项目」计数 `ProjectDao.count()` 却是**全部**（含归档）。用户此刻唯一能确认「这个项目还在」的地方是数据管理页的一个数字。
- `unarchiveProject()`（`project_providers.dart:32`）已经写好并在 `ProjectDetailScreen` 里用过（详情页对已归档项目有「取消归档」），但**没有任何入口能进到那个详情页**。

**改法**：

1. 新增 `archivedProjectListProvider`（`FutureProvider<List<ProjectModel>>`）：`(await dao.getAll()).where((p) => !p.isActive).toList()`。**不改 `ProjectListNotifier` 的返回类型** —— 那个被 4 个测试和 3 处 UI 依赖，改它等于把 0 风险的改动变成 4 处返工。
2. `_ProjectList` 的 `itemCount: projects.length + 1` 改成 `+ 2`，末尾插 `_ArchivedSection`：折叠标题「已归档（N）」key `project-archived-header`，展开后每张 `ProjectCard` 右侧一个「恢复」`TextButton` key `project-restore-<id>`，点了走 `unarchiveProject`。
3. 折叠态用 `AnimatedSize` + `AppTheme.motionBase` / `motionCurve`（与 `_ArchivedHeader`（`category_manage_screen.dart:570`）一致），不新增动效档位。
4. 归档数量为 0 时整块 `SizedBox.shrink()` —— 空着写「已归档（0）」是给用户制造一个永远点不开的入口。

**代价**：约 120 行（provider 12、折叠区 70、卡片右侧按钮 15、注释 23）。0 张表变更。

**破哪些测试 / 截图**：

- 无专属 `project_hub_screen_test.dart`（现只有 `project_dao_test` / `project_card_test` / `project_detail_screen_test` / `project_metrics_test`），所以**不破任何既有测试**，只需新增。
- **golden 会破 2 张**：`10-project-hub.png`、`20-project-hub-light.png`（多一行折叠标题）。

**顺带核对的一处口径**：`ledger_stats_screen.dart:82` 的「项目」计数走 `ProjectDao.count()`，是全部（含归档）。文案写的是「项目 N 个」，没错，但和看板上能看到的数量对不上。改法是把那一行改成「项目 N 个（M 个已归档）」，一行字的事，不新增查询（`getAll()` 已在 `archivedProjectListProvider` 里查过）。

### P1-1　首页：环比与剩余日均

**现状**：

- `summary_card.dart:110-142` 的支出/收入是两个 `_Metric`，只有金额（`summary-expense` / `summary-income`），**没有与上月的对比**。`dashboardSummaryProvider`（`dashboard_providers.dart:44`）只查当前月一次库。
- `budget_ring.dart:96-108` 右侧 Column 两行：标题（`本月预算` / `本月超支`）+ 金额（`剩 ￥1200` / `+￥300`）。**没有日均**。`BudgetSnapshot`（`budget_status.dart:54`）字段只有 `limitCents` / `spentCents` / `remainingCents` / `progress` / `health`，没有「剩余天数」。
- 竞品首页那个 `+0.0%` 和「剩余日均」，两个都是纯派生量。

**改法**：

1. 新增 `dashboardPrevSummaryProvider`（`FutureProvider<DashboardSummary>`）：同 `dashboardSummaryProvider` 的写法，区间取上个月（`DateTime(month.year, month.month - 1)` 到 `DateTime(month.year, month.month)`；1 月时 `month - 1 == 0`，`DateTime` 会自动滚到上一年 12 月，不用特判）。**复用 `summarizeMonth`**，不新写聚合。
2. `_Metric` 增加可选 `String? deltaLabel` + `MoneyTone? deltaTone`，在金额下方一行小字（`labelSmall`，`FontFeature.tabularFigures`）：`+12.3%` / `-8.0%`。key `summary-expense-delta` / `summary-income-delta`。
3. 三条边界必须先想清楚，否则这个数字会撒谎：
   - **上月为 0**：不显示百分比，显示「上月无记录」。`(x - 0) / 0` 是 `Infinity`，`toStringAsFixed` 会打出「Infinity%」。
   - **本月为 0 且上月不为 0**：显示 `-100.0%`，这是真的。
   - **变化小于 0.05%**：显示 `±0.0%` 而不是 `+0.0%` —— 竞品那个 `+0.0%` 是个小瑕疵，正负号在零变化上没有信息量。
4. 颜色：支出增加用 `scheme.error` 的 70% 透明度、支出减少用 `scheme.primary`；收入反过来。**不能用 `MoneyTone` 直接套** —— 那个是给金额定的，语义是「支出是红的」。
5. 日均：`budget_ring.dart` 右侧 Column 加第三行 `剩余日均 ￥XX`，key `budget-ring-daily`，`labelSmall` / `onSurfaceVariant`。算法：`remainingCents / daysLeft`，`daysLeft = DateTime(month.year, month.month + 1, 0).day - DateTime.now().day + 1`（含今天）。三条不显示的条件：`limitCents <= 0`（没设预算）、`health.isOver`（已经超了，日均没有意义）、`month` 不是本月（翻到历史月份时「剩余天数」不存在）。
6. 除法一律 `~/`（int 分），不要转 double 再 round —— 全项目的金额口径是 int 分，这里破例就是给以后的对账埋雷。

**代价**：约 110 行（prev provider 25、delta 组件 45、日均 25、边界注释 15）。0 张表变更。

**破哪些测试 / 截图**：

- `test/features/dashboard/summary_card_hierarchy_test.dart` 断言的是三块指标的主次字号与顺序，加一行小字不改字号层级，但**如果它断言了 `_Metric` 的子节点数量会破**，需要先读一遍。
- `test/features/budget/budget_ring_test.dart` 6 例断言 `budget-ring-percent` / `budget-ring-remaining` / 「本月超支」/ 「100%」，加第三行不改这些，**理论上不破**；但 `:43` 的 `budget-ring-unset` 分支必须保持原样（没设预算时不显示日均）。
- **golden 会破 5 张**：`01-dashboard.png`、`13-dashboard-320.png`、`15-dashboard-light.png`、`23-dashboard-light-320.png`、`41-dashboard-budget-ring.png`。其中 320 宽那两张最需要目检：支出/收入两列各约 130px，`-100.0%` 加 14px 字号能不能放下。

**风险**：`dashboardPrevSummaryProvider` 是第二次查库。当前 `dashboardSummaryProvider` 已经刻意只查一次，再加一次等于首页首帧两次往返。缓解：两者并行（Riverpod 天然并行，只要不在同一个 provider 里 `await` 串联），且都走 `ledgerRevisionProvider` 失效，不会出现「本月更新了、上月还是旧的」。

### P1-2　分类页：笔数与占比

**现状**：

- `category_manage_screen.dart:432` `static const int _columns = 4;`，`:441-442` 按 `cellWidth` 算格子；`:470` `_CategoryTile` 里只有圆底图标 + 归档角标 + 名称（`:552-561`）。
- `CategoryDao`（`category_dao.dart`）只有 `getAll` / `getByType` / `count` / `getById` / `insert` / `update` / `delete`，**没有任何按分类的金额聚合**。

**改法**：

1. 新增 `lib/features/analytics/data/category_aggregate_dao.dart`（放 analytics 而不是 transactions：它服务的是统计口径，`CategoryDao` 的职责是分类的增删改查）：
   `Future<Map<String, CategoryAggregate>> aggregateByCategory({required int startMs, required int endMs, required CategoryType type})`，一条 SQL：`SELECT category_id AS cid, SUM(amount) AS s, COUNT(*) AS c FROM transactions WHERE type = ? AND date >= ? AND date < ? GROUP BY category_id`。
   `CategoryAggregate{amountCents, count}`。
2. **分母必须只算同一类型**：支出页的占比分母是「本月支出总额」，收入页是「本月收入总额」。不能混算 —— 一笔 8000 的工资会把所有支出分类压成 1%，那是错的。
3. **transfer 不计入**：`WHERE type = ?` 天然排除了 transfer（`TransactionType` 三值），这里要写注释说明「转账不是支出，它只是钱从左手到右手」，否则以后有人放宽成 `type != 'income'` 就悄悄把转账算进支出了。
4. 格子名称下加一行 `12 笔 · 23%`：`labelSmall`(11) / `onSurfaceVariant` / `tabularFigures` / `maxLines: 1` / `TextOverflow.ellipsis`。4 列在 390 屏上每格约 78px，`12 笔 · 23%` 在 11 号字下约 62px，能放下；超过 100 笔写 `99+ 笔`（再长就省略号了，省略号比 `99+` 更难看懂）。
5. 无数据时不显示这一行（不是显示 `0 笔 · 0%`）—— 0 是事实，但它占掉一整行去说「这个分类没被用过」，不如让格子矮一点。
6. 数据来源的月份：跟 `dashboardMonthProvider` 走，还是固定本月？**固定「本月」**，并在分类页顶部写一行小字「统计区间：2026 年 11 月」。分类页是配置页，跟着首页翻月会让「我改个分类名，数字怎么全变了」变成常驻困惑。

**代价**：约 150 行（DAO 55、聚合 provider 20、格子多一行 25、空态与截断 20、注释 30）。0 张表变更。

**破哪些测试 / 截图**：

- `test/features/settings/category_manage_screen_test.dart` 断言格子文本与归档角标，多一行文本**可能**让「找到 X 个 Text」类断言变数，需要先读。
- **golden 会破 2 张**：`08-category-manage.png`、`22-category-manage-light.png`（格子变高，整页高度变，滚动位置也跟着变）。

**风险**：`SUM(amount)` 走的是 `transactions.date` 区间，而 `date` 是毫秒戳整数列，有索引（`idx_transactions_date`）。分组聚合在十万条流水上是几十毫秒级，不需要缓存。但如果以后分类页要做「按月看趋势」，那才需要预聚合表 —— 现在不做。

### P2-1　导入只写一条操作日志

**现状**：

- `csv_import_service.dart:226-243` 逐条 `await _transactions.insertTransaction(...)`；而 `transaction_dao.dart:44-64` 的 `insertTransaction` 在事务里除了插行、改余额，还 `_writeLog(txn, action: OperationAction.create, ...)`（`:56`）。
- 于是导入 50 笔 = 50 条「新增」日志，日志页（`operation_log_screen.dart` 按天分组）当天会被这一批刷满，用户真实的手工记账记录被埋掉。
- 顺带一个口径问题：`OperationAction`（`operation_log_model.dart:13-22`）有 9 个值，唯独没有「批量导入」。而 `batchUpdate` / `batchDelete` 是有的 —— 说明当初就想到了批量，只是导入这条路走的是逐条。

**改法**：

1. `OperationAction` 加一个 `bulkImport('bulk_import', '批量导入')`。DDL 的 `action` 列**没有 CHECK 约束**（`ddl.dart:235` 是 `action TEXT NOT NULL`），所以不需要迁移，老版本读到未知值会经 `fromValue` 降级成 `update`（`:31-36`），不会崩。
2. `TransactionDao` 新增 `importTransactions(List<TransactionModel> rows)`：外层一个 `_db.transaction`，循环 `txn.insert` + `_applyBalance`，**最后只写一条日志**：summary 写「导入 N 笔流水（支出 X 笔 / 收入 Y 笔）」、`amount_cents` 写支出合计、`detail` 存前 50 个 id 的 JSON 数组。
3. **失败语义要显式定，不能含糊**：现有 V10 的取舍是「一笔一个事务，一条失败其余继续」。改成一个大事务就变成「一条失败全回滚」。折中方案：**分块，每块 50 条一个事务**，块内失败则整块回滚并记入 `failed`，块间互不影响。这样 50 笔以内（绝大多数场景）只有 1 条日志，超过 50 笔每 50 笔一条，既压住了日志刷屏，也保住了「部分成功」的能力。
4. 日志页 `_LogRow` 的 `_toneOf`（`operation_log_screen.dart:289`）给 `bulkImport` 用 `scheme.tertiary`（和 `budgetSet` 同色，都是「一次动作改了多个数」）。

**代价**：约 130 行（DAO 65、枚举 1、日志文案 20、颜色 5、测试改造 40）。0 张表变更。

**破哪些测试**：

- `test/core/csv_import_service_test.dart` 里「写入失败单独记」那一例：分块之后失败判定从「单条」变成「单块」，用例要改成构造一条会失败的块，并断言其余块仍写入。
- `test/features/logs/operation_log_text_test.dart` 需要补 `bulkImport` 的文案用例（现有 19 例是逐 action 覆盖的）。
- **不破 golden**（`44-operation-log.png` 用的是手工记账日志，不含导入）。

### P2-2　复盘页三段卡拆独立详情页 —— 本轮不做

竞品统计页是三张卡各进一个页面。我们的复盘页是单页长滚动，看起来是「没做完」，其实是刻意的：五个段（趋势 / 本月 vs 上月 / 每日 / 排行 / 逐月对比）彼此参照着看才有意义 —— 看到 11 月比 10 月多花 40%，下一眼就想知道多在哪几天、哪几类，同屏就能对上。拆成三个页面，用户要来回退。

拆的成本约 600 行（3 个页面 + 3 套 provider + 路由 + 各自的空态），收益主要在「17 个可配置面板」那种形态 —— 而那个我们不做。**只做 P0-1 的「排行点进明细」就够**，因为那一步解决的是「想看具体哪几笔」，不是「想看更多角度」。

---

## 四、口径核对表（改之前先对这张表）

| 口径 | 现行规则 | 出处 | 本轮是否会碰 |
| --- | --- | --- | --- |
| 资产结余 | 资产合计 − 负债合计（负债按负数计入） | `account_model.dart:85` `netContributionCents`、`net_worth.dart:37` `totalCents` | 不碰 |
| 本月支出 / 收入 | 只算 `type` 对应的那一种，`transfer` 不计 | `dashboard_summary.dart:46` `summarizeMonth`、`budget_dao.dart:271` | P1-2 新增的分类聚合沿用这条 |
| 分类占比分母 | **同类型**本月总额（支出配支出、收入配收入） | 本轮新增 | 是，P1-2 |
| 环比 | (本月 − 上月) / 上月；上月为 0 时不给百分比 | 本轮新增 | 是，P1-1 |
| 剩余日均 | `remainingCents / 剩余天数`（含今天），int 分整除 | 本轮新增 | 是，P1-1 |
| 项目统计 | 归档项目不进看板与 `projectMetricsAllProvider`，但 `ProjectDao.count()` 是全量 | `project_providers.dart:13`、`project_dao.dart:60` | 是，P0-2 顺带修文案 |
| 停用账户 | 余额仍计入净值（`assetCents` / `liabilityCents`），但不进 `activeCents` | `net_worth.dart:44-67` | 不碰 |
| 归档分类 | 历史流水保留归属，统计照算，只是不出现在选择器里 | `archivedCategoryIdsProvider`（`dashboard_providers.dart:178`） | 不碰 |
| 备份白名单 | 六表：accounts / categories / projects / budget_months / category_budgets / transactions | `backup_data_engine.dart` `tableOrder` | 不碰（本轮 0 表变更） |

---

## 五、分批与验收

| 批 | 内容 | 代码量 | 新增测试 | golden 变动 |
| --- | --- | --- | --- | --- |
| 批 0 | P0-0 记账页两级提交 | 约 90 行 | 约 4 例 | 破 4 张（04b / 04c / 16b / 40） |
| 批 1 | P0-1 排行跳转 + P0-2 项目归档分区 | 约 210 行 | 约 9 例 | 破 5 张（06 / 17 / 45 / 10 / 20） |
| 批 2 | P1-1 环比与日均 + P1-2 分类笔数占比 | 约 260 行 | 约 14 例 | 破 7 张（01 / 13 / 15 / 23 / 41 / 08 / 22） |
| 批 3 | P2-1 导入合并日志 | 约 130 行 | 约 6 例 | 不破，新增 1 张（导入后的日志页） |

每批完成后跑四件套：

```bash
dart format --set-exit-if-changed lib test tools
flutter analyze lib test tools
flutter test
bash tools/shots.sh
```

验收标准（沿用 V9-V11 的口径）：

- `format` 0 changed；`analyze` 0 error / 0 warning（info 会随新代码增加，接受）；`flutter test` 全绿且用例数 = 1047 + 新增；`shots` PNG 张数 = 56 + 新增。
- 每张被改动的 golden 逐张目检，不能只看「跑通了」。
- 出一份 `docs/UI_POLISH_REPORT_V12.md`，并把 README / UI_SHOTS.md / RELEASE_CHECKLIST.md 的数字同步。

---

## 六、预判的坑

0. **两级提交的「以为自己记了」**：第一级按完只是收起，不落库。这是这一批唯一有真实风险的地方 —— 用户按了那个大按钮，以为账记完了，锁屏走人。三条护栏：文案必须是「确定金额」而不是「确定」（「确定」什么都能确定，等于没说）；收起后同一位置的按钮必须立刻变成「确定记账 · ￥12.50」（位置和形态都不变，只有字变了，眼睛不会漏）；`AppToast` 不能在这时候弹「已保存」，一个字都不能提落库。测试里必须有一条专门断言「第一级按完 `TransactionDao.count()` 仍是 0」，把这条写进测试，以后谁改都不会破。
1. **排行跳转后筛选残留**：`transactionFilterProvider` 是全局的，跳过去再回首页不影响（首页不吃 filter），但再进流水页会带着它。要么接受（与用户手动设筛选行为一致），要么在 `TransactionListScreen.push` 前记一份「这是跳转带来的」标记，退出时清掉 —— 后者要动 filter 的数据结构，本轮接受前者。
2. **环比除零**：上月为 0 时 `Infinity` 会以「Infinity%」显示在首页，这是最容易漏的一条。
3. **320 窄屏**：`-100.0%` 放在 130px 宽的列里，`labelSmall` 之外还要留 `_Metric` 的左右 padding。批 2 之后必须目检 `13-dashboard-320.png` 和 `23-dashboard-light-320.png`。
4. **分类占比的分母**：混算收入与支出是最容易犯也最难被发现的错 —— 数字看起来「有点小但也没错」，直到有人问「为什么所有分类加起来不是 100%」。
5. **导入分块的失败语义**：从「逐条」变成「每 50 条一块」，中间态是「前 3 块成功、第 4 块回滚」。提示文案必须说清「已导入 150 笔，50 笔失败」，不能只报总数。
6. **归档项目恢复后的 metrics**：`projectMetricsAllProvider` 只算 active，恢复一个项目会让整张表的回本进度重算。`unarchiveProject` 已经 `_afterWrite()` 里 `invalidateSelf` + `bump()`，但看板那一段的 `metrics` 是从 `projectMetricsAllProvider.valueOrNull` 取的，需要确认 bump 之后确实重建（V9 那个「逐项 bump 导致 ref 失效」的坑就是同类问题）。

---

## 七、需要你定的三件事

1. **做哪一批**（批 0 / 批 1 / 批 2 / 批 3，或全做）。我的建议是先做批 0 —— 它最小（90 行）、只碰一个文件、风险全部集中在文案与一条测试上，做完你就能在真机上按两下看顺不顺手，不顺再改文案也来得及。
2. **P0-1 的标签维度**：本轮按「不跳」处理（理由见 P0-1 改法第 5 条）。如果你希望标签也能跳，需要给 `TransactionFilter` 加 `tagIds` 字段并在 DAO 里加 `tags LIKE` 的精确匹配分支，成本从 90 行涨到约 200 行。
3. **P1-2 的统计区间**：方案里定的是「固定本月」，不跟首页翻月。如果你希望跟着首页月份走，改成 watch `dashboardMonthProvider` 即可，一行。
