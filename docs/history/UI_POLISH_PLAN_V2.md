# UI 精修方案 v2（动效 / 交互 / 视觉 / 可视化）

> 基线：0.2.2+14，lib 145 文件 38,819 行，test 103 文件 1082 用例，60 张 golden 截图（三批 24 条已全部落地，见 `docs/UI_POLISH_REPORT_V2.md` 与 `docs/UI_POLISH_REPORT_V3.md`；另有 V4 修正批 8 项缺陷修复、V5 动线批 8 项交互修补、V6 精修批 3 大项视觉收敛、V7 落地批 3 项功能补齐见 `docs/UI_POLISH_REPORT_V7.md`、V8 预算批见 `docs/UI_POLISH_REPORT_V8.md`、V9 追溯批见 `docs/UI_POLISH_REPORT_V9.md`、V10 备份与导入批见 `docs/UI_POLISH_REPORT_V10.md`）。
> 本文件是**方案**，不含任何源码改动。确认后按 P0 → P1 → P2 分批执行。
> 每条都给：现状（带 file:line）、改法（组件 + 曲线 + 时长）、代价（行数 + 会破哪些测试）、优先级。

## 先说结论：三个根因

不是"缺动效"，是三条结构性缺口：

1. **所有转场都是 Material 默认**。13 处 push 全用 MaterialPageRoute（analytics_screen.dart:24 / profile_drawer.dart:290 / project_detail_screen.dart:38 / project_hub_screen.dart:26 / backup_and_sync_screen.dart:30 / category_manage_screen.dart:31 / settings_screen.dart:35 / account_list_screen.dart:30 / add_transaction_screen.dart:83 / draft_review_screen.dart:20 / recurring_plan_screen.dart:22 / snapshot_screen.dart:24 / transaction_list_screen.dart:37），全项目 0 个 Hero、0 个 PageRouteBuilder。页面之间是"切"，不是"走过去"。
2. **浅色主题没有设计**。深色手写了 5 级色阶（app_theme.dart:37-48：_darkBase #0F1115 / _darkSurface #1E2026 / _darkRaised #23262F / _darkKeyPressed #2E323C / _darkOutline #2A2E38），浅色只有一个页面底 #F6F7FA（app_theme.dart:146），其余全交给 ColorScheme.fromSeed(_seed)（app_theme.dart:246）自动派生。深色是设计过的，浅色是算出来的。
3. **列表行没有身份**。流水行图标全是同一个灰饼（transaction_tile.dart:65-78：底 surfaceContainerHighest α0.55、图标 onSurface α0.7），分类只体现在文字上。一屏 20 行扫过去是一片灰点 —— 这是"简陋"最直接的来源。

---

## 组 A · 动效（Motion）

### A1 · 页面转场：从"切"变成"穿"  [P0]

**现状**：13 处 MaterialPageRoute；全局 pageTransitionsTheme 用 FadeForwardsPageTransitionsBuilder（app_theme.dart 内），对 push 只做了淡入 + 3% 横向位移，层级感很弱。复盘页 / 项目详情 / 记一笔 三处最该有空间关系的页面，和别的页面长得一模一样。

**改法**：
1. 新增 lib/shared/nav/app_route.dart：
   - `AppRoute.fadeThrough<T>({required WidgetBuilder builder})` → PageRouteBuilder，transitionDuration 260ms，reverseTransitionDuration 200ms，曲线 AppTheme.motionCurve（easeOutCubic）；transitionsBuilder 返回 FadeTransition(opacity: curved) 套 SlideTransition(position: Tween(begin: Offset(0, 0.018), end: Offset.zero).animate(curved))。
   - `AppRoute.sheetUp<T>({...})` → begin Offset(0, 0.06)，用于复盘页这类"从下面长出来"的页面。
2. 先换三处：add_transaction_screen.dart:83、analytics_screen.dart:24、project_detail_screen.dart:38。其余 10 处保持 MaterialPageRoute（频率低，收益递减）。
3. Hero 只做图标，不做整卡：TransactionTile 的 40×40 圆饼（transaction_tile.dart:65）包 Hero(tag: 'tx-icon-' + transaction.id)，编辑页标题左侧放同 tag 的空 Hero 落点。项目卡 → 项目详情同理，tag 'project-' + project.id，只挂在卡片图标上。

