# 测试基线

> 从旧 README 迁出。数字会随版本往前走，这里保留的是「分层怎么分、每一层守什么」的结构，
> 以及历次 analyze info 条数变化的来龙去脉。当前真实数字以 CI 与本地 `flutter test` 为准。

## 四、测试基线

```
$ flutter test
00:43 +1554: All tests passed!

$ flutter analyze
708 issues found. (ran 1.9s)
```

**1554 个用例、139 个文件、0 失败；`flutter analyze` 708 条全部是 info 级，0 error 0 warning。**

> 下面是这套分层定型时的快照（1437 / 689），结构没变，只是用例数随版本一路上涨。

689 条 info 的构成：467 条 `prefer_interpolation_to_compose_strings`（历史代码里大量 `'a' + b`
拼接，机械改成插值会动到 300 行文案，留到最后一次性收）、197 条
`'package:flutter/material.dart' is deprecated`（Flutter 3.50 起官方把 Material 拆到
`package:material_ui`，全项目统一保留旧导入，等生态跟上再迁）、11 条
`prefer_const_constructors`（`home_shell` 的底栏与 `tx_draft_card` / `query_result_card`
里几处可以提前 const 的子树；加不加都只是性能提示，不影响渲染结果）、
3 条 `unnecessary_import`（测试文件同时 import 了 sqflite 和 sqflite_common_ffi）、
3 条 `unnecessary_brace_in_string_interps`（`local_rule_parser.dart` 里的 `\${...}`）、
2 条 `unintended_html_in_doc_comment`（`ai_task.dart` 与 `quick_action_chips.dart` 的文档注释
里写了 `<交互>` 这类尖括号）、
2 条 `depend_on_referenced_packages`（`dio` 是 `webdav_client` 的传递依赖，测试里直接用了）、
2 条 `curly_braces_in_flow_control_structures`（V22 两处单行 `if` 为压行宽没加大括号，
Flutter 只给 info —— 加了大括号反而要换行）、
1 条 `unnecessary_nullable_for_final_variable_declarations`（设置页 `_GroupCard` 里那行
`final Color? line = ...`，nullable 是刻意的：深色下 `hairlineBorder` 返回 `BorderSide.none`，
`.color` 就是 null）、1 条 `avoid_print`（`tools/pbkdf2_bench.dart` 的一次性基准脚本）。都不是代码缺陷。

V7 落地批顺手清掉了历史遗留的 3 条 `prefer_const_constructors`、5 条 `unused_import`
与 2 条 `unnecessary_string_escapes`（新写的页面里留下的，全部是本批引入的）。
V8 预算批新增的 4 条 info 全部是 `deprecated_member_use`（新文件里的 `package:flutter/material.dart` 导入）。
V9 日志批新增的 48 条全是 `prefer_interpolation_to_compose_strings`（日志文案用 `'a' + b` 拼
金额与名字，比插值更直观），另有 2 条来自截图脚本，仍属工具目录。
V10 / V11 两批没有新增任何 info：CSV 导入的文案、日志与页面都直接写插值，
`deprecated_member_use` 的 131 条里有 4 条是本批新文件带进来的（同样是
`package:flutter/material.dart`），总数因此从 127 涨到 131。

V12 收口批从 373 涨到 390（+17），全部是 info：新写的分类用量小字、环比行、
预算日均行与归档区用了 `'a' + b` 拼金额（`prefer_interpolation_to_compose_strings`，
这几处拼接里混着 `Money.formatCents(...)`，插值反而更难读），加上三个新文件与
四个新测试文件的 `package:flutter/material.dart` 导入。0 error 0 warning 没变。

V13 视觉批从 390 涨到 391（+1）：只多了一条 `deprecated_member_use`，来自新建的
`test/app/radius_scale_test.dart` 的 `package:flutter/material.dart` 导入。这一批改的是
色值、圆角、字重与线宽，都是既有行的值替换，没有新文案，所以 `prefer_interpolation_to_
compose_strings` 一条没涨。0 error 0 warning 依旧。

V14 功能批从 391 涨到 441（+50）：13 个新文件各带一条 `deprecated_member_use`，
另外 37 条是新写的文案继续用 `'a' + b` 拼金额（设置行当前值、月度合计条、年度高光行
—— 这些拼接里混着 `Money.formatCents(...)` 与 `toString()`，插值反而更难读）。
0 error 0 warning 依旧。

V18 构成批从 454 涨到 482（+28）：五个新文件（`category_breakdown.dart`、`breakdown_providers.dart`、
`donut_chart.dart`、`breakdown_card.dart` 与三个新测试文件）各带一条 `deprecated_member_use`；
其余是图例金额与「其他 N 类」两处继续用 `'a' + b` 拼（`prefer_interpolation_to_compose_strings`），
以及首页与复盘页接线时写下的窗口标签；下钻批又加了 `breakdown_navigation.dart` 与两个测试文件各一条。
0 error 0 warning 依旧。

