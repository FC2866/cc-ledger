# 动效与流畅度落地报告（V27）

> 上一批 `docs/MOTION_VISUAL_REPORT.md`（V26）铺的是「常驻微光 + 事件光效」。
> 这一批回答的是用户看完 V26 之后提的那句话：
> **「我打开主页能看到金额动态变化然后固定到真实金额……我记了一笔账资产结余慢慢减少到真实数额……
> 扇形图是有动态填满的效果的……还有复盘页面切换月和年的时候画面总是一闪一闪的，切换左上角的年和月也是这样，
> 还有点击柱状图也是这样，卡卡的。」**
>
> V26 做的是「光」，V27 做的是「数与屏」：数字怎么到达、图怎么长出来、换一屏怎么不闪。
> 另外顺手把设置页整成了对标 openGym 的分组卡片版式。

---

## 一、先说结论

五件事，五处根因，全部落在源码里，没有加任何第三方包（依赖清单一个字没动）。

| 用户说的 | 真正的根因 | 改在哪 |
| --- | --- | --- |
| 打开主页金额要动态变化再固定 | `MoneyText.roll` 首挂载直接落终值；且 `TweenAnimationBuilder` 的 `begin` 每帧被覆写，想把起点设成 0 会滚到一半卡住 | 新写 `_RollText`（自持 controller + lerp），加 `rollFromZero` |
| 记一笔后结余慢慢减到真数额 | 同上，这条本来就该走同一条路径 | `summary_card.dart` 的「资产结余」传 `rollFromZero: true` |
| 扇形图要动态填满 | `_DonutPainter` 只画静态弧长，入场只有淡入 + 0.94→1 的放大 | painter 收 `Animation<double>? grow`，每瓣 sweep 同比缩放 |
| 切换要有反馈 | 底栏 tab 只有颜色变化；复盘页三段是 `if` 直接摊开，切换即整段重建 | tab 加 `AnimatedScale`；三段包 `_SegmentBody` / `EntryFade` |
| 复盘页切月/切年/点柱都闪都卡 | 每个区块 `.when(loading: Skeleton…)`，换月时 provider 重算 → 已画好的内容先被换回骨架、再换成新内容 → **闪两次** | 五个 `.when` 全部加 `skipLoadingOnReload: true` |

设置页是第六条：分组标题从品牌橙退回灰、每行 leading 换成 28×28 彩色圆角块。

---

## 二、数字怎么到达（`lib/shared/widgets/money_text.dart`）

### 2.1 为什么不用 `TweenAnimationBuilder`

试过，不行。它在每次 rebuild 时把 `tween.begin` 补成「上一帧已经播到的值」，所以：

- 想「初挂载从 0 滚到真值」只能靠 `IntTween(begin: 0, end: cents)`，可那个 0 只生效一帧，下一帧就被覆写成刚播到的那点数 —— 表现是**滚到一半卡住不动**；
- 数据晚到时（先 `--` 后有钱）也拿不到「从占位到真值」的那一段。

### 2.2 现在的写法

`_RollText`（`money_text.dart:233`）自己拿一条 `AnimationController` + `SingleTickerProviderStateMixin`：

```dart
void _tick() {
  final double t = AppTheme.motionCurve.transform(_controller.value);
  final int next = (_from + (widget.cents - _from) * t).round();
  if (next == _value) return;
  setState(() => _value = next);
}
```

三条路径分工：

- **首挂载**：起点默认等于终值（`_from = cents`、`_value = cents`），所以不滚动。只有 `fromZero && cents != 0` 时，在 `didChangeDependencies` 里把起点改回 0 并 `forward(from: 0)`。
  放在 `didChangeDependencies` 而不是 `initState`：它紧跟 `initState`、并且早于第一帧交出，观众看到的第一帧就是 0，不会先闪一下真值再跳回 0。
- **值变了**：`_from = _value`（从此刻正显示的数接着滚，中途再变一次不会跳回起点），然后 `forward(from: 0)`。
- **静止**：`reduceMotion(context) || !GlassScope.of(context)` 直接落终值，不建帧。数字本身是信息，减弱动效只该让它瞬间到位，不该让它停在旧值上。

### 2.3 `rollFromZero` 只给资产结余开

`summary_card.dart:299` 加参数、`:338` 加字段、`:160` 在「资产结余」这行传 `true`。