**代价**：新文件约 70 行 + 3 处调用点各改 1 行 + Hero 两处约 20 行 ≈ 95 行。
会破：project_detail_screen_test.dart（Hero 落地需要 settle，现有 pump 循环要加次数）、analytics_screen_test.dart、e2e_integration_test.dart；tools/ui_shots/capture_test.dart 涉及这三页的截图需 pumpAndSettle 后截。
**风险**：Hero 在 320 宽 + 中文下有缩放抖动历史坑；只做图标（正方形、无文字）可完全规避。

### A2 · 金额变化要"数得出来"  [P0]

**现状**：只有摘要卡的主/次数字有 AnimatedSwitcher 淡入（summary_card.dart:261-288，200ms motionBase）。流水行金额、复盘页对比值（_CompareRow）、项目卡金额，数值一变就硬跳。切月份时整屏数字同时"啪"地换掉。

**改法**：
1. MoneyText 加可选滚动行为：内部 TweenAnimationBuilder<int>（IntTween 到 cents，260ms，Curves.easeOutCubic），只在"同一位置、同一 textKey、值变化"时滚；首帧直接落终值（用 _first 标记，避免冷启动从 0 滚上来像老虎机）。
2. 摘要卡那层 AnimatedSwitcher 保留（它负责占位符 '--' → 真值），但 transitionBuilder 换成 FadeTransition + SlideTransition(begin: Offset(0, 0.16))，switchIn 200ms / switchOut 120ms。
3. 复盘页 _CompareRow 的当前值也走 MoneyText 滚动。

**代价**：MoneyText +45 行、summary_card 改 6 行、analytics 改 3 行 ≈ 55 行。
会破：money_text_test.dart（新增"首帧不滚""值变化滚到终值"两条）、summary_card_hierarchy_test.dart。

### A3 · 图表入场：从基线长出来  [P1]

**现状**：trend_chart.dart（176 高双柱）、project_daily_chart.dart（150 高双柱）、month_compare_grid.dart（逐月行）都是首帧画完，没有任何入场。切月份时图表内容瞬间替换。

**改法**：
1. TrendChart 与 ProjectDailyChart 的 CustomPainter 各加 AnimationController（420ms，Curves.easeOutCubic），柱高按 t 从 baseline 向上生长（barHeight * t，不是整体缩放 —— 缩放会让柱宽也变）。y 轴刻度与图例用 Interval(0.6, 1.0) 淡入。
2. MonthCompareGrid 每行包 EntryFade(index: i, slide: 0.02)，最多 6 档（EntryFade.maxStagger）。
3. 有数据 ↔ 无数据切换用 AnimatedSwitcher 180ms。

**代价**：trend +30 行、daily +30 行、grid +4 行 ≈ 65 行。
会破：project_daily_test.dart、analytics_screen_test.dart 里对 CustomPaint 的直接断言（painter 构造参数变了要跟着改）；涉及图表的 3 张截图需 settle 后截。
**注意**：动画必须有限帧，否则 pumpAndSettle 直接超时 —— entry_fade.dart:60-68 的注释已踩过。

### A4 · 按压反馈铺开到所有可点块  [P1]

**现状**：PressableScale 只用在 transaction_tile / project_card 等 5 处。胶囊类（筛选 _chip、周期账单 _Pill、日期 _DayCell、分类格子）全靠 InkWell 换色 + AnimatedContainer，没有形变。这些是**一天点几十次**的元素。

**改法**：把 PressableScale 的 scale 参数化（现固定 0.985），高频小元件传 0.94：transaction_filter_sheet.dart 的 _chip、recurring_plan_editor.dart 的 _Pill / _DayCell、category_selector.dart 的格子。custom_keypad.dart 的 _Key 已有 AnimatedScale 0.93，不动 —— 这里已经是标杆。

**代价**：PressableScale +6 行、三处包裹 +20 行 ≈ 26 行。
会破：ui_touchup_test.dart（形变不影响命中测试，应该不破）、transaction_filter_sheet_test.dart。

### A5 · 浮层键盘的背景压暗要跟着动  [P2]

**现状**：add_transaction_screen.dart:596-624 键盘浮层用 AnimatedSlide 220ms + AnimatedOpacity 160ms，但背景遮罩（:585 的 ColoredBox α0.12）是静态的 —— 键盘滑上来时背景不变暗，视觉上键盘像"贴"在内容上。

