# 动效方案（V25）：把三处硬切补成过渡

> 基线 `0.3.1+31` ｜ `lib` 180 文件 49,343 行 ｜ `test` 124 文件 30,467 行 ｜ 1273 用例 ｜ analyze 559 条全 info
> 本方案只给判断与参数，不改代码。落地时按 M0 → M1 → M3 先走，M2 单独一批。

## 一、结论先说

这个 App 的动效问题**不是「动画太少」**，是**三处结构性硬切**加上**一处闭环没说完**：

| # | 位置 | 现状 | 用户感觉 |
| --- | --- | --- | --- |
| 1 | 底部 tab 切换 | `IndexedStack` 直接换 index，零过渡 | 整页瞬间换掉，像切了个 App |
| 2 | 复盘页三段切换 | `if (segment == ...)` 直接展开列表 | 内容瞬变，只有分段控件的高亮跳了 |
| 3 | 空态 ↔ 列表 | `if (rows.isEmpty) return _EmptyState(...)` | 记下第一笔或删掉最后一笔时整屏闪一下 |
| 4 | 记账保存 | toast + `navigator.pop(true)` 同时发生 | 按完「完成」，只有页面退场，没有「我记上了」的确认 |

所以方案的重点不在「加效果」，在**给状态变化补上它的形状**。反过来，已经做对的那些（入场递延、按压回弹、图表生长、数字翻滚）一条都不动 —— 它们现在的分寸是对的，再加重就是噪声。

## 二、现状盘点（已有的，不动）

| 动效 | 位置 | 时长 | 判断 |
| --- | --- | --- | --- |
| 列表入场递延 | `lib/shared/widgets/entry_fade.dart` | 18ms/档 ×6 + 200ms | 分寸刚好，`maxStagger = 6` 是「一屏能看清」的上限，不加 |
| 按压回弹 | `lib/shared/widgets/pressable_scale.dart` | 120ms，0.985 | 已换成 `Listener` 不吃手势，不改 |
| 数字翻滚 | `MoneyText.roll` | 260ms | 金额变化原位滚，不叠加淡入 —— 两层叠会变成「旧数淡出 + 新数从零滚上来」 |
| 图表生长 | `trend_chart.dart:94` `_grow` | 420ms | 柱从基线长、标签晚落，已做对 |
| 预算条生长 | `budget_ring.dart:61` | 200ms | 常驻元素，200ms 是不烦人的上限 |
| 环形图入场 | `donut_chart.dart` | 淡入 + 0.94→1 | 刻意不做扇区扫过（面积本身就是比例），这个决定是对的 |
| 页面转场 | `lib/shared/utils/app_page_route.dart` | 240ms | 平移不缩放（缩放让中文小字发虚），13 处 push 统一 |
| 骨架屏扫光 | `lib/shared/widgets/skeleton_box.dart` | 1200ms 循环 | 全项目唯一循环动画，且只在数据未到时存在 |

时长档位：`motionFast` 120 / `motionBase` 200 / `motionPage` 240 / `motionRoll` 260 / `motionChart` 420，曲线统一 `Curves.easeOutCubic`。

## 三、五条判据（后续每个改动都要过）

1. **动效只解释状态变化，不做装饰。** 判断标准：把这段动画删掉，用户是否还会知道发生了什么？会 —— 那它只是好看，可以留也可以不留；不会 —— 那它是信息的一部分，必须留。
2. **进入慢、退出快。** 进入 180ms 让位移被看见，退出 120ms 让位子赶紧让出来。反过来（退出慢）会让人等一堆正在消失的东西。
3. **有限帧。** 除骨架屏外不准有循环动画。挂循环会让 `pumpAndSettle` 永远等不到静止帧，测试直接挂死。
4. **位移只走 transform 与 opacity。** 不动 layout 属性（宽高、padding、字体），否则每帧触发布局，列表里会掉帧。唯一例外是删除时的高度塌陷 —— 本方案不做（见第九节）。
5. **必须过 `reduceMotion`。** 一律走 `motionDuration(context, d)` 或 `enabled: !reduceMotion(context)`，不许写裸 `Duration`。开了减弱动效的用户拿到的是「直接落终值」，不是「这段逻辑不执行」。