**为什么不全线开**：流水列表一屏十几行金额，每行都从 0 数上来就是频闪；而且列表滚动时反复重建，会反复触发。全项目只有首页那一个「资产结余」是用户「打开主页第一眼要找的数」，它值得从 0 长上来。

---

## 三、扇形图怎么长出来（`lib/shared/widgets/donut_chart.dart`）

### 3.1 先推翻 V26 的理由

`donut_chart.dart:82-88` 原注释写着「面积本身就是比例，扫过去的动画会让观众在动画中途读到错误的占比，所以刻意不做扇区扫过」。

这条理由只在**扫完还停在半路**时成立。现在的 sweep 是 420ms 的**单调增长**：

- 结束时精确等于真实比例；
- 中途**每一瓣都乘同一个 progress**，相对占比恒定，观众永远读不到错的占比 —— 他读到的是「这张图正在长出来」，不是「这一瓣占 62%」。

所以注释改写了，代码补上了。

### 3.2 实现

`_grow`（`:121`）和 `_fade` 共用同一条 `_enter`（420ms，`AppTheme.motionChart`）与同一条曲线 `motionCurve`：淡入与弧长本来就该同步落地，两个节拍会让人觉得图在「一边晕开一边长」。

painter 侧（`:290` / `:292` / `:303`）：

```dart
_DonutPainter({... this.grow, ...})
    : super(repaint: Listenable.merge(<Listenable?>[orbit, grow]));
```

`paint` 里：

```dart
final double progress = grow?.value.clamp(0.0, 1.0) ?? 1.0;
if (progress <= 0) return;                     // 还没开始：只剩底环
final double sweep = slice.value / total * 2 * math.pi * progress;
```

`start` 按**缩放后**的 sweep 推进，所以四瓣一起长、相对占比恒定，从正上方顺时针铺开。

### 3.3 一个必须记住的坑

`CustomPaint` 的 painter 是每帧重绘的，但 Widget 层不重建。如果只把 `grow` 当构造参数传进去、不在 `repaint` 里订阅，**动画根本不会动** —— 因为没有任何东西通知 painter 重绘。`super(repaint: Listenable.merge(...))` 才是这条链的开关，V26 的 `orbit` 已经是这么接的，这里照抄。

同理 `shouldRepaint`（`:416`）要比 `grow`。

### 3.4 什么时候重放

`didUpdateWidget` 只在「瓣数变了或总额变了」时 `_enter.forward(from: 0)` —— 也就是说，**换了月、换了支出/收入，环会重新长一遍；点某一瓣只是高亮，不会重长**。点一下就让整张图重播是没有意义的抖动。

---

## 四、复盘页为什么闪，怎么修（`analytics_screen.dart`）

### 4.1 根因：`.when` 的 loading 分支把旧内容扔了

五个区块全是这个写法：

```dart
trend.when(
  loading: () => const SkeletonChart(height: 180),
  error: ...,
  data: ...,
)
```

换月 → `analyticsMonthProvider` 变 → 五个下游 provider 全部重新算 → 每个 `AsyncValue` 先变成 `AsyncLoading` → **已经画好的内容被换回骨架** → 算完再换成新内容。用户看到的就是「闪两次」。

### 4.2 一个参数修掉

`skipLoadingOnReload: true`（`:254` / `:320` / `:344` / `:360` / `:386`）。

Riverpod 2 的 `AsyncLoading` 在重算时会 `copyWithPrevious` 保留 `valueOrNull` 并置 `isReloading = true`；这个参数让 `.when` 在有旧值时走 `data` 而不是 `loading`。于是换月期间画面**继续画旧数据**，算完直接换新值 —— 中间不再插一段骨架。

首帧真的没数据时（刚进页面）仍然落骨架，那条路径没变。

### 4.3 分段切换的反馈

三块内容原本是 `if (segment == AnalyticsSegment.overview) ...<Widget>[` 直接摊在 ListView 里：切换 = 旧列表项消失、新列表项出现，中间没有任何过渡。

现在三段各包 `_SegmentBody(segmentKey: 'overview'|'detail'|'ranking', children: [...])`（`:473-490`）：

```dart
EntryFade(
  key: ValueKey<String>('analytics-segment-body-' + segmentKey),
  index: 0,
  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
)
```

key 变 → 旧的 EntryFade 销毁、新的从 index 0 起播 = 一次 200ms 的淡入上浮。这也是全项目其它列表项用的同一套节奏。

