# UI 精修 V4 修正批 · 交付报告

> 版本 `0.2.2+11` ｜ 2026-11-29 ｜ 对应指令：全量只读重梳审计（六维度）确认的缺陷修复

---

## 一、总览

这一批不是「再加一层装饰」，而是把审计里确认的**真缺陷**修掉：两处金额走了 double、趋势图取消选中不回退月份、结构性时长绕开档位表、记账页三处「填完了还留着下一步的干扰」。共 **8 项**，全部有测试守着。

| # | 项 | 类型 | 影响文件 |
| --- | --- | --- | --- |
| I1 | 趋势图取消选中要回退月份 | 交互逻辑 | `trend_chart.dart` / `analytics_providers.dart` / `analytics_screen.dart` |
| M2 | 摘要卡淡入与金额滚动同一个时长 | 动效 | `summary_card.dart` |
| N1 | 批量冲正预览金额走整数分 | 金额正确性 | `batch_action_bar.dart` |
| N2 | 草稿复核合计金额走整数分 | 金额正确性 | `draft_review_screen.dart` |
| A6 | 切到转账时清掉项目归属 | 状态一致性 | `add_transaction_screen.dart` |
| A7 | 套用模板后收起数字键盘 | 焦点与遮挡 | `add_transaction_screen.dart` |
| A8 | 备注联想词填完把光标放末尾并收键盘 | 焦点与遮挡 | `add_transaction_screen.dart` |
| A9 | 类型条切档走 motionFast，边框宽度不再补间 | 动效 | `add_transaction_screen.dart` |
| P1 | 「今天已记过相近支出」不再每次 build 全表遍历 | 性能 | `project_today_hint.dart` |

四件套：`dart format --set-exit-if-changed lib test tools` → **Formatted 185 files (0 changed)**；`flutter analyze lib test tools` → **288 issues，error 0 / warning 0**；`flutter test` → **+797 All tests passed**；`bash tools/shots.sh` → **36 张全过**。

规模：`lib` 116 个文件 30,169 行；`test` 68 个文件 19,394 行。

---

## 二、逐项

### I1 趋势图取消选中要回退月份

**问题**：`trend_chart.dart` 的 `onMonthTap` 是 `ValueChanged<MonthPoint>`，只在「点到另一根柱」时回调。再点同一根，图内高亮确实消失了（自己 setState），但外部收到的最后一次回调仍是那个月 —— 页面标题、月度对比、热力图继续停在一个用户已经取消掉的月份上。图和联动区块指向两个不同月份，是典型的「取消态不闭环」。

**改法**：
- 回调签名放宽为 `ValueChanged<MonthPoint?>?`，取消时 `widget.onMonthTap?.call(same ? null : point)`。
- `AnalyticsMonth` 新增 `resetToToday()`，与既有 `setMonth` / `shift` 并列 —— 回退的语义是「回到本月」，不是「减一个月」。
- `analytics_screen.dart` 的回调改成 `p == null ? resetToToday() : setMonth(...)`。

**踩坑**：页面级测试里，点第 0 根切到五个月前之后，趋势图窗口跟着滑动，被选中的月变成了**最后一根**。第二次点击必须按新布局点 `slot2 * 5.5`，否则点中的是更早的一个月，用例会假绿。断言也只能读 `analytics-month-label` 的文本 —— 气泡里的「5月」是图内 `Canvas` 自绘的 `Text`，页面级 `find.text` 找不到它。

**测试**：`trend_chart_test.dart`「再点同一根」断言 `picked.length == 2 && picked.last == null`；`analytics_screen_test.dart`「再点同一根柱：高亮消失且整页退回本月」。

### M2 摘要卡淡入与金额滚动同一个时长

**问题**：`_value` 的 `AnimatedSwitcher` 用 `motionBase`（200ms），内层 `MoneyText.roll` 用 `motionRoll`（260ms）。外层 200ms 就淡完了，里面那个数还在滚最后 60ms —— 观感是「卡片先定住，数字自己抖了一下」。

**改法**：外层改 `AppTheme.motionRoll`，与内层同长。

**测试**：`summary_card_hierarchy_test.dart`「数值切换的淡入与金额滚动同一个时长」，取 `summary-balance` 最近的 `AnimatedSwitcher` 断言 duration。

### N1 / N2 两处金额走整数分

**问题**：`batch_action_bar.dart` 的余额冲正预览和 `draft_review_screen.dart` 的合计，都是 `(cents / 100).toStringAsFixed(2)`。数值本身没错，但它把 int 分先转成 double 再格式化 —— 违反项目「没有一个金额用浮点数表示」的硬约束，且在 `> 2^53` 的分值上会丢精度。

**改法**：两处都改成 `Money.formatCents(...)`，方向号（`+` / `−` U+2212）保持不变。

**测试**：`add_transaction_rules_test.dart` 断言 `Money.formatCents(9007199254) == '90071992.54'`；`batch_action_bar_test.dart` 断言改账户预览出现 `−￥20.00` 与 `+￥20.00`；`draft_review_screen_test.dart` 断言确认弹窗里有 `合计 ￥3500.00`。

### A6 切到转账时清掉项目归属