## 四、M0：补一档语言（0.5 人日）

`lib/app/config/app_theme.dart` 的动效常量为「组件内部变化」和「页面切换」各留了一档，但**没有「内容容器切换」这一档**：tab 换页、分段换段、空态换列表都是容器级变化，用 120 太急（位移看不清），用 200 太慢（切个 tab 等 200ms 会烦）。

```dart
/// 容器级内容替换（tab 换页 / 分段换段 / 空态↔列表）。
///
/// 为什么不复用 motionFast：120ms 里 6px 的位移只够眼睛感到「抖了一下」，
/// 读不出方向。为什么不复用 motionBase：切 tab 是高频动作，200ms 会让
/// 人觉得每次点都要等一等，而这个等待没有换来任何信息。
static const Duration motionSwap = Duration(milliseconds: 180);

/// 退出一律用它。进 180、退 120：让位要快。
static const Curve motionCurveExit = Curves.easeInCubic;
```

已有 `motionCurve`（`easeOutCubic`）当进入曲线用，不新增。

## 五、M1：底部 tab 切换（1 人日，收益最高）

### 现在

`lib/app/home_shell.dart:97` 是 `IndexedStack(index: _index, children: const [...])`，`_select(int next)`（:65-68）只 `setState(() => _index = next)`。四个页面状态（滚动位置、筛选条件、选中项）全靠 `IndexedStack` 保住，**这一点不能动**。

### 改法

在 `IndexedStack` 外面套一层 `_TabSwap`：`_index` 变化时让整个内容层从 `opacity 0.86` + 上移 `6px` 归位到 `1` + `0`，180ms。**只做入场，不做出场** —— 底部 tab 是平级关系，不该有「旧页淡出」那一层，两层叠在同一位置会出现重影。

```dart
// FadeTransition + SlideTransition 只包在 IndexedStack 外层。
// IndexedStack 每帧仍然只 paint 当前 index 那一页，所以 saveLayer 的成本
// 只作用于可见的一页，不是四页。
FadeTransition(
  opacity: Tween<double>(begin: 0.86, end: 1).animate(_curve),
  child: SlideTransition(
    position: Tween<Offset>(
      begin: const Offset(0, 0.012),
      end: Offset.zero,
    ).animate(_curve),
    child: IndexedStack(index: _index, children: const <Widget>[...]),
  ),
)
```

参数理由：

| 量 | 值 | 为什么不是别的 |
| --- | --- | --- |
| 起始不透明度 | 0.86 | 从 0 起会看到页面「黑一下」；0.72（页面转场那档）在整页尺度上太虚，tab 是同一层级的横向切换，不该比进出页面还重 |
| 位移 | 页高的 1.2%（844 屏 ≈ 10px） | 与 `EntryFade` 的 6% 不同：入场是「这一块刚出现」，tab 是「换了一整页」，位移要更小才不像在飞 |
| 方向 | 恒定向上 | 不做「左 tab 往左、右 tab 往右」的方向感。tab 是平级跳转，加方向等于编了一个不存在的层级 |
| 时长 | 180ms | 见 M0 |

### 顺带：当前 tab 药丸加 120ms 显隐

`_tab` 里的药丸（key `home-tab-pill-<tabKey>`）现在是 `if (active) Positioned.fill(...)` 硬显隐。改成 `AnimatedOpacity` + `AnimatedScale(0.96 → 1)`，120ms。**不做跨格滑动**：药丸是每个 tab 自己画的，要跨格移动得用 `AnimatedPositioned` + 逐格测量宽度，而 tab 宽度随字号与系统字体缩放变，测量会在切换语言/放大字体时错位。显隐已经够说明「我在这一页」。

### 代价

