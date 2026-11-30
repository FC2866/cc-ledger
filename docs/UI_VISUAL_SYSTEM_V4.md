# 视觉系统 V4：把 openGym 那套「安静」搬过来

> 对照对象：openGym（github.com/DuarteSantos8/openGym，`frontend/src/index.css` 单文件设计系统）
> 基线：`0.2.2+14` / lib 145 文件 38,819 行 / test 103 文件 1,082 用例 / 60 张截图
> **状态：A~F 六组已全部落地**（`0.2.2+15` / test 105 文件 1,087 用例 / 60 张截图），落地报告见 `docs/UI_POLISH_REPORT_V13.md`。
> 前提：品牌色不动、功能不动、只动视觉 token 与组件默认值
> 与 V3 的关系：V3 讲**交互**缺口（设置行显示当前值、流水页翻月、复盘页页内分段），V4 讲**视觉** token。两份互补，可以合并执行。

---

## 一、结论先行：如果只做四件

| # | 做什么 | 为什么是它 | 成本 |
|---|---|---|---|
| 1 | 深色阶从「蓝灰」改「中性灰」（5 个常量） | 一条改动决定「像不像 iOS」。我方 `_darkSurface #1E2026` 蓝通道比红通道高 8，整屏泛蓝；openGym `#1c1c1e` 三通道只差 2。同时新阶亮度差更均匀（14 / 16 阶 vs 现在的 15 / 9 阶），卡片和「高一级」第一次能分开 | 5 行 + 改 6 处测试断言 |
| 2 | 圆角收敛一档（24→14 / 28→22 / 16→12） | 我方是「圆润气泡」，openGym 是「iOS 分组列表」。24 圆角在 360 宽屏上，一张卡两个角各吃掉 1/15 屏宽，卡片看起来比内容大 | 4 个常量 + 清理 45 处硬编码 |
| 3 | 字重从 97 处 w500+ 收到「正文 400 / 标题 600」 | 层级现在靠「加粗 + 字号」双通道，加粗用滥就等于没层级。openGym 只有两档，层级全靠字号 | 约 97 行，40 个文件 |
| 4 | 分隔线改 0.5px 并内缩，日期头去掉整条染色 | 日期头现在是一整条 `#23262F` 色块，一屏 5 个日期就是 5 条横杠。openGym 的日期分隔是一条亚像素细线，从文字左边缘起 | 3 个文件 |

合计约 160 行代码 + 6 处测试断言。截图重跑即可（全部自动生成）。

**改完最直观的三处变化**：

- 深色下整屏不再泛蓝，卡片边缘干净了；
- 卡片角从「胶囊感」变成「纸片感」，一屏能多看出 1/6 的内容；
- 日期不再是一块灰条，而是一行淡字 + 一条细线，列表读起来像一个整体。

---

## 二、逐 token 对照

### 2.1 面（深色）—— 要改

| token | 我方 | openGym | 说明 |
|---|---|---|---|
| 页面底 | `_darkBase #0F1115` | `--bg-el #0e0e10` | 蓝偏从 +6 收到 +2 |
| 卡片 | `_darkSurface #1E2026` | `--surface #1c1c1e` | 蓝偏从 +8 收到 +2 |
| 高一级 / 键盘键 | `_darkRaised #23262F` | `--surface-2 #2c2c2e` | 亮度提 16 阶，与卡片拉开 |
| 按下态 | `_darkKeyPressed #2E323C` | `--surface-3 #3a3a3c` | 同上 |
| 描边 | `_darkOutline #2A2E38` | `--sep rgba(84,84,88,.60)` | 等效 `#333336` |

位置：`lib/app/config/app_theme.dart:42-46`。

**为什么这条排第一**：颜色是唯一一个「用户说不出哪里不对、但一眼觉得不像」的东西。我方这套是「深空冷暗」主题（注释里自己写的），蓝灰是有意的设计选择；openGym 走的是 iOS 系统色，中性灰。用户说喜欢 openGym，第一层就是这个。

**连带影响**（改之前必须核）：

- `_darkRaised` 同时是键盘按键色（`AppTheme.keypadKeyColor`）和弹窗底色（`dialogTheme.backgroundColor`）；
- `_darkKeyPressed` 同时是 `surfaceContainerHighest`，在十几个页面用 `withValues(alpha: 0.3)` 当内嵌槽底色。

