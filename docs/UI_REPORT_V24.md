# V24：趋势图的读数从柱顶浮层改成画布上方一行

> 版本 `0.3.1+31`（已随重打包出包，产物 `dist/ledger-0.3.1+31-release.apk`）｜`lib` 180 文件 49,343 行 ｜ `test` 124 文件 30,467 行 ｜ 1273 用例全绿 ｜ 73 张截图
> 静态分析 559 条全部 info 级，0 error 0 warning。数据库 schema 不动（仍是 v8）。

## 一、问题：读数盖住了它要解释的东西

复盘页柱状图点一根柱，会在柱顶浮出一个 132×70 的气泡，写那个月的支出与收入（截图里
「12月 / 支出 1174.00 / 收入 260.00」）。问题出在位置：气泡是**压在图上**的，而柱子的
高度本身就是这张图唯一的信息。

实测的两种翻车：

1. **高柱必被盖**。`_bubbleTop` 的算法是「贴选中那根柱的顶，往上留 6px；放不下就夹回 0」。
   可图表只有 176 高（净绘图 158），气泡自己 70 高——柱子一过六成就顶不上去，直接夹到最顶，
   于是最高的那两根柱被整块吃掉。用户截图里 10 月、11 月两根长柱正好在气泡后面。
2. **气泡挡住的不只是最高的那根**。宽度 132 在 360 宽画布上接近两列的宽度（一列 60），
   选中 11 月时 10 月的柱也被压掉大半。点一下想看 11 月，代价是把 10 月弄没。

这不是坐标算错，是方向错了：**图表上任何浮层都在和它要解释的数据抢位置**。

## 二、改法：定高读数行，挪到画布上方

### 2.1 结构

`TrendChart.build` 的 `Column` 现在是这样（`trend_chart.dart:221`）：

```
Column[
  _TrendReadout(point: selected),   // 新增，定高约 34
  SizedBox(height: widget.height)[LayoutBuilder[GestureDetector[Stack[CustomPaint]]]]
  SizedBox(height: 6)
  Row[收入 / 支出 / 柱线胶囊]        // 「点柱切换月份」那一条移除
]
```

气泡整个从画布上消失，`Stack` 里只剩 `Positioned.fill(CustomPaint)`。读数行在画布外，
画布的可用高度不变（`widget.height` 仍是 176，净绘图 158），所以柱子高度、网格线位置、
点击坐标换算、90 行画笔代码**一行都没动**——`test/features/analytics/trend_chart_test.dart`
里按坐标点柱的那几条断言不需要改。

### 2.2 两种状态同高

| 状态 | 内容 |
| --- | --- |
| 没选中 | `touch_app_outlined` 小图标 + 「点任意一根柱看当月明细」 |
| 选中 | `12月` + `● 支出 580.50` + `● 收入 1200.00` |

两态都用 `_TrendReadout` 那一层 `Container`（`margin: bottom 8`、`padding: 10/7/10/7`、
`insetDecoration(radius: 10)`），外面套 `AnimatedSwitcher(140ms)` 只在两态之间交叉淡入。
**高度必须一样**：读数行在图上方，它一变高整张图就往下沉，点柱的瞬间手指底下那根柱会跳开，
再点一次就打偏。所以没选中时也占着这一行，只是内容换成提示语。

### 2.3 key 沿用 `trend-bubble`

`test/features/analytics/trend_chart_test.dart` 有 4 处按 `trend-bubble` 断言存在 / 不存在，
文案断言（`find.text('10月')`、`find.text('180.00')`）也依赖气泡里的文本。
没改名：这个 key 在项目里的语义一直是「选中月份的读数」，位置变了、语义没变，
改 key 只会让四条测试变成纯噪声的机械替换。

### 2.4 去掉的两个东西

- `_bubbleLeft` / `_bubbleTop` 两个定位函数（原来 `:348` / `:362`）删掉——没有浮层就没有定位。
- 图例行的「点柱切换月份」提示删掉：读数行没选中时自己就写着「点任意一根柱看当月明细」，
  同一句话在一个卡片里出现两次，后一次只是噪音。有选中时那句提示也不再成立（已经选过了）。

## 三、顺带修掉的一处埋点

`_BubbleLine` 里金额用的是 `Expanded`，注释写着「气泡是定宽的」。换成读数行之后宽度
不再固定（跟着内容走），改成 `mainAxisSize: MainAxisSize.min` 的 `Row` + `Flexible(MoneyText)`。
320 窄屏（截图 `25-analytics-light-320.png`）实测「支出 580.50 / 收入 1200.00」两格加月份
仍在同一行内，没触发溢出。