- `Opacity` 会触发一次 `saveLayer`，但只覆盖当前可见页。列表滚动时这个动画已经结束，不叠在滚动路径上。
- 现有 `test/app/glass_effect_test.dart` 断言 `home-tab-pill-home-tab-home` 存在、`home-tab-pill-home-tab-list` 不存在 —— 改成 `AnimatedOpacity` 后，非当前 tab 的药丸**仍在树上**（透明度 0），断言会失败。要么把断言改成「透明度为 0」，要么给非当前 tab 保持 `if (active)` 只给当前 tab 加 `AnimatedScale`。**推荐后者**：树上不留零透明节点，测试不用改，语义也更干净。

## 六、M2：复盘页三段切换（1.5 人日，单独一批）

### 现在

`lib/features/analytics/presentation/screens/analytics_screen.dart` 里三段（overview / detail / ranking）是**同一个 ListView 的 children**，用 `if (segment == ...) ...<Widget>[...]` 展开（:201 / :310 / :344）。切段时列表项整批替换，中间没有任何过渡；:195 只做 `controller.jumpTo(0)`。

### 为什么不能就地包 AnimatedSwitcher

`AnimatedSwitcher` 要一个 child，而这里是同一个 ListView 里的三个 `...[]` 片段。在 ListView 内部用 `AnimatedCrossFade` 也不行：crossfade 会同时构建两段并把高度取二者较大值，列表会瞬间变长再缩回去。

### 改法：三段拆成三个 ListView，外层 AnimatedSwitcher

```dart
AnimatedSwitcher(
  duration: AppTheme.motionSwap,
  switchInCurve: AppTheme.motionCurve,
  switchOutCurve: AppTheme.motionCurveExit,
  transitionBuilder: (Widget child, Animation<double> anim) => FadeTransition(
    opacity: anim,
    child: SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 0.008),
        end: Offset.zero,
      ).animate(anim),
      child: child,
    ),
  ),
  child: KeyedSubtree(
    key: ValueKey<AnalyticsSegment>(segment),
    child: <对应那段的 ListView>,
  ),
)
```

### 两处行为变化，必须一起认下来

| 变化 | 之前 | 之后 |
| --- | --- | --- |
| 滚动位置 | 三段共用一个 controller，切段时 `jumpTo(0)` 强制回顶 | 三段各持一个 controller，切走再切回来**回到原来的位置** |
| 切段瞬间 | 直接换内容 | 内容淡入 + 8px 上移归位，180ms |

「回顶」那条现在其实是个妥协：因为共用一个 controller，不 `jumpTo(0)` 会出现「overview 滚到一半切到 ranking，还停在半空中」。拆成三个 controller 之后这个问题自然消失，`jumpTo(0)` 可以删掉。这是真正的改进，不是副作用。

### 为什么位移给 0.008（比 tab 的 0.012 还小）

分段切换只换内容不换「容器身份」—— 用户还在复盘页，只是换了一段。位移再大就会读成「换了一页」。8px 在 844 屏上约 7px，刚好够察觉。

## 七、M3：记账保存的闭环（0.5 人日）

### 现在

`lib/features/transactions/presentation/screens/add_transaction_screen.dart:494 Future<void> _save()`，落库成功后连着做三件事（:564-569）：`FeedbackHelper.success()` 轻震动 → `AppToast.success(...)` → `navigator.pop(true)`。

toast 挂在 `ScaffoldMessenger` 上，pop 之后照样显示在列表页底部 —— 所以信息是有的，缺的是**按下那一刻的确认**：手指从「完成」抬起，页面立刻开始退场，中间没有任何「收下了」的回应。

### 改法：完成按钮内联确认 120ms

```dart
// 落库成功后先把按钮切成对勾，再让页面走。
// 120ms 是「够看见」和「不觉得卡」的交界：pop 的退场本身 240ms，
// 这 120ms 里退场还没开始，眼睛正好落在按钮上。
setState(() => _confirmed = true);
await Future<void>.delayed(const Duration(milliseconds: 120));
if (!mounted) return;
navigator.pop(true);
```