### 2.2 面（浅色）—— 不改

| token | 我方 | openGym |
|---|---|---|
| 页面底 | `#F6F7FA` | `#f2f2f7` |
| 卡片 | `#FFFFFF` | `#ffffff` |
| 高一级 | `#F1F3F8` | `#ececef` |
| 按下 | `#E7EAF2` | `#e3e3e8` |

差 2~5 阶。改它的代价是 `test/app/app_theme_scale_test.dart:17-21` 五处字面量断言 + `:58-60` 的「相邻差 4~12 阶」区间 + 14 张浅色截图，换 3 阶色差。**不做**。

### 2.3 线

| | 我方 | openGym |
|---|---|---|
| 粗细 | `height: 1`（`summary_card.dart:125-128`） | `--hair .5px` |
| 范围 | 通栏 | 从图标栏之后内缩（`inset-inline-start: 14px`，带图标时 `55px`） |
| 日期分隔 | `Container(color: insetFill(darkAlpha 0.35))` 整条染色（`transaction_list_view.dart:412-415`） | 一行淡字 + 一条 0.5px 线 |

### 2.4 字

| | 我方 | openGym |
|---|---|---|
| 字重档位 | w500 / w600 / w700 / w800 混用，**97 处 / 40 个文件**（w700+ 在 15 个文件） | 只有 600（标题）与 400（正文） |
| 段标题 | `labelMedium` + w600 + `letterSpacing 0.6`（`analytics_screen.dart:232-236`） | 13px + 400 + `label-2` |
| 字距 | 12 处，除 `calculator_display -0.6` 外全是**正值** 0.2~0.8 | 负值 `-.004` ~ `-.028em`，越大越紧 |
| 页头标题 | AppBar 默认 `titleLarge`（22） | 34px，窄于 420px 降到 30px |
| 大数字 | `displaySmall` + w600 + tabular（`:386-389`） | `.big` 30px / 600 / `-.026em` |

**字距不能照搬**：汉字是方块，字距为 0 时密排会糊在一起，所以小标签加 0.2~0.8 是对的（这是中文排版的正确做法）。但**大数字要收紧**——`calculator_display` 已经是 `-0.6`，可以把这个做法扩到摘要卡结余和预算环中心。

### 2.5 几何

| | 我方 | openGym |
|---|---|---|
| 卡片圆角 | `radiusCard 24`（`:107`） | `--r-card 14px` |
| 弹层圆角 | `radiusDialog 28`（`:110`） | `--r-xl 22px` |
| 控件圆角 | `radiusField 16`（`:113`） | `--r 12px` / `--r-sm 8px` |
| 卡片内边距 | `cardPadding all(16)`（`:95`） | `16px` — 一致 |
| 列表行 | `rowPadding symmetric(h16, v12)`（`:98-99`） | `.item padding 10px 12px` / `.lrow padding 11px 14px` |
| 行内图标块 | 抽屉 **38×38**（`profile_drawer.dart:302-303`）、首页流水行 40 圆饼 | `.lrow-i` **29×29 / radius 7** |
| 提交按钮 | `SizedBox(height: 52)`（`add_transaction_screen.dart:917`） | `.btn padding 14px 18px` + 17px ≈ 49 |

**硬编码圆角现状**：`lib` 里 45 处 `BorderRadius.circular(N)`，分布 8×2 / 10×6 / 12×17 / 14×9 / 16×5 / 18×3 / 20×3。改 `radiusCard` 只改 2 个文件（`app_theme.dart` 1 处、`profile_drawer.dart` 3 处），**其余 45 处不会跟着变** —— 这是本方案最大的一笔隐藏成本。

### 2.6 动效

| | 我方 | openGym |
|---|---|---|
| 按压缩放 | 统一 `0.985`（`pressable_scale.dart:22`） | 三档：控件 `.97` / 小圆钮 `.92` / 卡片 `.985` |
| 按压底色 | 只有 InkWell 默认 ripple | 列表行用 `--press-fill` 填充（不位移） |
| 时长 | `motionFast 120ms` / `motionBase 200ms`（`:155/:158`） | `--fast 140ms` / `--med 220ms` |
| 曲线 | `Curves.easeOutCubic`（`:177`） | `cubic-bezier(.32,.72,0,1)` |

