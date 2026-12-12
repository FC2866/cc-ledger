# 玻璃拟态与底部雾面 —— 实施方案 V1

版本基线：`0.3.1+28` · `lib` 172 文件 46,670 行 · `test` 121 文件 1,260 用例 · 截图 73 张

> **状态：P0 / P1 / P2 / P3 / P4 / P6 / P7 已全部落地，P5（顶部贴边玻璃）按方案里的理由不做。**
> 落地后：`lib` 180 文件 49,386 行 · `test` 124 文件 30,451 行 · 1,272 用例全绿 · 73 张截图。
> 落地报告见 `docs/GLASS_MORPHISM_REPORT_V1.md`。
证据来源：用户提供的两张参考图（浅色界面 1151×2560）+ 本仓库 `lib/app/home_shell.dart`、`lib/app/config/app_theme.dart` 全量阅读

---

## 一、先把话说清楚：你要的那个东西有三个名字

你描述的「导航栏附近有渐变的雾面」，在 iOS / 设计圈里不是一个效果，是三层叠在一起：

| 名字 | 它干的事 | 参考图里的位置 | 我们现在的状态 |
|---|---|---|---|
| **Scrim（雾化渐隐带）** | 一条从全透明渐变到底色的带子，把滚动到栏下的内容「压」下去，制造景深 | 胶囊下方 ~100px 那条白雾 | **完全没有** |
| **Glassmorphism（玻璃拟态）** | 半透明底 + 背后真实模糊 + 极细描边 + 大圆角，让人看见「下面还有东西」 | 底部白色胶囊本体 | 有，但是**全库唯一一处**（`home_shell.dart:174`） |
| **Soft UI / 微拟态** | 1px 内高光边 + 极浅内阴影，让扁平面「微微鼓起来」 | 顶部白卡与橙卡的边缘 | 只有 `panelDecoration(topSheen:)` 一点点 |

所以这次不是「加个模糊」，而是**把一套材质语言铺开**：雾（scrim）、薄（半透明）、边（hairline）、光（内高光）。

### 参考图逐项拆解（可直接对照取值）

| 元素 | 观感取值 | 我们的对应物 |
|---|---|---|
| 页面底 | 暖白 `#F5F3F0` 一类，不是纯白 | `_lightBase #F6F7FA`（偏冷一点点，可接受） |
| 内容卡 | 纯白、圆角 ~20~22、**几乎无描边**、靠极淡大范围投影浮起 | `panelDecoration` 浅色：白底 + `0x0D1A1B21` blur 16 + hairline α0.5 ✔ 已经很像 |
| 底部胶囊 | 高度 ~64、左右留白 16、**纯白 α≈0.72~0.85**、背后内容隐约可见 | 高 64 / 留白 16 / 白 α0.92 → **偏实**，透不出来 |
| 胶囊描边 | 0.5px 极轻，几乎看不见但存在 | `outlineVariant α0.9` → **偏重** |
| 选中项 | 实心橙胶囊 + 白字，未选中纯灰字无底 | 只有图标 + 文字变色，**没有胶囊底** |
| 高饱和渐变 | 只给品牌主卡与选中态 | `highlightGradient` 很淡，`brandAccent` 只用于零散强调 |

---

## 二、为什么必须分批：一个硬性能事实

`BackdropFilter` 在 Flutter 里等价于一次 `saveLayer` + 全屏重采样，成本**与该层的像素面积成正比**，而且它迫使父层每帧重新合成。经验值：

- 1 处 390×64 的模糊：几乎无感
- 2~3 处：中端机 60fps 仍稳，高端机无感
- 4 处以上，或叠在 `ListView` 滚动路径上：中低端机开始掉帧，掉帧表现为「滚动发涩」而不是「卡死」，最难查

所以要**先做不用模糊的部分**：渐变、半透明、描边、内高光——这四样加起来已经能拿到参考图 80% 的质感，成本是 0 个 `saveLayer`。模糊放最后，且带开关。

---

## 三、P0：先把 token 定下来（后面每一批都引用它）

全部加进 `lib/app/config/app_theme.dart`，不进任何页面的私有常量。

### 3.1 透明度（分浅/深两套，深色必须更低）