## 四、四道闸门

```
$ dart format lib test tools
Formatted 306 files (0 changed) in ...

$ flutter analyze lib test tools
559 issues found. (ran 5.4s)        // 0 error 0 warning，与 V23 同数

$ flutter test
00:56 +1273: All tests passed!      // 1272 → 1273

$ bash tools/shots.sh
== PNG 张数: 73
```

`flutter analyze` 条数没变（删掉了 `_bubbleLeft`/`_bubbleTop` 与 `_BubbleLine`，新增
`_TrendReadout`/`_ReadoutValue`，info 级规则一条不增不减）。

## 五、看图结论

| 截图 | 结论 |
| --- | --- |
| `artifacts/ui_shots/06-analytics.png`（深色） | 读数行「12月 ●支出 580.50 ●收入 1200.00」在画布上方，11 月那根最高柱完整露出，柱顶到卡片上沿留白正常 |
| `artifacts/ui_shots/17-analytics-light.png`（浅色） | 同上，读数行底色是 inset 白，和图表卡的白底差一档，边界清楚 |
| `artifacts/ui_shots/25-analytics-light-320.png`（320 窄屏） | 读数行没换行、没溢出，柱宽随之收窄后 6 个月的柱子仍分得开 |

## 六、新增测试 1 条

`test/features/analytics/trend_chart_test.dart` 末尾「读数行在画布上方，不压在柱子上」：

```dart
final Rect readout = tester.getRect(find.byKey(const ValueKey<String>('trend-bubble')));
final Rect canvas = tester.getRect(find.byKey(const ValueKey<String>('trend-chart-canvas')));
expect(readout.bottom, lessThanOrEqualTo(canvas.top), reason: '读数行必须整块在画布之上');
```

这条钉的不是「有个读数」而是**位置关系**：以后谁再把读数挪回画布里，它立刻红。

## 七、为什么不是别的几种改法

| 备选 | 否掉的理由 |
| --- | --- |
| 气泡改半透明 / 加毛玻璃 | 文字压在半透明柱色上，深色模式下 12 号字对比度掉到 3:1 以下；而且它仍然盖着图，只是盖得「好看」一点 |
| 气泡挪到柱子侧面空白处 | 6 个月一屏，左右都是柱，没有稳定的空白；最左最右两根还得夹回画布内 |
| 只在柱顶上画一行小字 | 金额一长（1,174.00）就横跨两列，还是会盖住邻柱；且没法写「支出 / 收入」两个数 |
| 干脆不做选中读数，靠下半页的对比卡 | 点柱即切月、下半页跟着变，读数行是「我点的是哪个月、它多少」的第一反馈；删了会让人怀疑点没点上 |

## 八、真机核对项

1. 复盘页点任意一根柱：读数行数字立刻变，柱子高度**不动**（不该有下跳）。
2. 点最高那根（通常是最新的整月）：柱顶完整可见，不再被任何方块压住。
3. 再点同一根取消：读数行退回「点任意一根柱看当月明细」，图不变形。
4. 切到「线」画法：读数行照常工作，折线不被盖。
5. 翻月箭头（页头）换月：高亮跟着走，读数行跟着走，两边不打架。
6. 320 窄屏 / 大字体：读数行不换行、不溢出（若换行属可接受，但不能截断金额）。
7. 深色与浅色各看一次：读数行底色与图表卡底色的层次是否够（浅色是白卡 + inset 白，深色是升一阶灰）。

## 九、改动清单

| 文件 | 改动 |
| --- | --- |
| `lib/features/analytics/presentation/widgets/trend_chart.dart` | 新增 `_TrendReadout` / `_ReadoutValue`；删 `_ValueBubble` / `_BubbleLine` / `_bubbleLeft` / `_bubbleTop`；`build` 的 Column 首行插入读数行、Stack 里去掉浮层；图例行去掉「点柱切换月份」 |
| `test/features/analytics/trend_chart_test.dart` | 新增 1 例（读数行在画布上方） |
| `docs/UI_POLISH_REPORT.md` | 原「气泡 `_ValueBubble`」一段划掉并指向本文 |
| `README.md` | 规模行（49,343 / 30,467 / 1273）、测试基线（`00:56 +1273`、`559 issues`） |