时长与曲线已经很接近，**不改**。真正缺的是「三档缩放」和「按下去底色也变」。

---

## 三、六组改造

### 改造 A：深色阶中性化

**现状**：`lib/app/config/app_theme.dart:42-46`

```dart
static const Color _darkBase = Color(0xFF0F1115);      // R15 G17 B21  蓝偏 +6
static const Color _darkSurface = Color(0xFF1E2026);   // R30 G32 B38  蓝偏 +8
static const Color _darkRaised = Color(0xFF23262F);    // R35 G38 B47  蓝偏 +12
static const Color _darkKeyPressed = Color(0xFF2E323C);// R46 G50 B60  蓝偏 +14
static const Color _darkOutline = Color(0xFF2A2E38);   // R42 G46 B56  蓝偏 +14
```

**目标**：

```dart
static const Color _darkBase = Color(0xFF0E0E10);      // R14 G14 B16  蓝偏 +2
static const Color _darkSurface = Color(0xFF1C1C1E);   // R28 G28 B30  蓝偏 +2
static const Color _darkRaised = Color(0xFF2C2C2E);    // R44 G44 B46  蓝偏 +2
static const Color _darkKeyPressed = Color(0xFF3A3A3C);// R58 G58 B60  蓝偏 +2
static const Color _darkOutline = Color(0xFF333336);   // R51 G51 B54  蓝偏 +3
```

**顺带得到的收益**：亮度阶从「15 阶 / 9 阶 / 11 阶」变成「14 阶 / 16 阶 / 14 阶」。原来 `_darkSurface` 到 `_darkRaised` 只差 9 阶，卡片和键盘键在一屏上几乎同色；改完差 16 阶，层级能看出来了。

**对比度核算**（改完必须全过）：

| 前景 | 背景 | 比值 | 门槛 |
|---|---|---|---|
| `onSurface #E6E8EE` | `#1C1C1E` | 13.89:1 | 4.5 |
| `onSurfaceVariant #A6ABB8` | `#1C1C1E` | 7.40:1 | 4.5 |
| `brandBlue #A8C7FA` | `#1C1C1E` | 9.90:1 | 3.0（大字/控件） |
| `onBrand #0B1220` | `brandBlue #A8C7FA` | 10.89:1 | 4.5 |

**改法**：只改 5 个常量 + 上方注释里的色值表（`:37-41`）。`_darkScheme` 里引用这些常量的地方不用动。

**代价**：5 行 + 注释 5 行。

**破哪些测试**（6 处，全部是字面量断言）：

| 文件:行 | 断言 |
|---|---|
| `test/shared/ui_touchup_test.dart:255` | `dark.cardTheme.color == #1E2026` |
| `test/shared/ui_touchup_test.dart:266` | `dark.bottomSheetTheme.backgroundColor == #1E2026` |
| `test/shared/ui_touchup_test.dart:269` | `AppTheme.keypadKeyColor(dark) == #23262F` |
| `test/shared/ui_touchup_test.dart:272` | 按下态 `== #2E323C` |
| `test/shared/ui_touchup_test.dart:318` | 某 decoration `== #23262F` |
| `test/release_integrity_test.dart:661` | `dark.scaffoldBackgroundColor == #0F1115` |

**破哪些截图**：深色 41 张（01~14、26~52 里的深色），全部重跑。

### 改造 B：圆角收敛

**现状**：`app_theme.dart:107/110/113`

```dart
static const double radiusCard = 24;    // 卡片
static const double radiusDialog = 28;  // 弹窗 / 底部弹层
static const double radiusField = 16;   // 输入框 / 小容器
```

**目标**：

```dart
static const double radiusCard = 14;    // 对齐 --r-card
static const double radiusDialog = 22;  // 对齐 --r-xl
static const double radiusField = 12;   // 对齐 --r
```

**为什么不是「缩一档」（16 / 22 / 12）**：用户要的是 openGym 那个感觉，16 与 14 在 360 宽屏上差 2px 肉眼分不出，但 14 是它的实际值。要抄就抄准。

