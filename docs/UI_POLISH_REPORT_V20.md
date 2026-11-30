# V20 减法批：首页摘掉流水列表，流水页把「今天」加重

> 版本 `0.3.1+28` ｜ `lib` 172 文件 46,670 行 ｜ `test` 121 文件 29,673 行 ｜ 1233 用例全绿 ｜ 73 张截图

## 一、这次为什么改

两条需求，一条是「减」，一条是「加」：

1. **首页最下方的流水列表整块删掉**。「我们已经有单独的流水页面了，没必要在主页多展示流水。」
   首页现在有四块内容（页头、概览卡、构成图、连续记账），第五块又是列表 —— 首屏滚动条的
   长度一半花在一个只显示 20 条的预览上，而那个列表点进去就是流水页。同一份数据维护两处
   渲染路径，改一处样式要改两边，还没人看得全。
2. **流水页把「今天」那一组加重**。「流水页面应该加重展示当日的流水，稍微加重强调一下即可，
   这样更直观。」流水页按天分组，一天一组标题行。之前的标题行十天长得一模一样，翻到今天
   要先读日期才能确认自己在哪。

## 二、首页：删掉的是整条链路，不只是一个 widget

删一个 UI 块很容易，难的是不留下悬空的入口。这一批一共删了五层：

| 层 | 位置 | 删了什么 |
| --- | --- | --- |
| 渲染 | `dashboard_screen.dart` 的 `_HomeScroll` | `_TransactionList`、`_ListCollapsedHint`、`_EmptyState`、`_ErrorState`、`_kDashboardPreviewLimit` 全部删除；ListView 的 children 只剩 `header` / `SummaryCard` / `RecurringDueBanner` / `_HomeBreakdown` / `StreakCard` |
| 开关 | `settings_screen.dart` | 整个 `SwitchListTile(key: 'settings-dashboard-recent')` 删除 |
| 状态 | `dashboard_layout_provider.dart` | `recentKey` 常量与 `setShowRecentList` 删除，`build()` 从 `Future.wait` 三键降到两键 |
| 导入 | `dashboard_screen.dart` 头部 | 六个不再使用的 import：`category_model` / `transaction_tile` / `dashboard_providers` / `empty_state_widget` / `entry_fade` / `skeleton_box` |
| 截图 | `capture_test.dart` | `62 dashboard list collapsed` 整个 testWidgets 与它的 `dashboard_layout_provider` import |

### 为什么 `showRecentList` 字段还留着

删掉的是**入口**，不是**字段**。理由有三个：

- `DashboardLayout` 的 `copyWith` / `==` / `hashCode` 都按三字段写，删字段要动三个方法加
  所有构造点，而收益是零 —— 没人再读它。
- 老用户盘上还留着 `settings.dashboard.recent` 这个键。字段留着、默认 false、`build()` 不再读它，
  结果是「盘上有键但不生效」。这比「读出来是 true 于是那块又冒出来」安全得多，也不需要迁移。
- 万一以后要加回来，字段名与序列化键都还在，不用再走一次「加字段 → 写迁移」。

对应地，`test/app/dashboard_layout_provider_test.dart` 里专门有一个用例钉这件事：
**盘上残留 `'settings.dashboard.recent': '1'` 时，`build()` 读出来仍然是 false**。

## 三、流水页：今天那一组的三处加重

改在 `lib/features/transactions/presentation/widgets/transaction_list_view.dart` 的 `_DayHeader`：

```dart
final bool isToday =
    group.dayStartMs == dayStartOf(DateTime.now().millisecondsSinceEpoch);
```

| # | 改了什么 | 具体值 |
| --- | --- | --- |
| 1 | 分组顶部分隔线换主色 | `isToday ? scheme.primary.withValues(alpha: 0.45) : scheme.outlineVariant.withValues(alpha: 0.5)` |
| 2 | 日期前插一根竖条 | `Container(key: 'tx-day-today-dot', width: 3, height: 13, margin-right 7, primary, radius 2)` |
| 3 | 日期与净额提亮加粗 | 颜色 `isToday ? onSurface : onSurfaceVariant`，字重 `w600`（非今天为 null，跟随默认） |

### 为什么只有三处，不加整块底色

V13 已经用截图验过一次：给分组加整块 `primary.withAlpha(0.08)` 的底色，列表会立刻被切成
五张卡片，行与行之间的连续感消失，而且和「今天的账是特殊状态」这个语义不符 —— 今天只是
时间上的一个位置，不是一种状态。竖条 + 字重 + 细分隔线是「标记」，底色是「分区」。

