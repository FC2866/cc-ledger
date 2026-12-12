# 动效方案 V26：视觉与光感（不是转场）

> 版本 `0.3.1+31` ｜ `lib` 180 文件 49,343 行 ｜ 1273 用例 ｜ 73 张截图
> 上一份 `docs/MOTION_PLAN_V1.md` 解决的是「硬切补成过渡」（tab、分段、空态、保存闭环）。
> **这份解决的是另一件事：界面上的光。** 它不改任何交互路径，只改「眼睛看到的材质与事件」。

---

## 一、先说清楚这两种动效的区别

| | 过渡动效（V25 方案） | 视觉动效（这份） |
| --- | --- | --- |
| 回答的问题 | 我从 A 到 B，中间发生了什么 | 这块东西是什么材质、刚才发生了什么 |
| 触发 | 用户操作 | 用户操作 **和** 时间 |
| 时长 | 120~420ms | 420ms ~ 20s |
| 判断标准 | 是否能跟上手指 | 是否能被忽略 |
| 做错的后果 | 卡顿、眩晕 | 廉价、脏、耗电 |

两条判断标准正好相反：过渡要**被感知**，光要**被忽略**。所以这份方案里没有一处是为了「让你注意到有动画」。

---

## 二、五条判据（先定规则，再谈效果）

1. **光必须来自同一个方向**：左上 12°。全站一致，否则像贴纸。
2. **亮部不许压字**：任何光带经过文字时，文字区域的叠加 alpha 必须 ≤ 0.08；做不到就改成从卡片边缘掠过。
3. **常驻的必须能被忽略**：用户盯着看 5 秒不会想「它在动」，只是「这块是活的」。
4. **事件驱动的只发生一次**：不循环、不残留、不重播（除用户再次操作）。
5. **两个开关必须都能关掉它**：`reduceMotion`（系统或设置里）与「减弱透明效果」任一开启，全部静止，不是减速。

第 5 条是硬约束。现有 `lib/shared/utils/motion.dart:51` 的 `reduceMotion(context)` 只覆盖了第一层，第二层（`GlassScope`）目前只控玻璃不控动效 —— 这份方案要求：**减弱透明效果同时关掉所有光效**，因为它们全是「透明材质的副产物」，没有玻璃就没有光。

---

## 三、三层分级

| 层 | 数量 | 定义 | 运行时机 |
| --- | --- | --- | --- |
| A 常驻微光 | 3 | 静物上的极慢光，证明「这块是活的」 | 该屏可见时持续 |
| B 事件光效 | 4 | 一次数据变化在界面上留下的物理痕迹 | 触发一次，结束即停 |
| C 一次性场面 | 2+1 | 每屏进入时播一次的场景化光 | 进入即播，离开即停 |

A 层只有 3 处，B 层 4 处，C 层 2 处（第 3 处列为可选、默认关）。总数 9，全部落在 5 个文件里。

---

## 四、A 层：常驻微光

### V-1 概览卡顶部的光带走动

- **位置**：`lib/features/dashboard/presentation/widgets/summary_card.dart:83` 的 `tintedPanelDecoration(..., topHighlight: true)` 之上再叠一层。
- **效果**：一道 18% 卡宽的斜向高光，从左上掠到右下，8 秒走完，停 4 秒，再走。
- **为什么值得做**：这张卡是首页视觉重心，现在是「一张染色渐变纸」。有光经过时它才是一块**被上方照亮的实体**。P6 加的 4.5% 静态内高光只是把「照亮」画死，光走动才是「被照亮」。
- **参数**：
  - 周期 `8000ms` 行走 + `4000ms` 停顿（`Interval(0, 0.66, curve: Curves.easeInOutSine)`，后 34% 不画）
  - 带宽 = 卡宽 × 0.18；角度 12°（`begin: Alignment(-1.6 + 4.2t, -1)`，`end: Alignment(-1.0 + 4.2t, 1)`）
  - alpha：深色 `0.05`，浅色 `0.10`（**浅色只给 0.10**，再高就是白得发灰，见第六节风险）
  - 颜色：深色取 `Colors.white`，浅色取 `Colors.white`（不用 tint，光不带色相）