**同时要改的硬编码**（45 处，按桶分布）：

| 现值 | 处数 | 改成 | 典型位置 |
|---|---|---|---|
| 20 | 3 | 14 | FAB（`app_theme.dart:466-476` 的 `radius 20`） |
| 18 | 3 | 12 | 小容器 |
| 16 | 5 | 12 | 已有 `radiusField` 的应改成引用常量 |
| 14 | 9 | 保留 | 已经是目标值 |
| 12 | 17 | 保留 | 已经是目标值 |
| 10 | 6 | 8 | 小件（角标、进度条） |
| 8 | 2 | 保留 | 小件 |

**新增两个 token**（把散落的 8 和 20 收进来）：

```dart
/// 小件：角标、进度条、29×29 图标块。对齐 --r-sm。
static const double radiusSmall = 8;
/// 图标块（设置行 / 抽屉行）。对齐 .lrow-i 的 7，取 8 与 radiusSmall 合并。
```

**代价**：4 个常量 + 45 处硬编码，约 55 行。这是本方案最重的一块。

**破哪些测试**：`test/shared/ledger_progress_bar_test.dart` 2 处、`test/shared/skeleton_box_test.dart` 1 处断言 `BorderRadius`；其余测试不查圆角。

**破哪些截图**：全部 60 张（圆角出现在每一屏）。

### 改造 C：字重降档

**现状**：97 处 `w500/w600/w700/w800`，分布 40 个文件。Top：

| 文件 | 处数 |
|---|---|
| `budget_settings_screen.dart` | 9 |
| `project_card.dart` | 7 |
| `project_pnl_card.dart` | 6 |
| `summary_card.dart` | 5 |
| `analytics_screen.dart` / `profile_drawer.dart` / `project_daily_chart.dart` | 各 4 |

w700+ 单独统计：15 个文件，`recurring_plan_editor.dart` 3 处最多。

**目标规则**（写进 `app_theme.dart` 顶部注释，以后照这条走）：

| 用途 | 字重 |
|---|---|
| 正文、次要信息、段标题、设置行标题 | **400** |
| 页面标题、卡片主数字、按钮文字 | **600** |
| 其他 | 不用 |

**具体三步**：

1. **段标题降档**（`analytics_screen.dart:232-236`）：

```dart
// 现在
style: theme.textTheme.labelMedium?.copyWith(
  color: theme.colorScheme.onSurfaceVariant,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.6,
),

// 目标：不加粗、字距归零、颜色再淡一档
style: theme.textTheme.labelMedium?.copyWith(
  color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.85),
  fontWeight: FontWeight.w400,
),
```

  理由：段标题现在「加粗 + 正字距 + 主次色」三重强调，比正文还抢。openGym 的 `.sec` 是 13px / 400 / label-2，只靠「小 + 淡」退到后面。降档之后段标题会让位给内容，页面的第一眼落在数字上。

2. **w700/w800 降 w600**（15 个文件、约 20 处）。数字用 w600 在 tabular 下依然清楚，w700 只是让笔画糊一点。

   **唯一保留 w700 的地方**：`summary_card.dart:265-267` 的结余数字（`headlineMedium` + w700）。它要压过下面两个 w600 的分项，是整屏唯一的「抬头第一眼」。降到 w600 之后三个数字同级，层级又平了 —— 而且 `test/features/dashboard/summary_card_hierarchy_test.dart:74` 断言的正是「结余字重 > 支出字重」，降了就红。

3. **日期头降档**（`transaction_list_view.dart:426-429`）：`labelMedium` + w600 → w500。日期是索引，不是内容。

**保留 w600 的地方**（不降）：卡片主数字（结余、月支出、预算环百分比）、提交按钮文字、弹窗标题。

**代价**：约 97 行，40 个文件。纯样式，无逻辑风险。

**破哪些测试**（1 处，需同步改）：

