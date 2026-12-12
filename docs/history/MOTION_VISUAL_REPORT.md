# 视觉动效落地报告（V26）

> 对应方案：`docs/MOTION_VISUAL_PLAN_V1.md`。
> 本轮同批完成的还有「白天用蓝、夜晚用橙」的强调色拆分 —— 动效是光的语言，主色一换整套光的颜色都跟着换，两件事必须一起做。

---

## 一、先说结论

方案里 A 层（常驻微光）三项、B 层（事件光效）四项、C 层（一次性）两项，共九项全部落地；C 层第三项 `V-10 首页背景光斑` 按方案保留默认关，代码没写 —— 它要的是整页一层大面积渐变，代价是首页常驻一次全屏重绘，而收益只是「背景不那么空」，性价比排在最后。

强调色拆成两套：

| | 浅色（白天） | 深色（夜晚） |
| --- | --- | --- |
| primary | `#1D4ED8` 深蓝 | `#FF9F0A` 亮橙 |
| onPrimary | 白 | 纯黑 |
| primaryContainer | `#D8E3FF` | `#4A2E00` |
| onPrimaryContainer | `#0B2E6F` | `#FFDCB0` |
| 按下态 | `#163FAE` | `#E08A00` |

白天的蓝不是随手挑的：`#1D4ED8` 在白底上是 **6.70:1**、在本项目的页面底 `#F6F7FA` 上是 **6.26:1**，都过 AAA。同批试过的 `#3B82F6` 只有 3.68:1（连 AA 都不到）、`#2563EB` 5.17、`#2F6BFF` 4.50（刚好压线，且这种「刚好」在低亮度屏上会掉下去）。

---

## 二、五条判据（写进代码注释，也是评审依据）

1. **光只从左上 12° 来。** 所有扫光带的渐变端点固定在 `Alignment(x, -0.21) → Alignment(x + 2, 0.21)`，每前进一格 x 只让 y 偏 0.105 —— 约 12°。多束光方向不一致，看起来就是几个不相干的动画在打架。
2. **亮部不压字。** 任何铺在文字上的光，叠加 alpha 上限 0.08（深色）/ 0.10（浅色）。超过这个值，正文的对比度就从 AAA 掉到看不清。
3. **常驻的必须能被忽略。** 环境光周期不短于 8 秒、幅度小到「看第二眼才发现」。会被注意到的循环动画，第一天好看，第三天烦。
4. **事件光效只发生一次。** 不复播、不回弹、不叠加。记完一笔账闪一下就够，闪两下用户会去查「是不是出错了」。
5. **`reduceMotion` 或 `GlassScope(enabled:false)` 任一开启，全部静止 —— 不是减速。** 这条是硬约束：系统的「减弱动效」是给前庭功能敏感的人用的，慢速动画同样是动画。

第 5 条统一实现在两个组件里，写法照抄 `lib/shared/widgets/skeleton_box.dart` 的既有范本：

```dart
final bool still = !widget.enabled || reduceMotion(context) || !GlassScope.of(context);
if (still) return widget.child;   // 直接返回原 child，不建 ticker，不建帧
```

---

## 三、九项逐条

### A 层 · 常驻微光

**V-1 概览卡光带** —— `lib/features/dashboard/presentation/widgets/summary_card.dart`

`SheenSweep(key: 'summary-card-sheen', repeat: true, travel: 0.66, duration: AppTheme.motionSheenCycle, alpha: dark ? 0.05 : 0.10, widthFactor: 0.18)`。12 秒一个周期 = 8 秒行走 + 4 秒停，带宽 18%，只走卡片左侧 66% 的行程 —— 让光「经过」而不是「来回扫」。

光带包在 `Container` 的 `child` 里，不是整张卡外面：卡有 `margin: fromLTRB(16,8,16,12)`，包外面会让光溢出到卡外的留白上；包外面还得再套 `ClipRRect`，多一次 `saveLayer`。内容区本来就在 14 圆角内。

**V-2 底栏折射** —— `lib/app/home_shell.dart` 的 `_barSurface`

`SheenSweep(key: 'home-tab-refraction', alpha: dark ? 0.035 : 0.045, widthFactor: 0.5, duration: AppTheme.motionAmbient, curve: Curves.linear, repeat: true)`。20 秒走完，带宽 50%（宽到不像一条光，像整块玻璃的倾斜）。**唯一用 linear 的地方**：折射是光在水里平移，匀速才像环境光，缓入缓出会像有人在推它。

**V-3 热力图今天呼吸** —— `lib/features/analytics/presentation/widgets/month_heatmap.dart` 的 `_cell`