竖条高度取 13 是量出来的：日期文字 12 号，行高约 16，竖条比字高一点点视觉上才与文字同高。

## 四、验证

```bash
dart format lib test tools      →  Formatted 291 files (0 changed)
flutter analyze lib test tools  →  511 issues, 0 error 0 warning
flutter test                    →  00:30 +1213: All tests passed!
bash tools/shots.sh             →  73 张 PNG
bash tools/build_apk.sh         →  dist/ledger-0.2.8+25-release.apk
```

511 条 info 的构成：352 `prefer_interpolation_to_compose_strings` + 155 `deprecated_member_use`
+ 2 `depend_on_referenced_packages` + 2 `unnecessary_import`。比 V19 的 509 多 2 条，全部是
新文件里的 `package:flutter/material.dart` 废弃提示（Flutter 3.50 起官方拆到 `material_ui`），
全项目统一保留旧导入，等生态跟上再迁。

### 测试的增删

| 文件 | 变化 |
| --- | --- |
| `test/app/dashboard_layout_provider_test.dart` | 整份重写，6 例（原 4 例）。新增「盘上残留 recent 键不再被读」 |
| `test/features/dashboard/summary_card_hierarchy_test.dart` | 最后一个用例从「骨架屏」改成「加载中画占位符」，用 `Completer<DashboardSummary>` + `dashboardSummaryProvider.overrideWith` 钉住 loading |
| `test/features/dashboard/dashboard_rhythm_cards_test.dart` | 「首页是一个整页滚动的 ListView」用例去掉 `if (list.evaluate().isNotEmpty)` 守卫，改成断言 `dashboard-list` 不存在 |
| `test/features/transactions/transaction_list_view_test.dart` | 追加 2 例（共 13 例）：竖条只出现在今天；今天文字更重更亮 |

## 五、踩到的坑

1. **占位符用例失败，但错的是断言不是代码**。原断言是「`--` 出现 3 处、`0.00` 一处都没有」。
   删掉流水列表后涉及两个 provider：`dashboardSummaryProvider`（被 `Completer` 钉在 loading）
   与 `dashboardBalanceAsyncProvider`（读账户列表，内存库走 microtask，首帧就有值）。于是
   支出/收入是 `--`，结余是真实的 `0.00`。断言要么改成 2 处，要么把账户列表也钉住。
   选了前者：结余画真值是正确的，把它算进「占位符」等于要求一个已经拿到数的区块假装在加载。
   `0.00` 的检查也相应收窄到 `summary-expense` / `summary-income` 两个 key 的子树里。
2. **`tools.edit` 的 `old_string` 与 `new_string` 相同时整批抛异常**。批量改文档时有一行
   新旧文本一样，抛的是 `old_string and new_string must differ`，但前面已成功的编辑都已生效。
3. **`ops_inspect_local_file` 读 PNG 报 `ERR_INVALID_ENCODING`**。取文件 revision 要用
   `view: "hex"`，文本视图会拒绝非 UTF-8 字节。
4. **`tools/shots.sh` 的 `--update-goldens` 只增不删**。用例删掉后那一张 PNG 留在盘上，
   脚本数出来还是 74 张。删过期图要单独 `ops_remove`，并传 `expectedRevision`。
5. **`DashboardLayout.build()` 少读一个键不会让老数据报错**。`store.read(recentKey)` 那行删掉后，
   盘上的键就只是没人读的字符串；不会抛、不会降级成默认值再把区块画出来。

## 六、改了哪几张图

总数 74 → **73**，删掉的是 `62-dashboard-list-collapsed`。内容变化的两张：

| 文件 | 变化 |
| --- | --- |
| `01-dashboard` / `13-dashboard-320` / `15-dashboard-light` | 底部不再有流水列表，滚动到底直接是连续记账卡 |
| `05-transaction-list` / `21-transaction-list-light` | 「今天」那组多了竖条与更重的日期文字 |

## 七、还剩什么

- 首页现在只剩四块，**320 宽下首屏就是全部内容**，不再需要滚动。这一版的列表滚动性能断言
  （`stress_and_edge_cases` 场景四）仍在跑，只是它测的是流水页与搜索页，不是首页。
- `docs/KNOWN_ISSUES_REPORT_V20.md` 里那 23 条仍然有效，其中第 5 条（清空数据外键 787）是
  唯一会造成数据不可用的一条，建议先修。
- `DashboardLayout.showRecentList` 现在是**孤儿字段**：有值、能复制、能比较，但没有任何入口能改。
  真要清理，等下一次动这个类的时候一起删。
