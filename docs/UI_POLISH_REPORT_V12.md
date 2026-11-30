# 报告 V12 —— 收口批（两级提交 / 排行跳转 / 归档出口 / 环比与日均 / 分类用量 / 导入合并日志）

> 对照对象：薄荷记账截图里「同一件事它做完了、我们只做了一半」的那些点。
> 基线：0.2.2+13，`lib` 143 文件 37,920 行，`test` 96 文件 1047 用例，56 张 golden。
> 落地后：`lib` 145 文件 38,819 行，`test` 103 文件 1082 用例，60 张 golden。
> 前提不变：不做会员板块、不做付费墙、不做云账号体系、不做多币种、不做桌面小组件。

---

## 一、总览

这一批做的是同一类事：**功能早就写好了，只是没有出口**。

| # | 做了什么 | 原来卡在哪 | 净增 |
| --- | --- | --- | --- |
| 0 | 记账页键盘展开时按钮改成「确定金额」，按完自动收起 | 想选分类必须先找到金额条右边那个小箭头 | 约 60 行 |
| 1 | 复盘页排行点一行 → 跳进筛好的流水 | 点了只把这一行加粗，等于把最想走的路堵上 | 约 110 行 |
| 2 | 项目看板补「已归档（N）」折叠区 | 归档即消失，`unarchiveProject()` 写好了没按钮 | 约 130 行 |
| 3 | 首页收支两项加环比、预算环加「日均 · 剩余天数」 | 数据都在库里，只是没算没显示 | 约 150 行 |
| 4 | 分类管理每格下面加「笔数 · 占比」 | 有归档角标，但不知道哪个分类在用、用了多少 | 约 120 行 |
| 5 | 导入只写一条汇总日志 | 导入 500 笔 = 500 条「记了一笔」，冲掉半年日志 | 约 70 行 |

合计约 640 行（含注释与测试辅助），1082 个用例全绿，`flutter analyze` 0 error 0 warning。

---

## 二、批 0：两级提交

### 2.1 问题不在「少一个键」，在「按钮说的不是此刻要发生的事」

原来键盘摊开、金额敲成 12.50，底部那颗 52px 全宽按钮写的是「确定记账 · ￥12.50」。
但此刻按下去必然失败（还没选账户、没选分类），校验失败会把键盘重新摊开、把错误顶到金额条上。
于是用户学到的是「这个按钮现在不能用，得先找到收起键盘的办法」—— 而收起的入口只有一个 24px 的箭头。

正确的读法是：**键盘展开 = 用户还在填金额**。这个阶段的完成动作是「金额填完了」，
不是「账记好了」。按钮该说的是前者。

### 2.2 改法

`lib/features/transactions/presentation/screens/add_transaction_screen.dart` 的 `_buildSubmitBar`：

```dart
final bool confirming = !_padCollapsed && hasAmount;
final String action = confirming
    ? '确定金额'
    : (_isEditing ? '保存修改' : '确定记账');
onPressed: _saving || !hasAmount
    ? null
    : (confirming ? _confirmAmount : _save),
```

`_confirmAmount()`（新增，紧跟 `_collapsePad()`）：

1. `if (_saving) return;` —— 保存中不响应
2. `if (_amount.hasOperator && _amount.canFold) _amount.fold();` —— `1+2` 先折成 `3.00`，不能把算式留在条上
3. 清掉 `_errorText` —— 上一轮的红字说的是「没选分类」，现在这个阶段还没到那一步
4. `_collapsePad()` —— 收键盘
5. `_scroll.animateTo(0, ...)` —— 滚回顶部分类区

key 仍是 `add-tx-submit`，一处没改：测试与截图脚本都靠它定位，改 key 等于让所有断言失效。

### 2.3 第二出口也改了

`lib/shared/widgets/custom_keypad.dart` 的 `AmountDisplayBar`，右侧原来只有一个箭头图标，
现在写成「收起 ⌄ / 展开 ⌃」。

