# UI 精修第二批验证报告

> 版本 `0.2.1+10` ｜ 2026-11-29 ｜ 对应指令：`docs/UI_POLISH_PLAN_V2.md` 里的 A1 / A2 / A3 / B2 / C4 / D2
> 第一批（B1 键盘遮挡 / C2 分类色身份 / D1 趋势图点选）见 `docs/UI_POLISH_REPORT.md`。

## 一、总览

| 项 | 内容 | 状态 |
| --- | --- | --- |
| A1 | 自定义页面转场，替换 13 处 `MaterialPageRoute` | 完成 |
| A2 | 关键金额数字滚动 | 完成 |
| A3 | 图表有限帧入场动效 | 完成 |
| B2 | 删除可撤销（5 秒内原样写回） | 完成 |
| C4 | 进度条统一样式 | 完成 |
| D2 | 排行占比条视觉与聚焦态 | 完成 |

四件套：`dart format --set-exit-if-changed lib test tools` → 0 changed；`flutter analyze lib test tools` → **269 issues，error 0 / warning 0**；`flutter test` → **+731 All tests passed**；`bash tools/shots.sh` → **34 张全过**。

## 二、逐项

### A1 · 统一页面转场

**问题**：13 处 `Navigator.push` 全用 `MaterialPageRoute`，各跟随平台默认时长（Android 的 Zoom 转场 300ms，且把旧页横向缩到 95% —— 中文小字在缩放采样里发虚），与 `AppTheme.motionPage` 不是同一套拍子。

**改法**：新增 `lib/shared/utils/app_page_route.dart`（83 行），`AppPageRoute<T> extends MaterialPageRoute<T>`：

- 新页从 `Offset(0.06, 0)` 滑入 + 淡入，起始不透明度 **0.72**（不从 0 起，避免旧页整段透出重影）；
- 旧页被压住时左移 `Offset(-0.02, 0)`，形成层次而非整体平移；
- 只用平移，**不缩放**，文字不会发虚；
- `transitionDuration` 与 `reverseTransitionDuration` 都取 `AppTheme.motionPage`（240ms），曲线 `AppTheme.motionCurve`；
- **iOS / macOS 委托给 `CupertinoPageTransitionsBuilder`** —— 系统侧滑返回手势就长在那个转场里，换掉转场等于把手势一起换掉。

替换点：analytics / profile_drawer / project_detail / project_hub / backup_and_sync / category_manage / settings / account_list / add_transaction（`AppPageRoute<bool>`）/ draft_review / recurring_plan / snapshot / transaction_list，共 13 处。

**踩坑**：`CupertinoPageTransitionsBuilder` 不在 `material.dart` 里，必须 `import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;`，否则 `error creation_with_non_type`（app_page_route.dart:52）。

**测试**：`test/shared/utils/app_page_route_test.dart`（107 行 / 5 用例）—— 时长双向等于 `motionPage`、推入后 `pumpAndSettle` 收敛且 `hasScheduledFrame == false`、非 iOS 中途 100ms 的位移与不透明度落在设计区间、iOS 上出现 `CupertinoPageTransition`、pop 回首页收敛。
**踩坑**：首版断言 `find.byType(ScaleTransition), findsNothing` 会失败 —— 首页那条路由由 `AppTheme.pageTransitionsTheme` 接管，它内部的缩放不归被测路由管。改成直接量被测路由自己的 `SlideTransition.position.value.dx` 与 `FadeTransition.opacity.value`。

### A2 · 金额数字滚动

**问题**：摘要卡的金额换月时是硬切，`AnimatedSwitcher` 只做整块淡入淡出，数字本身没有「从旧值走到新值」的过程。

**改法**：`lib/shared/widgets/money_text.dart`（194 行）新增 `roll`（默认 `false`）与 `rollDuration`（默认 260ms）。`roll` 为真时用 `TweenAnimationBuilder<int>` 从当前值补间到 `cents`，内部 `_textOf(int)` 保持 `tabularFigures`、U+2212 真减号与符号规则完全不变。