`if (isToday && !selected) box = PulseGlow(key: 'heatmap-today-pulse', color: scheme.primary, minAlpha: dark ? 0.28 : 0.22, maxAlpha: dark ? 0.62 : 0.5, child: box)`。2.4 秒一个完整正弦（用 `cos` 不用 `sin`：`cos` 从波峰起步，挂载瞬间就是亮的，`sin` 会先暗一半再亮起来，看着像卡了一下）。

`!selected` 这个条件是必须的：选中态自己有一圈实描边，两个圈套在一起会变成双线。

### B 层 · 事件光效

**V-4 数字余晖** —— `lib/shared/widgets/money_text.dart`

`roll: true` 的数字翻滚外面包了一层 `_ValueFlash`：白 8%、260ms、从满到零。`didUpdateWidget` 里 `if (!_still && oldWidget.trigger != widget.trigger) _controller.forward(from: 0)` —— **初挂载不闪**，只有值真的变了才闪。否则每次进页面所有金额一起亮一下，像故障。

**V-5 新流水落笔** —— `providers/transaction_providers.dart` + `widgets/transaction_list_view.dart`

`RecentlyAddedTransaction extends Notifier<String?>`，`mark(id)` 记下 id 并起一个 1200ms 的 `Timer` 自动清空；`ref.onDispose` 里 `_timer?.cancel()`。列表侧 `tx.id == justAdded` 的那一行包 `SheenSweep(alpha: 0.12, widthFactor: 0.4, duration: AppTheme.motionWash)` —— 一次 600ms 的左扫。

`mark()` 放在 `insertTransaction` 之后、`_afterWrite()` 之前：`_afterWrite` 会 invalidate 列表 provider，放后面等列表重建完标记已经过期了。

用 id 而不是「第一行」：按时间排序时新记录不一定在第一行（补记昨天的一笔），按位置高亮会点亮错的那一行。

**V-6 情绪换色** —— `summary_card.dart`

`TweenAnimationBuilder<Color?>(tween: ColorTween(end: summaryToneColor(tone, scheme)), duration: AppTheme.motionWash, curve: Curves.easeInOut)` 包住整张卡，染色跟着 `wash` 走。600ms，比数字翻滚的 260ms 长 —— 底色是背景，背景不该比前景先到位。

**V-7 保存扩散圈** —— 新建 `lib/shared/widgets/success_ripple.dart`

`showSuccessRipple(context, origin: ...)` 往 `Overlay.maybeOf(context, rootOverlay: true)` 插一个 `OverlayEntry`：420ms 内一圈 2px 描边从半径 0 扩到 64，`alpha = 0.55 * (1-t)²`。

**用 Overlay 而不是页内 Stack**：`_save()` 里 `navigator.pop(true)` 紧接着就执行，页面自己马上就要被销毁，页内 Stack 里的动画根本没机会播完。Overlay 挂在 Navigator 之上，pop 之后还在。

`_RippleHandle` 保证 `remove()` 只调一次（`_finished` 标志 + 等待者列表），因为「动画播完」和「页面提前销毁」两条路径都可能触发收尾，重复 `remove` 会抛异常。

起点用 `GlobalKey` 反查按钮中心（`_submitKey` 挂在 `SizedBox` 上而不是 `FilledButton` 上，按钮已经有 `add-tx-submit` key 了），取不到就退回屏幕 78% 高度处 —— 那边就是按钮大致的位置，比不显示好。

### C 层 · 一次性

**V-8 柱顶光点** —— `lib/features/analytics/presentation/widgets/trend_chart.dart`

第二条 controller `_spark`（`motionChart + 60ms`），延迟 60/480 起算。`_paintSpark` 里找出收入与支出中最大的那一格，`pulse = 0.5 - 0.5·cos(t·4π)`（两整圈 = 闪两次），`alpha = 0.5·pulse·(1-t)`，5px 光晕 + 2.2px 实点。

只闪两次就结束：常驻的亮点会被读成「这根柱子特别」，而它只是最高的那根 —— 这个含义高度本身已经说完了。

**V-9 环外流光** —— `lib/shared/widgets/donut_chart.dart`

`_orbit` controller（1200ms），画在扇区外侧 `radius + thickness/2 + 1.5` 的环上：18° 的 `SweepGradient` 弧段，从 `-π/2` 起绕一整圈，1.5px 描边圆头。

`_DonutPainter` 用 `super(repaint: orbit)` 而不是每帧重建整棵子树 —— 画笔自己重绘，Widget 层不动。

---

## 四、三处必须记住的工程细节

### 1. `IndexedStack` 不会替你关 ticker