理由是同一个：图标不解释自己。一个向下的箭头点下去会发生什么，只有用过一次的人知道。
两级提交之后主路径不再依赖它，它就从「唯一出口」变成了「另一个出口」—— 而第二出口更要说清自己在干什么。

### 2.4 为什么不是「按完自动收起」

自动收起的时机只有两个候选，都不成立：

- **敲完最后一位就收**：`12.5` 的 `5` 敲完就收，用户想改成 `12.55` 得重新点开。金额没有「敲完了」这个信号。
- **按 `=` 就收**：`=` 的语义是「求值」，不是「这段输入结束了」。而且只有算式才按得到 `=`。

「确定金额」这个动作是用户主动宣告「金额就这样了」，它是唯一一个真正存在的信号。

### 2.5 三条护栏

1. `hasAmount` 为 false 时按钮仍然 disabled（金额 0 时第一级也不给按）。
2. 第一级**不写库**。`test/features/transactions/two_step_submit_test.dart` 断言按完第一级 `transactions.count() == 0`。
3. 校验失败时 `_padCollapsed = false`（把键盘重新摊开），这条原有逻辑没动 —— 第二级失败时用户要能立刻改。

---

## 三、批 1：排行点进明细

### 3.1 一行写着「餐饮 ￥1280 · 23%」，下一个动作必然是「哪几笔」

原来 `_RankRow` 的 `InkWell.onTap` 是 `_toggle`，只做本页聚焦（底色铺开 + 占比条从 6px 变 10px）。
这是一个「多看一眼」的附加动作，却占着主点击。

改法：`onTap: widget.onOpen ?? _toggle`，`onLongPress: widget.onOpen == null ? null : _toggle`。
聚焦没有删，退到长按。

### 3.2 跳转要带筛选，不能只跳页面

`_openTargetOf()` 构造 `TransactionFilter`：

```dart
TransactionFilter(
  startDate: DateTime(month.year, month.month).millisecondsSinceEpoch,
  endDate: DateTime(month.year, month.month + 1).millisecondsSinceEpoch - 1,
  type: TransactionType.expense,
)
```
再按维度补 `categoryIds` / `accountIds` / `projectIds` / `tagIds`，然后 `setFilter(filter)` + `TransactionListScreen.push(context)`。

区间与 `RankingCalculator.rank` 完全一致（`analytics_ranking.dart:87-90` 用同一对边界），
否则「排行说 1280，跳过去合计 1290」这种账用户一定会发现。

### 3.3 标签维度逼着 `TransactionFilter` 长出一个字段

`TransactionFilter` 原来只有 `keyword`。拿它去跳标签维度是错的：`keyword` 匹配的是
note OR raw_input OR tags 三列模糊匹配，条数与金额都对不上。

所以加了 `Set<String> tagIds`（`lib/features/transactions/domain/transaction_filter.dart`），
DAO 侧（`transaction_dao.dart` 的 `queryTransactions`）用：

```sql
AND (tags LIKE ? ESCAPE '\' OR tags LIKE ? ESCAPE '\')
-- 参数形如 '%"早餐"%'
```

**两端带双引号是关键**：tags 在库里是 JSON 数组字符串 `["早餐","地铁"]`，
不带引号的话「早餐」会命中「早餐店」。

---

## 四、批 1b：项目归档出口

`project_providers.dart:13` 的 `build()` 返回 `getActive()` —— 归档的项目从列表里消失，
而 `unarchiveProject()`（`:32`）写好了却没有任何按钮能按到它。**归档 = 永久消失**，这是数据丢失级的缺陷。

### 4.1 为什么不改 `ProjectListNotifier`

它的 active 列表被看板、概览条、三处测试依赖。改契约要动一片。
新加一个独立 provider 更省：

```dart
final archivedProjectListProvider = FutureProvider<List<ProjectModel>>((ref) async {
  ref.watch(ledgerRevisionProvider);
  final List<ProjectModel> all = await ref.watch(projectDaoProvider).getAll();
  return all.where((ProjectModel p) => !p.isActive).toList(growable: false);
});
```