- `TweenAnimationBuilder` 首帧会把 `begin` 补成 `end`，所以**没有「从 0 数上来」的入场**，只有「值变了才滚」；
- `summary_card.dart` 的 `AnimatedSwitcher` 加 `transitionBuilder`（淡入 + 0.16 位移），child key 从 `'$valueKey|$value'` 改成 `'$valueKey|value'` —— 数值变化交给 `MoneyText` 原位滚动，避免两套动画叠加；`MoneyText` 调用处加 `roll: true`；
- **只在摘要卡与对比卡开**。流水行不滚：一屏十几行同时滚既拖帧，也看不清哪笔变了。

**测试**：`test/shared/widgets/money_text_roll_test.dart`（93 行 / 5 用例）—— 首帧直接落终值不从 0 数上来、值变了 130ms 中间帧既不是旧值也不是新值、`roll: false` 直接跳、由正转负中间帧 `codeUnitAt(0) == 0x2212`、结束后 `hasScheduledFrame == false`。

### A3 · 图表有限帧入场

**问题**：趋势图、项目双柱图、逐月对比网格都是一次性出现，没有「数据长出来」的过程。

**改法**：

- `trend_chart.dart`（639 行）加 `SingleTickerProviderStateMixin` + `AnimationController _grow`（420ms）；`_labelFade = CurvedAnimation(parent: _grow, curve: Interval(0.55, 1, curve: motionCurve))`。柱高 `(plotHeight * ratio).clamp(2.0, plotHeight) * progress`（柱宽与圆角不变，从基线长上来），标签透明度跟 `labelFade`。`points.length` 变了才 `_grow.forward(from: 0)`，**只换选中月不重放**。`CustomPaint` 外包 `AnimatedBuilder`，只重建画布。
- `project_daily_chart.dart`（497 行）同构改造，`_DailyPainter.progress`。
- `month_compare_grid.dart`（184 行）每行包 `EntryFade(index: i, slide: 0.02)`，沿用既有的 18ms 级联。

三者都是**有限帧**：`dispose` 里释放控制器，动画结束即停，`pumpAndSettle` 与截图脚本不会挂。`shouldRepaint` 都补了 `progress` / `labelFade` 比对。

**测试**：`trend_chart_test.dart`（195 行）新增 2 例 —— 首帧 `hasScheduledFrame == true`、120ms 时 `painter.progress` 严格在 (0,1)、`pumpAndSettle` 后等于 1.0 且不再调度帧；只换 `selectedMonth` 不重放生长。

### B2 · 删除可撤销

**问题**：左滑删除只有确认框，删完就没了 —— 记账 App 里误删一笔要手抄回去。

**改法**：`transaction_list_view.dart`（487 行）在 `_confirmAndDelete` 删除成功后弹 `AppToast.success(context, '已删除「$label」', actionLabel: '撤销', onAction: ...)`，有效期 **5 秒**（`AppToast.actionDuration`）。撤销就是把这笔原样写回：**原 id、原金额、原账户**，DAO 的 `insertTransaction` 在同一个事务里重新应用它对余额的影响，等价于一次精确冲正 —— 不需要另算差值，也不会出现「余额回来了但账目版本没 bump」的中间态。

**关键取舍**：回调里**不能用 `ref`**。删除成功后 provider 会 `invalidateSelf`，这一行立刻被重建摘掉，`ref` 已随 Widget dispose；而撤销按钮是几秒后才点的。所以提前抓 `ProviderScope.containerOf(context, listen: false)` 的 `ProviderContainer` 与 `ScaffoldMessengerState` —— 前者跟着 `ProviderScope` 活，不跟着行活。