**为什么不留旧内容做交叉淡出**：三段高度差得远（概览一屏半、排行半屏），交叉淡出会让 ListView 在两份高度之间反复算滚动位置，比闪还难看。单向淡入 + 立刻回顶部已经够表达「换了一屏」。

### 4.4 回顶部从 `jumpTo` 换成 `animateTo`

`:197` 原来是 `controller.jumpTo(0)` —— 瞬时跳，肉眼读成「页面抽了一下」。现在是：

```dart
controller.animateTo(0, duration: AppTheme.motionBase, curve: AppTheme.motionCurve);
```

200ms 的滚动本身就是「换了一屏」的第二个信号。

### 4.5 点柱状图为什么不卡了

点柱 → `setMonth` → 上面 4.1 那条链。柱子本身的高亮是 `TrendChart` 内部的选中态，不重启生长动画（`didUpdateWidget` 只在**点数变化**时 `forward(from: 0)`）。真正让人「卡」的是另外四个区块同时落骨架 —— 现在它们不落了。

---

## 五、底栏 tab 的按压反馈（`lib/app/home_shell.dart`）

`_tab` 里未选中的图标 + 文字包了一层：

```dart
AnimatedScale(
  scale: still || active ? 1 : 0.94,
  duration: AppTheme.motionFast,
  curve: AppTheme.motionCurve,
  child: Column(...),
)
```

`still = reduceMotion(context)`。0.94 而不是 0.9：底栏图标只有 22pt，缩太多会读成「按坏了」。120ms 是点到即反应的时长，超过 150ms 就会觉得手指在等。

选中药丸（`home-tab-pill-*`）没动，仍然是 `scheme.primary` 的 0.14 / 0.08 透明底 —— 它表达「你在哪」，`AnimatedScale` 表达「你按到了」，两件事。

---

## 六、设置页对标 openGym

参考的是用户给的 5 张 openGym 设置页截图。学到的五条，落进代码的是前两条：

| 参考页上的做法 | 落地 |
| --- | --- |
| 分组是**卡片**，标题在卡片**外面** | `_GroupCard`（`:921`）：`Padding(12,2,12,18) → DecoratedBox(panelDecoration) → ClipRRect → Material(transparency) → Column` |
| 每行左侧 **28×28 圆角方图标块 + 高饱和实色底 + 白图标** | 新写 `_IconTile`（`:970`）：28×28、圆角 8、`Icon(size: 17, Colors.white)` |
| 分组标题 13 号**灰字**，不是品牌色 | `_SectionHeader`（`:1012`）：`onSurfaceVariant` + `fontSize: 13` + `letterSpacing: 0` |
| 右侧控件三态（开关 / 胶囊分段 / 文字 + chevron） | 项目本来就有，不动 |
| 长说明句放卡片下方 | 已有 `subtitle`，不动 |

八个色（`:50-57`）：蓝 `#0A84FF`、绿 `#30A14E`、橙 `#FF9F0A`、紫 `#BF5AF2`、青 `#1FA2B8`、靛 `#5E5CE6`、灰 `#8E8E93`、红 `#FF453A`。

**为什么色块不复用品牌色**：它不表达状态，只负责让人认路。蓝色那几行跟云端有关、红色那行是危险操作 —— 颜色成了索引，而不是强调。

**为什么 `ClipRRect` 放在 `DecoratedBox` 里面**：投影由 `DecoratedBox` 自己画，剪在外面会把浅色那层极轻的阴影一起剪掉，卡片就又贴回页底了。

**为什么里面还要一层 `Material(transparency)`**：`ListTile` 的水波纹画在最近的 Material 祖先上，中间的 `DecoratedBox` 有底色就会把水波纹整个盖住 —— 框架会为此直接抛断言。

---

## 七、四道闸门

```
dart format lib test tools      → 0 changed
flutter analyze                 → 564 issues，0 error 0 warning（全是 info）
flutter test                    → 00:xx +1281: All tests passed!
bash tools/shots.sh             → 73 张 PNG
```

analyze 比 V26 的 563 多 1 条，仍然是 info，来自 `tools/ui_shots/capture_test.dart` 的 `prefer_interpolation_to_compose_strings`。

规模：`lib` 182 个文件 50,680 行；`test` 126 个文件 30,661 行；1281 个用例。

---

## 八、测试怎么守这三件事

### 8.1 滚数：首挂载不许乱跳

`test/shared/widgets/money_text_roll_test.dart` 的第 1 例：