**改法**：遮罩改 AnimatedOpacity(opacity: _padCollapsed ? 0 : 1, duration: AppTheme.motionBase)，α 0.12 → 0.20；AnimatedOpacity 的 160ms 统一成 motionBase 200ms，和 slide 收成一条时间线（现在 220 滑 + 160 淡，两个节奏）。

**代价**：≈ 8 行。会破：ui_touchup_test.dart 折叠态断言（.hitTestable() 逻辑不变，应该不破）。

### A6 · 尊重"减少动效"系统开关  [P2]

**现状**：全仓 grep disableAnimations / accessibleNavigation **0 命中**。EntryFade、PressableScale、图表入场、键盘浮层都不看系统设置。

**改法**：抽 lib/shared/utils/motion.dart：`bool reduceMotion(BuildContext c) => MediaQuery.maybeDisableAnimationsOf(c) ?? false;` EntryFade 的 enabled、PressableScale 的 enabled、图表入场 duration（0）、键盘 slide duration 都读它。

**代价**：新文件 20 行 + 5 处调用 ≈ 30 行。会破：entry_fade_test.dart / pressable_scale_test.dart 各加 1 条。

---

## 组 B · 交互流畅度

### B1 · 键盘浮层挡住滚动区最后一项  [P0]（真 bug）

**现状**：键盘是 Stack 里的 Positioned(bottom: 0)（add_transaction_screen.dart:596），**不参与 Column 布局**，滚动区（:453 起的 Expanded + SingleChildScrollView）不知道它有多高，padding 只有 SizedBox(height: 8) 收尾。键盘展开后（4 行 × 62 + 间距 ≈ 300px），滚到底部时"备注"输入框被压在键盘下面，能滚但看不见，要盲打。

**改法**：滚动区改 AnimatedPadding(padding: EdgeInsets.only(bottom: _padCollapsed ? 8 : _padInset), duration: AppTheme.motionBase, curve: AppTheme.motionCurve)，_padInset = _kPadRowHeight * 4 + 3 * 10 + 24（与 CustomKeypad 的 rowHeight/gap/padding 同源，抽常量共用）。比"给键盘加同高 SizedBox"好在不动 Column 结构，只让滚动区多留滚量。

**代价**：≈ 12 行。会破：stress_and_edge_cases_test.dart（320 宽不溢出那几条要重跑）。

### B2 · 删除没有后悔药  [P0]

**现状**：transaction_list_view.dart:172 起 _DismissibleRow 左滑删除，失败才 showSnackBar（:220），**成功删除是静默的** —— 滑掉一笔账，行没了，没有任何回执。误滑一笔 500 块的支出，找不回来。

**改法**：
1. 删除成功后 AppToast 带"撤销"动作（5 秒有效）：被删的 TransactionModel 暂存 _lastDeleted，点撤销走 addTransaction 原样插回（id 保留，避免项目归属/草稿关联断链）。
2. 左滑阈值从 Dismissible 默认 0.4 提到 0.45，滑动时露出右侧红底 + 垃圾桶图标（现在有底没图标）。
3. 长按行 → 进入批量选择（现在只能点 AppBar 的 'txlist-batch'，transaction_list_screen.dart:103），长按是这批用户的肌肉记忆。

**代价**：≈ 70 行。会破：transaction_list_view_test.dart（新增"删除后可撤销""长按进批量"两条）、stress_and_edge_cases_test.dart。

### B3 · 加载态从转圈换骨架  [P1]

**现状**：复盘页 4 处 Center(child: CircularProgressIndicator())（analytics_screen.dart:85/102/113/145），高度 96~180 的区块里一个小转圈，数据到齐后整块内容"跳"出来。首页 dashboard_screen.dart:107 同理。

**改法**：抽 lib/shared/widgets/skeleton_box.dart（圆角 8、底 surfaceContainerHigh、一道 1.2s 循环的 highlightGradient 扫光）。复盘页趋势区换 176 高骨架 + 3 根柱状骨架，对比卡换 3 行骨架，排行换 4 行骨架。reduceMotion 为真时退化成静态底色；测试里只 pump(Duration) 不 pumpAndSettle（project_detail_screen_test.dart:102 与 transaction_list_view_test.dart:23 已在用这个写法）。

**代价**：新文件 90 行 + 5 处替换 15 行 ≈ 105 行。会破：analytics_screen_test.dart（现有对 loading 的断言）。

### B4 · 筛选结果为空时给出口  [P1]