- **实现**：新建 `lib/shared/widgets/sheen_sweep.dart`，`AnimatedBuilder` 只重建一层 `DecoratedBox`，外面必须包 `RepaintBoundary`（否则整张卡的 `Column` 每帧重建）。
- **成本**：0.3 人日。

### V-2 底栏玻璃的折射流动

- **位置**：`lib/app/home_shell.dart` 的 `_FloatingTabBar._barSurface`，glass 分支。
- **效果**：胶囊内部一层极淡的斜向渐变，20 秒缓慢平移一轮，像隔着玻璃看到后面的光在动。
- **参数**：周期 `20000ms`，`Curves.linear`（不能缓动，缓动会看出「一轮一轮」）；alpha 深色 `0.035`、浅色 `0.045`；颜色 `scheme.primary` 与 `Colors.white` 各一半。
- **实现的关键**：
  ```dart
  // 结构上必须分开：BackdropFilter 在外、流动光在里，各自独立成层。
  // 如果图省事把 BackdropFilter 包进 AnimatedBuilder，就是每帧 60 次
  // saveLayer —— 这是中低端机上唯一能把这批动效做成「卡」的写法。
  AppTheme.glassLayer(
    radius: AppTheme.radiusPill,
    sigma: AppTheme.glassSigma(scheme.brightness),
    child: Stack(children: <Widget>[
      Positioned.fill(child: DecoratedBox(
        decoration: AppTheme.glassDecoration(scheme),
      )),
      Positioned.fill(child: RepaintBoundary(
        child: _CausticSheen(period: AppTheme.motionAmbient),
      )),
    ]),
  )
  ```
- **成本**：0.3 人日。

### V-3 热力图今天那一格的呼吸

- **位置**：复盘页热力图里 `date == today` 的那一格。
- **效果**：1px 描边 alpha `0.30 ⇄ 0.60`，2.4 秒一个来回，正弦。
- **为什么值得做**：热力图有 90~365 个格子，用户找不到「今天」。加个标题写「今天是最后一格」要占一行，而让那一格呼吸是零文字成本的定位。
- **参数**：周期 `2400ms`，`Curves.easeInOutSine`（**不要 `easeOutCubic`**，往返会「弹」），alpha 区间 `0.30~0.60`，描边 1px（现有格子无描边，等于新增）。
- **实现**：一格一个 `CustomPaint(painter: _PulseBorderPainter(animation))`，`repaint: animation` 只重绘那一格。
- **成本**：0.2 人日。

---

## 五、B 层：事件光效

### V-4 数字落定的余晖

- **位置**：`lib/shared/widgets/money_text.dart`，`roll` 结束时。
- **效果**：数字从 `白叠 8%` 退回本色，260ms。
- **参数**：与 `rollDuration` 同拍（`AppTheme.motionRoll`），`Curves.easeOut`，只是颜色过渡不改文本。
- **为什么排第一位**：改一个共享文件，全站（摘要卡、余额、预算、趋势读数）同时生效，**一个组件换十几处收益**，且不新增任何 widget 层。
- **成本**：0.1 人日。**这是全方案性价比最高的一项。**

### V-5 新流水的落笔