| token | 浅色 | 深色 | 说明 |
|---|---|---|---|
| `glassFillLight` | `Colors.white α 0.72` | — | 参考图胶囊的薄度；比现在的 0.92 薄一档 |
| `glassFillDark` | — | `_darkSurface #1C1C1E α 0.60` | 深色**不能**用白 α，会发灰发脏 |
| `glassBorderLight` | `outlineVariant α 0.5` | — | 比现在的 0.9 轻一半 |
| `glassBorderDark` | — | `Colors.white α 0.06` | 深色靠「白描边」而不是深描边勾边 |
| `glassHighlight` | `Colors.white α 0.55`，1px，只在上沿 | 同左但 α 0.10 | 微拟态的内高光，P6 用 |

### 3.2 模糊档位

```dart
/// 玻璃背后的模糊强度。12 是现有底栏在用的值（看得出在动、读得清字）；
/// 再大就开始「糊成一片」，小到 6 以下则看不出层次，只剩一块半透明白。
static const double blurSm = 6;   // 小面积浮起层（toast、chip）
static const double blurMd = 12;  // 底栏、AppBar（现有值，保持不变）
static const double blurLg = 20;  // 全屏浮层（抽屉遮罩、sheet 顶沿），慎用
```

### 3.3 雾化带（Scrim）

```dart
/// 底部雾化渐隐带：从全透明渐变到页面底色，把从胶囊下面滚过去的内容压下去。
/// 三段而不是两段：0 → 0.68 之间要「先慢慢起雾」，最后 30% 才压到底色。
/// 两段线性会在中间出现一条能看见的「分界」，这是最常见的翻车点。
static const List<double> scrimStops = <double>[0.0, 0.45, 1.0];
static const List<double> scrimAlphas = <double>[0.0, 0.68, 1.0];

/// 雾化带总高 = 胶囊 64 + 间隙 14 + 羽化 28 + 安全区。
/// 羽化 28 是让渐变最后一档（α 1.0）不贴着胶囊边缘，否则会看见一条硬边。
static const double scrimHeight = 106;
```

---

## 四、分批实施

### P1 · 底部雾化渐隐带（先做这个，收益/成本比最高）

**改哪里**：`lib/app/home_shell.dart` 的 `Stack`，在 `_FloatingTabBar` 之前插一层。

```dart
// 顺序很重要：雾化带必须在胶囊【下面】，否则会把胶囊自己也糊掉。
Positioned(
  left: 0,
  right: 0,
  bottom: 0,
  child: IgnorePointer(  // 它只是视觉层，绝不能吃掉滚动与点击
    child: _BottomScrim(scheme: scheme, bottomInset: MediaQuery.viewPaddingOf(context).bottom),
  ),
),
Positioned(left: 0, right: 0, bottom: 0, child: _FloatingTabBar(...)),
```

`_BottomScrim` 本体：

```dart
class _BottomScrim extends StatelessWidget {
  const _BottomScrim({required this.scheme, required this.bottomInset});

  final ColorScheme scheme;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const ValueKey<String>('home-scrim'),
      height: AppTheme.scrimHeight + bottomInset,
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: AppTheme.scrimAlphas
                .map((double a) => scheme.surface.withValues(alpha: a))
                .toList(growable: false),
            stops: AppTheme.scrimStops,
          ),
        ),
      ),
    );
  }
}
```

**关键决策**：
1. **不加模糊**。这一层纯渐变，0 个 `saveLayer`，滚动手感零影响。参考图那条雾里其实也只有很轻的模糊，肉眼分不出。
2. **颜色取 `scheme.surface`**，就是 `Scaffold.backgroundColor`。任何偏差都会在页面底部露出「一块颜色不一样的带子」。
3. **不改任何现有页面的 `bottom: 96` 留白**。雾化带是覆盖层，不参与布局；96 是「最后一屏滚动到底时内容不被胶囊挡」的既有事实标准，动它等于重排全部四个 tab。

**代价**：半个工作日（含 320 与深色核对）。**风险**：低。

**已知冲突点**：`transaction_list_screen.dart:396/404` 批量模式 `bottom: 16` —— 批量操作条会落在雾化带里，被压得偏淡。P1 落地时必须一起看这条，必要时批量模式把 scrim 高度减半或直接关掉。

---

### P2 · 玻璃材质 token 化（把唯一那处整理成可复用的）

**改哪里**：`app_theme.dart` 新增 `glassDecoration()`；`home_shell.dart:174` 那条内联写法搬进 token。