**现状**：transaction_list_screen.dart:200 的空态文案是"没有符合条件的流水 / 换个条件，或者清掉筛选看看全部"，但**没有按钮**，用户得自己找到顶部筛选条再点清掉。

**改法**：EmptyStateWidget 加可选 actionLabel + onAction；这里传"清掉筛选"直接 setFilter(const TransactionFilter())。

**代价**：EmptyStateWidget +20 行、调用点 +4 行 ≈ 24 行。会破：transaction_list_view_test.dart 的空态断言。

### B5 · 分类区展开是瞬间跳  [P1]

**现状**：记账页分类格子 collapsedRows 从 2 行展开到全部（add_transaction_screen.dart:520 附近），CategorySelector 内部只有 AnimatedContainer 换色（category_selector.dart:198），行数变化是硬切。

**改法**：CategorySelector 的 Wrap 外包 AnimatedSize(duration: AppTheme.motionPage, curve: AppTheme.motionCurve, alignment: Alignment.topCenter)。

**代价**：≈ 8 行。会破：category_selector_test.dart（若断言展开后尺寸）。

### B6 · 月份切换没有手势  [P2]

**现状**：摘要卡和复盘页切月份都只能点 32px 的箭头（summary_card.dart:191-218 / analytics_screen.dart:45-64）。这两处最像"日历"，用户会本能横滑。

**改法**：两处内容区包 GestureDetector(onHorizontalDragEnd: 速度 > 300 就 shift(±1))，配 AnimatedSwitcher 左右方向位移（切下月从右进，切上月从左进）。

**代价**：≈ 40 行。会破：dashboard_summary_test.dart / summary_card_hierarchy_test.dart。

---

## 组 C · 视觉精修

### C1 · 浅色主题补一套手写色阶  [P0]（主要用深色可降 P1）

**现状**：深色 5 级全手写（app_theme.dart:37-48），浅色只有页面底 #F6F7FA（:146），其余靠 ColorScheme.fromSeed(seedColor: _seed)（:246）自动派生。结果：浅色下卡片、浮层、描边全是 M3 算出来的灰，panelDecoration 的浅色分支靠"白卡 + outlineVariant α0.5 描边 + 轻投影"硬撑（对比深色那套"亮一级、不描边"）。

**改法**：照深色补浅色 5 级并接进 ColorScheme：base #F6F7FA / surface #FFFFFF / raised #F1F3F8 / pressed #E7EAF2 / outline #E2E6EF；surfaceCard / surfaceRaised / panelDecoration 的浅色分支改用 raised，描边只在"同色相邻"时出现。

**代价**：≈ 60 行。会破：浅色批次截图（需确认 shots.sh 是否覆盖浅色）。

### C2 · 流水行图标给分类身份  [P0]

**现状**：transaction_tile.dart:65-78 —— 40×40 圆饼，底 surfaceContainerHighest α0.55，图标 onSurface α0.7。所有分类、所有账户一个颜色。一屏 20 个灰点，只有文字区分。这是"简陋"最直接的观感来源。

**改法**：抽 lib/shared/utils/category_tint.dart：`Color categoryTint(String? iconKey, Brightness b)` —— 用 icon 字符串的稳定 hash 取 hue（0-360），深色 HSLColor.fromAHSL(1, hue, 0.42, 0.62)，浅色 (1, hue, 0.38)。圆饼底用该色 α0.16，图标用该色不透明（深）/ α0.95（浅）。转账固定 brandViolet #C6B7F5，未分类固定 onSurfaceVariant。同一分类在任何页面同一颜色。

**代价**：新文件 40 行 + transaction_tile 改 6 行 + category_selector 与 _RankRow 各接一次 ≈ 55 行。会破：transaction_list_view_test.dart（若断言颜色）、流水相关截图。

### C3 · 月份步进器两套手感  [P1]

**现状**：摘要卡自造 _MonthStepper（summary_card.dart:144-218，IconButton 收到 32×32、visualDensity compact）；复盘页把箭头塞进 AppBar（analytics_screen.dart:45-64，默认 48 的 IconButton）。同一个"上/下个月"动作，两个尺寸、两个位置。

**改法**：抽 lib/shared/widgets/month_stepper.dart（32×32 箭头 + FittedBox 月份文字 + onShift(int)），两处共用；复盘页把它从 AppBar 挪到 body 顶部与摘要卡对齐。

