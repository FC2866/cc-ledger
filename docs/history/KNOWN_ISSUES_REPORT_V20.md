# 已知问题汇总与解决办法（V20）

> 生成日期：2026-12-03　基线版本：`0.2.8+25`（初版写于 `0.2.7+24`，I7 为 `0.2.8+25` 上追加）
> 范围：用户在 V19 交付后提出的 7 条界面/数据问题 + 此前盘点的 17 条历史遗留。
> 每条都给出：**现象 → 根因（文件与行号）→ 解决办法（含代码骨架）→ 影响面 → 工作量**。
> 全部行号基于 `0.2.7+24` 这一版源码，改动后需要重新核对。
>
> **V21 收口批**已把 I1~I6 与 L5 / L6 全部修掉，行号与实现以
> `docs/UI_POLISH_REPORT_V21.md` 为准。
> **V22 遗留收口批**已把 L7~L14、L16、L17 全部修掉，实现与口径说明以
> `docs/UI_POLISH_REPORT_V22.md` 为准。仍未动的只剩 L1~L4（真机、iOS、
> WebDAV 兼容、多端冲突）与 L15（年口径下的日热力图，刻意保留缺席）。

---

## 总表

### 用户报告的 7 条

| # | 问题 | 性质 | 根因所在 | 工作量 |
|---|---|---|---|---|
| I1 | 复盘 / 设置页头离屏幕顶太近，比首页、流水高一截 | 布局壳层缺陷（V21 已修） | `lib/app/home_shell.dart:76` | 0.5 h |
| I2 | 复盘页没有资产信息区块 | 缺功能（V21 已修） | `lib/features/analytics/presentation/screens/analytics_screen.dart:199-321` | 4 h |
| I3 | 趋势柱状图不能切折线 | 缺功能（V21 已修） | `lib/features/analytics/presentation/widgets/trend_chart.dart:14-15` | 5 h |
| I4 | 设置页排版与 UI 不行 | 视觉体系不一致（V21 已修） | `lib/features/settings/presentation/settings_screen.dart` 全文 | 8 h |
| I5 | 清空本地数据报外键 787 | **真 Bug，数据不可用（V21 已修）** | `settings_screen.dart:710-713` | 1 h |
| I6 | 左侧抽屉需要重新设计 | 信息架构重复（V21 已修） | `profile_drawer.dart:83-143` | 5 h |
| I7 | 删除流水后底部提示常驻不消失 | **真 Bug（框架默认值）已修** | `lib/shared/widgets/app_toast.dart:108` | 0.5 h |

### 17 条历史遗留

| # | 问题 | 分类 | 优先级 |
|---|---|---|---|
| L1 | APK 从未在真机跑过 | 发布 | 最高 |
| L2 | iOS 完全没验证（无 macOS） | 发布 | 高（阻塞上架） |
| L3 | WebDAV 只测过坚果云 | 兼容 | 中 |
| L4 | 单机单用户，无冲突解决 | 架构取舍 | 记录即可 |
| L5 | PBKDF2 10,000 次，且参数不写进备份头 | 安全（V21 已修：写进包头 + 抬到 210,000，v1 仍可读） | 高 |
| L6 | 模板 / 周期计划 / 草稿 / 快照不进备份 | **数据丢失**（V21 已修前三张表并升 formatVersion 2；快照仍刻意不进包） | 最高 |
| L7 | 导入前快照靠用户勾选 | 数据安全（V22 已修：「导错了」与「导对了想改」两条后路分开给） | 中 |
| L8 | 导入成功后看不到「刚导入这几笔」 | 体验（V22 已修：按 id 定位 + 只看刚导入的筛选） | 低 |
| L9 | 信用卡没有账单周期 | 功能缺口（V22 已修：账单日 / 还款日随账户存，schema v8） | 中 |
| L10 | 操作日志没有筛选（DAO 已写未接） | 功能缺口（V22 已修：动作 / 对象 / 时间窗三条 + 空态） | 低 |
| L11 | 日志不记分类/项目/标签的增删改 | 功能缺口（V22 已修：三维度进日志，批量路径 writeLog: false 防刷屏） | 中 |
| L12 | `accountEdit` 只记字段名不记改前改后 | 功能缺口（V22 已修：解析 detail 画成「改前 → 改后」） | 低 |
| L13 | 家底页没有「操作日志 N 条」 | 功能缺口（V22 已修：第十个数字 + 到上限提示） | 低 |
| L14 | 分类用量固定看当月 | 体验（V22 已修：用量口径带月份条，只允许往回翻） | 低 |
| L15 | 年口径下「这个月每天」永久缺席 | V19 取舍（V22 未动，仍刻意缺席） | 中 |
| L16 | 复盘口径不持久化 + 「回到现在」藏得深 | 体验（V22 已修：五项口径各存一键 + 常驻置灰图标） | 低 |
| L17 | 概览卡仍是统一灰卡 | 视觉（V22 已修：四档情绪染色，深浅各一套） | 中 |
| T1 | 352 条 `prefer_interpolation_to_compose_strings` | 技术债 | 批量可清 |
| T2 | 153 条 `deprecated_member_use` | 技术债 | 随 SDK 升级 |

---

# 第一部分：用户报告的六条

## I1　复盘 / 设置页头离顶部太近

### 现象
首页「记账」、流水页「流水明细」的大标题与状态栏之间有一段留白（状态栏高度 + 8），
而「复盘」「设置」两个大标题贴着状态栏下沿，视觉上像被顶上去了一截。

### 根因
四个 tab 页各自决定要不要让开状态栏，而**壳层没有统一让开**：

```dart
// lib/app/home_shell.dart:73-101  —— 没有 SafeArea
Scaffold(
  key: const ValueKey<String>('home-shell'),
  body: Stack(children: <Widget>[
    IndexedStack(index: _index, children: const <Widget>[
      DashboardScreen(embedded: true),      // 自己包了 SafeArea
      TransactionListScreen(embedded: true), // 自己包了 SafeArea
      AnalyticsScreen(embedded: true),      // 没包
      SettingsScreen(embedded: true),       // 没包
    ]),
    Positioned(left: 0, right: 0, bottom: 0, child: _FloatingTabBar(...)),
  ]),
)
```

四个页顶部的实际留白：