### 4.2 空态也要有归档区

原来 `projects.isEmpty` 直接 `return const _EmptyView();`。全归档时会写「还没有项目」——
用户会以为数据丢了。改成 `_ProjectList(emptyBody: const _EmptyView())`，
空态槽与归档区同时存在。

`itemCount = projects.length + 2 + (body == null ? 0 : 1)`，itemBuilder 的判断顺序是
**先归档区（最后一项）→ 再概览条（第 0 项）→ 再空态槽 → 最后才是项目**。

---

## 五、批 2a：环比与剩余日均

### 5.1 环比最难的不是除法，是「上月为 0」

`lib/features/dashboard/domain/summary_delta.dart`：

```dart
SummaryDelta summaryDelta({required int current, required int previous}) {
  if (previous == 0) return SummaryDelta.unknown;
  return SummaryDelta((current - previous) / previous);
}
```

`unknown` 与 `SummaryDelta(0)` 是两件事：前者是「不知道」，后者是「持平」。
写成 `+100%` 是编出来的数 —— 分母 0 没有百分比。

### 5.2 颜色和箭头必须分开

支出涨了是坏消息，但数字确实是涨的。只留颜色，色弱用户看到一片灰；
只留箭头，支出上涨会被读成「支出变好了」。

`_DeltaLine` 里 `final bool good = invert ? direction < 0 : direction > 0;` ——
支出那一侧传 `deltaInvert: true`。

### 5.3 「剩余日均」要回答的是此刻该不该花

`lib/features/budget/domain/budget_pace.dart`：

```dart
int remainingDaysInMonth({required DateTime month, required DateTime now}) {
  final int daysInMonth = DateTime(month.year, month.month + 1, 0).day;
  if (now.year == month.year && now.month == month.month) {
    return daysInMonth - now.day + 1;   // 含今天
  }
  ...
}

不用 `DateTime.difference().inDays`：夏令时切换那天差 23 小时，`inDays` 会截成 0，
那一天就没有日均了。

`dailyAllowanceCents` 用 `~/` 向下取整 —— 按这个数花，月底不会超一分。

---

## 六、批 2b：分类用量

### 6.1 一次 GROUP BY，不是每格查一次

管理页一屏二十多个分类，逐格查会打出二十多次往返，首帧一格一格跳出来。

`CategoryDao.usageByCategory()` 一条 SQL 拿全部：

```sql
SELECT category_id AS cid, COUNT(*) AS n, SUM(amount) AS s
FROM transactions
WHERE type IN ('expense', 'income')
  AND category_id IS NOT NULL
  AND date >= ? AND date < ?