**代价**：新文件 70 行、删两处旧实现约 75 行，净 ≈ -5 行。会破：summary_card_hierarchy_test.dart / analytics_screen_test.dart 的 key 定位（'month-prev' / 'analytics-prev-month' 需统一）。

### C4 · 进度条六处四种外观  [P1]

**现状**：project_card.dart:103 / :269 / :338、project_pnl_card.dart:132、analytics_screen.dart:401、backup_and_sync_screen.dart:747 六处 LinearProgressIndicator，圆角 6、高度 8 或默认、底色 surfaceContainerHighest —— 参数散落，且**值变化是硬跳**（Material 的 LinearProgressIndicator 不做值动画）。

**改法**：抽 LedgerProgressBar({value, color, height = 8})：ClipRRect radius 4 + TweenAnimationBuilder 把 value 从旧值补间到新值（320ms, motionCurve）。六处统一替换。

**代价**：新文件 45 行 + 六处替换 20 行 ≈ 65 行。会破：project_card_test.dart（三处 'project-progress-<id>' 的 widget 类型断言）、project_pnl_card_test.dart。

### C5 · 空态统一语气与容器  [P2]

**现状**：EmptyStateWidget 的图标裸放在页面上没有容器；四处空态文案语气不一（复盘"记几笔之后，这里会按金额从高到低排出花得最多的几类"很长，项目"最近两周还没有流水"很短）。

**改法**：图标加 56 圆底（tint α0.08）；文案统一成"一句为什么 + 一句怎么办"，长句砍到 20 字内。

**代价**：≈ 30 行。会破：涉及空态文案的测试（analytics / project_daily / transaction_list_view）。

### C6 · 40 圆饼里的 20px 图标偏小  [P2]

**现状**：transaction_tile.dart:75 size: 20 配 40 的圆饼，图标"缩在中间"；category_selector 的格子同理。

**改法**：圆饼内图标 22，格子内 24（AppTheme.iconLg 已是 24，直接引用）。

**代价**：≈ 4 行。会破：无（纯尺寸）。

---

## 组 D · 数据可视化

### D1 · 趋势图从"能看"到"能查"  [P0]

**现状**：TrendChart（trend_chart.dart，176 高双柱）只能整体看，点不到具体月份，没有数值气泡。想知道"三月到底花了多少"，只能去翻逐月对比列表。

**改法**：
1. TrendChart 加 ValueChanged<MonthPoint>? onMonthTap + 内部 _selectedIndex：点柱 → 选中，选中柱保持原色，其余柱降到 α0.35；柱顶浮数值气泡（AnimatedOpacity 140ms + AnimatedSlide 4px），气泡两行：支出 / 收入。
2. 再点同一根取消选中；点空白取消。
3. 复盘页接 onMonthTap: (p) => ref.read(analyticsMonthProvider.notifier).shiftTo(p.month)，点柱即切月 —— 图和下面的对比卡、排行联动，整页变成可探索面板。

**代价**：≈ 100 行（trend_chart 80 + analytics 20）。会破：analytics_screen_test.dart、复盘页截图。

### D2 · 分类排行加占比条  [P0]

**现状**：analytics_screen.dart 的 _RankRow 是纯文字行（分类名 + 金额 + 百分比文字），没有图形。它回答"钱花在哪"，读者却要靠读数字比较。

**改法**：
1. 标题区下面先放一条 96 高的**堆叠占比条**：所有分类横向按占比切分，块间 2px 间隙，首尾圆角 4，颜色走 C2 的 categoryTint。
2. 每行右侧（或行底）加一条 4px 内嵌占比条，宽度 = 占比，颜色同上；行高从 44 提到 48。
3. 点堆叠条一段 → 该行高亮（底 tint α0.10）+ 自动滚到该行。

**代价**：≈ 110 行（堆叠条 70 + 行内条 20 + 联动 20）。会破：analytics_screen_test.dart 的排行断言、复盘页截图。

### D3 · 日维度图补"今天"与零值语义  [P1]

**现状**：project_daily_chart.dart 已补零天（注释写了原因），但零值柱在图上等于不存在，用户分不清"这天没花钱"和"这天没数据"；今天那根也没标记。

**改法**：零值柱画 2px 底线（labelColor α0.25）；最后一根（今天）柱加 primary 1.5px 描边 + 柱底 4px primary 圆点。

**代价**：≈ 30 行。会破：project_daily_test.dart。