| 文件:行 | 断言 | 处理 |
|---|---|---|
| `test/features/dashboard/summary_card_hierarchy_test.dart:74` | `balance.fontWeight.index > expense.fontWeight.index` | 结余保留 w700 即可不动 |
| `test/features/dashboard/summary_card_hierarchy_test.dart:83` | `expense.fontWeight == income.fontWeight` | 两者同降 w600，仍相等，不动 |
| `test/features/widgets/category_selector_test.dart:157-158` | 选中 w600 / 未选 w400 | 不动（这条规则本来就对） |
| `test/features/widgets/month_stepper_test.dart:56` | 与期望样式逐项比对 | 核一眼，大概率不动 |

**破哪些截图**：全部 60 张（字重影响每一屏的观感）。

### 改造 D：分隔线亚像素 + 内缩

**D-1 日期头去染色**（`transaction_list_view.dart:412-415`）

```dart
// 现在：一整条色块
return Container(
  color: AppTheme.insetFill(scheme, darkAlpha: 0.35),
  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),

// 目标：透明底 + 一条 0.5px 线
return Container(
  padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
  decoration: BoxDecoration(
    border: Border(
      top: BorderSide(
        color: scheme.outlineVariant.withValues(alpha: 0.5),
        width: 0.5,
      ),
    ),
  ),
```

理由：一屏 5 个日期头 = 5 条 `#23262F` 横杠，把列表切成 5 块，读起来像 5 个独立卡片。改成细线之后整列是连续的，日期只是「一行更淡的字」。这是 openGym「HAIRLINES, NOT BORDERS」那条原则最直接的落点。

**D-2 卡片内 hairline 减半**（`summary_card.dart:125-128`）：`height: 1` → `height: 0.5`。

**D-3 竖分隔减半**（`summary_card.dart:149-153`）：`width: 1` → `width: 0.5`。

**D-4 列表行补内缩分隔**：`transaction_list_view.dart` 的 `ListView.builder` 里，非日期头的行之间加一条 0.5px、`left: 68`（16 padding + 40 圆饼 + 12 gap）的线。openGym 的做法是从图标栏之后起，这样一列读起来像一个整体。

**代价**：3 个文件，约 40 行。

**破哪些测试**：`tx-day-header-<ms>` 这个 key 保留，`test/features/transactions/transaction_list_view_test.dart` 若断言了 `Container.color` 会红，需核。

**破哪些截图**：05 / 21 / 37 / 44（含列表的深色）+ 15 / 21（浅色），约 6 张。

### 改造 E：按压三档 + 底色变化

**E-1 三档缩放**（`pressable_scale.dart:22` 已有 `this.scale = 0.985` 参数，只需在调用处传值）：

```dart
// app_theme.dart 新增
/// 按压缩放三档。控件（按钮、胶囊）比卡片缩得多，小圆钮最多。
static const double pressScaleButton = 0.97;
static const double pressScaleSmall = 0.92;
static const double pressScaleCard = 0.985; // 默认值，保持不变
```

调用处（9 个文件）按语义传：

| 组件 | 档位 |
|---|---|
| 流水行 `transaction_tile.dart:58` | card 0.985 |
| 项目卡 `project_card.dart` | card 0.985 |
| 抽屉行 `profile_drawer.dart:284` | card 0.985 |
| 分类格子 `category_selector.dart` | button 0.97 |
| 筛选胶囊 `transaction_filter_sheet.dart` | button 0.97 |
| 小圆钮（日期切换、清空） | small 0.92 |

**E-2 主按钮按下去底色变深**（`app_theme.dart` 新增 `filledButtonTheme`）：

```dart
filledButtonTheme: FilledButtonThemeData(
  style: ButtonStyle(
    backgroundColor: WidgetStateProperty.resolveWith<Color>((states) {
      if (states.contains(WidgetState.disabled)) {
        return scheme.primary.withValues(alpha: 0.38);
      }
      if (states.contains(WidgetState.pressed)) {
        // 按下去底色也变，不只是缩放 —— 手指压住时有「按实了」的反馈
        return isDark ? const Color(0xFF8AB0E0) : const Color(0xFF1F55D6);
      }
      return isDark ? brandBlue : scheme.primary;
    }),
  ),
),
```

openGym 的 `.btn.primary:active` 是 `background: var(--acc-2)`（更深的同色相）。我方现在只有 Material 默认的 overlay，在浅蓝底上几乎看不出。

**代价**：2 个常量 + 9 处传参 + 1 个主题段，约 30 行。

**破哪些测试**：无。

