# UI 精修批 V6 —— 双模式表面、排版主次、动效克制

> 基线：`0.2.2+11`。批前 819 个用例全绿、`flutter analyze` 308 条 info（0 error 0 warning）、
> `dart format --set-exit-if-changed` 0 changed、40 张 golden 截图。批后四项指标不变，
> 规模 `lib` 118 文件 30,980 行 / `test` 71 文件 20,207 行 / 819 用例。
>
> 本批**不含**安全锁或生物识别，未改数据层、金额表示（仍严格 int 分）、事务边界、
> 记账页键盘浮层、`BatchBalancePreview`、`MoneyText`、摘要卡主次分层、`EntryFade`、
> `AppPageRoute`、空态策略、`Dismissible` 返回 false、`_handleNoteTap` 下一帧补焦点。

## 一、总览

| # | 项 | 类型 | 主要文件 |
| --- | --- | --- | --- |
| ①-1 | 键盘按键浅色不再硬编码，改读色阶表 | 色彩一致性 | `lib/app/config/app_theme.dart` |
| ①-2 | 高亮渐变按亮度分两套（浅色另配一层） | 色彩一致性 | `app_theme.dart`、`profile_drawer.dart` |
| ①-3 | 新增 `hairlineBorder` / `insetDecoration` / `raisedFill` 三个表面助手 | 收敛 | `app_theme.dart` |
| ①-4 | 面板圆角默认 18 → 24，描边统一走 hairline | 收敛 | `app_theme.dart` |
| ①-5 | 深色「不该有边」的 9 处手写 border 清理 | 双模式 | `template_strip` / `snapshot_screen` / `recurring_plan_screen` / `edit_account_dialog` / `account_selector` / `project_chip_selector` / `trend_chart` / `month_heatmap` / `category_manage_screen` |
| ①-6 | raised 面板/弹层内胶囊取错 token 导致深色下不可见（11 处 + 日期面板 3 处 + 类型条） | 缺陷 | `transaction_filter_sheet` / `recurring_plan_editor` / `quick_pick_bar` / `icon_picker_sheet` / `category_manage_screen` / `add_transaction_screen` |
| ②-1 | 空态图标收成一档 `iconEmpty = 28` | 排版 | `app_theme.dart`、`empty_state_widget.dart` |
| ②-2 | 段间/段内留白分档（22 / 10），复盘页四处 18 改档 | 排版 | `app_theme.dart`、`analytics_screen.dart` |
| ②-3 | 段标题从「最弱的一行」提到 `labelMedium w600` | 排版 | `analytics_screen.dart` |
| ②-4 | 记账页类型条左边距 14 → 16、日期胶囊圆角 10 → 12、图标走档位 | 边距 | `add_transaction_screen.dart` |
| ②-5 | 流水行副标题「日期 · 账户 · 备注」优先级写进代码，备注空白压缩 | 排版 | `transaction_tile.dart` |
| ②-6 | 三档分段控件未选中态与卡片同语义 | 控件统一 | `segmented_field.dart` |
| ②-7 | 键盘运算符键去掉紫灰底，与退格同槽色 | 控件统一 | `custom_keypad.dart` |
| ③-1 | 键盘按键 90ms 改档位、圆角走 `radiusField` | 动效 | `custom_keypad.dart` |
| ③-2 | 六处硬编码 140ms 改 `motionFast` | 动效 | `category_manage_screen` / `category_selector` / `icon_picker_sheet` / `project_chip_selector` / `account_selector` |
| ③-3 | 日柱图入场 420ms 走档位 + 减少动效归零，`initState` 迁到 `didChangeDependencies` | 动效 | `project_daily_chart.dart` |
| ③-4 | 热力图选中边去掉 `width: 1.5`（宽度参与布局会让格子缩一下） | 动效 | `month_heatmap.dart` |

## 二、逐项

### ①-1 键盘按键浅色读色阶表

`keypadKeyColor` / `keypadPressedColor` 的浅色分支原本是两行硬编码：
`Color(0xFFF1F3F7)` 与 `Color(0xFFE2E6EE)`。色阶表里对应的是 `#F1F3F8` 与 `#E7EAF2`，
差 1~2 阶 —— 单看按键看不出来，但键盘浮在页面内嵌槽上时两块灰对不齐，能看出是两套调色。
改成 `_lightRaised` / `_lightPressed` 之后，键盘和卡片、胶囊读的是同一张表。

### ①-2 高亮渐变分亮度

