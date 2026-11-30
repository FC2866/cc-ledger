# UI 精修第三批验证报告

> 版本 `0.2.2+11` ｜ 2026-11-29 ｜ 对应指令：`docs/UI_POLISH_PLAN_V2.md` 的 A4 / A5 / B3 / B4 / B5 / C3 / C5 / C6 / D3 / D4 / D5 / D6
> 第一批见 `docs/UI_POLISH_REPORT.md`，第二批见 `docs/UI_POLISH_REPORT_V2.md`。至此方案里 24 条全部落地。

## 一、总览

| 项 | 内容 | 状态 |
| --- | --- | --- |
| A4 | 按压铺开：胶囊 / 分类格 / 流水行等 8 处按下缩到 0.94 | 完成 |
| A5 | 键盘遮罩跟动：压暗层与面板同一条时间线，α 0.12 → 0.20 | 完成 |
| B3 | 骨架屏替换 5 处转圈（复盘 4 + 首页 1） | 完成 |
| B4 | 筛选空态给出「清掉筛选」出口 | 完成 |
| B5 | 分类区展开 / 收起用 AnimatedSize 跟动 | 完成 |
| C3 | 月份步进器抽成共用组件，复盘页挪进 body | 完成 |
| C5 | 空态文案统一成「一句为什么 + 一句怎么办」，10 处 | 完成 |
| C6 | 流水行圆饼图标 20 → 22 | 完成 |
| D3 | 日维度图：零值画 2px 底线，今天那根加描边与圆点 | 完成 |
| D4 | 月度热力图：7 列 × 5-6 行，四档着色，可点看当天 | 完成 |
| D5 | 摘要卡结余行尾挂 6 个月走势线，点击进复盘页 | 完成 |
| D6 | 对比百分比前加方向图标 | 完成 |

四件套：`dart format --set-exit-if-changed lib test tools` → **0 changed**；`flutter analyze lib test tools` → **282 issues，error 0 / warning 0**；`flutter test` → **+788 All tests passed**；`bash tools/shots.sh` → **36 张全过**。

规模：`lib` 116 个文件 30,101 行；`test` 67 个文件 19,030 行。

## 二、逐项

### A4 · 按压铺开

**问题**：方案里说的是「点下去要有个缩，不然手指按在胶囊上没有任何反馈」。第一批只给流水行与项目卡做了，胶囊类（筛选面板的 chip、周期账单编辑器的频率胶囊与日期格、分类选择格、抽屉里的项）还是死板一块。

**改法**：`lib/shared/widgets/pressable_scale.dart`（69 行）本来就有 `scale` 参数，这轮只做「铺开 + 选值」：

- 高频小元件一律传 `scale: 0.94`（胶囊、日期格、分类格、抽屉项）。0.94 是「看得见但不跳」的临界值 —— 再小一点，32 高的胶囊按下时视觉重心会偏。
- 大块卡片沿用默认 0.97（流水行、项目卡）。
- 内部 `AnimatedScale` 的时长取 `motionDuration(context, AppTheme.motionFast)`（120ms），曲线 `AppTheme.motionCurve`。

8 处落地：`transaction_filter_sheet.dart` 的 `_chip`、`recurring_plan_editor.dart` 的 `_Pill` 与 `_DayCell`、`category_selector.dart` 的 `_CategoryTile` 与 `_MoreTile`、`analytics_screen.dart` 的排行行、`profile_drawer.dart` 的抽屉项、`transaction_tile.dart` 的流水行、`project_card.dart` 的项目卡。

**踩坑**：`category_selector_test` 里原来用 `find.byType(AnimatedScale)` 数勾选圆点的形变，包了 `PressableScale` 之后同一个子树里出现了两个 `AnimatedScale`（按压层 + 勾选圆点），`every` 断言必然假。改成 `find.ancestor(of: 勾选圆点, matching: find.byType(AnimatedScale)).first` —— 勾选圆点的直接父级就是它自己的那一层，按压层在更外面。

**测试**：`transaction_filter_sheet_test.dart` 新增 2 例 —— 胶囊 `startGesture` 按住 160ms 后 `AnimatedScale.scale == 0.94`，松手回 1.0（**不能用 `tap`**，tap 在一帧内抬起，量不到中间态）；开了「减少动效」后按住仍是 1.0。

### A5 · 键盘遮罩跟动

**问题**：数字键盘浮上来时，底下内容被压暗 —— 但那层压暗是一块静态 `ColoredBox`，键盘滑上来 240ms、压暗瞬间到位，眼睛会看到「暗了一下，然后键盘才到」。