**破哪些截图**：无（截图是静止态，按压态截不到）。

### 改造 F：按钮比例与图标块

**F-1 提交按钮高度**（`add_transaction_screen.dart:917`）：`height: 52` → `50`。

openGym `.btn` = `padding 14px 18px` + `font-size 17px` + `line-height ~1.2` ≈ 49。50 是整数化。52 与 50 差 2px 肉眼几乎看不出，但配上圆角从 12 起（`radiusField` 12），按钮会从「胖胶囊」变成「圆角矩形」—— 这个组合变化比单改高度明显。

**F-2 抽屉图标块**（`profile_drawer.dart:302-303`）：`38×38` → `30×30`，`Icon size 20` → `17`，圆角从 `radiusField` 改成 `radiusSmall 8`。

openGym `.lrow-i` 是 29×29 / radius 7。我方 38 在 46 高的行里显得拥挤，行高被图标撑着。缩到 30 之后行能压到 44，一屏多放一行。

**F-3 首页流水行 40 圆饼保留**。它是分类身份色（`CategoryTint.background`），不是装饰图标，缩了颜色面积不够，扫不起来。这条写进「不做」。

**代价**：2 个文件，约 10 行。

**破哪些测试**：无（`test/features/dashboard/transaction_tile_tint_test.dart` 查的是颜色不是尺寸）。

**破哪些截图**：02（抽屉）、03/04/04b/04c/16/16b/24（记账页提交条），约 8 张。

---

## 四、分批

| 批 | 内容 | 代码量 | 新用例 | 破测试 | 破截图 | 观感收益 |
|---|---|---|---|---|---|---|
| A | 深色中性化 | 10 行 | 0 | 6 处断言 | 41 张 | **最大**（一眼看出不像 iOS 就是这条） |
| B | 圆角收敛 | 55 行 | 0 | 3 处 | 60 张 | **大**（气泡感消失） |
| C | 字重降档 | 97 行 | 0 | 0 | 60 张 | **大**（层级立起来） |
| D | 分隔线 | 40 行 | 0 | 待核 | 6 张 | 中（列表变连续） |
| E | 按压三档 + 底色 | 30 行 | 0 | 0 | 0 | 中（手感，截图看不出来） |
| F | 按钮与图标块 | 10 行 | 0 | 0 | 8 张 | 小 |

**建议顺序：A → B → C → D → E → F**。A 和 B 是观感的两根主梁，C 是第三根；D/E/F 是收尾。

**新用例**：这六组都是纯视觉，没有新行为，理论上 0 个新用例。但建议加 **2 个守门用例**：

1. `test/app/dark_palette_neutral_test.dart`：断言深色五级的「三通道最大差 ≤ 3」，防止以后有人顺手调回蓝灰。
2. `test/app/radius_scale_test.dart`：断言 `radiusCard < radiusDialog`、`radiusField < radiusCard`、且三者都在 10~24 区间，防止以后「顺手调大一点」。

---

## 五、预判的坑

**坑 1：45 处硬编码圆角不会跟着变。**

`radiusCard` 只有 2 个文件在用。改完常量之后，那 45 处 `BorderRadius.circular(16)` 会和新的 `radiusField 12` 并存 —— 同一个语义两个数，比改之前更乱。**B 批必须先跑一遍全量 grep，把每一处归类（卡片 / 控件 / 小件），再改常量**，不能只改 4 行就交。

**坑 2：`_darkRaised` 是三个东西共用的。**

它同时是 `surfaceContainer` / `surfaceContainerHigh`（卡片高一级）、弹窗底色、键盘按键色。改成 `#2C2C2E` 之后弹窗会比卡片亮 16 阶 —— 这是对的（弹窗本来就该浮起来），但要逐屏看一眼，特别是 `12-snapshots`、`47-account-credit-dialog` 这种弹窗压在列表上的屏。

**坑 3：0.5px 在低 DPI 设备上可能渲染成 1px 或消失。**

Flutter 的 `width: 0.5` 是逻辑像素，在 2x 屏上是 1 物理像素（正常），在 1x 屏上会被抗锯齿成半透明的一行（发虚）。项目只出 Android APK，主流设备都是 2x 以上，可以接受；但要避免在 `width: 0.5` 上再叠 `alpha < 0.5`，两层衰减之后线就没了。