`highlightGradient` 是给深色用的（`0x33A8C7FA` → `0x1FC6B7F5`）。同一个 0x33 挪到白底上
只剩一层脏灰，抽屉头部那块「我的账本」在浅色下会像蒙了层雾。新增
`_lightHighlightGradient`（`0x1F2F6BFF` → `0x12C6B7F5`，透明度各降一档）与入口
`highlightGradientFor(Brightness)`，`profile_drawer.dart:184` 改用它。

### ①-3 三个表面助手

这一批真正省事的地方是这三个函数。它们的语义边界写在 doc 注释里：

- `insetFill(scheme, {darkAlpha = 0.55})` —— 「槽压在**页面底**上」。深色取
  `surfaceContainerHighest` 带 alpha，浅色取 `surfaceContainerHigh`。
- `hairlineBorder(scheme, {alpha = 0.6})` —— **深色返回 `BorderSide.none`**。深色的分层靠色阶，
  任何 1px 灰边画在 `#0F1115` 上都会被读成表格线。
- `insetDecoration(scheme, {radius, darkAlpha, color})` —— 上面两者的组合，一次给全
  `color + borderRadius + border`。
- `raisedFill(scheme)` —— 专治「槽压在**弹层/对话框**上」，见 ①-6。

### ①-4 面板圆角与描边收敛

`panelDecoration` 的默认 `radius` 是 18，而主题里卡片的形状是 `radiusCard = 24`：同一屏上
摘要卡 24、对比卡 18，圆角对不齐，肉眼说不出哪里怪但能感觉到。默认值改成 `radiusCard`，
需要小圆角的地方（项目卡 16、账户行 14）本来就显式传了参数，不受影响。
内部 `border: isDark ? null : Border.all(...)` 换成 `Border.fromBorderSide(hairlineBorder(...))`
—— 语义等价，但以后所有描边只有一个来源。

### ①-5 深色无边清理（9 处）

这些地方原本各自写 `Border.all(outlineVariant.withValues(alpha: ...))`，深色下会画出边：

| 文件 | 位置 | 改法 |
| --- | --- | --- |
| `template_strip.dart` | 模板胶囊 | `Border.fromBorderSide(hairlineBorder(α0.5))` |
| `template_strip.dart` | `_GhostChip` | 同上（α0.7） |
| `snapshot_screen.dart` | 快照卡 | `hairlineBorder()` |
| `recurring_plan_screen.dart` | 计划卡 | 到期红边保留，普通分支走 hairline |
| `edit_account_dialog.dart` | 图标格 / 账户性质 | 选中 primary，未选中 `insetFill + hairline` |
| `account_selector.dart` | 账户胶囊 | 同上 |
| `project_chip_selector.dart` | 项目胶囊 | 同上 |
| `trend_chart.dart` | 点选气泡 | `insetDecoration(radius: 10, darkAlpha: 1)` |
| `month_heatmap.dart` | 选中格 | 常驻 `Border.all`，透明/主色切换 |
| `category_manage_screen.dart` | 归档角标 | `insetDecoration(radius: 999, darkAlpha: 1)` |

`_GhostChip`（「存为模板」）在深色下确实完全没有轮廓了 —— 这是**刻意留的**：它是次要入口，
深色下无框留白反而更轻，加上框会让它和旁边的模板胶囊抢注意力。

### ①-6 raised 面板内胶囊不可见（本批唯一的真缺陷）

**症状**：截图 29 / 30 / 31 / 36 里，未选中的胶囊（支出/收入/转账、本月/上月/自定义、
每周/每月、日期格 1-31）在深色下**完全没有底色**，只剩文字漂在面板上。

**根因**：深色 `ColorScheme` 里 `surfaceContainerHigh` 和 `surfaceContainer` 都映射到
`_darkRaised #23262F`，而弹层与对话框的底恰好也是 `surfaceRaised`（同一个值）。于是
「面板底 + 面板里的槽」是同一块颜色，槽等于没画。浅色下 `surfaceContainerHigh #F1F3F8`
压在 `#F1F3F8` 面板上也一样 —— 只是浅色下还有 hairline 边兜着，问题被掩盖了。

**改法**：新增 `raisedFill(scheme) => scheme.surfaceContainerHighest`。两种模式都取同一个
token：浅色 `#E7EAF2` 压在 `#F1F3F8` 上暗一档，深色 `#2E323C` 压在 `#23262F` 上亮一档 ——
方向相反，但都是「比所在面板再离开一档」。这是全项目唯一一处两模式共用同一个槽色 token 的地方。