```dart
/// 玻璃材质：半透明底 + 极细描边 + 大圆角。
/// 注意它**不含模糊** —— 模糊必须由调用方自己包 BackdropFilter，
/// 因为 Blur 的 sigma 要跟着「这层盖住的是什么」调，不能一刀切。
static BoxDecoration glassDecoration(
  ColorScheme scheme, {
  double radius = radiusPill,
  double lightAlpha = 0.72,
  double darkAlpha = 0.60,
  Color? tint,
}) {
  final bool isDark = scheme.brightness == Brightness.dark;
  final Color base = isDark ? const Color(0xFF1C1C1E) : Colors.white;
  final Color fill = tint == null
      ? base.withValues(alpha: isDark ? darkAlpha : lightAlpha)
      : Color.alphaBlend(tint.withValues(alpha: isDark ? 0.10 : 0.08), base)
          .withValues(alpha: isDark ? darkAlpha : lightAlpha);
  return BoxDecoration(
    color: fill,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      color: isDark
          ? Colors.white.withValues(alpha: 0.06)
          : scheme.outlineVariant.withValues(alpha: 0.5),
      width: 0.5,
    ),
  );
}

/// 把「玻璃 + 模糊」包成一层，省得每个调用点重复写 ClipRRect → BackdropFilter。
/// sigma 传 AppTheme.blurSm / blurMd 档位，不要传裸数字。
static Widget glassLayer({
  required Widget child,
  required double radius,
  double sigma = blurMd,
}) {
  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: BackdropFilter(
      filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
      child: child,
    ),
  );
}
```

**收益**：此后所有玻璃只有一个定义，深色退化只改一处；`BackdropFilter` 因此变成「只能在 `glassLayer` 里出现」的可审计事实（可以写条测试数它的出现次数）。

**代价**：小半天，纯重构，行为不变。**验收**：63~67 五张壳层截图必须与改动前**逐像素一致**（除胶囊薄了一档）。

---

### P3 · 底栏选中态：从「变色」升级成「药丸」

这是参考图给我们最大的一处可借鉴点。现状（`_tab`）：图标 + 中文，选中只换颜色和字重。

**方案 A（稳）**：保留竖排 icon+label，选中项加一层 `tint` 药丸底。

```dart
AnimatedContainer(
  duration: AppTheme.motionBase,
  curve: AppTheme.motionCurve,
  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
  decoration: active
      ? BoxDecoration(
          color: scheme.primary.withValues(alpha: isDark ? 0.18 : 0.12),
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        )
      : null,
  child: Column(...),
)
```

**方案 B（贴参考图）**：选中项整块换成实心 `brandAccent` 药丸 + `onBrand` 黑字，药丸宽 ~76、高 40，横向撑满一个 `Expanded`。视觉冲击最大，但**改变 tab 的语义**（从「四个等宽图标位」变成「一个滑动的滑块」），暗示可以左右滑动切换——而我们没有滑动切页。

**推荐 A**。理由写进代码注释：药丸只做强调，不做「可滑动」的承诺。

**注意**：现有 4 个 tab 的 `ValueKey`（`home-tab-home` / `home-tab-list` / `home-tab-analytics` / `home-tab-settings`）在 `home_shell_test`、`profile_drawer_test`、`capture_test.dart` 里都被引用，**一个都不能动**；中央 `_addSize = 62` 的占位 `SizedBox` 也不能动，否则 FAB 会压到「复盘」。

**代价**：半天。**风险**：中（`AnimatedContainer` 在 `InkResponse` 的 splash 下面会被裁切，要把药丸放在 `InkWell` 之外、`Material` 之内）。

---

### P4 · 浮起层玻璃化（真正「多用几处」，但每屏最多两处）

按收益排序，逐个评估而不是全上：

| 目标 | 值不值得 | 理由 |
|---|---|---|
| 底栏（已有） | 必须 | 唯一常驻浮起层 |
| `AppToast`（`app_toast.dart:122`） | **值得** | 它浮在内容上且会消失，玻璃化天然合理；`blurSm` + 白 α0.82 |
| BottomSheet 顶沿（筛选 / 分类选择 / 键盘选择器） | **值得** | 只给顶条（高 56）做玻璃，body 保持实底 —— 全屏玻璃 sheet 会看不清表单 |
| 抽屉右缘（`profile_drawer.dart`） | 谨慎 | 抽屉宽度 `min(66%, 320)`，玻璃会让背后 tab 页透出来，分神；建议只给最右 8px 的渐变羽化，不做模糊 |
| FAB / 中央加号（`_AddButton`） | 不做 | 它要「凸起 + 按压反馈」，玻璃会削弱它的实体感 |
| 内容卡（概览 / 构成 / 连续记账） | **明确不做** | 玻璃卡在长列表里 = 每卡一个 `saveLayer`；而且账本 App 的金额可读性优先，背后透出数字是事故 |