**改法**：`add_transaction_screen.dart`（1277 行，CRLF）压暗层改成 `AnimatedOpacity`，`opacity: _padCollapsed ? 0 : 1`，时长 `motionDuration(context, AppTheme.motionBase)`（200ms），曲线 `AppTheme.motionCurve`，与键盘的 `AnimatedSlide`（`motionPage` 240ms）同一条时间线起步。透明度同时从 0.12 提到 0.20 —— 12% 的黑在浅色主题上几乎看不出来，压暗形同虚设。

**踩坑**：这一层常驻树里（要靠补间），测试没法从「有没有」判断，只能从 `opacity` 判断。所以给 `AnimatedOpacity` 加了 `key: ValueKey<String>('add-tx-pad-dim')`。

**测试**：`ui_touchup_test.dart` 的「AddTransactionScreen 在深色 + 窄屏下渲染无溢出」补 2 条断言 —— 折叠态 `opacity == 0.0`，点 `amount-bar` 展开后 `== 1.0`。

### B3 · 骨架屏替换转圈

**问题**：复盘页四个区块、首页流水列表，加载中全是 `CircularProgressIndicator`。转圈只说明「在等」，不说明「等来的是什么形状」；而且这个圈一直在动，`pumpAndSettle` 永远等不到静止，测试里只能手动 pump 固定次数。

**改法**：新增 `lib/shared/widgets/skeleton_box.dart`（347 行），一套形状骨架：

| 组件 | 形状 | 用在哪 |
| --- | --- | --- |
| `SkeletonBox` | 基础块，1200ms 扫光 | 所有骨架的原子 |
| `SkeletonLine` | 按宽度比例的一条 | 文本行 |
| `SkeletonListTile` | 圆饼 + 两行文字 + 金额，默认 4 行 | 首页流水列表（传 3 行） |
| `SkeletonChart` | 6 根高低不一的柱 | 趋势区（180）/ 热力图占位（150） |
| `SkeletonCompareCard` | 3 行「标签 + 金额 + 比率」 | 本月 vs 上月（96） |
| `SkeletonRanking` | 序号 + 名称 + 金额 + 占比条，3 行 | 分类排行（96） |
| `SkeletonMonthGrid` | 月份 + 结余两列，2 行 | 逐月对比（96） |

扫光用 `Align(alignment: Alignment(-2.4 + 4.8 * value, 0)) + FractionallySizedBox(widthFactor: 0.55)` 的一道光带，底色 `surfaceContainerHigh`。深色 sheen 白 α0.10，浅色 α0.85（浅底上白光要够亮才看得见）。

**这是唯一一个无限循环动画**，所以必须能被关掉：`didChangeDependencies` 里读 `reduceMotion(context)`，为真则 `stop()` 且 `value = 0.5`（停在中间，静态也带渐变，不是一块死灰）。测试里只 `pump(Duration)`，不 `pumpAndSettle`。

替换 5 处：`analytics_screen.dart` 趋势区 / 对比卡 / 热力图占位 / 排行 / 逐月对比；`dashboard_screen.dart` 流水列表。

**踩坑 1（真溢出）**：`SkeletonListTile` 首版是 `Column`，在 320×480 的窄屏抽屉用例里报 `A RenderFlex overflowed by 10.0 pixels on the bottom.` —— 首页 `Expanded` 只给 182px，而三行 × (40 + `rowPadding` 上下 24) = 192。骨架屏溢出的代价比真内容更高：它出现在首帧，用户第一眼看到的就是那道黄黑条。改成 `ListView(shrinkWrap: true, physics: NeverScrollableScrollPhysics())`。
**踩坑 2（3px）**：`SkeletonRanking` 三行 × (23 + 10) = 99 > 96，最后一行不留 bottom padding 才刚好。
**踩坑 3（测试取尺寸）**：骨架块大量 `const`，同一个 widget 对象被多个 Element 复用，`tester.getSize(find.byWidget(...))` 会抛 `Bad state: Too many elements`。一律改成遍历 `find.byType(SkeletonBox).evaluate()` 取 `renderObject.size`。

**测试**：新增 `test/shared/widgets/skeleton_box_test.dart`（134 行 / 6 用例）—— 扫光 300ms 后位置变化、减少动效下停在 x == 0 且 `hasScheduledFrame == false`、尺寸圆角与底色、列表三行 40×40 圆饼、图表 6 根柱总高 180、三块结构骨架的高度与 3 条 6 高占比条。

### B4 · 筛选空态出口