按钮内容用 `AnimatedSwitcher(duration: AppTheme.motionFast)` 换成 `Icon(Icons.check_rounded)` + 主色底。`_saving` 已经挡住了连点（:495 `if (_saving) return`），这里不需要再加锁。

### 为什么不是别的地方

试过但不采用的三个位置：

- **给整个页面加成功缩放/闪白**：记账页是每天进十几次的地方，这种「仪式感」第二周就变成拖累。
- **把 toast 提前到 pop 之前**：做不到，pop 是同步动作，toast 本来就跨页存活。
- **返回列表后让新行高亮一下**：列表是 `ListView.builder` 按时间倒序，新行一般在顶部，但如果用户记的是补录（日期在过去），新行在中间甚至不在首屏 —— 高亮一个看不见的行等于没做。

## 八、M4：空态 ↔ 列表（0.5 人日）

`lib/features/transactions/presentation/widgets/transaction_list_view.dart:129` 是 `if (rows.isEmpty) return _EmptyState(...)`，整屏硬切。记下第一笔、删掉最后一笔、筛选到没有结果，这三种时刻都会闪一下。

```dart
AnimatedSwitcher(
  duration: AppTheme.motionSwap,
  switchInCurve: AppTheme.motionCurve,
  switchOutCurve: AppTheme.motionCurveExit,
  child: rows.isEmpty
      ? const KeyedSubtree(key: ValueKey<String>('txlist-empty'), child: _EmptyState(...))
      : KeyedSubtree(key: const ValueKey<String>('txlist-list'), child: ListView.builder(...)),
)
```

关键：**只在「空 ↔ 非空」这条边界切换 key**，非空内部的任何刷新（改一笔、加一笔）key 不变，ListView 不重建、滚动位置不丢。`AnimatedSwitcher` 判的是 child 的 key，不是内容，所以这一点是自动成立的 —— 但必须写注释，否则下一个人会以为要按行数换 key。

## 九、M5：首屏区块入场（1 人日）

`EntryFade` 现在只用在流水列表（`transaction_list_view.dart:154/158/181`）。复盘页、设置页、项目页的卡片是一整屏同时出现，滚进去时没有任何层次。

改法很简单 —— 给卡片列表包 `EntryFade(index: i)`，参数一个不改（`slide = 0.06`、6 档递延、18ms 间隔都已有依据）。

**但要守住一条**：只给首屏本来就该看到的区块，不给「点开才展开」的内容。展开的内容用 `AnimatedSize` / `AnimatedContainer`（`breakdown_card.dart:433` 已经是这个模式），用 EntryFade 会让「我刚点的那个东西从下面浮上来」变成「整块重新入场」。

## 十、明确不做的七件

| 不做 | 理由 |
| --- | --- |
| Hero 共享元素（列表行 → 记账页） | 列表用 `ListView.builder` 复用 widget，同一个 tag 会同时挂在多行上直接抛异常；而且记账页是全屏表单不是详情页，元素没有对应物，飞过去的只是一块颜色 |
| tab 之间横向滑动跟随（PageView） | 要重写四个页的状态保持与返回逻辑（现在 `IndexedStack` 保状态是免费的），而收益只是「手势更顺」—— 底部 tab 的标准交互本来就是点选 |
| 滚动视差 / 折叠页头 | 记账应用一天翻十几次列表，页头跟着动会让人找不着「我现在在哪一页」 |
| 数字 count-up | `MoneyText.roll` 已经是原位滚动；再叠一层数字从 0 涨上来，中途会显示**错误的金额**。记账应用里显示一个瞬时错误的数，比没有动画糟得多 |
| 删除行的塌陷动画 | 见下条，成本与风险不成比例 |
| 列表增删的 AnimatedList | `_DismissibleRow.confirmDismiss` 必须 `return false`（返回 true 会抛「A dismissed Dismissible widget is still part of the tree」）。要做真塌陷得换成 `AnimatedList` + 本地维护两份数据，等于把「provider 是唯一真相」这条破掉 —— 为了 180ms 的收尾，不值得 |
| 循环 / 呼吸类动效（按钮脉冲、加载点） | 除骨架屏外全项目零循环。列表里挂循环会让 `pumpAndSettle` 永远等不到静止帧 |