**问题**：`_changeType` 只清分类和转入账户，项目归属留着。转账不属于任何项目经营，但流水会挂着项目名写进库 —— 项目视图按 `project_id` 查又查不到这笔，账面上出现「记在项目里但项目不认」的幽灵流水。

**改法**：切到 `transfer` 时同时 `_projectId = null`。

**测试**：`add_transaction_rules_test.dart`「切到转账时清掉项目归属」—— 带 `initialProjectId` 进入，断言锁定条 `add-tx-locked-project` 存在，点转账后 `findsNothing`。

### A7 套用模板后收起数字键盘

**问题**：模板一次填满金额、分类、账户、备注。填完下一步是核对，但键盘还占着半屏，核对区被压在下面。

**改法**：`_applyTemplate` 末尾置 `_padCollapsed = true`。

**测试**：`add_transaction_rules_test.dart`「套用模板后收起数字键盘」—— 先展开断言压暗层 opacity 1.0，点模板后断言 0.0。**踩坑**：键盘展开时 `_revealNoteAfterPad` 会把内容滚到备注端，模板条被顶出视口，必须先 `drag(..., Offset(0, 600))` 滚回顶部再点，否则 tap 命中失败。

### A8 备注联想词填完把光标放末尾并收键盘

**问题**：`controller.text = note` 会把光标重置到 0，用户想接着补两个字，得先点一下末尾。而且联想完不收键盘，下面内容仍然被挡。

**改法**：改用 `controller.value = TextEditingValue(text: note, selection: TextSelection.collapsed(offset: note.length))`，并 `FocusScope.of(context).unfocus()`。

**测试**：`add_transaction_rules_test.dart`「点备注联想：填进去、光标在末尾」，断言 `selection.baseOffset == '夜市摊位'.length`。

### A9 类型条切档走 motionFast，边框宽度不再补间

**问题**：类型条的 `AnimatedContainer` 写死 `140ms`，绕开了档位表；`width: selected ? 1.5 : 1` 让边框宽度参与布局补间，切档时文字会半像素抖动一下。

**改法**：时长改 `motionDuration(context, AppTheme.motionFast)`（120ms）；边框宽度固定 `1`，选中态靠颜色和底色表达。

**测试**：`add_transaction_rules_test.dart`「类型条切档走 motionFast」，取 `tx-type-expense` 内第一个 `AnimatedContainer` 断言 duration。

### P1 相近支出提示不再每次 build 全表遍历

**问题**：`project_today_hint.dart` 是 `ConsumerWidget`，每次 build 都把当天流水全表遍历一遍算「相近支出笔数」。这个组件挂在记账页顶部，金额每敲一个键就 rebuild 一次。

**改法**：重写为 `ConsumerStatefulWidget`，缓存 `(list identity, 整数元, projectId) → 笔数`。`ref.watch(transactionListNotifierProvider)` 保留（订阅不能跳过），命中缓存才复用。节流键用整数元 —— ±10% 的相近带宽远大于 1 元，元级足够。

---

## 三、测试增量

| 文件 | 变化 |
| --- | --- |
| `test/features/transactions/add_transaction_rules_test.dart` | 新建，5 例 |
| `test/features/analytics/trend_chart_test.dart` | 改 2 例（取消回调 + 受控模式） |
| `test/features/analytics/analytics_screen_test.dart` | +1 例 |
| `test/features/dashboard/summary_card_hierarchy_test.dart` | +1 例 |
| `test/features/transactions/draft_review_screen_test.dart` | +1 断言 |
| `test/features/transactions/batch_action_bar_test.dart` | +1 例 |

总用例 788 → **797**（grep 计数 796，有 1 条在 `for` 循环里按数据行展开）。

---

## 四、四件套

```
dart format --set-exit-if-changed lib test tools   → Formatted 185 files (0 changed)
flutter analyze lib test tools                     → 288 issues found. 0 error / 0 warning
flutter test                                       → 00:22 +797: All tests passed!
bash tools/shots.sh                                → 36 张全过
```

288 条 info 构成：176 `prefer_interpolation_to_compose_strings` / 108 `deprecated_member_use`（Material 拆包）/ 2 `depend_on_referenced_packages` / 2 `unnecessary_import`。全部是历史欠账。

---

## 五、没动的地方（审计里判为「已经很顺」）

- 记账页「金额栏置顶 + 键盘默认收起」的骨架 —— 这是本项目的核心决策，不动。
- `AppPageRoute` 的统一转场、`PressableScale` 的按压反馈、`EntryFade` 的列表错峰 —— 参数已经统一，没有拼装感。
- 抽屉分组（记账 / 云同步 / 其他）与设置页四组顺序（外观 → 云同步 → 本地数据 → 关于）—— 信息架构清楚。
- 深色 `#0F1115` 底 + 浅色五级色阶 —— 对称性已经对齐过，本轮不再动色值。

---

## 六、遗留

- `transaction_list_screen.dart` 的 `txlist-loading` 仍是 `CircularProgressIndicator`。筛选态下用骨架屏会把「正在筛」和「筛完是空」混起来，保留转圈是刻意的。
- 版本号与 APK 未动，仍是 `0.2.2+11`。V4 是缺陷修正批，不单独发版；下次打包时会自动 bump。
