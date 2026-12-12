# V23 玻璃拟态批：雾化带、玻璃胶囊与减弱透明开关

> 版本 `0.3.1+31`（已重打包，产物 `dist/ledger-0.3.1+31-release.apk`；+29 的包已被脚本清掉）｜ `lib` 180 文件 49,386 行 ｜ `test` 124 文件 30,451 行 ｜ 1272 用例全绿 ｜ 73 张截图
> 静态分析 559 条全部 info 级，0 error 0 warning。
> 依据方案：`docs/GLASS_MORPHISM_PLAN_V1.md`（P0~P7，P5 明确不做）。

## 一、这批改了哪七件事

| 编号 | 动的地方 | 一处一句话 |
| --- | --- | --- |
| P0 | `lib/app/config/app_theme.dart` | 模糊档位、雾化带、玻璃面板、弹层高光四个 token，全库只在这里定义 |
| P1 | `lib/app/home_shell.dart` | 底栏背后铺一条 106 高的雾化带，让内容滚到导航附近自然化开，而不是被一刀切断 |
| P2 | `home_shell.dart` + `app_toast.dart` | 底栏胶囊与提示条改成同一套玻璃 token，不再各写各的 alpha |
| P3 | `home_shell.dart` | 当前 tab 加一层淡色药丸底，位置感从「字更粗」变成「有一块颜色」 |
| P4 | 八个弹层 + 提示条 | 弹层顶沿一道极窄白高光；提示条改真玻璃 |
| P5 | —— | **不做**：顶部贴边玻璃，理由见第九节 |
| P6 | `lib/features/dashboard/presentation/widgets/summary_card.dart:83` | 概览卡顶沿一道内高光，微拟态：只借光，不加投影 |
| P7 | `lib/app/glass_effect_provider.dart` + 设置页 | 「减弱透明效果」开关，关掉全部退成实底 |

## 二、P0：先把值收进 token

改之前底栏那段是 `BackdropFilter(sigmaX: 12, sigmaY: 12)` 加两层手写 `withValues(alpha: 0.92 / 0.86)`。这类值分散在界面里，改一次要翻五个文件，而且深色和浅色各调各的，最后必然不一致。

`AppTheme` 里新增一节「玻璃与雾化 (V23)」：

```dart
static const double blurSm = 6;   // 提示条、药丸这类小面积
static const double blurMd = 12;  // 底栏原值，改它会立刻看出来
static const double blurLg = 20;  // 整屏遮罩，目前没人用
static const double scrimHeight = 106;  // 胶囊 64 + 间隙 14 + 羽化 28
static const List<double> scrimStops = <double>[0.0, 0.45, 1.0];
static const List<double> scrimAlphas = <double>[0.0, 0.78, 1.0];

static double glassSigma(Brightness brightness) =>
    brightness == Brightness.dark ? 8 : blurMd;

static Widget glassLayer({required Widget child, required double radius, double sigma = blurMd});
static BoxDecoration glassDecoration(ColorScheme scheme, {double radius, double lightAlpha, double darkAlpha, Color? tint});
static BoxDecoration scrimDecoration(ColorScheme scheme);
static BoxDecoration sheetDecoration(ColorScheme scheme, {double radius});
```

三条定下来的理由，都写进了注释：

- **12 是底栏原值，不动它**。低于 6 只剩一层半透明白，背后什么都看不出，等于白付一次 `saveLayer`；高于 20 整片糊成毛玻璃贴纸，内容完全读不出来。
- **深色降一档到 8**。同一个 sigma 在深色下更糊 —— 深灰背景上模糊出来的还是深灰，对比度一低就成一片黑。
- **雾化带颜色必须取 `scheme.surface`**，不能写 `Colors.white` 或 `Colors.black`。差一档，页面底部就会露出一条「跟背景不是一个颜色」的带子。这是这类渐变最典型的翻车方式。