**测试**：`transaction_list_view_test.dart`（258 行）新增 2 例 —— 删除后点撤销：`txDao.getById('t1')` 非空、`accountDao.getById('acc-a').balanceCents == -2000`、`tx-tile-t1` 重新出现；SnackBar key `app-toast` 的 `action.label == '撤销'` 且 `duration == Duration(seconds: 5)`。

### C4 · 进度条统一样式

**问题**：四处进度条各写各的 —— 回本条 8 高、预算条 5 高、目标条 5 高、占比条 6 高，圆角 4 / 6 混用，底槽颜色有的取 `surfaceContainerHighest` 有的没取。同一个应用里四根条四种长相，用户读不出「它们是一类东西」。

**改法**：新增 `lib/shared/widgets/ledger_progress_bar.dart`（61 行）：两档高度 `thin = 6` / `thick = 10`，圆角一律 `height / 2`（完全圆头），底槽固定 `surfaceContainerHighest`，高亮色由调用方按语义给。替换 4 处：`project_card.dart` 的回本条（`thick`）/ 预算条 / 目标条，`project_pnl_card.dart` 的主条（`thick`）。

**口径规则未变**：`cumulative` 与 `mixed` 口径**仍然不显示回本进度条** —— 持续投入的项目给回本进度是假承诺。27 号截图里看不到条是对的。

**踩坑**：`barKey` 必须传给内部的 `LinearProgressIndicator`，不能挂在包装层 —— 现有测试都是 `tester.widget<LinearProgressIndicator>(find.byKey(...))` 直接读 `value`，key 落在包装层会全部取不到控件。

**测试**：`ledger_progress_bar_test.dart`（102 行 / 5 用例）—— thin 6 / thick 10、`ClipRRect.borderRadius == circular(height/2)`、底槽默认与传参两种、`valueColor.value` 透传、`value: null` 走不确定进度不崩。

### D2 · 排行占比条

**问题**：分类排行只有一根 6px 的细条，与 C2 的分类色身份没有联动，也没有任何可交互状态。

**改法**：`analytics_screen.dart`（489 行）的 `_RankRow` 改成 `StatefulWidget` + `_focused`：外层 `PressableScale > InkWell(key 'analytics-rank-tap-<id>') > AnimatedContainer`（140ms，聚焦时铺同色淡底 + `radiusField`）；序号与百分比在聚焦时切到分类色并加重；占比条改 `TweenAnimationBuilder<double>` 把高度从 6 过渡到 10，颜色取 `CategoryTint.foreground`、底槽取 `CategoryTint.background`（同色淡底）。

**测试**：`analytics_screen_test.dart`（338 行）新增 1 例 —— 点 `analytics-rank-tap-cat-food` 后 `analytics-rank-bar-cat-food` 的 `minHeight` 从 6 变 10，再点回 6。

## 三、测试与规模变化

| 项 | 第一批后 | 第二批后 |
| --- | --- | --- |
| 用例 | 711 | **731** |
| 测试文件 | 57 | **60** |
| `flutter analyze` | 260 info | **269 info**（error 0 / warning 0） |
| `lib` 文件 / 行 | 109 / 28,334 | **111 / 28,744** |
| `test` 文件 / 行 | 57 / 17,089 | **60 / 17,518** |

新增 269 条 info 的构成：168 `prefer_interpolation_to_compose_strings` + 97 `deprecated_member_use` + 2 `depend_on_referenced_packages` + 2 `unnecessary_import`，全部是 info 级。

新增测试文件 3 个、给已有文件补 5 例，全部在第二节列出。

## 四、截图核对（`artifacts/ui_shots/`，34 张）