V19 时间口径批从 482 涨到 509（+27）：三个新文件里 `period_header.dart` 与
`period_picker_sheet.dart` 各带一条 `deprecated_member_use`（`package:flutter/material.dart` 导入），
三个新测试文件各一条，共 +5；其余 22 条是 `prefer_interpolation_to_compose_strings`——
页头标签（`'2026 年 12 月'`）、面板年份文案、排行空态与趋势标题都按 `'a' + b` 拼年份数字，
和设置行里的既有写法一致（拼接里混着 `toString()`，插值反而更难读），故意留着。
0 error 0 warning 依旧。

V17 卡片批从 452 涨到 454（+2）：`budget_ring.dart` 整文件重写成「大号百分比 + 通宽进度条」后，
`'剩 ' + Money.formatCents(...)` 这类拼接多了两条（和日志、设置行里的既有写法一致，
机械改成插值反而更难读，故意留着）。0 error 0 warning 依旧。

V16 节奏批从 448 涨到 452（+4）：三个新卡文件（`week_strip_card.dart`、`month_heat_card.dart`、
`streak_card.dart`）与 `ledger_app_bar.dart` 各带一条 `deprecated_member_use`，同时
`empty_state_widget.dart` 里两条 `'a' + b` 拼色值被顺手改成插值，净 +4。
`prefer_interpolation_to_compose_strings` 从 304 降到 301。0 error 0 warning 依旧。

V15 结构批从 441 涨到 448（+7）：三个新文件（`home_shell.dart`、`page_header.dart`、
新的 V15 截图用例）各带一条 `deprecated_member_use`，另 4 条是页头副标题与流水页
合计用 `'a' + b` 拼出来的（同样是金额与笔数混排）。0 error 0 warning 依旧。

V23 玻璃批从 558 涨到 559（+1）：只多了一条 —— 新建的 `test/app/glass_effect_test.dart`
的 `package:flutter/material.dart` 导入。`lib/app/glass_effect_provider.dart` 只 import
`flutter/widgets.dart`（够用，不引 material），`app_theme.dart` 新加的 `import 'dart:ui'
show ImageFilter;` 也不产生 info。这一批改的全是既有行的值与结构，没有新文案，
`prefer_interpolation_to_compose_strings` 仍是 390 条没动。0 error 0 warning 依旧。

### 测试分层