**硬规则写进注释**：同一屏可见的 `BackdropFilter` ≤ 2；任何在 `ListView.builder` 的 item 里出现的 `BackdropFilter` 一律驳回。

**代价**：1 天（含 sheet 顶沿的滚动粘连处理）。

---

### P5 · 顶部贴边玻璃（滚动联动，成本最高）

参考图顶部那条标题区是**实色**的，并没有做玻璃 —— 所以这条其实是我们自己加的选项。

做法：`PageHeader` 上方叠一层高 56 的玻璃条，透明度由 `ScrollController.offset` 在 0~24 之间线性插值（0 = 全透明，24 = 玻璃满）。需要一个 `NotificationListener<ScrollNotification>` 或 `ScrollController`，四个 tab 页各接一次，或提到 `HomeShell` 统一分发。

**为什么放最后**：它需要跨页共享滚动状态，是这批里唯一会动到「页面结构」而不是「装饰」的改动；而且 34 号大标题滚上去之后留下的空白区域如何处理（标题淡出 / 缩小吸顶）是一个独立的设计问题，不该和材质混在一起做。

**代价**：1.5~2 天。**建议**：本轮不做，等 P1~P4 上线看过真机再说。

---

### P6 · 微拟态（「拟态玻璃」里那个「拟」）

你原话是「拟态玻璃」，Google 那个词是 `Neumorphism`（新拟态：凸起/凹陷的软塑料感）。它和玻璃拟态是**两套**语言，硬融会脏。我建议只借它最安全的一招：**内高光边**。

```dart
/// 微拟态：上沿一道 1px 白色内高光，让人感觉这张卡「微微鼓起来」。
/// 只在上沿，不做四周 —— 四周内阴影在深色模式下会变成一圈脏灰。
static BoxDecoration softPanelDecoration(
  ColorScheme scheme, {
  double radius = radiusCard,
}) {
  final bool isDark = scheme.brightness == Brightness.dark;
  final BoxDecoration base = panelDecoration(scheme, radius: radius);
  return base.copyWith(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[
        Colors.white.withValues(alpha: isDark ? 0.06 : 0.55),
        (base.color ?? scheme.surface).withValues(alpha: 0.0),
      ],
      stops: const <double>[0.0, 0.045],
    ),
  );
}
```

用在**一处**：首页概览卡（`summary_card.dart`）。用两处以上就是「每张卡都在发光」，等于都没发 —— `panelDecoration(topSheen:)` 的注释里已经写过这句教训。

**代价**：2 小时。

---

### P7 · 降级：一定要有「关掉」的开关

玻璃是纯粹的视觉开销，机型差异极大。两件事：

1. **跟随系统**：`MediaQuery.disableAnimationsOf(context)` 为真时不启用模糊（只留半透明底，仍然好看）。用户开了「移除动画」通常也愿意省电。
2. **设置里给一个开关**：`账本设置 → 外观 → 减弱透明效果`，落库走现有 `settings` 表（和 `dashboardLayout` 一样的模式），默认关。开的时候 `glassLayer` 直接返回 `child`，不建 `saveLayer`。

**代价**：半天（含 provider + 设置项 + 一行持久化）。

---

## 五、取值表（三档屏都要过）

| 场景 | 浅色 | 深色 | 320px 窄屏 |
|---|---|---|---|
| scrim 高度 | 106 + inset | 同上 | 同上（与宽度无关） |
| 胶囊宽留白 | 16 | 16 | **12**（320 下 16+16 只剩 288 给四个 tab，图标会被挤） |
| 胶囊填充 | 白 α0.72 | `#1C1C1E` α0.60 | 同浅色 |
| 描边 | `outlineVariant` α0.5 / 0.5px | 白 α0.06 / 0.5px | 同 |
| blur sigma | 12 | **8**（深色下 12 会让深灰糊成一片黑，层次反而丢） | 12 |
| 选中药丸 | `primary` α0.12 | `primary` α0.18 | 横向 padding 10 → 8 |

---

## 六、性能守则（六条硬规则，写进 `app_theme.dart` 的注释）