切过去的 11 处：筛选面板的自定义区间行与 chip 未选中态、周期编辑器类型三档与频率胶囊、
快捷选择面板图标圆底、图标选择器未选中格、分类编辑对话框图标块、记账页备注联想胶囊、
日期选择弹层的 31 个格子。

另外两处**不是**切 raisedFill，而是把父容器本身的档位摆正：

- 日期选择弹层底：`surfaceContainerHigh` → `surfaceRaised`（和筛选面板同一档，也才有地方让
  下面的格子再离开一阶）。
- 记账页类型条未选中档：`insetFill(darkAlpha: 0.42)` → `surfaceRaised`。它和键盘按键是同一类
  「页面上可按的东西」，早先算出来 `#1A1D22` 压在 `#0F1115` 上只差 11 阶，三档类型条看起来
  只剩中间那档是按钮。

**反向的一个**：记账页顶部「账户 ▾」胶囊（`QuickPickPill`）先按 raisedFill 改过，又改回
`insetFill` —— 它长在页面底上，不是面板里，判断标准是「父容器是什么」，不是「它长得像什么」。

### ②-1 空态图标收成一档

`EmptyStateWidget` 里原本是 `size: compact ? 26 : 34`。76 的圆底里放 24 会显得空，放 34 会顶到
圆边；28 是这块圆底的视觉重心。问题不在数字，在于「空态图标多大」这件事有两份答案。收成
`AppTheme.iconEmpty = 28` 之后两种密度都读它。

### ②-2 段间距分档

复盘页原本每段之间一律 18、段标题到内容只有 8。十八和八差得不够，眼睛会把标题读成上一段的
尾巴。新增 `spaceSection = 22`（段间）与 `spaceTight = 10`（段内标题到内容），四处
`SizedBox(height: 18)` 改档。

> 踩坑：这四处是**完全相同的单行字符串**，`ops_replace(replace_all: true)` 返回 `null` 没生效。
> 必须带上下文（把下一行 `const _SectionTitle('...')` 一起写进 pattern）逐个替换。

### ②-3 段标题提到 `labelMedium w600`

`_SectionTitle` 原来是 `labelSmall + onSurfaceVariant`，是全页字号最小、颜色最淡的一行 ——
标题比正文还弱，读起来像正文上方的注释。改成 `labelMedium + w600`，`padding` 从
`fromLTRB(2, 4, 2, 8)` 改为 `fromLTRB(2, 6, 2, spaceTight)`。

### ②-4 记账页边距与圆角

`_TypeBar` 的 `Padding` 是 `fromLTRB(14, 10, 14, 2)`，而键盘、提交条、段落标签都是 16。
差 2px 一眼看不出，但三档类型按钮与下面的金额条会差半个像素的左边线。日期胶囊的圆角从 10 提到
12 与类型条对齐，`expand_more` 图标从写死 15 改 `iconXs`，类型图标 17 改 `iconSm`。

### ②-5 流水行副标题的优先级

副标题是「日期 · 账户 · 备注」，只有一行、整行 ellipsis。**丢的永远是最右边** —— 也就是备注。
这是刻意的，注释写进了代码：日期回答「什么时候」，账户回答「从哪个口袋出的」，备注只是补充；
备注写满 40 字把账户名挤没了，等于让人对不上账。另外把备注里的连续空白压成单空格
（`replaceAll(RegExp(r'\s+'), ' ')`），否则用户粘进来的多行备注会把「日期 · 账户」整段挤出去。

### ②-6 分段控件语义反转

`segmented_field` 的未选中态原本是 `surfaceContainerHighest α0.35` + `outlineVariant α0.5` 边。
改成 `insetFill(darkAlpha: 0.35)` + `hairlineBorder(α0.5)` —— 语义从「一块亮面」变成「一个槽」，
深色下不再有边。

### ②-7 键盘运算符键

运算符键读 `secondaryContainer`：深色 `#3A3357`、浅色 `#E6DEFF`。一块紫灰键夹在灰键盘中间，
像从别的应用截过来的。运算符和退格都是次要动作，改成同一个槽色，只靠字色分档。

### ③-1 ~ ③-3 动效改档位