**问题**：筛选后没有结果时，空态只写「没有符合条件的流水」，用户得自己想起来去右上角把筛选清掉 —— 而筛选按钮这时还带着一个数字角标。

**改法**：`transaction_list_screen.dart`（342 行）的 filtered 分支给 `TransactionListView` 传 `emptyActionLabel: '清掉筛选'` / `emptyActionIcon: Icons.filter_alt_off_rounded` / `onEmptyAction: () => ref.read(transactionFilterProvider.notifier).clear()`。`TransactionListView`（518 行）只在调用方明确传了动作时才出按钮 —— 明细页右下角本来就有 FAB，再给一个「去记一笔」是重复。

### B5 · 分类区展开跟动

**改法**：`category_selector.dart`（459 行）的 `Wrap` 外包 `AnimatedSize`（`motionDuration(context, AppTheme.motionBase)`，`alignment: Alignment.topCenter`）。`topCenter` 是关键：默认的 `center` 会让上面已经选好的格子在高度变化时上下抖。

### C3 · 月份步进器统一

**问题**：摘要卡上的「‹ 2026 年 11 月 ›」是自绘的 32×32 紧约束 `IconButton`，复盘页 AppBar 里是默认 48 的 `IconButton`，同一个交互两种手感；而且复盘页的步进器在 AppBar 里，切月份时标题栏跟着变，视线要往上跑。

**改法**：抽 `lib/shared/widgets/month_stepper.dart`（114 行）：`MonthStepper({label, onPrev, onNext, prevKey, labelKey, nextKey, trailing})`，内部 `_ArrowButton` 是 `IconButton(icon size 20, visualDensity compact, padding zero, constraints tightFor(32, 32))`。复盘页把步进器从 AppBar 挪到 body 顶部（AppBar 只留「复盘」），key 保留 `analytics-prev-month` / `analytics-month-label` / `analytics-next-month`，既有测试不用改。

**踩坑**：M3 有 40 的最小触摸区，`constraints: tightFor(32, 32)` 实际量出来是 **40×40**。测试断言必须写 40 并补一句 `lessThan(48)` 说明意图，否则读代码的人会以为写错了。

**测试**：新增 `test/shared/widgets/month_stepper_test.dart`（110 行 / 4 用例）—— label 用 `titleSmall`、两个箭头各回调一次、箭头 40×40 且 `Icon.size == 20`、`trailing` 可选。**踩坑**：不能拿 `AppTheme.dark.textTheme.titleSmall` 直接比 —— `ThemeData` 建好后会与 platform typography 合并，`debugLabel` 变成 `(whiteMountainView titleSmall).apply`。必须从 `Theme.of(element)` 取运行时样式。

### C5 · 空态文案统一

**规则**：一句说「为什么这里是空的」，一句说「怎么让它不空」，长句 ≤ 20 字。10 处：

| 位置 | 文案 |
| --- | --- |
| 复盘 · 分类排行 | 这个月还没有支出 / 记几笔，这里会按金额排出花得最多的几类。 |
| 复盘 · 逐月对比 | 记满两个月，这里逐月列出收支和结余。 |
| 首页 · 流水 | 这个视角还没有流水 / 记一笔，这里按天排好。 |
| 项目看板 | 新建一个，先投多少、何时回本都帮你算。 |
| 分类管理 | 新建一个，记账时直接选它。/ 工资、副业、报销，三五个够用。 |
| 账户 | 新建一个，流水都归到账户上。 |
| 待确认草稿 | 周期账单到期时出现，确认前不动账本。 |
| 周期账单 | 房租、会员、进货，设一次就不用重记。 |

**踩坑**：`draft_review_screen_test` 断言的是整句原文 `'不会动账本里的钱'`，改文案就红。改成断言语义 `'不动账本'` —— 测的是「有没有说清这笔不动账」，不是某一句具体措辞。

### C6 · 流水圆饼图标

`transaction_tile.dart` 里分类圆饼上的图标 20 → 22。20 在 40 的饼里四周留 10，看着像缩在里面；22 留 9，视觉上刚好撑住。

### D3 · 日维度图的零值与今天

**问题**：项目详情页的 14 天双柱图里，没有流水的日子是彻底空白 —— 分不清「这天没花钱」和「这天没数据」。而「今天」那根也没有任何标记，用户得数格子。

**改法**：`project_daily_chart.dart`（568 行）：