- **位置**：`lib/features/transactions/presentation/widgets/transaction_list_view.dart:147` 的 `ListView.builder`，`EntryFade` 外层。
- **效果**：新插入的行，一道浅色从左侧扫满整行，600ms 后消失；行本身同时从 `alpha 0.6` 淡入。
- **参数**：`600ms`，`Curves.easeInOut`；高光 alpha 深色 `0.06`、浅色 `0.5`；宽度从 0 → 满宽。
- **实现**：给行加 `isNew` 判据（**不能**在 build 里算 `now - createdAt`，滚动 60 行就是 60 次 `DateTime.now()`），由 provider 层在插入后 3 秒内标记，3 秒后自然失效。
- **为什么不用删除塌陷**：`_DismissibleRow` 的 `confirmDismiss` 故意 `return false`（:308），返回 true 会抛「A dismissed Dismissible widget is still part of the tree」。删除动效要在那个结构上重做，与本方案无关，不碰。
- **成本**：0.4 人日。

### V-6 概览卡的情绪换色

- **位置**：同 V-1，`tint: summaryToneColor(tone, scheme)`。
- **效果**：情绪档从「宽裕 → 透支」时，底色在 600ms 内过渡过去；过渡中光带短暂加强一次。
- **参数**：`600ms`，`Curves.easeInOut`；用 `TweenAnimationBuilder<Color?>` 包 tint 再传进 `tintedPanelDecoration`。
- **顺序硬约束**：必须**等数字滚完**再染色。同时开就是「数字在跳、颜色在变、光在走」三件事一起，读起来像出故障。实现上给 V-4 的 controller 挂 `onEnd` 再触发。
- **成本**：0.3 人日。

### V-7 保存成功的扩散圈

- **位置**：记账保存后，屏幕中下部（`add_transaction_screen.dart:494 _save()`，与 `navigator.pop(true)` 之间）。
- **效果**：一圈半径 `0 → 64px`、描边 2px、alpha `0.45 → 0` 的圆环扩散，420ms。**不是对勾。**
- **为什么不是对勾**：对勾是软件语言（「任务完成」），光环是物理语言（「东西落下了」）。记账这件事的性质更接近后者 —— 钱从手上出去了。V25 方案里那个 120ms 对勾建议**由这一项替代**，只保留一处收尾。
- **参数**：`AppTheme.motionChart`（420ms），`Curves.easeOutQuint`（前快后极慢，像涟漪散开）；颜色 `scheme.primary`。
- **实现**：`OverlayEntry` 而不是页内 Stack —— 页面正在 pop，页内的动画会跟着一起被销毁。
- **成本**：0.4 人日。

---

## 六、C 层：一次性场面

### V-8 趋势图最高柱的光点

- **位置**：`lib/features/analytics/presentation/widgets/trend_chart.dart:586` 的 `_TrendPainter`。
- **效果**：柱子长完（`_grow` 420ms）后过 60ms，最高那根顶端闪一颗 3px 光点，闪两次消失。
- **参数**：延迟 `motionChart + 60ms`，单次 `200ms`，共 400ms；光点色 `scheme.primary`，外圈 alpha `0.5 → 0`。
- **风险**：V24 刚把「读数行」放在图上方，读数行已经在说「这根是几月」。柱顶再闪一次是第二次说同一件事。所以**只在首次进入该屏时播**，切月份不重播。
- **成本**：0.2 人日。

### V-9 环形图外环的流光

- **位置**：`lib/shared/widgets/donut_chart.dart:243` 的 `_DonutPainter`。
- **效果**：一段 18° 的弧沿外环描边绕一圈，1200ms，转完消失。
- **参数**：`1200ms`，`Curves.easeInOutCubic`；弧长 `18°`，`strokeWidth 1.5`，画在**外环描边**上而不是扇区上。
- **为什么不是扇区扫过**：V19 写过「扇区面积本身就是比例，扫过一遍是让用户多等一次」。这条规则不变。外环描边不承载数据，它只是「这一年我在看它」。
- **成本**：0.3 人日。

### V-10 首页背景光斑（可选，默认关）