```dart
testWidgets('roll 开时首帧直接落终值，不从 0 数上来', (tester) async {
  await pumpText(tester, 12345, roll: true);
  await tester.pump();
  expect(read(tester), '￥123.45');
});
```

`roll: true` 但**没传 `rollFromZero`** —— 这个默认值就是契约：流水列表里的金额永远不滚。

### 8.2 有限帧

第 5 例断言 `tester.binding.hasScheduledFrame` 为 `false`。这条不是形式主义：只要有一条动画永不收敛，`pumpAndSettle` 就全部挂死，截图脚本也跟着挂。

### 8.3 循环动画的测试写法（沿用 V26）

- 断言「在跑」用 `hasScheduledFrame == true`；
- 断言「停了」用同一个属性 == false；
- `reduceMotion` 下不建 ticker → `hasScheduledFrame` 为 false。

---

## 九、看图结论

- `artifacts/ui_shots/01-dashboard.png`（深色）：概览卡「资产结余」是滚完停住的真值，卡片底比页底亮一档、顶边有白高光；底栏胶囊 + 中央橙 FAB；四个 tab 里「首页」是选中药丸态。
- `artifacts/ui_shots/15-dashboard-light.png`（浅色）：整页是蓝的 —— 头像圈、筛选胶囊、分段控件、「记一笔」按钮同一支 `#1D4ED8`；环形图四瓣 + 中央合计；FAB 是蓝的。
- `artifacts/ui_shots/06-analytics.png`：顶部「月|年」胶囊（选中的「月」是实心橙）、`‹ 2026 年 12 月 ›`、日历图标、下箭头；下面「总览 / 明细 / 排行」三段；趋势图柱顶那颗光点是 V26 的 V-8，被截图抓到了正中间那一瞬。
- `artifacts/ui_shots/05-transaction-list.png`：「今天」那一组首行左侧橙色短竖条、日期字更白更粗；行首是分类色圆形头像。
- `artifacts/ui_shots/07-settings.png` / `18-settings-light.png`：六张卡、行首 28×28 彩色圆角块、分组标题灰 13 号。

---

## 十、明确没做的

| 项 | 为什么 |
| --- | --- |
| 扇区「绕着画」的螺旋入场 | 同比缩放已经是「长出来」；螺旋会让观众在 420ms 里读到错的相邻关系 |
| 结余数字加缓动以外的弹跳 | 钱的数字弹一下会读成「出错了」 |
| 复盘页三段做交叉淡出 | 高度差太大，ListView 会反复重算滚动位置 |
| 给所有 `.when` 都加 `skipLoadingOnReload` | 有旧值可画时才有意义；首次加载必须给骨架，否则是从空白到有内容，更空 |
| 设置页每个 icon 都配不同颜色 | 八个色已经够分；再多就变成彩虹，失去索引作用 |

---

## 十一、改动清单

**新建**

- `docs/MOTION_VISUAL_REPORT_V27.md` —— 本文件

**改动**

- `lib/shared/widgets/money_text.dart` —— 新增 `rollFromZero` 参数；`TweenAnimationBuilder` 换成自写的 `_RollText`（controller + lerp，三条路径分工见 §2.2）
- `lib/shared/widgets/donut_chart.dart` —— 新增 `_grow`；`_DonutPainter` 收 `grow` 并 `repaint: Listenable.merge([orbit, grow])`；`paint` 里 `sweep *= progress`；`:82-88` 注释改写
- `lib/features/dashboard/presentation/widgets/summary_card.dart` —— `_Metric` 加 `rollFromZero`；「资产结余」传 `true`
- `lib/features/analytics/presentation/screens/analytics_screen.dart` —— 五个 `.when` 加 `skipLoadingOnReload: true`；三段包 `_SegmentBody`；`jumpTo` → `animateTo`
- `lib/app/home_shell.dart` —— `_tab` 未选中态包 `AnimatedScale(0.94, motionFast)`
- `lib/features/settings/presentation/settings_screen.dart` —— 新增 `_IconTile` 与 `_TileTint` 八色；`_GroupCard` 改成卡片 + 卡片内 hairline；`_SectionHeader` 标题改灰 13 号；十一处 `leading`/`secondary` 换成色块

---

## 十二、一句话

V26 让页面有光，V27 让数字有落点、让图有生长、让换屏不闪。
三件事的共同点：**动效只负责让变化被看见，不负责制造变化**。数字最后必须停在真值上，扇形最后必须等于真比例，换一屏的最后状态必须和直接打开那一屏一模一样。