GROUP BY category_id
```

三个口径决定：转账不参与（没有分类）、未分类流水不进任何一格（`category_id IS NOT NULL`）、
收入也算用量（工资那一格也该有数字）。

### 6.2 分母是这一档分类之和，不是全部流水

用全部流水做分母，未分类的流水会稀释所有分类的占比，加起来不到 100%，
用户会以为少算了一个分类。

### 6.3 「本月未用」而不是「0 笔 · 0%」

写 0% 像是统计漏了它。一笔都没有时老实说「本月未用」。

占比不足 1% 时写「<1%」：判据用乘法 `usage.amountCents * 100 < typeTotalCents`，
不能用四舍五入后的结果（0.6% 会变成 1%，那是把占比说大了）。

---

## 七、批 3：导入只写一条日志

### 7.1 一次导入 500 笔 = 500 条「记了一笔」

`csv_import_service.dart` 逐条 `insertTransaction`，而 `transaction_dao.dart:56` 每次 insert 都
`_writeLog(action: OperationAction.create)`。日志页只留 2000 条（`prune`），
**一次导入就能把半年的操作史冲掉**。

改法：`insertTransaction(transaction, {bool writeLog = true})`，导入时传 `false`；
循环结束后补一条汇总：`writeImportLog(count:, expenseCents:, incomeCents:, createdCategories:, failed:)`。

### 7.2 为什么新加一个 `OperationAction.import`

`batchUpdate` 说的是「用户勾选后一起改」，导入说的是「一个文件变成了账」。
翻日志的人需要能一眼分出「这批账是从外面搬进来的」和「是我自己一笔笔记的」。

加枚举值必须补 `_writeLog` 的 `switch`（Dart 穷尽性检查会报 error），
`case OperationAction.import:` 与 `accountEdit` 共用 fallback。

### 7.3 一行都没进来时不写日志

`if (count <= 0) return;` —— 空操作不该在日志里留痕。

---

## 八、逐项改动清单

| 文件 | 改动 |
| --- | --- |
| `lib/shared/widgets/custom_keypad.dart` | `AmountDisplayBar` 右侧图标改为「收起 / 展开」+ 箭头 |
| `lib/features/transactions/presentation/screens/add_transaction_screen.dart` | `_buildSubmitBar` 两态 + 新增 `_confirmAmount()` |
| `lib/features/transactions/domain/transaction_filter.dart` | 新增 `Set<String> tagIds` 与全套（`isEmpty` / `activeCount` / `describe` / `copyWith` / `==` / `hashCode`） |
| `lib/features/transactions/data/transaction_dao.dart` | `queryTransactions` 加 tagIds 分支；`insertTransaction` 加 `writeLog`；新增 `writeImportLog`；`_writeLog` 补 `import` case |
| `lib/features/analytics/presentation/screens/analytics_screen.dart` | `_RankRow` 加 `onOpen` / `onLongPress`；新增 `_openTargetOf()` |
| `lib/features/projects/presentation/providers/project_providers.dart` | 新增 `archivedProjectListProvider` |
| `lib/features/projects/presentation/project_hub_screen.dart` | `_ProjectList` 加 `emptyBody`；新增 `_ArchivedSection` / `_ArchivedRow` |
| `lib/features/dashboard/domain/summary_delta.dart` | 新建 |
| `lib/features/dashboard/presentation/providers/dashboard_providers.dart` | 新增 `dashboardPreviousSummaryProvider` |
| `lib/features/dashboard/presentation/widgets/summary_card.dart` | `_Metric` 加 `delta` / `deltaKey` / `deltaInvert`；新增 `_DeltaLine` |
| `lib/features/budget/domain/budget_pace.dart` | 新建 |
| `lib/features/budget/presentation/widgets/budget_ring.dart` | 第三行「日均 · N 天」+ `_monthOf()` |
| `lib/features/transactions/data/category_dao.dart` | 新增 `CategoryUsage` + `usageByCategory()` |
| `lib/features/transactions/presentation/providers/category_providers.dart` | 新增 `categoryUsageProvider` |
| `lib/features/settings/presentation/category_manage_screen.dart` | 格子下面「N 笔 · X%」+ `_usageLabel()` |
| `lib/features/logs/data/models/operation_log_model.dart` | 新增 `OperationAction.import` |
| `lib/features/logs/data/operation_log_text.dart` | 新增 `imported()` |
| `lib/core/export/csv_import_service.dart` | 静默逐条插入 + 循环后汇总日志 |

---

## 九、测试增量

| 文件 | 用例 | 盯什么 |
| --- | --- | --- |
| `test/features/budget/budget_pace_test.dart` | 10 | 含今天 / 最后一天是 1 不是 0 / 已过月份 0 / 闰年 29 / 向下取整 / 超支与剩余 0 返回 null / 不足一天是 0 不是 null |
| `test/features/dashboard/summary_delta_test.dart` | 5 | 涨跌方向 / 上月为 0 是未知不是 +100% / 持平 direction 0 但文案仍 +0.0% / 与复盘页同源 |
| `test/features/settings/category_usage_test.dart` | 5 | 笔数与金额 / 收入也算 / 左闭右开区间 / 转账不参与 / 未分类不进任何一格 |
| `test/features/settings/category_usage_label_test.dart` | 3 | 「3 笔 · 75%」/「本月未用」/「<1%」 |
| `test/features/dashboard/summary_delta_widget_test.dart` | 3 | 「上月无数据」/ 支出降了染收入色 / 支出涨了染 error 色 |
| `test/core/csv_import_log_test.dart` | 5 | 3 笔只留 1 条 / 0 笔不写 / parse 失败不计「没进来」/ 汇总带金额 / 导入的流水不写单笔日志 |
| `test/features/transactions/two_step_submit_test.dart` | 3 | 第一级按完 count 仍为 0 且键盘收起 / 第二级才落库 / 算式先折成结果 |
| `test/features/analytics/analytics_screen_test.dart` | 改 1 | 「点排行行聚焦」→「长按排行行聚焦」 |
| `test/stress_and_edge_cases_test.dart` | 改 1 | 连点三次前先按一次「确定金额」并断言 count 0 |

新增 34 例，改 2 例，总 1047 → 1082。

---

## 十、四件套

```
$ dart format --set-exit-if-changed lib test tools
Formatted 249 files (0 changed) in 0.56 seconds.

