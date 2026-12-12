# UI 打磨报告 V17 —— 卡片自己的颜色，和一眼能读完的对比

> 版本 `0.2.5+20` ｜ `lib` 163 文件 43,965 行 ｜ `test` 114 文件 27,745 行 ｜ 1164 用例全绿 ｜ 74 张截图
>
> V16 结尾列的「还没做的」第一条是「项目卡、预算卡仍是统一灰卡」，第二条是「复盘页没有一卡切三格的栅格」。
> 这一批把这两条做掉了，顺带把首页那个 52 像素的小环换成能读的数字。

## 一、结论

| # | 做了什么 | 感知强度 | 新用例 |
|---|---|---|---|
| 1 | 复盘页「本月 vs 上月」从三条横排改成一张卡内 0.5px 竖线切三格 | 高 | 0（改既有断言 0 处） |
| 2 | 项目卡加项目身份色：左上角首字头像 + 左上→右下渐隐洗底 | 中 | 0 |
| 3 | 首页预算块从 52 像素环形换成 22 号百分比 + 通宽进度条 | 高 | 0 |

本批只改布局与配色，不加新用例：三条都在既有测试的断言覆盖内（`analytics-compare-expense`、
`project-progress-p-stall`、`budget-ring-percent` 等 key 一个没动）。测试总数仍是 **1164**。

## 二、复盘页对比区：从三行到三格

`lib/features/analytics/presentation/screens/analytics_screen.dart`

原来是三行横排：左边 44 宽的标签、中间金额、右边「上月 ￥X」和涨跌幅。一屏里三行同构，
读起来像表格，眼睛必须横着扫三次。openGym 的 Stats 把三个指标塞进一张卡、用竖线切开，
每格自成一个小节 —— 竖着读，每格读完就是一个完整结论。

改法：

- `_CompareRow` 整体重命名成 `_CompareCell`，内部从「一行 Row」改成「竖着四层 Column」：
  标签 → 金额 → 涨跌幅 → 上月金额。
- 金额字号从 `titleSmall` 升到 `titleMedium`。三格并排后每格只有约 90 宽，字不放大压不住格子。
- 涨跌幅图标缩到 11、文字 11 号并开 `tabularFigures`，三格的百分号才能上下对齐。
- 去掉了「上月 」两个字的前缀，只留数字 —— 竖排里那一格的位置已经说明了它是上月。
- 分隔用 `_CompareGap`：`width: 0.5` + `margin: horizontal 10` + `outlineVariant α0.4`。
  **0.5 竖线只做分隔，不能把三格推成三张独立的卡** —— 一旦每格自带圆角和底色，
  这张卡就变成了三个小组件，横向比较的意图就没了。
- 外层 `IntrinsicHeight` + `Row(crossAxisAlignment: stretch)`：三格必须等高，
  否则「结余」格没有涨跌幅那一行时，底边会短一截，竖线也跟着断。

四个 key 全部保留：`analytics-compare-card` / `-income` / `-expense` / `-net`。
`analytics_screen_test.dart` 里 `analytics-compare-expense` 的 `'￥150.00'` 与 `'+50.0%'` / `'-50.0%'`
断言一条没改，直接通过。

## 三、项目卡的身份色

`lib/features/projects/presentation/widgets/project_card.dart`

项目看板上并排五张卡，之前五张长得一模一样 —— 全靠标题那一行区分。openGym 每张卡片有自己的
插画和配色，眼睛先认颜色再读字。我们没有插画资源，于是用**项目 id 算一个稳定的色相**：

- `_identityOf(context, id)`：手写 FNV-1a 哈希（`0x811c9dc5` / `0x01000193`）取 `hash % 360` 当色相，
  再 `HSLColor.fromAHSL(1, hue, isDark ? 0.46 : 0.48, isDark ? 0.64 : 0.38)`。
- **不用项目名做哈希**：名字可以改，改完颜色就变，卡片的身份感反而碎掉。
- **不用 `String.hashCode`**：Dart 不保证它跨版本稳定，升级 SDK 后全站项目卡一起变色。
- 渐变只在左上角：`colors: [identity α0.10/0.07, identity α0]`，`stops: [0, 0.85]`。
  洗底太满会盖住进度条的状态色。
- 左上角 28×28 首字头像：`identity α0.18` 底 + `identity` 字，取 `trimmed.characters.first`，空名兜底「项」。

**身份色只回答「这张卡和上一张不是同一个项目」**。赚没赚、回没回本，仍旧由进度条与「进行中 / 已回本」
胶囊说。两套信息共用一套颜色的话，一张已回本的项目卡就会整张变绿，看上去像报错。