| 层 | 文件 | 用例 | 覆盖 |
| --- | --- | --- | --- |
| 纯函数 | `category_breakdown` / `analytics_span` / `dashboard_rhythm` / `spending_metaphor` / `math_evaluator` / `amount_input_controller` / `project_calculator` / `project_daily` / `project_metrics` / `analytics` / `analytics_ranking` / `year_review` / `log_grouper` / `operation_log_text` / `account_subtype` / `csv_exporter` / `csv_importer` / `net_worth` / `dashboard_summary` / `category_tint` / `transaction_grouper` / `recurrence_schedule` / `account_kind` / `money_text` / `money_tryparse` / `budget_status` / `summary_delta` / `budget_pace` | 326 | 表达式求值、金额输入、构成窗口换算（周一起算、左闭右开、跨年）、分类合并与「其他 N 类」、回本三口径、日维度补零与跨月跨年、月度趋势与逐月对比、排行四维度口径、年度回顾的月份归集与连续记账、复盘口径枚举与月/年钳制（上界当月、下界 1970）、年口径逐月趋势与整年排行、日志文案与按天分组、账户子类型与可用额度、CSV 转义与 RFC 4180 边界（引号内逗号/换行、BOM、坏行跳过）、净值拆分 |
| 数据层 | `app_database` / `migration_v6` / `migration_v7` / `transaction_dao` / `tag_dao` / `budget_dao` / `operation_log_dao` / `project_dao` / `template_dao` / `recurring_plan_dao` / `recurring_draft_dao` / `snapshot_dao` / `account_management` / `csv_import_service` / `csv_import_log` / `category_usage` / `sample_ledger` | 196 | 真 SQLite 内存库，建表、种子、事务、余额一致性、外键约束、批量冲正、v5→v6 与 v6→v7 迁移和幂等、预算额度与已花口径、日志随写路径同事务落行、CSV 预检判重与缺分类补建、示例账本的载入与移除（33 笔全挂账户、余额回到载入前、用户自己的账不被带走、预算不覆盖用户改过的额度） |
| 加密与备份 | `crypto_and_backup` / `backup_orchestrator_and_screen` / `backup_round_trip` | 59 | 加解密往返、错口令、篡改检测、导出导入、恢复流程、**备份往返一致性**（负债账户不翻成资产、归档与项目口径不丢、缺字段旧备份安全降级） |
| 网络 | `webdav_service` | 40 | URL 拼装、错误映射、文件名安全、重试 |
| 设置 | `auto_backup_and_settings` / `settings_secondary_screens` / `category_manage_screen` / `ledger_settings_screen` / `ledger_stats_screen` | 56 | 自动备份开关、口令校验、同步日志面板、分类归档；三个二级页（记账默认值 / AI 分析 / 本地数据）各自成页后可独立断言，含「设置主页只剩一行入口」与「功能搜索能搜到二级页」 |
| 状态层 | `providers` / `presentation_providers` / `draft_providers` / `theme_mode_provider` / `recurring_due_sync` / `ranking_dimension` / `dashboard_layout_provider` | 66 | ProviderContainer 直测：视角切换、账本版本号、草稿确认与幂等铺草稿、排行维度切换、首页三块开关各存各键 |
| UI | 63 个文件：`ledger_app_bar` / `home_shell` / `page_header` / `period_header` / `period_picker_sheet` / `breakdown_card` / `breakdown_navigation` / `donut_chart` / `streak_card` / `nav_registry` / `screen_search_screen` / `recurring_due_banner` / `add_transaction_rules` / `transaction_list_screen` / `ledger_settings_screen` / `custom_keypad` / `category_selector` / `project_chip_selector` / `project_card` / `project_pnl_card` / `month_compare_grid` / `month_heatmap` / `month_stepper` / `skeleton_box` / `balance_sparkline` / `project_daily_chart` / `analytics_screen` / `summary_card_hierarchy` / `transaction_tile_tint` / `transaction_filter_sheet` / `transaction_list_view` / `batch_action_bar` / `draft_review_screen` / `snapshot_screen` / `recurring_plan_screen` / `transaction_query_batch` / `ui_touchup` / `entry_fade` / `pressable_scale` / `motion` / `money_text_roll` / `ledger_progress_bar` / `app_page_route` / `app_theme_scale` / `budget_settings_screen` / `budget_ring` / `transaction_search_screen` / `tag_manage_screen` / `add_transaction_tag` / `operation_log_screen` / `edit_account_subtype` / `csv_import_screen` / `two_step_submit` / `summary_delta_widget` / `category_usage_label` / `glass_effect` / `sheen_sweep` / `success_ripple` 等 | 425 | 组件行为、点击命中区、环形图分瓣与撞色避让、构成卡三态（算 / 空 / 有数）、下钻条件三档 null 与窗口闭区间、空态与错误态、复盘页头两档口径切换与「下一月」死路、月份/年份选择面板不含未来、三口径卡片分支、批量冲正预览、跨月对比网格、趋势图点选与取消回退、热力图分档与选中、骨架屏形状、结余走势线、分类色身份、金额滚动、统一进度条、页面转场、减少动效降级、记账页三条「填完就收手」规则、流水页计数条与筛选圆点、账本设置二级页、周期↔草稿互通、快照回滚笔数对比、CSV 预检卡与坏行列表 |
| 端到端 | `e2e_integration_test` | 21 | **零 Mock**：开荒 → 四种记账 → 看板核对 → 手动平账 → 加密导出 → 强清库 → 还原 → 逐项断言一致 |
| 发布完整性 | `release_integrity_test` | 40 | 图标与 splash 资源、深色启动底色、DDL 列名与模型字段一致、schema 版本与迁移脚本一一对应、`.gitignore` 不泄漏签名密钥 |
| 压力 | `stress_and_edge_cases` | 13 | 1000 条流水的滚动性能、极端金额、超长备注 |
| 主题守门 | `dark_palette_neutral_test` / `radius_scale_test` | 5 | 深色五级三通道差 ≤ 4、卡片到「高一级」阶差 ≥ 12、四档圆角从小到大且落在 6~24 —— 守的是「下次别顺手调回去」，不是功能 |

各行相加：326 + 196 + 59 + 40 + 56 + 66 + 425 + 21 + 40 + 13 + 5 = **1247**，实跑 `+1437`。
差额来自四处：`for` 循环里按数据行展开的用例、V21 收口批新增的 `asset_snapshot_card`（3 例）
趋势图画法切换（3 例）与抽屉概览卡（2 例）、V22 遗留收口批新增的复盘口径持久化（10 例）、
概览卡情绪染色（17 例）与日志筛选/文案（若干）、V23 玻璃批的 `glass_effect`（11 例）、
V26 视觉动效批的 `sheen_sweep`（6 例）与 `success_ripple`（2 例）、V31 问句识别批（3 例）、
V35 自动记账批（23 例：解析 / 去重 / 落库 / 防重入 / 卡片 / 二级页）、V36 自动记账二期批（54 例：电商金额分层 / 场景否决 / 待核 / 备注提炼 / 草稿池 / 批量落库）、V36 真机校准批（解析器收紧：浏览页 / 汇总页 / 还款页 / 资产页一律不弹框，成交页只认锚点邻近的金额）、V36 设置瘦身批（19 例：设置主页四组各压成一行入口，三个二级页独立可测，功能搜索注册表覆盖新页面）、V33 联系人批（若干）—— 
表格按文件归属计数，不与实跑逐条对齐。

端到端测试（`test/e2e_integration_test.dart`）里没有一处 Mock：真 `sqflite` 内存库、
真 `ProviderContainer`、真 `BackupDataEngine`，连加密都调生产代码的
`encodeBackupForTest`。唯一没有触碰的是 WebDAV 网络层本身。