| 位置 | 原值 | 改法 |
| --- | --- | --- |
| `custom_keypad` 按键缩放 | 写死 90ms | `motionDuration(context, AppTheme.motionFast)` |
| `category_manage_screen` / `category_selector` ×2 / `icon_picker_sheet` / `project_chip_selector` / `account_selector` | 写死 140ms | 同上 |
| `project_daily_chart` 柱子入场 | 写死 420ms | `reduceMotion(context) ? Duration.zero : AppTheme.motionChart` |

90ms 那处的实际后果比数字难看：它不在任何一档上，比页面其它按压反馈快 30ms；而且写死的值
不读 `disableAnimations`，用户开了「减少动效」按键照旧缩放。

柱子入场那处有个坑：`reduceMotion` 读 `MediaQuery`，`initState` 里拿不到。把建
`AnimationController` 与 `forward()` 从 `initState` 迁到 `didChangeDependencies`，用
`bool _started` 保证只跑一次。

### ③-4 热力图选中边

选中态原本 `width: 1.5`、未选中 `: null`。边框宽度参与布局，0 → 1.5 的补间会让格子缩一下，
选中时整块热力图会轻微抖。改成常驻 `Border.all(width: 1)`，只在 `transparent` 与主色之间切颜色。

## 三、测试增量

本批**没有新增用例**，也没有修改既有断言 —— 819 例原样全绿。理由：改动全部落在
`AppTheme` 的取值与 `decoration` 的写法上，没有改变任何可观察的行为、key、文案或布局顺序。
唯一可能破测试的是 `panelDecoration` 默认圆角从 18 变 24，实测无断言依赖它。

## 四、四件套

```
$ dart format --set-exit-if-changed lib test tools
Formatted 190 files (0 changed) in 0.37 seconds.

$ flutter analyze lib test tools
308 issues found. (ran 1.6s)
# grep -cE '^\s+(error|warning)' → 0

$ flutter test
00:23 +819: All tests passed!

$ bash tools/shots.sh
== PNG 张数: 40
```

308 条 info 的构成未变：190 `prefer_interpolation_to_compose_strings` / 111
`deprecated_member_use` / 3 `prefer_const_constructors` / 2 `depend_on_referenced_packages` /
2 `unnecessary_import`。

## 五、截图验证

40 张全部重拍，逐张过目。本批重点看四张：

- **03 / 16 记一笔**：三档类型条现在都有可见底（深色 `#23262F` 压在 `#0F1115` 上、浅色
  `#F1F3F8` 压在白底上），支出档主色边 + 淡底，日期胶囊与类型条同一档、同一圆角、同一行。
- **30 新建周期账单**：收入 / 转账两档与每周 / 每月胶囊现在都有 `#2E323C` 底，与对话框
  `#23262F` 分层清楚；改之前这一排胶囊像四个飘着的词。
- **31 日期选择弹层**：31 个格子全部有底，选中的 29 有主色边；改之前格子读 `scheme.surface`
  （深色就是页面底 `#0F1115`），31 个格子在弹层上像 31 个洞。
- **36 筛选面板四组展开**：四组胶囊全部可见，金额区间两个输入框没被压窄，底部按钮没被挤出。

其余抽查：06 / 17 复盘页段标题明显立起来了、段间距 22 生效、浅色趋势容器有 hairline、深色无边；
02 抽屉头部渐变在深色下是淡蓝紫、不再是脏灰；12 快照空态图标 28 在 76 圆底里居中；
34 / 34b 账本设置深浅两版分层都对。

## 六、没动的地方

- 记账页金额栏置顶骨架、`BatchBalancePreview` 同符号预演、`MoneyText` 滚动、摘要卡主次分层、
  `EntryFade`、`AppPageRoute`、空态策略、`Dismissible` 返回 false、`_handleNoteTap` 下一帧补焦点
  —— 均为「保留不拆改」清单内。
- 数据层、金额表示（仍严格 int 分）、事务边界、快照回滚路径：一行未改。
- 111 条 `deprecated_member_use` 仍保留旧 `material.dart` 导入，等生态跟上再迁。
- `17-analytics-light` 热力图整块空白：截图用例只切了浅色主题、没种当日数据，是数据形状不是坏图。

## 七、遗留

- 版本号与 APK 未动，仍是 `0.2.2+11`。
- `_GhostChip` 深色无轮廓是有意为之，若后续觉得「存为模板」入口太隐身，再单独给它一个槽色底。
- `lib/features/transactions/presentation/widgets/transaction_filter_sheet.dart` 与
  `recurring_plan_editor.dart` 里仍有零散的手写 `BoxDecoration`，本批只收了出现两次以上的模式，
  单点特例没有为统一而统一。