`glassLayer` 只有三行 —— `ClipRRect` → `BackdropFilter(ImageFilter.blur)` → child。**模糊只在 `glassLayer` 里发生**，`glassDecoration` 只管颜色和描边。两个拆开是因为有的地方要玻璃质感但底下的东西是静止的（弹层顶沿），不值得为它多付一次 saveLayer。

## 三、P1：底部雾化带

原来的底栏是一块 86%~92% 不透明的胶囊浮在内容上。内容滚到它附近时，是被胶囊那条硬边**切断**的 —— 上一行字还完整，下一行直接没了。

雾化带是胶囊背后一条通宽渐变：`α0.0 → α0.78 → α1.0`，三段 stop 分别在 0 / 0.45 / 1.0。

**为什么是 106 高**：胶囊本身 64，与底边的间隙 14，加起来 78 是必须盖住的；再往上留 28 做羽化。羽化这段不是装饰 —— `α1.0` 那一档如果直接贴到胶囊边缘，会看见一条水平硬边，因为渐变在最末端才到不透明。

**为什么用 `IgnorePointer` 包着**：雾化带是纯装饰层，压在 Stack 里但绝不能吃掉滚动区的点击。

**为什么高度是算出来的，不是常量**：

```dart
final double totalBottom = _bottomGap + safeBottom;
final double scrimHeight = _barHeight + totalBottom + 28;
```

带手势条的机型 `safeBottom` 是 34，比 0 的那批高出一大截。写死 106 在全面屏上会在胶囊下方露出 34 像素的空白缝（胶囊的 `Padding` 把 `safeBottom` 算进了 bottom）。

## 四、P2：玻璃 token 化

`_barSurface(scheme, isDark, glass)` 一个方法出两种结果：

- `glass == true` → `glassLayer(radius: radiusPill, sigma: glassSigma(brightness), child: DecoratedBox(glassDecoration(scheme)))`
- `glass == false` → 原来的实底 `Color(0xFF1C1C1E)` / `Colors.white` + 原描边

`glassDecoration` 的默认值是浅色 `α0.72` / 深色 `α0.60`。底栏用默认值，提示条单独传 `0.88 / 0.82` —— 提示条只有两行字，透太多会读不清，但底栏透得多才看得出背后有东西。**同一个 token，两处不同参数，这是刻意的，不是漏改**。

## 五、P3：选中药丸

原来的当前 tab 只是图标换实心、字从 `w500` 变 `w700`、颜色换强调色。在四个 tab 里找「我现在在哪」，靠的是读字重 —— 那是最弱的一种位置信号。

改成：`Stack(alignment: center)` 底下铺一层 `Positioned.fill > Padding(h4, v6) > DecoratedBox(color: scheme.primary.withValues(alpha: isDark ? 0.14 : 0.08), radius: radiusPill)`。

- 用 `primary` 的低透明度，不用纯色块：强调色本身是亮橙，实心药丸会把整个底栏的视觉重量抢走。
- 深色给 0.14、浅色给 0.08 —— 同样的颜色，浅色背景上 0.14 已经很明显了。
- key 是 `home-tab-pill-${spec.tabKey}`，测试直接断言「当前页有、别的页没有」，比断言颜色值稳。

## 六、P4：浮起层

### 6.1 弹层只做顶沿高光，不做真玻璃

八个 `showModalBottomSheet` 弹层里，原来都是 `BoxDecoration(color: surfaceRaised(...), borderRadius: vertical top radiusDialog)`。这回统一换成 `AppTheme.sheetDecoration(scheme)`：

```dart
final Color base = surfaceRaised(scheme.brightness);
final Color top = Color.alphaBlend(Colors.white.withValues(alpha: isDark ? 0.05 : 0.5), base);
LinearGradient(begin: topCenter, end: bottomCenter, colors: [top, base, base], stops: [0, 0.06, 1])
```