`lib/app/home_shell.dart` 的四个页面是 `IndexedStack` 的子节点：只画当前页，**但另外三页的 `AnimationController` 照跑**。不处理的话，用户在流水页时复盘页的环形流光还在每秒 60 帧地跑，白烧电。

```dart
TickerMode(enabled: _index == 0, child: const DashboardScreen(embedded: true)),
```

`TickerMode(enabled: false)` 会让子树里的 ticker 静默（`Ticker.muted`），不需要挨个 stop。四页各包一层。

### 2. 循环动画的测试写法

`pumpAndSettle` 永远等不到静止，所以：

- 断言「在跑」用 `tester.binding.hasScheduledFrame == true`；
- 断言「停了」用同一个属性 == false；
- 一次性动效给足时长（420ms 的给 460ms）再 pump 一帧收尾。

**唯一不能这么断言的是 `success_ripple`**：它的宿主是个 `TextButton`，按钮自己的墨水扩散 ticker 与光环无关，摘掉光环之后帧还在。那条测试改成断言「光环不在了」—— 而「摘掉了」本来才是这条测试真正要守的东西：挂在 rootOverlay 上的东西忘了 remove，会一直盖住整棵树吃点击，且逐次累积。

### 3. 新增 token 与既有 token 的分工

| token | 值 | 用途 |
| --- | --- | --- |
| `motionSheen` | 900ms | 一次性扫光的默认时长 |
| `motionSheenCycle` | 12000ms | 常驻扫光一个完整周期（8s 行走 + 4s 停） |
| `motionAmbient` | 20000ms | 底栏折射走完全程 |
| `motionPulse` | 2400ms | 呼吸一个完整正弦 |
| `motionWash` | 600ms | 底色/行级换色 |
| `motionOrbit` | 1200ms | 环外流光绕一圈 |
| `motionCurveSoft` | `Curves.easeInOutSine` | 往返用。`easeOutCubic` 在折返点速度不为零，会「弹」 |

既有的 `motionFast 120 / motionBase 200 / motionPage 240 / motionRoll 260 / motionChart 420` 一个没动 —— 那五个是**交互反馈**的时长，新增的六个是**环境**的时长，两套不混。

---

## 五、四道闸门

```
dart format lib test tools      → 310 files, 0 changed
flutter analyze lib test tools  → 563 issues, 0 error 0 warning
flutter test                    → 00:45 +1281: All tests passed!
bash tools/shots.sh             → 73 张 PNG
```

analyze 比上一批的 559 多 4 条，全部是 info，且全部来自新写的三个文件（两条 `deprecated_member_use`、一条 `unnecessary_import`、一条 `prefer_interpolation_to_compose_strings`）。

规模：`lib` 182 个文件 50,383 行；`test` 126 个文件 30,661 行；1281 个用例。

---

## 六、看图结论

- `artifacts/ui_shots/15-dashboard-light.png`：白天版整页是蓝的 —— 头像圈、筛选胶囊、分段控件、「记一笔」按钮全换成了同一支蓝；橙只剩「待确认」提示条的琥珀色，那本来就是语义色（待处理），不是强调色。
- `artifacts/ui_shots/01-dashboard.png`：夜晚版保持亮橙，与白天形成明确区分。两套不是同一套色的明暗版，是两个不同的品牌瞬间。
- `artifacts/ui_shots/67-home-shell-light.png`：底栏白玻璃的折射带在浅色下几乎看不见（alpha 0.045）—— 这是对的，浅色玻璃上的光只能是「隐约有层膜」。
- `artifacts/ui_shots/63-home-shell.png`：深色底栏的折射带同样是若有若无的一层，不抢四个图标的注意力。
- `artifacts/ui_shots/33-analytics-heatmap-light-320.png`：今天那一格的呼吸圈在 320 宽度下仍然是单线，不与分档底色打架。
- `artifacts/ui_shots/17-analytics-light.png`：柱顶光点被截图抓到了正中间的那一瞬（11 月最高柱顶端一颗淡蓝点），证明延迟 60ms 起算的时机是对的 —— 柱子已经长到顶，光才亮。

---

## 七、明确没做的

| 项 | 为什么 |
| --- | --- |
| V-10 首页背景光斑 | 要整页一层大面积径向渐变常驻重绘，收益只是「背景不那么空」；与「常驻必须能被忽略」这条判据比，性价比最低。代码不写，需要时照方案补 |
| 粒子 | 每个粒子都是独立 drawCircle，30 个粒子在中端机上就是 30 次/帧的额外绘制；记账 App 的首页不需要星空 |
| 数字 count-up | 现有 `MoneyText.roll` 已经是数字翻滚，再叠一个计数动画会互相打架 |
| 视差 / 3D 倾斜 | 需要陀螺仪或 `Transform` 矩阵，会让「记账」这件事显得轻浮；而且耗电 |
| 背景 GIF / 视频 | 体积、解码、发热三笔账都划不来 |
| 常驻循环超过三处 | 三条以上同时呼吸，页面会「闹」；现在日首页 1 处（概览卡）+ 底栏 1 处 + 热力图 1 处，正好 |