- **位置**：`dashboard_screen.dart:131` 的 `_HomeScroll` 背后。
- **效果**：两个 320px 径向渐变光斑（primary / income 各一），20 秒漂移 ±18px。
- **参数**：周期 `20000ms`，位移 `±18px`，alpha 深色 `0.10`、浅色 `0.06`。
- **为什么默认关**：三个理由 —— ① 底栏 `BackdropFilter` 背后一直在变，模糊每帧重算，这是这批动效里唯一真会烧电的一项；② 深色下大范围低 alpha 的色斑很容易显脏而不是显氛围；③ 它与「浅色是白纸、深色是墨蓝」的既有调性冲突。
- **判据**：先出两张静态对照图（有 / 无），看截图能分辨再立项。**不做也不影响前 9 项成立。**

---

## 七、新增 token 与共用组件

全部加进 `lib/app/config/app_theme.dart`，命名沿用现有 `motionXxx`：

| token | 值 | 用在哪 |
| --- | --- | --- |
| `motionSheen` | `900ms` | 一次性扫光（V-5 落笔、V-7 光环可用同值） |
| `motionAmbient` | `20000ms` | 常驻极慢漂移（V-2、V-10） |
| `motionPulse` | `2400ms` | 呼吸（V-3） |
| `motionCurveSoft` | `Curves.easeInOutSine` | 呼吸与慢速往返。**现有 `motionCurve`（easeOutCubic）不能用于往返**，两端不对称会「弹」 |

新增两个共享组件（都放 `lib/shared/widgets/`）：

```dart
/// 斜向光带扫过。一次性（默认）或循环（period 非空）。
/// 内部自主判断 reduceMotion 与 GlassScope，调用方不用管。
class SheenSweep extends StatefulWidget {
  const SheenSweep({
    super.key,
    required this.child,
    this.alpha = 0.06,
    this.duration = AppTheme.motionSheen,
    this.hold = Duration.zero,
    this.widthFactor = 0.18,
    this.repeat = false,
    this.enabled = true,
  });
}

/// 单格呼吸描边。只给热力图今天那一格用，参数刻意不通用。
class PulseGlow extends StatefulWidget {
  const PulseGlow({
    super.key,
    required this.child,
    required this.color,
    this.minAlpha = 0.30,
    this.maxAlpha = 0.60,
    this.period = AppTheme.motionPulse,
    this.enabled = true,
  });
}
```

两个组件里统一这两行：

```dart
final bool still = reduceMotion(context) || !GlassScope.of(context);
if (still) return child;   // 不是减速到极慢，是根本不建 ticker
```

---

## 八、耗电纪律：TickerMode 门控（这条不做，前 9 项全是负收益）

`lib/app/home_shell.dart:97` 是 `IndexedStack(index: _index, children: const [...])`。**`IndexedStack` 不会自动关闭非当前页的 ticker** —— 四个页面同时活着，用户在看复盘页时首页的 V-1、V-2 仍在每秒 60 帧空转。

必须改成：

```dart
IndexedStack(
  index: _index,
  children: <Widget>[
    for (int i = 0; i < 4; i += 1)
      TickerMode(enabled: _index == i, child: _pages[i]),
  ],
)
```

这一行代码比方案里任何一项效果都重要。它同时惠及已有的 `SkeletonBox`、`TrendChart._grow`、`BudgetRing`。

另外两条：

- 常驻动效一律包 `RepaintBoundary`，且**只动画最内层那一层 `DecoratedBox`**，不要让 `AnimatedBuilder` 的 builder 返回整棵子树。
- 列表滚动时任何 `DateTime.now()` 都不许出现（V-5 的 `isNew` 由 provider 算）。

---

## 九、明确不做的六件

| 想做的 | 为什么不做 |
| --- | --- |
| 粒子（首页飘点、记账爆炸） | 与「记账是件安静的事」相反；且必然循环，违反判据 4 |
| 数字 count-up（0 滚到真实值） | 会让人以为数字在「涨」，而它只是一个查询结果 |
| 视差滚动（列表项随滚动位移） | 与 `EntryFade` 的入场位移叠加会抖；且 60 行时是 60 个动画 |
| 卡片 3D 倾斜（陀螺仪） | 要新增 `sensors` 依赖；记账时手机常平放，等于不生效 |
| 背景 GIF / 视频 | 体积与耗电都不划算，与「离线、零后端、能装进口袋」的定位冲突 |
| 常驻循环超过 3 处 | 现在全项目唯一的循环是 `SkeletonBox`。这条纪律值得守住，A 层 3 处是上限 |