| 页 | 外层 SafeArea | ListView 顶部 padding | PageHeader 顶部 padding | 合计（不含状态栏） |
|---|---|---|---|---|
| 首页 | 有（`dashboard_screen.dart:77`） | 0（`:151`） | 8（默认值） | **8 + 状态栏** |
| 流水 | 有（`transaction_list_screen.dart:140`） | —（PageHeader 直接在 Column 首项） | 8 | **8 + 状态栏** |
| 复盘 | **无** | 12（`analytics_screen.dart:118`） | 8 | **20，且没有状态栏高度** |
| 设置 | **无** | 8（`settings_screen.dart:118`） | 0（`:129` 显式清零） | **8，且没有状态栏高度** |

`PageHeader` 的默认 padding 在 `lib/shared/widgets/page_header.dart:24`：
`EdgeInsets.fromLTRB(20, 8, 12, 16)`。

所以差的不是「多大间距」，而是**状态栏那一截谁都没让** —— 复盘与设置被顶到了
状态栏图标底下，看起来「太近」。

### 解决办法
**在壳层一次性让开，四个页都不再各管各的。**

1. `lib/app/home_shell.dart:78`，把 `IndexedStack` 包进 `SafeArea(bottom: false)`：

```dart
body: Stack(children: <Widget>[
  // 状态栏高度在这里统一让开。bottom 交给 Stack 里的胶囊 tab bar 自己处理，
  // 否则四页底部会多出一段只有一页用得上的留白。
  SafeArea(
    bottom: false,
    child: IndexedStack(index: _index, children: const <Widget>[ ... ]),
  ),
  Positioned(left: 0, right: 0, bottom: 0, child: _FloatingTabBar(...)),
]),
```

`SafeArea` 会用 `MediaQuery.removePadding` 把已消费的 inset 从子树里削掉，
所以首页与流水页原有的 `SafeArea(bottom: false)` 会自动退化成空操作，**不会出现双倍留白**。
为可读性仍建议删掉这两处（`dashboard_screen.dart:77-78`、`transaction_list_screen.dart:140`）。

2. 复盘页把 ListView 顶部那 12 补齐/对齐到 8：

```dart
// lib/features/analytics/presentation/screens/analytics_screen.dart:118
padding: EdgeInsets.fromLTRB(16, embedded ? 0 : 12, 16, embedded ? 96 + MediaQuery.viewPaddingOf(context).bottom : 32),
```

（嵌入时顶部归 0，靠 `PageHeader` 自己的 8；独立打开时保留 12 给 `LedgerAppBar` 之外的视觉呼吸。）

3. 设置页顶部 8 保持不动，`PageHeader(padding: EdgeInsets.zero)` 也保持 —— 它已经等于 8。

### 影响面
- 改 1 个壳文件 + 3 处 padding；不影响 tab bar 定位（`Positioned(bottom: 0)` 在 Stack 里，与 SafeArea 同级）。
- 需要重拍的截图：`01-dashboard.png`、`02-transactions.png`、`06-analytics.png`、`07-settings.png`、`69-analytics-breakdown.png`。
- 建议加一个守门测试：在 `test/app/home_shell_test.dart` 里断言四个页 `PageHeader` 的全局 top 坐标差 ≤ 1。

### 工作量
0.5 小时（含重拍）。

---

## I2　复盘页没有资产信息

### 现象
首页第一张卡（`SummaryCard`）显示「资产结余 / 本月支出 / 本月收入」，
复盘页从「最近 6 个月」的趋势图直接开始，**没有任何账户/资产维度的区块**。

### 根因
复盘页的段落是在 `analytics_screen.dart:199-321` 手写死的五段：

| 行 | 内容 |
|---|---|
| `:199` | `_SectionTitle`（`'最近 6 个月'` / 年口径 `'YYYY 年每个月'`） |
| `:227` | `TrendChart` |
| `:244` | `BreakdownCard(scales: [month, year])` |
| `:275` | `_SectionTitle('本月 vs 上月')` |
| `:294-307` | 仅月口径：`'这个月每天'` + `MonthHeatmap` |
| `:310` | `'逐月对比'` + `MonthCompareGrid` |
| `:321` | `'支出排行'` |

从没插过资产段。数据其实全都有，不需要新查询：

```dart
// lib/features/dashboard/presentation/providers/dashboard_providers.dart:183-193
final dashboardBalanceAsyncProvider = Provider<AsyncValue<int>>((ref) =>
    ref.watch(accountListNotifierProvider).whenData(totalBalanceCents));
final dashboardBalanceProvider = Provider<int>((ref) =>
    ref.watch(dashboardBalanceAsyncProvider).valueOrNull ?? 0);
```

账户列表 `accountListNotifierProvider`（`lib/features/transactions/presentation/providers/account_providers.dart:135`）
拿到的是 `AsyncValue<List<AccountModel>>`，每个 `AccountModel` 已经带了这些派生值
（`lib/features/transactions/data/models/account_model.dart`）：

| 字段/方法 | 行 | 含义 |
|---|---|---|
| `balanceCents` | `:54` | 余额（分），负债类也是正数 |
| `kind` | `:59` | `AccountKind.asset / liability` |
| `subtype` | `:64` | 现金 / 储蓄卡 / 信用卡 / 电子钱包 / 投资 |
| `creditLimitCents` | `:70` | 信用额度，0 表示不设 |
| `netContributionCents` | `:85` | 资产 +余额，负债 −余额 |
| `availableCreditCents` | `:91-94` | 可用额度 = 额度 − 已欠；无额度返回 null |
| `hasCreditLimit` | `:97` | 决定界面要不要多显示一行 |

### 解决办法
新增 `lib/features/analytics/presentation/widgets/asset_snapshot_card.dart`，
插在趋势图之前（`analytics_screen.dart:227` 之前新增 `_SectionTitle('资产')` + 卡片）。

卡片内容分四层，从「一个数」到「逐账户」：

**① 总资产（净值）**
- 值用 `dashboardBalanceAsyncProvider`；`loading` 时显示占位骨架而不是 `￥0.00`
  （provider 注释专门写了这个理由：`dashboard_providers.dart:177-182`）。
- 副行写「资产 ¥A · 负债 ¥B」，两者分别 `sum(netContributionCents > 0)` 与绝对值求和。

**② 本月结余条**
- 一根水平双段条：收入 / 支出占比，右侧写「结余 ±¥X」。
- 数据用 `dashboardSummaryProvider`（与首页同源，保证两页不会对不上）。