- **01 / 15 首页**：分类色身份正常（餐饮绿 / 交通紫 / 购物红 / 居住蓝 / 娱乐粉 / 工资黄绿）。
- **06 / 17 分析**：点柱气泡贴在 11 月那根高柱右侧顶部（`_bubbleTop` 生效）；排行六行占比条按分类上色（居住蓝 74% / 进货红 20% / 购物粉 3% / 娱乐粉 2% / 餐饮绿 1% / 交通紫 0%），截图是未聚焦态所以条高 6 正常。前五根空柱是种子数据形状（只有当月有流水），不是坏图。
- **10 / 20 项目看板、26 项目详情**：回本 / 预算 / 目标三根条现在是同一套高度与圆角。
- **27 项目详情（cumulative）**：看不到回本进度条 —— 符合口径规则。
- A2 与 A3 在静态图里是终态，中间帧靠 Widget 测试守，不为了拍照把动画改成循环。

## 五、文件清单

| 文件 | 行数 | 动作 |
| --- | --- | --- |
| `lib/shared/utils/app_page_route.dart` | 83 | 新增 |
| `lib/shared/widgets/ledger_progress_bar.dart` | 61 | 新增 |
| `lib/shared/widgets/money_text.dart` | 194 | 改（`roll` / `rollDuration`） |
| `lib/features/dashboard/presentation/widgets/summary_card.dart` | 309 | 改（切换过渡 + `roll`） |
| `lib/features/analytics/presentation/widgets/trend_chart.dart` | 639 | 改（生长动画 + 气泡定位） |
| `lib/features/projects/presentation/widgets/project_daily_chart.dart` | 497 | 改（生长动画） |
| `lib/features/analytics/presentation/widgets/month_compare_grid.dart` | 184 | 改（`EntryFade`） |
| `lib/features/transactions/presentation/widgets/transaction_list_view.dart` | 487 | 改（删除撤销） |
| `lib/features/analytics/presentation/screens/analytics_screen.dart` | 489 | 改（排行聚焦 + 占比条） |
| `lib/features/projects/presentation/widgets/project_card.dart` | 533 | 改（进度条统一） |
| `lib/features/projects/presentation/widgets/project_pnl_card.dart` | 336 | 改（进度条统一） |
| `test/shared/widgets/money_text_roll_test.dart` | 93 | 新增 |
| `test/shared/widgets/ledger_progress_bar_test.dart` | 102 | 新增 |
| `test/shared/utils/app_page_route_test.dart` | 107 | 新增 |
| `test/features/analytics/trend_chart_test.dart` | 195 | 改（+2） |
| `test/features/analytics/analytics_screen_test.dart` | 338 | 改（+1） |
| `test/features/transactions/transaction_list_view_test.dart` | 258 | 改（+2） |

另有 13 个页面文件仅把 `MaterialPageRoute` 换成 `AppPageRoute` 并补一行 import。

## 六、APK

| 项 | 值 |
| --- | --- |
| 文件 | `dist/ledger-0.2.1+10-release.apk` |
| 大小 | 60 MB（59.8 MB） |
| versionCode / versionName | 10 / 0.2.1 |
| 包名 | `com.jisuzhang.ledger` |
| minSdk / targetSdk | 24 / 36 |
| 签名 | v2 + v3 均通过，v1 已关闭 |
| 证书 SHA-256 | `5871926ed2620b98e44ce63c9fdfad361d58e45056d83304968da055e771e198` |

六处版本号已同步：`pubspec.yaml` / `README.md` / `docs/RELEASE_CHECKLIST.md` / `settings_screen.dart` 的 `kAppVersion` / `backup_data_engine.dart` 的注释示例与 `appVersion` 默认值。

## 七、遗留

- 269 条 info 未清：168 条 `prefer_interpolation_to_compose_strings` 是历史代码里的 `'a' + b`，机械改插值会动 170 多行文案，留到一次专门的清理；97 条 `deprecated_member_use` 多为 Flutter 新版 API 迁移（`withOpacity` → `withValues` 之外的部分）。
- `cumulative` / `mixed` 口径的回本表达仍是「今日投入 / 收入 + 近 14 天双柱图」，没有横向进度语义 —— 这是产品决定，不是缺口。