- 零值日画一条 2px 底线（`labelColor α0.25`，圆头），占满该日柱位 —— 有底就说明「这天在窗口里，只是没花」。
- 今天那根加 `RRect` 描边（`primary α0.55`，1.5px，左右各外扩 1.5）加柱底一个半径 2 的 `primary` 圆点。
- 新增 `today` 参数（默认 `DateTime.now()`），`todayStartMs = DateTime(y, m, d).millisecondsSinceEpoch` —— **必须用本地日零点**，用 UTC 会在时区边界错一天，而 `ProjectCalculator` 生成 `dayStartMs` 用的也是本地口径。

**测试**：新增 `test/features/projects/project_daily_chart_test.dart`（174 行 / 5 用例）—— 今天那槽的 `todayStartMs` 等于本地零点、`todayColor` 等于 `primary`；不传 `today` 时按本机今天算且 `todayStart % 86400000 != 0`（证明没用 UTC）；空天留在 `points` 里；入场动画 120ms 时 `progress` 在 (0,1) 且 `pumpAndSettle` 后为 1.0；全空窗口走空态。

### D4 · 月度热力图

**问题**：复盘页能看到「最近 6 个月」的柱、「本月 vs 上月」的对比、「分类排行」，但没有一个视角回答「这个月我是哪几天在花钱」。

**改法**：

- `lib/features/analytics/domain/analytics.dart`（239 行）新增 `DaySpendPoint`（`day` / `expenseCents` / `count`）与 `Analytics.dailySpend(transactions, month:)`：只统计 expense（转账与收入不算「花」），按 `DateTime(y, m + 1, 0).day` 补齐整月，空天补 0。
- `analytics_providers.dart`（86 行）新增 `dailySpendProvider`，照 `monthlyTrendProvider` 的模式 watch `analyticsTransactionsProvider` + `analyticsMonthProvider`。
- 新增 `lib/features/analytics/presentation/widgets/month_heatmap.dart`（305 行）：7 列（一…日）× 5-6 行，格宽 `(maxWidth - 5 * 6) / 7`，格高 = 格宽，圆角 6。四档按日均支出分位：`tierOf(cents, average)` —— `<= 0` → 0、`cents * 2 <= avg` → 1、`<= avg` → 2、`<= avg * 2` → 3、否则 4。超范围与未来的格子 `surfaceContainerHigh α0.4` 且**不包 `GestureDetector`**（点了没反应比点了没变化好）。
- 点一格，顶部固定 20 高的一行从「点一格看当天花了多少」变成「N 日 ￥x · N 笔」，再点同一格收起。
- 位置：复盘页「本月 vs 上月」之后、「分类支出排行」之前，标题「这个月每天」。

**踩坑（这轮最花时间的一处）**：四档透明度一开始只有一套值，深色下 `primary α0.10` 叠在 `#0F1115` 上几乎看不见，和 tier0 糊成一片；浅色反过来，α 一高就变成实心块。改成按 `theme.brightness` 分两套：深色 `0.16 / 0.34 / 0.56 / 0.82`，浅色 `0.10 / 0.28 / 0.50 / 0.75`。

**测试**：新增 `test/features/analytics/month_heatmap_test.dart`（146 行 / 8 用例）—— `tierOf` 四档阈值含边界、当月每天可点且 11 月没有第 31 格、点格报金额与笔数再点收起、没花钱写「没有支出」、今天之后的格子连点击层都没有、翻月清空选中、空 points 不占位。

### D5 · 结余走势线

**问题**：摘要卡的「资产结余」是一个孤立数字，看不出这半年是在往上走还是往下掉。

**改法**：

- `dashboard_providers.dart`（204 行）新增 `kSparklineMonths = 6` 与 `dashboardTrendProvider`：watch 账本 scope / 月份 / `ledgerRevisionProvider`，一次查库把六个月净额分桶（收入加、支出减、转账跳过）。项目模式下没有「资产结余」这个概念，返回空列表。
- 新增 `lib/features/dashboard/presentation/widgets/balance_sparkline.dart`（149 行）：56×18 的 `CustomPaint`，1.5px 折线不填充，末点 2px 圆点；正数用 `incomeColor`，末值为负用 `scheme.error`。少于两个点画一条居中的短横线，不报错。
- `summary_card.dart`（294 行）的 `_Metric` 加 `trailing` 槽，结余行尾部挂线并包 `InkWell` 点击进复盘页。`AnimatedSwitcher` 的金额部分抽成 `_value()`，行改成 `Row` 让线跟数字基线对齐。

**踩坑**：`InkWell` 的垂直内边距不能给 8 —— 8 + 18 + 8 = 34 > 结余数字的行高，摘要卡会长高。收到 3（3 + 18 + 3 = 24 < 28），行高仍由数字决定。