**③ 账户明细（本轮的重点，比首页更详细）**
逐行：`icon + 名称 + 子类型标签 + 余额 + 占比条`。

```dart
for (final AccountModel a in accounts.where((AccountModel a) => a.isActive))
  _AccountRow(
    account: a,
    // 占比以「同侧合计」为分母：负债账户与信用卡在同一根条上比，
    // 不然 1 万的储蓄卡会让 3 千的信用卡看起来像 2%。
    share: a.isLiability ? a.balanceCents / liabilityTotal : a.balanceCents / assetTotal,
    creditLine: a.hasCreditLimit ? a.availableCreditCents : null,
  )
```

- 信用卡行多一行灰字：「可用 ¥X / 额度 ¥Y」，超额时用 `colorScheme.error` 写「已超 ¥Z」。
- 账户多于 5 个时只显示前 5 个 + 「查看全部 N 个」→ `LedgerSettingsScreen` 的账户组。

**④ 口径联动**
- 年口径下第 ② 层换成「今年结余」；账户层不变（余额是当下的快照，与看哪个月无关）。
  这一点必须写在卡片副标题里，否则「看 2023 年却显示今天余额」会被当成 Bug。

### 影响面
- 新增 1 个 widget 文件（约 220 行）+ `analytics_screen.dart` 插一段（约 15 行）。
- 新增测试 `test/features/analytics/asset_snapshot_card_test.dart`：空账户、单账户、资产+负债混排、信用卡无额度、信用卡超额、加载态 6 例。
- 重拍 `06-analytics.png`、`69-analytics-breakdown.png`，并新增一张 `75-analytics-assets.png`。

### 工作量
4 小时（widget 2 h + 测试 1.5 h + 截图与报告 0.5 h）。

---

## I3　趋势柱状图切换成折线

### 现象
复盘页趋势区只有并列双柱（支出/收入），不能换成折线。

### 根因
不是没做，是**当初明确决定不做**。`trend_chart.dart:14-15` 的类注释原文：

> 双柱而不是折线：记账数据每月只有一进一出两个数，折线在两点之间连出来的斜线没有含义，容易让人误以为「月中是这样过渡的」。

这个理由在**只有 2 个月数据**时成立，在 6 个月 / 12 个月时就不成立了 —— 那时折线的斜率
表示的正是「这个月比上个月多花了多少」，是有意义的。所以正确做法不是「推翻决策」，
而是**在点数不足时禁用折线**。

现有画笔结构（`trend_chart.dart`）：

| 位置 | 内容 |
|---|---|
| `:20` | `class TrendChart extends StatefulWidget`，参数 `points / height=176 / selectedMonth / onMonthTap` |
| `:45` | `_TrendChartState with SingleTickerProviderStateMixin` |
| `:56` | `_grow` 动画控制器（420 ms 有限帧） |
| `:331` | `_ValueBubble`（选中气泡） |
| `:441` | `_LegendDot` |
| `:469` | `_TrendPainter extends CustomPainter` |
| `:508` | `void paint(Canvas, Size)` |
| `:519` | 零线 `canvas.drawLine` |
| `:532-533` | `groupWidth = slot * 0.56`、`barWidth = (groupWidth - 2) / 2` |
| `:594-599` | `RRect.fromRectAndCorners` + drawRRect` |

### 解决办法
**① 加一个样式枚举，由页面持有**

```dart
// lib/features/analytics/domain/trend_chart_style.dart
enum TrendChartStyle {
  bar('bar', '柱'),
  line('line', '线');

  const TrendChartStyle(this.value, this.label);
  final String value;
  final String label;