$ flutter analyze lib test tools
390 issues found. (ran 2.0s)      # 0 error 0 warning

$ flutter test
00:27 +1082: All tests passed!

$ bash tools/shots.sh
== PNG 张数: 60
```

`flutter analyze` 从 373 涨到 390（+17），全部 info：新写的金额拼接用 `'a' + b`
（`prefer_interpolation_to_compose_strings`，拼接里混着 `Money.formatCents(...)`，
插值反而更难读），加上三个新文件与四个新测试文件的 `package:flutter/material.dart` 导入。

---

## 十一、截图验证（56 → 60）

### 53 确定金额

键盘摊开、金额 12.50，底部按钮写「确定金额 · ￥12.50」，金额条右侧写「收起 ⌄」。
要盯：按钮文案真的随键盘状态换了；「收起」两个字没把金额挤到省略号。

### 54 已归档

看板滚到底，出现「已归档（1）」折叠区，展开后一行「去年那摊 · 恢复」。
要盯：总览条上「2 个」只数进行中，与归档区不打架；「恢复」按钮没被名字压住。

### 55 环比与日均

摘要卡「本月支出 3043.50」下面一行「— 上月无数据」，预算环第三行「日均 956.50 · 1 天」。
要盯：未知时没有箭头（横线表示持平，与「上月无数据」自相矛盾）；日均与剩余天数同源。

### 56 分类用量

每格名字下面「1 笔 · 1%」或「本月未用」。要盯：占比加起来凑够 100%；「本月未用」四个字没被截。

---

## 十二、没动的地方

- **会员板块**：不做。薄荷的 VIP 三屏（五年 ¥99、二十条权益）是它的商业模式，不是我们的。
- **多币种 / 桌面小组件 / 手册页 / 底部五 tab**：都是「另一个产品」的东西。
- **复盘页拆成多个详情页**：薄荷是三张卡点进三个页。我们是单页长滚动 —— 这一页的价值就是
  「一屏看完这个月」，拆开要付转场成本，收益只有「每页更空」。不做。
- **回收站 / 定时通知**：库结构要加 `deleted_at`、依赖要加 `flutter_local_notifications`，
  是独立的一批，不在这次收口里。

---

## 十三、遗留

1. **`prefer_interpolation_to_compose_strings` 238 → 255**：本批又加了 17 条。
   金额拼接（`'日均 ' + Money.formatCents(x) + ' · ' + n.toString() + ' 天'`）改成插值会更难读，
   这批不收敛。要收的话建议单独一批，一次性把 255 条都改成插值并肉眼复核文案。
2. **分类用量固定看当月**：设置页没有翻月动作，所以没跟首页步进器。
   如果以后有人想在管理页看历史用量，需要给它加月份参数。
3. **归档项目不进总览条**：`_OverviewBar` 的「N 个」只数 `getActive()`。
   这是有意的（归档的还没结束吗？），但用户可能会问「为什么总数对不上」，
   文案上可以在归档区标题补一句「不计入上方统计」。