**测试**：新增 `test/features/dashboard/balance_sparkline_test.dart`（92 行 / 4 用例）—— 画布 56×18 不被撑大、正负两种颜色、空列表与单点不抛异常、`onTap` 非空才有点击层且回调一次。`summary_card_hierarchy_test.dart` 补 2 例：线与数字中心 dy 差 < 6（不把这一行撑高）、点击后进入复盘页。

### D6 · 对比方向图标

`_CompareRow` 的百分比前加 12px 图标：`arrow_upward_rounded` / `arrow_downward_rounded` / 0 时 `remove_rounded`。支出涨是坏、收入涨是好、结余涨是好 —— 颜色仍按语义走，图标只回答「往哪走」。百分比区固定 84 宽，加了图标不会把整行挤歪。

## 三、测试增量

| 类型 | 文件 | 用例 |
| --- | --- | --- |
| 新增 | `test/app/app_theme_scale_test.dart` | 10 |
| 新增 | `test/shared/utils/motion_test.dart` | 5 |
| 新增 | `test/shared/widgets/skeleton_box_test.dart` | 6 |
| 新增 | `test/shared/widgets/month_stepper_test.dart` | 4 |
| 新增 | `test/features/analytics/month_heatmap_test.dart` | 8 |
| 新增 | `test/features/dashboard/balance_sparkline_test.dart` | 4 |
| 新增 | `test/features/projects/project_daily_chart_test.dart` | 5 |
| 补用例 / 改断言 | `summary_card_hierarchy_test` / `transaction_filter_sheet_test` / `analytics_screen_test` / `ui_touchup_test` / `category_selector_test` / `draft_review_screen_test` / `profile_drawer_test` / `transaction_list_view_test` / `trend_chart_test` | +15 例，改 5 处断言 |

新增 7 个文件 42 例，既有文件补 15 例。总用例 731 → **788**（grep 计数 787，有 1 条在 `for` 循环里按数据行展开）。

`test/app/app_theme_scale_test.dart` 守的是浅色五级色阶（`#F6F7FA` / `#FFFFFF` / `#F1F3F8` / `#E7EAF2` / `#E2E6EF`）：三级底色各就各位、深色不串色、越「高」越灰（`computeLuminance` 递减）、相邻两级通道差在 4-12、`onSurface` 与 `onSurfaceVariant` 对底色的对比度 > 4.5、五档动效时长 120/200/240/260/420 递增。**踩坑**：`AppTheme.seed` 不存在（是私有 `_seed`），只能写字面量。

## 四、四件套

```
dart format --set-exit-if-changed lib test tools   → Formatted 184 files (0 changed)
flutter analyze lib test tools                     → 282 issues found. 0 error / 0 warning
flutter test                                       → 00:24 +788: All tests passed!
bash tools/shots.sh                                → 36 张全过，== PNG 张数: 36
```

282 条 info 构成：171 `prefer_interpolation_to_compose_strings` / 107 `deprecated_member_use`（Material 拆包）/ 2 `depend_on_referenced_packages` / 2 `unnecessary_import`。全部是历史欠账，非本轮引入。

## 五、截图

新增 2 张：`32-analytics-heatmap`（390×844 深色）、`33-analytics-heatmap-light-320`（320×640 浅色）。

热力图要看出效果，得有一整个月的日常支出 —— 但**不能并进 `seedLedger`**：那套数据是七笔有分类有备注的示例，首页与明细页的截图全靠它。所以单独加了 `seedDailySpread()`，只在 1 号到今天撒，金额按 `[20, 45, 90, 160, 320]` 循环、周末 +120、每三天跳一天留空白格 —— 有空白才看得出分档。

**踩坑**：普通 `Scrollable.ensureVisible` 只保证「露一行」，热力图六行会被顶到屏幕上方只剩两行。必须给 `alignment: 0.16` 并 `duration: Duration.zero`（有动画会跟 `_settle` 打架）。点的是 1 号不是今天 —— 今天在最后一行，点了会把整块再顶上去。

## 六、遗留

- `transaction_list_screen.dart` 的 `txlist-loading` 仍是转圈。B3 只覆盖了复盘页与首页：明细页这一处在筛选态下出现，用骨架屏会把「正在按条件筛」和「筛完了是空的」混起来，等有明确结论再动。
- 骨架屏是唯一一个无限循环动画。它能被「减少动效」关掉，但关掉后是静态渐变，不是真骨架 —— 静态渐变在深色下已经够用，浅色下略平。
- 107 条 `deprecated_member_use` 仍在等 Material 拆包的生态跟上。