  static TrendChartStyle fromValue(String? raw) =>
      TrendChartStyle.values.firstWhere((TrendChartStyle s) => s.value == raw,
          orElse: () => TrendChartStyle.bar);
}
```

状态放 `analytics_providers.dart` 里一个 `Notifier<TrendChartStyle>`（与
`analyticsSpanProvider` 同一层），这样切页不丢。

**② 画笔拆成两套，共用同一套坐标**

```dart
@override
void paint(Canvas canvas, Size size) {
  // 布局（零线、slot、每组的中心 x）只算一次，柱与线共用，
  // 否则切换时两套坐标会在中间帧错位。
  final _TrendLayout layout = _layoutOf(size);
  _paintZeroLine(canvas, layout);
  switch (style) {
    case TrendChartStyle.bar:
      _paintBars(canvas, layout);   // 现有 :532-599 的代码搬进来
    case TrendChartStyle.line:
      _paintLines(canvas, layout);
  }
  _paintSelection(canvas, layout);  // 气泡与选中竖线，两种样式都要
}
```

**③ 折线的画法（这三条决定它「有没有意义」）**

1. **两条独立折线**，支出与收入各一条，绝不互相连 —— 连一条就是「支出变成收入」的假象。
2. **只在点数 ≥ 3 时允许折线**。2 个点的折线只有一段斜线，正是不做折线的原由。
   `points.length < 3` 时把「线」那档置灰（`onSelected: null` 的 `SegmentedButton` 段）。
3. **折线下方填一层同色 8% 渐变**（`Path` 闭合到底部 + `LinearGradient`），
   让线下方那片面积读起来是「累计花了多少」，而不是空白。
   折点画 4 半径实心圆，选中那一对放大到 6 并出气泡（复用 `_ValueBubble`）。

**④ 切换动效**
用现有 `_grow` 控制器反向跑一次（1 → 0 → 改样式 → 0 → 1），总时长 240 ms，
`Curves.easeOutCubic`。不要用 `AnimatedSwitcher` —— 两个 `CustomPaint` 各拿一半宽度，
会看到整块图横向滑一下。

**⑤ 入口**
放在趋势段标题行右侧（`_SectionTitle` 的 `trailing`），用一个两段小胶囊
（与复盘页头 `_SpanChip` 同一套视觉），key `analytics-trend-style-bar` / `-line`。
不要放进页头 —— 页头已经在管「月/年」和「选哪个月」，再塞一个维度会变成三个开关叠一起
（V19 刚吃过这个亏，见 `docs/UI_POLISH_REPORT_V19.md`「同一个时间状态不许有两个开关」）。

### 影响面
- 改 `trend_chart.dart`（+180 行，主要是 `_paintLines` 与 `_TrendLayout` 抽取）。
- 新增枚举文件 + provider + `analytics_screen.dart` 接线。
- 测试：`test/features/analytics/trend_chart_test.dart` 追加 4 例（默认柱、切线后 `CustomPaint` 的 painter 类型、
  点数 < 3 时线段禁用、切换后 `pumpAndSettle` 不超时）。
- 现有截图里的 `01-dashboard`（迷你折线是另一套 widget，不受影响）。

### 工作量
5 小时（画笔 3 h + 接线 0.5 h + 测试 1 h + 截图 0.5 h）。

---

## I4　设置页排版与 UI

### 现象
设置页是一长条平铺列表：四组 `_SectionHeader` + 一堆 `ListTile` + `Divider(height: 24/32)`，
与首页 V15 之后统一的「圆角卡片 + 卡片内行」体系不一致，看起来像另一个 App。

### 根因
结构层面缺一层「卡」。现状（`settings_screen.dart`）：

| 行 | 内容 | key |
|---|---|---|
| `:135` | 搜索行 `ListTile` | `settings-search` |
| `:143` | `Divider(height: 24)` | — |
| `:144` | `_SectionHeader('外观', …)` | `settings-appearance-group` |
| `:153-181` | `SegmentedButton<ThemeMode>` | `settings-theme-mode` |
| `:191-206` | `SegmentedButton<bool?>`（减少动效） | `settings-reduce-motion` |
| `:235` | `Divider(height: 32)` | — |
| `:241` | `_SectionHeader('首页', …)` | `settings-dashboard-group` |
| `:246/256/266` | 三个 `SwitchListTile`（概览卡 / 提醒条 / 最近流水） | `settings-dashboard-summary / -banner / -recent` |
| `:277` | `_SectionHeader('云同步', …)` | `settings-sync-group` |
| `:282` | `ListTile`（坚果云） | `settings-backup-sync` |
| `:299` | `SwitchListTile`（自动备份） | `settings-auto-backup-switch` |
| `:321` | `_SectionHeader('本地数据', …)` | `settings-local-group` |
| `:326/350/389` | 导出 / 载入示例 / 清空 | `settings-export-json / settings-sample-load / —` |

`_SectionHeader`（`:813-847`）是「橙色小标题 + 灰副标题 + 12/16 内边距」，
没有卡、没有图标、没有行内分隔。`_TrailingValue` 在 `:766`。

### 解决办法
**改成「组标题在卡外 + 一行一卡的纵向列表」的开放健身房式排版。**
（参考对象是用户给的 openGym，设置页那一屏的结构是：分组灰标题 → 一张圆角白卡包住若干行 →
行间 1 px 内缩分隔 → 每行左侧 34 圆底 tint 图标 → 右侧值或开关。）

**① 抽三个可复用组件**（放 `lib/shared/widgets/`，其他二级页也能用）

```dart
// 组标题：卡外、左对齐、12 号 w600、onSurfaceVariant
class GroupLabel extends StatelessWidget { ... }

// 组卡：一张 surfaceCard 圆角卡，子项之间自动插 Divider(height: 1, indent: 56)
class GroupCard extends StatelessWidget {
  const GroupCard({required this.children, this.dividerIndent = 56});
}