---

## 八、真机核对清单

1. **低端机帧率**：概览卡光带 + 底栏折射 + 列表滚动同时进行时，`flutter run --profile` 看 `FrameTiming`，`buildDuration` 不应超过 8ms。
2. **深色下折射带会不会发灰**：底栏是毛玻璃，`BackdropFilter` 后面再叠一层白色渐变，在纯黑背景上可能呈现为一条灰带而不是光带。若偏灰，把 `alpha` 从 0.035 降到 0.025。
3. **浅色下折射带是否可见**：0.045 在白色玻璃上非常淡，有人认为「看不见=没做」。若确实看不见，提高到 0.06。
4. **减弱动效真的全停**：系统设置里打开「移除动画」，逐页翻一遍，确认没有一处还在动（尤其底栏和热力图）。
5. **关掉「减弱透明效果」后**（设置 → 外观 → 减弱透明效果）：底栏变实底，此时折射带也应一起消失（`SheenSweep` 读的是同一个 `GlassScope`）。
6. **保存扩散圈的落点**：记账页「保存」按钮在不同机型上的实际位置不同，`GlobalKey` 反查是准的，但要在真机上确认圈是从按钮中心长出来的，而不是从屏幕中间。
7. **新流水落笔的时机**：记一笔 → 返回列表 → 那一行应该在 600ms 内扫过一道光。若列表是刚从别的 tab 切回来的，可能扫光在看不见的时候就跑完了（这是可接受的，不做补偿播放）。
8. **白天/夜晚切换**：设置里切主题，确认两个方向都即时生效，且概览卡的染色会跟着换（`TweenAnimationBuilder` 会从旧色渐变到新色，600ms）。

---

## 九、改动清单

**新建**

- `lib/shared/widgets/sheen_sweep.dart` —— `SheenSweep`（扫光带）+ `PulseGlow`（呼吸描边）两个组件，都自带 `reduceMotion || !GlassScope` 全停逻辑
- `lib/shared/widgets/success_ripple.dart` —— `showSuccessRipple()` 与 `_RippleHandle` / `_SuccessRipple`
- `test/shared/widgets/sheen_sweep_test.dart` —— 6 例
- `test/shared/widgets/success_ripple_test.dart` —— 2 例
- `docs/MOTION_VISUAL_REPORT.md` —— 本文件

**改动**

- `lib/app/config/app_theme.dart` —— 新增六个动效 token 与 `motionCurveSoft`；`_lightScheme` 的 primary / onPrimary / primaryContainer / onPrimaryContainer 换蓝；`filledButtonTheme` 浅色按下态换 `#163FAE`
- `lib/app/home_shell.dart` —— 四页包 `TickerMode`；`_barSurface` 插折射带
- `lib/features/dashboard/presentation/widgets/summary_card.dart` —— 概览卡包 `TweenAnimationBuilder`（V-6）+ `SheenSweep`（V-1）
- `lib/features/analytics/presentation/widgets/month_heatmap.dart` —— 今天那格包 `PulseGlow`（V-3）
- `lib/features/analytics/presentation/widgets/trend_chart.dart` —— `TickerProviderStateMixin`、`_spark` controller、`_paintSpark`（V-8）
- `lib/shared/widgets/donut_chart.dart` —— `TickerProviderStateMixin`、`_orbit` controller、`_paintOrbit`（V-9）
- `lib/shared/widgets/money_text.dart` —— `_ValueFlash` 包层（V-4）
- `lib/features/transactions/presentation/providers/transaction_providers.dart` —— `RecentlyAddedTransaction`（V-5）
- `lib/features/transactions/presentation/widgets/transaction_list_view.dart` —— 新增行包 `SheenSweep`（V-5）
- `lib/features/transactions/presentation/screens/add_transaction_screen.dart` —— `_submitKey`、`_submitButtonCenter()`、`showSuccessRipple`（V-7）
- `test/app/app_theme_scale_test.dart` —— 主色断言改 `#1D4ED8`

---

## 十、一句话

这一批加的不是「更多动画」，是「同一束光」。方向上统一了，幅度上全部压到不打扰的档位，然后给用户一个开关能把它整体关掉 —— 装饰性动效只有做到能随时消失，才有资格常驻。