1. 同屏可见 `BackdropFilter` ≤ 2。
2. `BackdropFilter` 禁止出现在 `ListView` / `GridView` 的 item builder 里。
3. 模糊层必须被 `RepaintBoundary` 或至少 `ClipRRect` 夹住面积 —— 否则 `saveLayer` 会吃到全屏。
4. 玻璃层必须 `IgnorePointer`（纯装饰不吃手势），除非它本身就是可点的容器（如胶囊）。
5. sigma 只能取 `blurSm / blurMd / blurLg` 三档，不允许裸数字（`grep 'ImageFilter.blur'` 结果必须是集中出现的）。
6. 深色模式 sigma 要比浅色小一档，因为深色下对比度天然低，糊起来的观感损失更大。

---

## 七、测试与截图

| 层 | 加什么 | 为什么 |
|---|---|---|
| Widget 测试 | `home_scrim_test.dart`：① `home-scrim` 存在且高度 = `106 + viewPadding.bottom`；② 它是 `IgnorePointer`（用 `tester.tap` 点在 scrim 区域内仍能触发下层列表滚动）；③ 320×568 下四个 tab key 仍全部命中 | scrim 是覆盖层，最怕吃掉手势 |
| Widget 测试 | `glass_decoration_test.dart`：`glassDecoration` 在浅色 / 深色下的 `color.alpha` 与 `border.width` 断言 | token 是唯一真源 |
| 反向测试 | 「`ImageFilter.blur` 全库出现次数 == 1」（读源码字符串）—— 现在这条能过，加第二个就会红，逼着人走 `glassLayer` | 性能守则#1 的自动化护栏 |
| 截图 | 重出 63 / 64 / 65 / 66 / 67（壳层五张）+ 15 / 18 / 33（浅色族）+ 13（320） | 基线只在这些张上有肉眼变化 |
| 截图守门 | `docs/UI_SHOTS.md` 追加一条：「scrim 覆盖区的最后一次滚动位置，内容必须能被压到底色，不能看见硬边」 | 肉眼验收的唯一办法 |

**不改**：任何金额、余额、数据库、备份格式。这批 **0 行** 数据层改动，`kDatabaseVersion` 保持 8，`formatVersion` 保持 2。

---

## 八、代价汇总与推荐顺序

| 批次 | 内容 | 工时 | 风险 | 建议 |
|---|---|---|---|---|
| P0 | token 定义 | 0.5 天 | 无 | 必做 |
| **P1** | **底部雾化带** | **0.5 天** | 低 | **第一批就做，最接近你给的图** |
| P2 | 玻璃 token 化 + 迁移 | 0.5 天 | 低 | 与 P1 同批 |
| P3 | 选中药丸 | 0.5 天 | 中 | 第二批 |
| P4 | 浮起层玻璃化（toast / sheet 顶沿） | 1 天 | 中 | 第二批 |
| P6 | 微拟态内高光（一处） | 0.25 天 | 低 | 顺手 |
| P7 | 减弱透明效果开关 | 0.5 天 | 低 | 与 P4 同批 |
| P5 | 顶部贴边玻璃 | 1.5~2 天 | 高 | **本轮不做** |

**两个批次就能覆盖你看到的那张图**：第一批（P0+P1+P2，约 1.5 天）拿到雾化景深；第二批（P3+P4+P6+P7，约 2.25 天）拿到玻璃语言的铺开与可控降级。合计约 4 个工作日。

---

## 九、验收口径（做完怎么算过）

1. `dart format --set-exit-if-changed lib test tools` → 0 changed。
2. `flutter analyze lib test tools` → 0 error / 0 warning（现有 558 条 info 允许继续存在）。
3. `flutter test` → 从 `+1260` 只增不减。
4. `bash tools/shots.sh` → 73 张全出，肉眼过 63~67、15、13。
5. 真机（中低端安卓）滚首页时无涩感；开着「减弱透明效果」时无法感知差异，只有观感变实。
6. 深色模式下没有「一圈脏灰边」；320×568 下四个 tab 文字不换行、不被裁。

---

## 十、明确不做的事（写下来免得以后扯皮）

- 不给内容卡做玻璃（可读性 + 性能双输）。
- 不做「整页高斯模糊背景图」（那是另一套风格，和我们极简记账冲突，且每帧一次全屏 `saveLayer`）。
- 不做 4 个 tab 可左右滑动的 page view（改动巨大，且会与现有 `IndexedStack` 的状态保持策略打架）。
- 不动任何 `ValueKey`（测试与无障碍都靠它们）。