### D4 · 本月每日热力图  [P1]（最出彩的一块）

**现状**：全 App 没有"日历视角"。产品偏娱乐属性，热力图是那种"每天打开都想看一眼"的元件 —— 哪天花得多，一格颜色就够。

**改法**：新增 lib/features/analytics/presentation/widgets/month_heatmap.dart：
- 7 列（周一…周日）× 5-6 行，格宽 (maxWidth - gap * 6) / 7，格高 = 格宽，圆角 6；
- 颜色 4 档（按当月日均支出分位）：primary α0.10 / 0.28 / 0.50 / 0.75；超出当月范围与"未来的天"用 surfaceContainerHigh α0.4；
- 点格 → 顶部显示该日"支出 ￥x · 3 笔"，再点取消；
- 放进复盘页，"本月 vs 上月"之后、分类排行之前，标题"这个月每天"。

**代价**：新文件 160 行 + provider 40 行（按日聚合，复用 project_calculator 的按日分组思路）+ 复盘页接线 10 行 ≈ 210 行。会破：README 规模行、截图 +1 张（需新增一条 capture 用例）。

### D5 · 摘要卡补迷你走势  [P2]

**现状**：摘要卡只有三个数字（结余 / 支出 / 收入），没有趋势，看不到"这个月比前几个月在往哪走"。

**改法**：结余行右侧加 56×18 sparkline（CustomPainter，只描 1.5px 线不填充，颜色 primary，末点 3px 圆点），数据取近 6 个月净额；点击跳复盘页。

**代价**：≈ 55 行。会破：summary_card_hierarchy_test.dart、dashboard 截图。

### D6 · 对比百分比补方向图标  [P2]

**现状**：复盘对比行的涨跌只有颜色（analytics_screen.dart:269-275，好/坏分色），没有箭头，色弱用户读不出方向。

**改法**：百分比前加 12px 的 arrow_upward_rounded / arrow_downward_rounded / remove_rounded（0 时）。

**代价**：≈ 15 行。会破：无。

---

## 只做三件事，做哪三件

| 顺位 | 条目 | 为什么是它 | 行数 | 破测试 |
| --- | --- | --- | --- | --- |
| 1 | **B1 键盘遮挡** | 唯一的真 bug。展开键盘后最后一项被压在下面，是"用不了"而不是"不好看" | 12 | stress_and_edge_cases |
| 2 | **C2 分类色身份** | 一次性把"简陋"的观感根因拔掉。一屏流水从 20 个灰点变成 20 个彩色身份，成本只有 55 行 | 55 | transaction_list_view + 截图 |
| 3 | **D1 趋势图可交互** | 把复盘页从"一张静态图"变成"可以点、可以查、点了会联动下面两块"的工具。用户要的"数据可视化"落在这条上 | 100 | analytics_screen + 截图 |

合计 ≈ 167 行、破 3 个测试文件 + 2 张截图。做完这三件，App 的手感会从"能用"跨到"顺"，而且不动任何业务逻辑与数据层。

**第二批（P1，等第一批验证完）**：A1 转场 + A2 金额滚动 + A3 图表入场 + B2 删除撤销 + C4 进度条统一 + D2 排行占比条。约 400 行。
**第三批（P2 打磨）**：A4 / A5 / A6 / B3 骨架屏 / B5 / B6 / C1 浅色阶 / C3 步进器 / C5 / C6 / D3 / D4 热力图 / D5 / D6。约 600 行。

## 执行约定

- 每批做完必须过：dart format lib test tools（0 changed）→ flutter analyze lib test tools（error 0 / warning 0）→ flutter test（全绿）→ bash tools/shots.sh（截图张数对得上）。
- 任何新增动画都必须是**有限帧**（不用 repeat()，除非骨架屏那类且测试里改 pump）。entry_fade.dart:60-68 的注释已把坑写清楚。
- 动效参数只准从 AppTheme 的三档取：motionFast 120ms / motionBase 200ms / motionPage 240ms；新增 260 / 320 / 420 三档要一起进 AppTheme 并写注释说明用途，不许在组件里裸写 Duration。
- 曲线只准用 motionCurve（easeOutCubic）；需要"落下"感的（气泡、卡片）用 Curves.easeOutQuint，也要先进 AppTheme。
- 新增/改动的可点元件必须保留或补齐 ValueKey，截图脚本与测试都靠它。