// 行：34 圆底 tint 图标 + 标题 + 可选副标题 + trailing
class SettingRow extends StatelessWidget {
  const SettingRow({
    required this.icon, required this.iconTint,
    required this.title, this.subtitle,
    this.trailing, this.onTap, this.tone = RowTone.normal,
  });
}
```

**② 六个分组（顺序即用户查找频次）**

| 组 | 行 | 图标 tint |
|---|---|---|
| 账本与结构 | 分类管理 / 账户管理 / 项目 / 标签 → 全部跳 `LedgerSettingsScreen` | 蓝 |
| 外观 | 主题（跟随/浅/深）/ 减少动效 | 紫 |
| 首页 | 概览卡 / 周期账单提醒条 / 最近流水 | 青 |
| 云同步 | 坚果云账号（值位写「已连接 · 138****」）/ 自动备份开关 | 绿 |
| 本地数据 | 导出 JSON / 载入示例账本 / 清空账本数据 | 橙；清空那行 `tone: danger`，整行文字与图标都用 `colorScheme.error` |
| 关于 | 版本号（值：`kAppVersion`）/ 开源许可 / 排查入口 | 灰 |

**③ 三个具体动作**

1. **搜索入口降级**：现在它是一整行 `ListTile`，占掉首屏最贵的位置。改成
   56 高的圆角「搜索框」（`AppTheme.insetFill` 底、左放大镜、灰字「搜索功能」），
   仍保留 key `settings-search`，测试不用改。
2. **危险行单独成卡**：「清空账本数据」不要和「导出 JSON」挤在一张白卡里。
   单独一张 `errorContainer` 8% 底的卡，只有它一行。
3. **开关统一 `Switch.adaptive`**，`materialTapTargetSize: shrinkWrap`，与首页一致。

**④ 不要动的**
- 所有 `ValueKey` 保持原样（`settings-theme-mode`、`settings-reduce-motion-system`、
  `clear-data-dialog` 等），否则 `settings_screen_test.dart` 与截图脚本会大面积红。
- `_ClearDataDialog`（`:1010-1044`）的逻辑不动，只换外面那行的样式。

### 影响面
- 新增 3 个 shared widget（约 260 行）、重写 `settings_screen.dart` 的 `build` 主体（约 400 行 → 320 行，因为重复的 Padding 被组件吸收）。
- 测试：`test/features/settings/settings_screen_test.dart` 里凡是 `find.byType(ListTile)` 的断言要改成按 key；
  `find.text('外观')` 这类仍可用。预计改 6~8 处。
- 重拍 `07-settings.png`；新增 `76-settings-groups.png`（滚到危险行）。

### 工作量
8 小时（组件 2 h + 重写 3.5 h + 测试 1.5 h + 截图与报告 1 h）。

---

## I5　清空本地数据报外键 787

### 现象
```
清空失败：DatabaseException(FOREIGN KEY constraint failed (code 787 SQLITE_CONSTRAINT_FOREIGNKEY))
sql 'DELETE FROM accounts' args []
```

### 根因
`_clearAllData()` 只删了四张表（`settings_screen.dart:710-713`）：

```dart
await txn.delete('transactions');
await txn.delete('projects');
await txn.delete('accounts');     // ← 这里炸
await txn.delete('categories');
```

但 `lib/core/database/ddl.dart` 里还有 **6 张表带外键指向 accounts / categories / projects**：

| 表 | DDL 行 | 外键 |
|---|---|---|
| `templates` | `:101` | `category_id :106` / `account_id :107` / `project_id :109` |
| `recurring_plans` | `:121` | `category_id :126` / `account_id :127` / `project_id :129` |
| `recurring_drafts` | `:170` | `plan_id :172` / `category_id :176` / `account_id :177` / `project_id :179` |
| `category_budgets` | `:211` | `category_id TEXT NOT NULL REFERENCES categories(id)` `:214` |
| `budget_months` | `:195` | 无外键，但属于月度数据 |
| `transactions` | `:291` | `category_id :295` / `account_id :296` / `project_id :298` |

只要用户建过一个快捷模板、一条周期计划，或者一笔分类预算，`DELETE FROM accounts`
就会撞上 787。

**同一个漏洞还在备份导入路径上**：`lib/core/backup/backup_data_engine.dart` 的
`clearExisting` 按 `tableOrder.reversed` 删，而 `tableOrder`（`:160`）只有
`accounts / categories / projects / budget_months / category_budgets / transactions` 六张 ——
`templates`、`recurring_plans`、`recurring_drafts` 都不会被删。
所以「从云端恢复到一个已经有模板的库」也会撞同一个 787。这一条要和 I5 一起修。

### 解决办法
**按外键依赖的逆序删，一个事务内完成。**

```dart
Future<void> _clearAllData() async {
  final int nowMs = DateTime.now().millisecondsSinceEpoch;
  await _db.transaction((Transaction txn) async {
    // 顺序不能随意：子表先死，父表后死。
    //   recurring_drafts → recurring_plans  (plan_id)
    //   templates / recurring_plans / recurring_drafts → accounts / categories / projects
    //   category_budgets → categories
    //   transactions → accounts / categories / projects
    await txn.delete('recurring_drafts');   // 四个外键
    await txn.delete('recurring_plans');    // 三个外键
    await txn.delete('templates');          // 三个外键
    await txn.delete('transactions');       // 三个外键
    await txn.delete('category_budgets');   // → categories
    await txn.delete('budget_months');      // 无外键，但清库就该清
    await txn.delete('projects');
    await txn.delete('accounts');
    await txn.delete('categories');

    // 种子写回来，否则记一笔的账户选择器是空的
    await txn.insert('accounts', buildSeedAccountRows(nowMs: nowMs));
    await txn.insert('categories', buildSeedCategoryRows());
  });
}
```

**三个需要一并决定的问题：**

1. **`snapshots` 删不删？**
   建议**不删**。快照是「动手前先存档」，清库前的那一份正是用户的后悔药。
   但要在确认对话框里写明：「本地快照会保留，之后仍可从这里恢复」。
2. **`operation_logs` 删不删？**
   建议全删，然后在同一个事务外补写一条 `action: 'clearAll'` 的日志 ——
   否则清库之后日志页里全是「指向已不存在的交易」的记录。
3. **`sync_logs`**：一并删（它是同步状态，库都空了还留着会误导 diff 逻辑）。

**④ 加一条回归测试**（这是最容易复发的地方）：
`test/features/settings/clear_all_data_test.dart` —— 建库 → 插入一个模板 + 一条周期计划 +
一条草稿 + 一笔分类预算 → 执行清库 → 断言 `accounts` 只剩两条种子、`categories` 只剩种子、
`templates` 为 0、`snapshots` 数量不变。
**不要**用 `PRAGMA foreign_keys = OFF` 绕过 —— 外键正是这批数据的安全网，
关掉之后下次某处漏删就不会报错，只会留下悬空引用。

**⑤ 顺带修备份导入**：把 `backup_data_engine.dart` 的 `tableOrder` 扩成九张
（加 `templates / recurring_plans / recurring_drafts`），并让 `clearExisting` 用同一份
「删除顺序」常量，避免两处各写一份又忘一处。这是一条 `const List<String> _deleteOrder = <String>[...]`。

### 影响面
- 改 `settings_screen.dart:695-732`（约 40 行）+ `backup_data_engine.dart`（表清单与删除顺序）。
- 新增 1 个测试文件（5 例）。
- **不涉及数据库结构变更**，不需要升 `formatVersion`。

### 工作量
1 小时（代码 0.5 h + 测试 0.5 h）。**这条应该第一个修** —— 它是唯一会让用户数据不可用的。

---

## I6　左侧抽屉重新设计

### 现象
首页左上角头像打开抽屉，一屏塞了 11 个条目、5 个分组标题，其中「流水明细 / 复盘 / 通用设置」
三项与底部胶囊 tab 完全重复。

### 根因
抽屉是 V9 时代的产物（那时还没有底部 tab bar），V15 加了胶囊 tab 之后一直没回收。
现状（`profile_drawer.dart`）：

```
Drawer(key: 'profile-drawer', width: min(screen * 0.66, 320), radius: radiusDialog)
└ SafeArea > Column
   ├ _DrawerHeader            :180   渐变卡 + 品牌图 + 「我的账本 / 本地加密 · 不上云端」
   ├ Expanded > ListView(padding: LTRB(10, 4, 10, 8))
   │   ├ _DrawerSearchEntry        :83
   │   ├ _DrawerGroupLabel('记账')  :84
   │   ├ drawer-transactions       :85   ← 与 tab「流水」重复
   │   ├ drawer-analytics          :92   ← 与 tab「复盘」重复
   │   ├ drawer-recurring          :99
   │   ├ _DrawerDraftsItem         :108
   │   ├ drawer-snapshots          :109
   │   ├ _DrawerGroupLabel('账本设置') :117
   │   ├ drawer-ledger-settings    :118
   │   ├ _DrawerGroupLabel('云同步')   :126
   │   ├ drawer-backup-sync        :127
   │   ├ _DrawerGroupLabel('其他')     :135
   │   ├ drawer-settings           :136  ← 与 tab「设置」重复
   │   └ _DrawerTodayAction        :143
   └ _DrawerFooter            :478
