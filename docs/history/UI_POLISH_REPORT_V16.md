# UI 打磨报告 V16 —— 首页节奏三卡与二级页顶栏统一

> 版本 `0.2.4+18` ｜ `lib` 163 文件 43,942 行 ｜ `test` 114 文件 27,745 行 ｜ 1164 用例全绿 ｜ 74 张截图
>
> 上一批 V15 换掉了强调色、加了底部胶囊 tab bar 与 34 号页头，用户看完的反馈是「还是看不出变化」。
> 这一批不再动 token，只搬 openGym 的**结构**：卡片自己说话、数字自己带比喻、每一页都有页头。

## 一、结论

| # | 做了什么 | 感知强度 | 新用例 |
|---|---|---|---|
| 1 | 首页「本周」横条卡：七个格子 + 今天实心圆 + 记过的日子点圆点 | 高 | 2 |
| 2 | 首页「这个月」日历热条：按当天支出深浅染色，今天之外也读得出哪天忙 | 高 | 2 |
| 3 | 首页「连续记账」卡：34 号大数字 + 五个里程碑方块（已达成的实心、未达成的虚线） | 高 | 2 |
| 4 | 概览卡加一行斜体消费比喻：「本月支出大约 7杯咖啡」 | 中 | 6 |
| 5 | 18 个二级页顶栏统一成 34 号大标题 + 13 号副标题（`LedgerAppBar`） | 高 | 0（改既有测试 1 处） |
| 6 | 空态按钮从紫底换成强调色淡底 | 低 | 0 |

本批新增 27 条用例（13 纯函数 + 6 比喻 + 8 组件），测试总数 1137 → **1164**。

## 二、为什么先做这三张卡

首页原来只有一块汇总卡 + 一列流水。汇总卡讲的是「钱」，流水讲的是「每一笔」，
中间缺一层**「我在坚持吗」**。openGym 的首页能让人每天打开，靠的不是统计更准，
而是三张卡各回答一个问题：

| 卡 | 回答的问题 | 我们的对应物 |
|---|---|---|
| 本周横条 | 这周我动了吗 | 七个格子，记过的日子底下有点 |
| 连续打卡 | 我坚持多久了 | 34 号大数字 + 五个里程碑 |
| 本月挑战 | 这个月还剩多少 | 日历热条 + 单日最高 |

记账没有「训练」这个动作，但「今天记了吗」是完全同构的。所以这三张卡不是抄外观，
是抄**提问方式**。

## 三、三张卡各自的取舍

### 3.1 本周横条（`lib/features/dashboard/presentation/widgets/week_strip_card.dart`）

- 只往回看四周（`_minOffset = -4`）：往前翻是空的，给无限翻页只会让人以为数据丢了。
- 数据复用 `dashboardStreakProvider` 的 `daysWithEntries`，不另查一次库 —— 同一屏三张卡查三次账本，冷启动会明显卡一下。
- 七格必须**等高**：字母 10、日期圆 28、圆点 4 都占位（未记的日子画透明圆点）。少了任何一处，七格上下跳半行，一眼就歪。
- 今天用实心 `scheme.primary` 圆 + 纯黑字。白字压橙只有 2.1:1，读不出来。

### 3.2 月热条（`month_heat_card.dart`）

- 加载中直接 `SizedBox.shrink()`，不画灰格子。灰格子读起来像「整月一笔没记」，比空着更误导。
- 四档浓淡（ratio ≥ 0.66 / ≥ 0.33 / > 0 / 0）对应 α 1.0 / 0.62 / 0.3 / 0。
- 深色格（α ≥ 0.62）里数字换纯黑，浅格保持 `onSurface`。
- 1 号前的空位按当月首日星期补 `leading` 个占位格，否则整月错位一格。

### 3.3 连续记账（`streak_card.dart`）

- 0 天时整张卡不出现。0 不是激励，是判决。
- 连续天数从「今天记了就含今天，今天没记从昨天起算」算 —— 否则每天零点连续天数归零一次，用户永远看不到真实数字。
- 五个里程碑 3 / 7 / 14 / 30 / 60，已达成的用 `Icons.local_fire_department_rounded` 实心 + 强调色 16% 底，未达成的用 `_DashedBorderPainter` 画虚线框 + 空心火苗。

## 四、消费比喻（`lib/features/dashboard/domain/spending_metaphor.dart`）

openGym 写「About 2× a blue whale.」，把 315,250 kg 变成一句能记住的话。我们照做：

```
本月支出大约 7杯咖啡
```

九档参照物，按金额从小到大取第一个「数量 ≥ 2」的档：

| 单价（分） | 单位 |
|---|---|
| 2500 | 杯咖啡 |
| 3500 | 顿午饭 |
| 6000 | 张电影票 |
| 9900 | 个月的视频会员 |
| 12000 | 次打车 |
| 30000 | 顿火锅 |
| 200000 | 个月的房租 |
| 500000 | 趟短途旅行 |
| 800000 | 台笔记本电脑 |

数量夹在 2 ~ 200 之间；全超上限时用最后一档兜底并允许数量超过 200（一千万的支出写成「12台笔记本电脑」比不写更好）。
金额低于 5000 分（两杯咖啡）时返回 null，卡片不显示这一行 —— 「本月支出大约 1杯咖啡」比没有更奇怪。

## 五、二级页顶栏统一（`lib/shared/widgets/ledger_app_bar.dart`）