**为什么 stops 用 0.06 而不是固定像素**：弹层最小的是日期选择（约 200 高），最大的是筛选面板（可到 700）。写死「前 56 像素是高光」，矮弹层会被这道光盖掉四分之一，看起来像顶部压了一块脏东西。用 6% 的比例，无论多高都只是贴边薄薄一条。

**为什么不上 `BackdropFilter`**：弹层浮在 `showModalBottomSheet` 的遮罩层上，底下是被压暗 32% 的近似纯色。对一片纯色做高斯模糊，结果和原色一模一样 —— 白付一次 `saveLayer`，在中低端机上还是一次实打实的帧预算。真玻璃只在「底下有东西在动」的地方成立（底栏、提示条）。

顺带清掉了一处遗留：`transaction_filter_sheet.dart` 原来外面套着 `Stack` + `Positioned` + `IgnorePointer` 来包 `SafeArea`，那是更早一次尝试留下的壳，`sheetDecoration` 进来之后没有必要了，已还原成 `child: SafeArea(...)`。

### 6.2 提示条改真玻璃

`app_toast.dart` 抽出 `class _Surface`：

- `glass == true` → `glassLayer(radius: radiusField, sigma: blurSm, child: DecoratedBox(glassDecoration(scheme, radius: radiusField, lightAlpha: 0.88, darkAlpha: 0.82)))`，`SnackBar` 自己 `backgroundColor: Colors.transparent` 且 `shape` 的 side 给 `BorderSide.none`
- `glass == false` → 原实底 `surfaceContainerHighest`（深）/ `inverseSurface`（浅）

四条不能动的东西：key `app-toast`、`persist: false`、`margin: fromLTRB(16, 0, 16, 24)`、`duration`。三个测试文件依赖它们，改一个就红一片。

## 七、P6：微拟态只借光

`summary_card.dart:83` 的 `tintedPanelDecoration(...)` 多传一个 `topHighlight: true`。效果是卡片顶沿 4.5% 高度内混入一味白（深色 6%、浅色 55%，因为深色下同样的白会跳）。

`tintedPanelDecoration` 的渐变因此分叉成两组：

```dart
// 深色：topHighlight ? [lit(darkTop), darkTop, base] : [darkTop, base]
// 浅色：[lit(lightTop), lightTop, alphaBlend(tint@0.04, base)]
```

**为什么只有这一块开**：概览卡是首页唯一一张「有情绪」的卡（L17 让它按余额撑不撑得住染色）。高光让它是「浮起来的」，符合它的语义。清单卡、设置卡都是信息容器，加高光会让整页变成一堆发亮的板子 —— 微拟态一旦普适化，就不叫微拟态了。

## 八、P7：减弱透明效果

`lib/app/glass_effect_provider.dart`（新建 68 行）：

```dart
class ReduceTransparencyNotifier extends AsyncNotifier<bool> {
  static const String storageKey = 'settings.reduce_transparency';
  // build(): store.read -> raw == '1'，默认 false（玻璃生效）
  // setEnabled(bool): 先 store.write(key, value ? '1' : '0') 再 state = AsyncValue.data(value)
}
```

`class GlassScope extends InheritedWidget` 把它变成同步可读的：`GlassScope.of(context)`，没有壳时默认 `true`。

`lib/main.dart` 里这样串：

```dart
ReduceMotionScope(
  overrideValue: reduceOverride,
  child: GlassScope(enabled: !reduceTransparency, child: MaterialApp(...)),
)
```

**为什么用 InheritedWidget 而不是每处 `ref.watch`**：底栏、提示条这类控件在 `showModalBottomSheet` / `Overlay` 里，Widget 树已经脱离了 ProviderScope 的普通位置（虽然能读到，但要逐个传）。InheritedWidget 一个 `of` 就够，而且测试里可以直接 `GlassScope(enabled: false)` 包一层假装用户关掉了 —— 这比 override 一个 AsyncNotifierProvider 简单得多（`AsyncNotifierProvider` 不能 `overrideWith(() => bool)`）。