---

## 十、实施顺序与工时

| 批次 | 内容 | 工时 | 为什么这个顺序 |
| --- | --- | --- | --- |
| 一 | V-4 数字余晖 + V-1 卡顶光带 + `SheenSweep` 骨架 | 0.5 人日 | 一项改共享组件全局生效，一项定义「光的方向」这个基准 |
| 二 | TickerMode 门控 + V-2 底栏折射 + V-3 今天呼吸 | 0.8 人日 | 先有门控再加常驻，顺序反了要先返工 |
| 三 | V-5 落笔 + V-6 情绪换色 + V-7 保存光环 | 1.1 人日 | 三项都依赖 `isNew` / controller `onEnd` 这一层新状态 |
| 四 | V-8 柱顶光点 + V-9 外环流光 | 0.5 人日 | 纯 painter 参数，随时可插队 |
| — | V-10 背景光斑 | 单独立项 | 先出两张静态对照图再定 |

合计 **2.9 人日**（不含 V-10）。

---

## 十一、测试影响

已核过现有断言，**四条都不需要改**：

| 断言位置 | 内容 | 为何安全 |
| --- | --- | --- |
| `test/app/glass_effect_test.dart` | 玻璃时 `find.byType(BackdropFilter)` findsOneWidget | V-2 不新增 `BackdropFilter`，只在同一层里加 `DecoratedBox` |
| 同上 | `home-tab-pill-*` 的存在性 | V-2 不改 tab 结构 |
| `test/features/analytics/trend_chart_test.dart` | 按坐标点柱 | V-8 只给 painter 加一个参数，命中区域与画布尺寸不变 |
| `test/shared/ui_touchup_test.dart` | toast 玻璃 / 实底两态 | V-7 走 `Overlay`，不碰 SnackBar |

**需要新增 3 条**：

1. `SheenSweep` 在 `reduceMotion` 或 `GlassScope(enabled: false)` 下不建 ticker（断言 `tester.binding.hasScheduledFrame` 为 false）；
2. `TickerMode(enabled: false)` 时首页常驻动效不 tick（`pumpAndSettle` 能收敛）；
3. V-7 保存后 `Overlay` 在 420ms 后被移除（`pump(420ms)` 后 `find.byType(_SaveHalo)` findsNothing）。

---

## 十二、真机核对清单

1. 首页静止停留 30 秒，摸手机背面 —— 温的说明 V-1/V-2 的 `RepaintBoundary` 没起作用。
2. 切到复盘页再切回首页，确认首页动效在后台**没有**跑（TickerMode 是否真的生效）。
3. 深色 / 浅色各看一次 V-1：浅色下卡片中间有没有发灰的「脏带」。
4. 60Hz 中低端机滚首页，V-2 的胶囊有没有掉帧（对比关掉「减弱透明效果」前后）。
5. 打开「减弱透明效果」，V-1 / V-2 / V-3 应**全部静止**，不是减速。
6. 记账保存一次，光环会不会被输入法 / 底部 safe area 挡住。
7. 记满 20 笔后滚动列表，V-5 的落笔光**不应**在旧行上出现（`isNew` 三秒失效）。
8. 只看录屏回放：光带走到卡片文字上时，字有没有变糊。

---

## 十三、一句话判据

> **光只能证明「这里有东西」，不能表演「这里有动画」。**

每加一项，先问：把手机调成静音扔在桌上 30 秒，回头看一眼，是觉得「这界面是活的」，还是「这界面在动」？前者留，后者砍。