V15 只改了首页与四个 tab 页。剩下 18 个二级页还是 Material 的 22 号小标题 + 返回箭头，
点进去就像换了个 App。`LedgerAppBar` 把 34 号标题 + 13 号副标题包成 `PreferredSizeWidget`：

- **`preferredSize` 必须自己加状态栏高度**：`Size.fromHeight(74 + implicitView.padding.top)`。
  Material AppBar 在 Scaffold 里从 y=0 布局、靠 `SafeArea` 让出状态栏，所以高度里必须含状态栏，
  否则真机上标题被状态栏压住。测试环境 `padding.top` 是 0，这个 bug 只有真机看得见。
- 为什么不把 `PageHeader` 塞进 body：二级页 body 多是 ListView，页头当第一项会跟着滚走，
  而这些页的标题是导航锚点（滚到一半还得知道自己在哪一页）。

18 个页面全部替换，标题与副标题逐页手写（副标题写「这页能干什么」，不是重复标题）。
加上复盘页与设置页的非嵌壳形态（它们嵌进 tab 壳时页头由列表首项承担，单页打开时走 `LedgerAppBar`），
全应用一共 20 处页头统一。
仍保留 Material AppBar 的两处：`screen_search_screen.dart` 与 `transaction_search_screen.dart`，
它们的 title 是 `TextField`，不是标题。

## 六、空态按钮改色

`empty_state_widget.dart` 的 `FilledButton.tonalIcon` 原来用 `secondaryContainer`（紫 `#2E2A5E`）。
V15 把强调色换成橙之后，一屏里唯一那颗按钮是紫的，像别的 App 的组件掉进来了。
改成 `primary.withValues(alpha: 0.16)` 底 + `primary` 字：仍然是「比主按钮轻一档」，但读得出属于这套配色。

## 七、验证

```
$ dart format lib test tools
Formatted 278 files (1 changed) in 0.48 seconds.

$ flutter analyze lib test tools
452 issues found. (ran 1.4s)          # 0 error / 0 warning

$ flutter test
00:27 +1164: All tests passed!

$ bash tools/shots.sh
74 张（新增 68 / 69 / 70 三张节奏卡）
```

452 条 info 的构成：301 `prefer_interpolation_to_compose_strings` + 147 `deprecated_member_use` + 2 + 2。
比 V15 的 448 多 4 条，全部来自本批新文件的 `package:flutter/material.dart` 导入。

## 八、新增的 27 条用例

| 文件 | 条数 | 覆盖 |
|---|---|---|
| `test/features/dashboard/dashboard_rhythm_test.dart` | 13 | 日界归一、跨日不合并、连续天数四种断法、满月长度（含 2 月 28 天）、窗口外丢弃、同日多笔收支分开、里程碑边界 |
| `test/features/dashboard/spending_metaphor_test.dart` | 6 | 0 与负数返回 null、数量不足返回 null、换档、超上限兜底、5..500 万全量扫一遍数量非零 |
| `test/features/dashboard/dashboard_rhythm_cards_test.dart` | 8 | 三张卡的空态与有数据态、加载中不画灰格子、里程碑文案「再记 3 天到 7 天」、首页 ListView 里不得嵌 ListView |

## 九、新截图（68 / 69 / 70）

三张卡都在首屏之下，所以用例里必须**先滚再拍**。第一版直接 `shot(home: DashboardScreen())`，
三张图拍出来是同一张首页顶部 —— 图有内容，一张卡都没验到。修法见第十节的第 1 条。

## 十、本批踩坑

1. **截图要滚到卡片，而且要先拖再对齐**。`Scrollable.ensureVisible` 在 ListView 里对未建出来的
   子项无效（element 为空，报「找不到 widget」），必须先用 `dragUntilVisible` 拖出来。
2. **`PathMetric` 在 `dart:ui` 里**，不随 material 导出，画虚线必须显式 `import 'dart:ui' show PathMetric;`。
3. **Dart 字符串插值只吃标识符**：`$streak.toNextMilestone` 会渲染成 `DashboardStreak(...)` 加字面量
   `.toNextMilestone`。要写 `${streak.toNextMilestone}`。
4. **顶栏从 56 涨到 74，首屏可见行变少**。`ledger_settings_screen_test.dart` 里两条按位置断言的用例
   因此变红，改法是给 `pumpScreen` 加 `height` 参数把视口拉高，**不能改成滚动** —— 滚过之后上面的行被回收，位置断言失效。
5. **变量声明顺序**：`metaphorLine` 依赖 `current`，必须写在 `current` 之后，否则 `referenced_before_declaration`。
6. **首页改成整页 ListView 后，流水列表不能再是 ListView**：同向嵌套会抢手势，而且高度无界。改成非滚动 `Column`。
7. **`ConsumerState` 里访问 widget 字段要写 `widget.embedded`**，裸写 `embedded` 报 `undefined_identifier`。

## 十一、还没做的

- 项目卡、预算卡仍是统一灰卡，没有自己的主题色与渐变（openGym 每张卡有自己的插画与配色）。
- 复盘页的三段内容仍是「一块一块往下排」，没有 openGym 那种一张卡内用 0.5px 竖线切三格的栅格。
- 没有真正的插画资源。本批所有视觉都是代码画的（圆点、热条、虚线框、火苗图标）。
- 动画只有 `AnimatedSwitcher` 与 `EntryFade`，没有 openGym 那种卡片入场时的整体位移。