`project_card_test.dart` 的 93 条断言全过：`project-progress-p-stall` 的 0.3 / 0.0 / 1.0、
`'回本进度 30.0%'`、`'ROI 40.0%（已回本）'` 都没动。

## 四、预算块：从 52 小环到大数字 + 通宽条

`lib/features/budget/presentation/widgets/budget_ring.dart`（整文件重写）

原来是一个 52×52 的环，环心写百分比，右边两行小字。问题不在于好不好看，在于**它读不出量级**：
4% 和 94% 在 52 像素里都是一段弧，用户得先看清百分比数字才知道自己花到哪了。

新结构：

- 第一行：22 号 w800 百分比（`budget-ring-percent`）+ 「本月预算 / 本月超支」+ 右侧「剩 ￥X」（`budget-ring-remaining`）。
- 第二行：`LedgerProgressBar(height: thick)` 通宽横条（`budget-ring-bar`），颜色跟随健康度三档。
- 第三行：「日均 ￥X · N 天」（`budget-ring-daily`）右对齐挂在金额下面。
- 整块 `TweenAnimationBuilder` 还是 `AppTheme.motionBase` + `motionCurve`，从 0 长到实际值。

顺带把 `summary_card.dart` 外面那层 `Align(alignment: centerLeft)` 拆了 —— 横条要占满卡宽，
`Align` 会把它缩回内容宽度。

`_toneOf` 三档没动：超支 `scheme.error` / 预警 `#E0A030` / 其余 `scheme.primary`。
`_UnsetChip`（`budget-ring-unset`，虚线小胶囊「设个预算」）原样保留。

`test/features/budget` 48 条全过，包括 `'20%'` / `'85%'` / `'100%'` / `'本月超支'` / 剩余金额 `startsWith('+')`。

## 五、验证

```
$ dart format lib test tools
Formatted 278 files (0 changed) in 0.44 seconds.

$ flutter analyze lib test tools
454 issues found. (ran 1.4s)          # 0 error / 0 warning

$ flutter test
00:37 +1164: All tests passed!

$ bash tools/shots.sh
74 张（无新增，06 / 10 / 41 三张内容变了）
```

454 条 info 的构成：303 `prefer_interpolation_to_compose_strings` + 147 `deprecated_member_use` + 2 + 2。
比 V16 的 452 多 2 条，都是 `budget_ring.dart` 里 `'剩 ' + Money.formatCents(...)` 这种拼接 ——
和日志、设置行里的既有写法一致，机械改成插值反而更难读，故意留着。

## 六、改了哪几张截图

没有新增编号，三张既有图内容变了：

| 文件 | 变了什么 |
|---|---|
| `06-analytics` | 对比卡从三行变三格，竖线极淡；每格「标签 → 金额 → 百分比 → 上月金额」四层 |
| `10-project-hub` | 两张项目卡左上角各有首字头像与极淡洗底（「摆」褐、「早」紫），一眼分得开 |
| `41-dashboard-budget-ring` | 52 小环换成 `4%` 大号橙字 + 右侧「剩 3824.50」+ 通宽细条 |

`01-dashboard` 也跟着变了：摘要卡底部的预算块现在通宽，与上方收支数字左对齐，卡片高度略增。

## 七、本批踩坑

1. **三格必须 `IntrinsicHeight` + `stretch`**。少了这两样，「结余」格没有涨跌幅行时底边短一截，
   0.5 竖线会跟着断在半空。
2. **`_CompareCell` 里 `previous` 那段要用 `Flexible`**。三格里宽度只有约 90，
   `'上月 ￥12,345.00'` 这种长度会直接溢出，红条纹。
3. **金额字号必须跟着列宽走**。三行改三格时若沿用 `titleSmall`，每格第一眼只看到小字，
   不如原来三行时醒目 —— 布局变窄了，字号要反向放大才维持同样的视觉重量。
4. **`Align` 会把 `BudgetRing` 缩回内容宽度**。横条要通宽就必须拆掉外层 `Align`，
   否则条只有半个卡宽。
5. **项目身份色不能拿名字哈希**。名字可改，改完颜色跟着变；也不能用 `String.hashCode`，
   它不保证跨 SDK 版本稳定。FNV-1a 手写六行，跨版本稳定。

## 八、还没做的

- 没有真正的插画资源，身份色与头像仍是代码画的。要真插画得上图片资源，会明显增加包体。
- 卡片入场仍是 `EntryFade` 单独淡入，没有 openGym 那种整页卡片依次位移的编排。
- 复盘页另外两段（月度热力图、逐月对比）仍是各自的卡片，没有统一成同一套栅格语言。
- 设置页的行右侧值、流水页的月份切换，已经是 V14 的形态，本批没动。