## 十一、验证与测试影响

### 四道闸门（照旧）

```bash
dart format lib test tools
flutter analyze lib test tools
flutter test
bash tools/shots.sh
```

### 会被这批改动影响的现有测试

| 文件 | 风险 | 处理 |
| --- | --- | --- |
| `test/app/glass_effect_test.dart` | 药丸断言 `home-tab-pill-*` —— 若非当前 tab 也留在树上会失败 | 按 M1 的推荐做法（只给当前 tab 加 `AnimatedScale`），树上不留零透明节点，断言不动 |
| `test/features/transactions/transaction_list_view_test.dart` | 空态断言可能在 AnimatedSwitcher 的交叉淡入中同时命中新旧两层 | 断言前补 `pump(AppTheme.motionSwap)`；两层的 key 不同（`txlist-empty` / `txlist-list`），不会真的同时找到两个同名 widget |
| `test/features/analytics/*` | 分段切换后三段各自持 controller，`jumpTo(0)` 断言（如有）会失效 | 全局搜 `jumpTo` —— 现有测试没有对它的断言（已核） |
| `test/features/transactions/add_transaction_*` | 保存后多出 120ms 延迟 | 用 `pumpAndSettle` 的用例无影响；用固定 `pump(Duration)` 的用例要 +120ms |

### 截图

`tools/shots.sh` 的 73 张图在动画结束态取，不受影响。但要人工核对三处：`63-home-shell.png`（切到流水页后应已归位）、`06-analytics.png`（overview 已淡入完）、空态那几张（应只有一层）。

### 真机核对清单（落地后给）

1. 连点四个 tab 十次，每次都应「换页 + 轻微上浮」，不能出现两层页面同时可见
2. 复盘页三段来回切，切回 overview 时滚动位置**保留**（这是行为的变更，要确认不是 bug）
3. 记一笔 → 完成后看「完成」按钮有没有先变对勾再退场；连记三笔不觉得卡
4. 删掉最后一笔 → 空态应淡入而不是闪一下
5. 设置 → 外观 → 减弱动效 → 开：以上五处全部瞬时到位，不出现「半透明停住」
6. 低端机（或开发者选项限帧）上滚流水列表，帧率不低于改前

## 十二、分批与工作量

| 批 | 内容 | 人日 | 风险 |
| --- | --- | --- | --- |
| M0 | 两个 token（`motionSwap` / `motionCurveExit`） | 0.5 | 无 |
| M1 | tab 切换 + 药丸显隐 | 1 | 低（只裹一层，不动 IndexedStack） |
| M3 | 保存闭环 120ms | 0.5 | 低 |
| M4 | 空态 ↔ 列表 | 0.5 | 低（key 边界要写清注释） |
| M5 | 首屏区块入场 | 1 | 低（复用 EntryFade） |
| M2 | 复盘三段拆 ListView | 1.5 | 中（结构改造，滚动位置行为变化） |
| — | 四道闸门 + 测试修补 + 截图核对 | 1.5 | — |
| 合计 | | **6.5** | |

**建议顺序：M0 → M1 → M3 → M4 → M5 → M2。** 前四批加起来 2.5 人日，把「硬切」里最刺眼的三处解决掉；M2 单独一批，因为它是唯一会改变现有行为的（滚动位置保留）。

## 十三、一句话判据

做完之后，判断这批值不值的标准只有一条：**遮住屏幕，只靠手感，用户能不能说出「刚才发生了什么」**。tab 换了页、记上了一笔、这一屏空了 —— 三件事都该有对应的手感。如果加完只是「看起来更活泼」，那就不算做完。