开关文案「底栏、提示条、浮层改成实底，更省电也更清楚」写的是**代价与收益**，不是「开启玻璃效果」。用户点开关时想知道的是「关掉会怎样」，不是「这东西叫什么」。

## 九、三处取舍

**1. P5 顶部贴边玻璃不做。** 顶栏是 `SliverAppBar` + 滚动内容，贴边玻璃要求顶栏常驻且内容从它底下穿过去。现在的页面大多是「页头随内容滚走」，要做就得改成 sliver 常驻，会动到十几个二级页的滚动结构。收益是顶部一条 40 像素的雾，代价是整批滚动结构的重构 —— 不做。

**2. 弹层不做真玻璃。** 见 6.1，底下是纯色，模糊等于白算。

**3. 批量态收起整条底栏。** `_HomeShellState.build` 里 `final bool batchActive = ref.watch(batchSelectionProvider).isNotEmpty;`，底栏那段包进 `if (!batchActive)`。

判据用「选中集合非空」而不是「批量模式开启」：没选中任何一条时 `BatchActionBar` 自己返回 `SizedBox.shrink`，那时候底栏应该还在，用户还能切 tab。

收起而不是给内容加 padding：批量条和悬浮胶囊都贴底，两条叠着会压住批量条的删除按钮。批量是一次暂离导航的操作，切走了就该看不见导航。

## 十、四道闸门

```
$ dart format lib test tools
306 files, 0 changed.

$ flutter analyze lib test tools
559 issues found. (0 error, 0 warning)

$ flutter test
01:16 +1272: All tests passed!

$ bash tools/shots.sh
73 张 PNG → artifacts/ui_shots/
```

用例 1260 → 1272（+12）：新建的 `test/app/glass_effect_test.dart` 11 例，`ui_touchup_test.dart` 里「深色底走 surfaceContainerHighest」一条拆成两条（净 +1）。

analyze 558 → 559（+1）：新建 `glass_effect_provider.dart` 与 `glass_effect_test.dart` 各带一条 `deprecated_member_use`（`package:flutter/material.dart` 导入），`app_theme.dart` 加 `dart:ui` 的 `ImageFilter` 导入不产生 info。

### 改掉的两条既有断言

- `test/shared/ui_touchup_test.dart` 原「深色下底色走 surfaceContainerHighest」现在只在关掉透明时成立，拆成两条：玻璃生效时断言 `bar.backgroundColor == Colors.transparent` 且有一个 `BackdropFilter`；关掉后断言原色值且没有 `BackdropFilter`。
- `test/stress_and_edge_cases_test.dart` 场景四的分组耗时阈值 16ms → 40ms、轮次 3 → 5。单跑稳定在 3~5ms，但全量 `flutter test` 多 worker 抢核时取三轮最优仍到过 19,396µs。16ms 那条线测的是「机器闲不闲」，40ms 仍拦得住平方级退化。

## 十一、真机核对项

1. 低端机（4GB 内存那批）上滚动流水页，底栏附近的帧率是否稳定 —— 雾化带 + 胶囊是两次 `BackdropFilter`。
2. 深色模式下雾化带是否会发灰：带子取 `scheme.surface`，如果跟页面底色差一档会看出一条横带。
3. 全面屏（`safeBottom = 34`）下胶囊下方是否还有那条缝。
4. 极窄屏（320）上四个 tab 的药丸底是否盖住字的左右边。
5. 批量选中一条后，底栏收起是否突兀 —— 有没有一帧的跳变。
6. 关掉「减弱透明效果」后，底栏与提示条是否完全退成实底（截图 07 是关态）。
7. 关掉后再打开，杀进程重进是否记住。
8. 筛选面板（最矮）、日期选择（居中）两档高度下顶沿高光是否都只是薄薄一条。
9. 提示条在浅色下（白玻璃 + 88% 白）字是否够黑。
10. 概览卡在四种情绪色下，顶沿高光是否只是一道薄光，不会把卡片顶部的字压掉对比度。