**坑 4：字重降档之后，某些地方会「糊」。**

小字号（10~11px）+ w400 在深色底上笔画会断。目前有 4 处用到 `fontSize: 10`（分类用量、预算日均、环比小字）。这些**保留 w500**，不降到 400 —— 小字需要一点字重撑住。规则里补一句「≤ 11px 允许 w500」。

**坑 5：段标题降档会让「段」消失。**

我方 `spaceSection 22` / `spaceTight 10` 的间距设计是「段先立起来，段内粘住」。段标题从 w600 降到 w400 之后，靠什么立？靠间距 + 颜色淡。改完必须看 `06-analytics` 和 `17-analytics-light` 两张，确认「最近 6 个月 / 本月 vs 上月 / 这个月每天 / 支出排行 / 逐月对比」五段还是分开的。如果糊了，把 `spaceSection` 从 22 提到 26。

**坑 6：深色改完之后，浅色截图可能显得「脏」。**

深浅两套是独立手写的，但 `surfaceContainerHighest` 在两套里的用法一致。改深色不影响浅色代码，可如果以后有人拿深色截图当参考去调浅色，方向就反了（深色靠亮度差分边界，浅色靠白卡 + hairline + 投影）。这条写进注释。

---

## 六、明确不做的

| 项 | 为什么不做 |
|---|---|
| **换品牌色**（改成 openGym 的绿 `#a3e635`） | `brandBlue` 不只是主色：深色下它是 primary、FAB 底色、转账色来源，`onBrand #0B1220` 的 9.7:1 对比度是按这个浅蓝算的。换绿之后 on-acc 要重算、转账色要重选、60 张截图全重拍。用户要的是「配色感觉」，中性灰（改造 A）已经给了 80% |
| **浅色阶改 `#f2f2f7`** | 差 3 阶，代价是 5 处断言 + 14 张截图。不做 |
| **负字距照搬到中文** | 汉字是方块，密排会糊。只在**大数字**（≥24px 的金额）上用 `-0.4 ~ -0.6`，正文与小标签保持 0 或正值 |
| **首页流水行 40 圆饼缩到 30** | 它是分类身份色，缩了颜色面积不够，一屏流水扫不起来 |
| **动效时长改 140/220** | 我方 120/200 已经在同一档，差 20ms 用户感知不到，改了要重跑全部动效测试 |
| **页面转场换成 iOS 的滑动** | `FadeForwardsPageTransitionsBuilder` 是 V8 特意选的（纯位移 + 淡入，中文小字在动画中不虚焦）。换成滑动会让 320 屏上的长页面出现横向抖动 |

---

## 七、待定三件

1. **做几批**：A 单独做（10 行，收益最大）？还是 A+B+C 一起（观感三根主梁，162 行）？还是 A~F 全做（242 行，60 张截图全重拍）？**建议 A+B+C**，D/E/F 下一轮。
2. **圆角走 14 还是 16**：14 是 openGym 原值，抄得准；16 是折中，改动小一点。**建议 14**，理由是用户要的就是那个感觉。
3. **段标题降到 w400 还是 w500**：w400 完全对齐 openGym，但中文小字在深色底上可能偏虚；w500 是折中。**建议先 w400，看 `06-analytics` 截图，糊了回 w500**。

---

## 八、验收标准

改完这六组之后，用同一份验收清单过一遍：

1. `dart format --set-exit-if-changed lib test tools` → 0 changed
2. `flutter analyze lib test tools` → 0 error 0 warning
3. `flutter test` → 全绿（1,082 + 2 个守门用例）
4. `bash tools/shots.sh` → 60 张，逐张目检深色 01 / 06 / 12 / 44 与浅色 15 / 17 / 21
5. 真机装包，手指按一遍：提交按钮（底色变没变）、流水行（缩没缩）、抽屉行（图标小了行高降了没）、日期头（还是一条灰条吗）
6. 对比度脚本：深色五级 × onSurface / onSurfaceVariant / brandBlue 全部 ≥ 4.5:1（大字 ≥ 3:1）

---

文档结束。代码未动一行 —— 等点名做哪几批。