```

宽度策略在 `:40-45`：`min(screen * 0.66, 320)`，注释说「再窄放不下『坚果云备份与恢复』」。

### 解决办法
**抽屉只放 tab 到不了的东西，并把「概览」提到最上面。**

新结构（一屏放得下，不需要滚动到第二屏）：

```
┌──────────────────────────────────┐
│  ① 账本概览卡（替换现在的渐变头）      │
│     总资产 ¥12,345.00  ↑ 本月 +820   │
│     本月 23 笔 · 待确认 3 笔          │
├──────────────────────────────────┤
│  ② 常用入口（2×2 宫格，56 高瓷砖）     │
│     [周期账单]  [待确认 ③]            │
│     [本地快照]  [账本设置]            │
├──────────────────────────────────┤
│  ③ 列表组（只剩 tab 到不了的）         │
│     云同步与备份       已连接 · 138****│
│     搜索功能                          │
│     关于与排查                        │
├──────────────────────────────────┤
│  ④ 底部：v0.2.8+25 · 本地存储          │
└──────────────────────────────────┘
```

**具体改动**

1. **删掉三项重复**：`drawer-transactions`、`drawer-analytics`、`drawer-settings`。
   如果担心测试红，可以保留 key 但在新结构里映射到「宫格外的第三组」—— 不推荐，
   重复入口本身就是问题，测试改掉更干净（`test/features/dashboard/profile_drawer_test.dart` 大约 4 处）。
2. **头部换成概览卡**：现在那张渐变卡只有「我的账本 / 本地加密 · 不上云端」，一句信息量很低的话。
   改成三行数据：总资产（`dashboardBalanceAsyncProvider`）、本月结余（`dashboardSummaryProvider`）、
   待确认草稿数（`recurringDraftsProvider`，已有 badge 数据源）。品牌图缩到 32 放在右上角。
3. **宫格瓷砖**：`GridView.count(crossAxisCount: 2, childAspectRatio: 1.55)`，
   每格 = 图标 + 标题 + 可选角标（待确认用 `_DrawerBadge`，`:397` 已有实现）。
4. **列表组降低视觉权重**：行高 52、无副标题（副标题信息移到右侧值位），
   这样「云同步与备份」一行就能把「已连接 · 138****」放在 trailing，而不是标题下面折两行。
5. **`_DrawerTodayAction`（`:426`）删掉** —— 底部胶囊中间那颗橙色「记一笔」按钮已经在做同一件事，
   抽屉里再来一颗是同类重复。
6. **保留 `drawer-search` 与 `drawer-backup-sync` 的 key**（截图脚本与测试依赖）。

### 影响面
- 重写 `profile_drawer.dart`（约 520 行 → 约 420 行）。`_DrawerSearchEntry`、`_DrawerBadge` 可复用。
- 测试：`test/features/dashboard/profile_drawer_test.dart` 需要改（删掉的三项、新增的宫格 4 个 key）。
- 重拍 `03-drawer.png`（若脚本里有）。

### 工作量
5 小时（结构 2.5 h + 概览卡接线 1 h + 测试 1 h + 截图 0.5 h）。

---

## I7　删除流水后，底部「已删除…」提示一直挂着不消失

> 状态：**已修**（`0.2.8+25` 之后的工作区）。这一条在本报告初版之后由用户追加报告，
> 定性为真 Bug，且根因不在本仓库而在 Flutter 框架的一个默认值。

### 现象
左滑删除一笔流水（或批量删除）后，屏幕底部浮出一条提示：

- 单笔：`已删除「餐饮」` + 右侧动作 `撤销`
- 批量：`已删除 6 笔，余额已回滚；操作前的存档已就绪` + 右侧动作 `看快照`

这条提示**不会自己消失**。等 10 秒、切到别的 tab 再切回来、点页面空白处，它都还在；
只有点「撤销 / 看快照」，或者用手往下一划，才会收起。
因为提示盖住了列表底部那几行，用户会以为界面卡住了。

### 根因
**Flutter 的 `SnackBar` 只要带了 `action`，`persist` 默认就是 `true`，而这个字段会直接
让计时器到点后放弃收起。**

`packages/flutter/lib/src/material/snack_bar.dart:303`：

```dart
persist = persist ?? action != null;
```

`packages/flutter/lib/src/material/scaffold.dart:617-627`：

```dart
if (_snackBarController!.isCompleted && _snackBarTimer == null) {
  final SnackBar snackBar = _snackBars.first._widget;
  _snackBarTimer = Timer(snackBar.duration, () {
    assert(_snackBarController!.isForwardOrCompleted);
    if (snackBar.persist) {
      return;               // ← 到点了，什么都不做，提示原地常驻
    }
    hideCurrentSnackBar(reason: SnackBarClosedReason.timeout);
  });
}
```

计时器只触发一次；`return` 之后不会再排第二次，所以这不是「停久一点」而是「永远不会消失」。

而 `AppToast._show`（`lib/shared/widgets/app_toast.dart:98-108`）只传了 `action:`，
从未传 `persist:` —— 于是所有带动作的提示自动继承了那个 `true`。

全库只有这一处构造带动作的 SnackBar（`grep SnackBarAction` 仅命中 `app_toast.dart:99`），
所以受影响的就是「撤销」与「看快照」两类提示，其余统计类提示都是 2 秒自动走。

### 解决办法
显式写 `persist: false`，把「停留多久」完全交回给 `duration`：

```dart
SnackBar(
  key: const ValueKey<String>('app-toast'),
  // …
  duration: hasAction ? actionDuration : duration,   // 有动作 5 秒，无动作 2 秒
  persist: false,                                    // ← 加这一行
  margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
)
```

**不要改成「点了动作才收起」那种自定义实现**：`persist` 是框架自己的开关，
跟它的动画与队列状态机是一致的；绕过它（比如自己起 `Timer` 调 `hideCurrentSnackBar`）
会和框架的 `_snackBars` 队列抢时序，连续两次删除时会互相顶掉。

**顺带解决一个隐性坑**：`scaffold.dart:614-628` 只在 `route.isCurrent` 时才排计时器。
所以 `persist: true` 的提示一旦在「用户已经跳去别的页面」时到点，计时器根本不会排，
回到原页面后它仍然挂着且再也不会被计时。`persist: false` 之后这条路径也一起消失。

**回归测试**（`test/features/transactions/transaction_list_view_test.dart`，新增 2 例）：

1. `删除提示带动作也要能自动消失：persist 必须为 false` —— 断言 `bar.action != null`
   且 `bar.persist == false`。只断言「5 秒后消失」不够：框架哪天换了实现，
   这条用例会以「不知道为什么挂了」的方式失败；钉住参数才钉得住原因。
2. `删除提示 5 秒后自己消失，不用手动关` —— 4 秒时仍在（撤销窗口要留住），
   再跳 2 秒后 `find.byKey('app-toast')` 必须 `findsNothing`。

写第 2 例有个时序坑：框架要等入场动画 `isCompleted` 之后才起那个 `duration` 计时器，
所以 `pump(4s)` 之前必须先 `pumpAndSettle()` 把入场跑完，否则计时器是从跳完那一刻才起步的，
跳 2 秒后必然还在（第一次写就挂在这）。

### 影响面
- 改 `lib/shared/widgets/app_toast.dart`：一处 `persist: false` + 两段注释。
- 新增 2 条测试，`transaction_list_view_test.dart` 由 13 例变 15 例。
- 不涉及任何调用点、不需要升版本结构、不影响截图（提示是浮层，截图脚本抓不到静止帧）。

### 工作量
0.5 小时（代码 10 分钟 + 测试 20 分钟）。

---

# 第二部分：17 条历史遗留

> 这部分在上一轮已经交付过完整清单，这里补上**根因与修法**，并标出这次要一起做的。

## 发布与平台

### L1　APK 从未在真机跑过　【最高】
- **现状**：`dist/安装说明.md:65` 自己写了这条。本机 Windows 构建 + `apksigner` 验签通过，
  但没有一次真实安装启动。
- **为什么重要**：构建通过 ≠ 能装。真机上会暴露 `minSdk`、ABI 缺失、`sqlite3_flutter_libs` 的 .so 是否打进包、
  33+ 的通知权限、深色模式与系统字体缩放。
- **修法**：把 `dist/ledger-0.2.7+24-release.apk` 装到一台 Android 12+ 与一台 Android 9 上，
  跑 `dist/安装说明.md` 里已有的 21 条验收；重点看：首次启动是否闪白、记账后余额是否即时变、
  备份导出文件能否再导入、清库（I5 修完之后）、深色模式切换。
- **工作量**：2 小时（含记录）。

### L2　iOS 完全没验证　【高】
- **现状**：没有 macOS，`ios/` 下的配置只靠 `test/release_integrity_test.dart` 的静态断言守着
  （启动故事板底色、`Info.plist` 的 `UIStatusBarHidden` 等）。
- **修法**：短期只能继续用静态断言 + 逐步把 iOS 特有配置写进测试；
  真要验证得有一台 Mac（或 CI 上的 macOS runner），跑 `flutter build ios --no-codesign` 至少证明能编过。
- **工作量**：0.5 小时（写进文档的风险登记）+ 需要外部条件。

### L3　WebDAV 只测过坚果云　【中】
- **现状**：`README.md:347`。
- **修法**：在 `lib/core/backup/webdav_client.dart` 里把「路径拼接」与「重名策略」抽成可配置项，
  并补一层 `PROPFIND` 能力探测：先 `PROPFIND Depth: 0` 看服务器返回的 `allow` 头，
  不支持 `MKCOL` 时降级到「只写不建目录」。至少补 Nextcloud / 群晖 / 阿里云盘 WebDAV 三家的手工验收清单。
- **工作量**：3 小时（代码 2 h + 文档 1 h），无真实账号时只能写清单。

### L4　单机单用户，无冲突解决　【记录即可】
- **现状**：`README.md:343`。两台机器同时记账会互相覆盖。
- **修法**：MVP 取舍，不修。但要在备份页加一句明确说明，并把「导出 → 导入」写成推荐的多机流程。
- **工作量**：0.2 小时（文案）。

## 安全

### L5　PBKDF2 10,000 次，参数不写进备份头　【高】
- **现状**：`README.md:345`。salt 与 iterations 不写进备份文件头，解密方必须用同一组参数 ——
  **提高迭代次数会让所有旧备份读不了**。
- **修法**（两步，且必须一起）：
  1. `formatVersion` 从 1 升到 2，文件头写入 `kdf: {algo: 'pbkdf2-sha256', iterations: 600000, salt: '<base64>'}`。
  2. 解密时先读头部参数；头里没有 `kdf` 字段（v1 老文件）就退回 10,000 次，并**在导入成功后
     提示「这份备份用的是旧参数，下次备份会自动升级」**。
  这同时解决 L6 的版本兼容路径 —— 两件事一起做只升一次版本。
- **工作量**：4 小时（改动 + v1/v2 双向测试）。

## 数据与备份

### L6　模板 / 周期计划 / 草稿 / 快照不进备份　【最高】
- **现状**：`lib/core/backup/backup_data_engine.dart:160` 的 `tableOrder` 只有六张：
  `accounts / categories / projects / budget_months / category_budgets / transactions`。
  换机后模板、周期计划、待确认草稿、本地快照**静默消失**。
- **附带后果**：导入的 `clearExisting` 用同一份清单，所以旧库里的模板/计划不会被删，
  恢复完成后它们指向**新库的 id**（或者直接撞 787，见 I5）。
- **修法**：
  1. `tableOrder` 扩到九张（加 `templates / recurring_plans / recurring_drafts`）。
  2. `formatVersion` 1 → 2；导入时若 `formatVersion == 1`，缺失的表视为空数组。
  3. `snapshots` 单独决定：快照里存的是整库 JSON，跟着备份走会让备份指数膨胀。
     **建议不进备份**，但在备份页写明「快照只存在本机」。
  4. 与 L5 合并做一次版本升级。
- **工作量**：5 小时（含导入导出双向测试 6 例）。

### L7　导入前快照靠用户勾选　【中】
- **现状**：导入对话框里一个 `CheckboxListTile`，默认是否勾选取决于上次选择。
- **修法**：默认强制勾选且**不可取消**（导入是破坏性操作，快照成本很低）；
  生成失败就中止导入并报错，而不是「跳过快照继续导」。
- **工作量**：1 小时。

### L8　导入成功后看不到「刚导入这几笔」　【低】
- **现状**：`lib/features/settings/presentation/csv_import_screen.dart:283` 只有「看快照」。
- **修法**：成功页加一个「看刚导入的 N 笔」按钮 → 跳 `TransactionListScreen`，
  filter 用本次导入的时间戳区间（`createdAt >= importStartMs`）。需要 `TransactionFilter` 支持
  `createdAfterMs` 字段（现在只有 `startDate/endDate`，按业务日期筛）。
- **工作量**：2 小时。

## 功能缺口

### L9　信用卡没有账单周期　【中】
- **现状**：grep `billing|账单周期|免息` 零命中。
- **修法**：`AccountModel` 加 `billingDay`（1~28）与 `repaymentDay`；
  账单页按账户算「本期应还 / 到期日 / 免息剩余天数」。
  数据库加两列（`ALTER TABLE accounts ADD COLUMN`，SQLite 支持，无需重建表）。
- **工作量**：8 小时（含 UI）。

### L10　操作日志没有筛选　【低】
- **现状**：`operation_log_screen.dart:21-23` 明确写了不做；但 DAO 的 `listByAction`
  （`operation_log_dao.dart:36`）已经写好了，只差接线。
- **修法**：日志页顶部加一行筛选胶囊（全部 / 记账 / 预算 / 账户 / 快照），
  点哪个就切到 `listByAction`。
- **工作量**：2 小时。

### L11　日志不记分类/项目/标签的增删改　【中】
- **现状**：`OperationTarget` 枚举了 `category / project / tag`（`operation_log_model.dart:69-71`），
  但全库只有 budget / transaction / account / snapshot 四处真正写入。
- **修法**：在 `CategoryDao` / `ProjectDao` / `TagDao` 的写方法里补 `OperationLogDao.record`。
  文案模板加进 `operation_log_text.dart`。
- **工作量**：3 小时。

### L12　`accountEdit` 只记字段名不记改前改后　【低】
- **现状**：`operation_log_text.dart:186` 的 `accountChanged(name, fields)` 只拼「修改了 名称、余额」。
- **修法**：把 `fields` 从 `List<String>` 改成 `Map<String, ({Object? before, Object? after})>`，
  文案写「余额 1,200.00 → 1,500.00」。**注意脱敏**：不记密码类字段。
- **工作量**：1.5 小时。

### L13　家底页没有「操作日志 N 条」　【低】
- **现状**：`ledger_stats_screen.dart` 九行：交易 / 账户 / 分类 / 项目 / 标签 / 快捷模板 / 周期规则 / 待确认草稿 / 本地快照。
- **修法**：`LedgerStats` 加 `operationLogs` 字段 + 一行 + 点击跳日志页。
- **工作量**：0.5 小时（顺带把 I5 的「快照保留」也写在这一页）。

### L14　分类用量固定看当月　【低】
- **现状**：`category_providers.dart:92` 的 `categoryUsageProvider` 用 `DateTime.now()`。
- **修法**：改成读 `analyticsMonthProvider`（或独立的 `usageWindowProvider`），
  并在分类选择器的副标题写成「本月 12 笔」，把口径写在界面上。
- **工作量**：1.5 小时。

### L15　年口径下「这个月每天」永久缺席　【中】
- **现状**：`analytics_screen.dart:294-307` 整组包在 `if (span == AnalyticsSpan.month)` 里。
- **修法**：年口径下换成「这一年每月」的热力图（12 格），复用 `MonthHeatmap` 的绘制但改列数。
  或者更省事：年口径时显示「今年最忙的一天 / 最空的一天」两行摘要。
- **工作量**：3 小时。

### L16　复盘口径不持久化 + 「回到现在」藏得深　【低】
- **现状**：`AnalyticsSpanNotifier.build()` 恒返回 `month`；
  「回到现在」只在不在当前周期时出现（`showReset: !_atCurrentPeriod(...)`）。
- **修法**：口径与最后看的月份存 `SharedPreferences`（与 `dashboardMonthProvider` 同一套）。
  「回到现在」改成页头常驻的小图标（`Icons.today_rounded`），当前周期时置灰而不是消失
  —— 消失会让用户不知道有这个功能。
- **工作量**：2 小时。

### L17　概览卡仍是统一灰卡　【中】
- **现状**：V15 遗留项。openGym 那种「每张卡自带主题色 / 渐变 / 插画」需要动卡片体系。
- **修法**：给 `SummaryCard` 加一层按「净结余方向」取色的渐变底：
  结余为正走绿→青，为负走橙→红，接近月光走黄。不是给每张卡配插画（那是另一件事）。
- **工作量**：3 小时。

## 技术债

### T1　352 条 `prefer_interpolation_to_compose_strings`
- 全是 `'a' + b` → `'a$b'`。可以用 `dart fix --apply` 批量清，
  但会动 100+ 文件、产生巨大 diff。
- **建议**：单独一个提交，`dart fix --apply --code=prefer_interpolation_to_compose_strings`，
  跑完四件套。**不要和其他功能混在一个提交里**。
- **工作量**：1 小时（含验证）。

### T2　153 条 `deprecated_member_use`
- 多数是 Flutter 新版 API（`withOpacity` → `withValues`、`MaterialStateProperty` → `WidgetStateProperty`）。
- **建议**：随下次 Flutter SDK 升级一起做，按规则分组批处理，一次只改一类。
- **工作量**：3 小时。

---

# 第三部分：建议执行顺序

| 批次 | 内容 | 理由 | 预计 |
|---|---|---|---|
| **第一批（修 Bug）** | I5 清库 787 + L6 备份漏表 + L5 参数写头 —— 三件一起做，共用一次 `formatVersion` 升级 | 都会动到备份/数据库，分开做要升三次版本 | 10 h |
| **第二批（布局与视觉）** | I1 页头 + I4 设置页 + I6 抽屉 + I2 复盘资产卡 | 同一批截图、同一次视觉回归 | 17.5 h |
| **第三批（功能）** | I3 折线图 + L15 年口径热力图 + L14 分类用量 + L10 日志筛选 | 都是往已有页面加东西 | 12 h |
| **收尾** | L1 真机验收 + T1 批量 fmt + 文档与截图全量同步 | 出包前必做 | 5 h |

**总计约 45 小时**，其中真正影响「能不能用」的只有第一批那 10 小时。

---

# 附：这次没做的（明确取舍，不算待解决）

- 主题换色、底部五 tab 改版、多币种、桌面小组件、多语言、云账号登录 —— 都判过，不做。
- 撤销功能（Ctrl+Z 级）不做：`batch_action_bar.dart:156` 写了原因 ——
  「真正的撤销要重放整份快照，比让用户进快照页更危险」。
