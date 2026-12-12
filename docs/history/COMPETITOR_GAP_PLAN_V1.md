# 对标「薄荷记账」的改进方案（V1）

> 对照对象：竞品 App（包名 `melandru.lonicera`，界面自称「薄荷」）的 14 张截图。
> 我们的基线（V7 落地前）：`0.2.2+12`，lib 118 文件 30,980 行，test 71 文件 819 用例，analyze 0 error 0 warning。V7 / V8 / V9 / V10 / V11 之后已变为 lib 143 文件 37,920 行、test 96 文件 1047 用例、56 张截图。
> V7、V8、V9、V10、V11 已落地，当前基线见 README：lib 143 文件 37,920 行，test 96 文件 1047 用例，56 张 golden 截图。
> 前提：**不做会员板块、不做付费墙、不做云账号体系**。下面所有条目都是从竞品的「会员权益」和普通页面里挑出**功能内核**，去掉付费外壳。

---

## 一、结论先行：如果只做三件事

| 序号 | 做什么 | 为什么是它 | 成本 |
| --- | --- | --- | --- |
| 1 | **首页顶栏加搜索入口** | 关键词搜索的引擎、DAO、筛选面板全都写好了，用户却必须「进流水页 → 点筛选 → 展开关键词组 → 输入 → 应用」五步才能用一次。竞品把搜索放在首页顶部第一行。 | 约 60 行，0 张表变更 |
| 2 | **「数据管理」计数页** | 竞品账本详情页最实用的一块：交易 / 项目 / 分类 / 商家 / 标签各 N 个。它解决的是「我的数据到底长什么样」，我们连自己有几条流水都看不见。 | 约 130 行，0 张表变更 |
| 3 | **标签管理页 + 记账页标签入口** | `transactions.tags` 字段从第一版就在，DAO 的关键词搜索还专门 `OR tags LIKE ?`，**但整个 App 没有任何一个地方能写标签**。数据层做完、UI 零入口，这是全项目最不划算的一处浪费。 | 约 220 行，0 张表变更 |

这三件加起来不到 450 行、不动一张表、不动金额与事务逻辑，但补的都是「功能已经存在、用户摸不到」的洞。

---

## 二、竞品「会员权益」逐条判断

竞品 VIP 页列了 18 项权益（自动记账 / 共同记账 / 投资记账 / 存款记账 / 定制统计 / 高级预算 / 漂亮主题 / 图片附件 / 操作日志 / 快速同步 / 指纹解锁 / 手势解锁 / 没有广告 / 自动备份 / 拆分交易 / 资产趋势 / 历史账单）。逐条过：

| 竞品权益 | 我们的现状 | 判断 |
| --- | --- | --- |
| 自动记账（读短信/通知） | 无 | **不学**。要 `READ_SMS` / 通知监听权限，上架审核与隐私说明成本极高，且本地记账的核心价值是「手动那一笔的自觉」。 |
| 共同记账（多人共享账本） | 无 | **不学**。需要账号体系与服务端，与「数据只在本机 + 你自己的坚果云」这条产品线冲突。 |
| 投资记账 | 无 | **不学**。持仓、成本、浮动盈亏是一整套行情模型，做了就得维护行情源。 |
| 存款记账 | 部分（`accounts.kind` 只有 asset/liability） | **部分学**：见 P2-3，给账户加「信用卡 / 储蓄 / 现金」子类型与额度，不碰行情。 |
| **定制统计（17 个统计面板可自选）** | 复盘页固定 5 段 | **学思路，不学形态**：我们不做 17 个面板的可配置化，但见 P1-1，把「分类支出排行」做成可切维度（分类 / 项目 / 账户 / 标签）。 |
| **高级预算** | 只有项目预算（`project_calculator.dart:163 hasBudget` / `:166 budgetRemainingCents` / `:172 budgetUsage` / `:179 isOverBudget`） | **学，且优先级最高**。见 P0-4：月度总预算 + 分类预算 + 首页环形进度。 |
| 漂亮主题（可换主题色/皮肤） | 只有 深/浅/跟随系统 三档（`settings_screen.dart` 的 `SegmentedButton<ThemeMode>`） | **学一半**：给 4-6 套主色，不做背景图皮肤。见 P2-1。 |
| 图片附件 | 无（`transactions` 无附件列） | **学**，见 P2-2。收据照片是本地记账少有的「非结构化但真的有用」的东西。 |
| **操作日志** | 只有单步撤销 SnackBar（`app-toast` 的 action「撤销」，5 秒） | **学**。见 P1-3：把撤销从「5 秒内一次」升级成可回看的历史。 |
| 快速同步 | 有（坚果云 WebDAV） | 已有，不动。 |
| 指纹解锁 / 手势解锁 | 无 | **不学**。你已明确不做安全锁。 |
| 没有广告 | 无广告 | 已有。 |
| 自动备份 | 有（自动备份调度 + 本地快照 12 份） | 已有，不动。 |
| **拆分交易** | 无（`transactions` 无 `parent_tx_id`） | **学**，见 P2-4。一笔超市小票拆成「食品 / 日用 / 清洁」，是记账深度用户的刚需。 |
| 资产趋势 | 有（复盘页 `TrendChart` 最近 6 个月 + 逐月对比） | 已有，不动。 |
| 历史账单 | 有（流水页按月/筛选/导出 CSV） | 已有，不动。 |

---

## 三、逐条方案

### P0-1　首页顶栏加搜索入口

**现状**：`transaction_list_screen.dart:91` 的 `actions` 只有两个 `IconButton` —— `txlist-filter`（筛选）与 `txlist-batch`（批量）。关键词搜索藏在筛选面板第五组（`transaction_filter_sheet.dart:380`），要展开、输入、点「应用」才生效。而 DAO 早就写好了 `note LIKE ? OR raw_input LIKE ? OR tags LIKE ? ESCAPE` 三列联合匹配（`transaction_dao.dart:277-283`）。

**改法**：
1. `transaction_list_screen.dart` 的 `actions` 最前面加一个 `IconButton(key: ValueKey('txlist-search'), icon: Icons.search_rounded)`，点击后 `TransactionFilterSheet.show(context, expandKeyword: true)` —— 现在 `show(BuildContext context)` 是无参的（`transaction_filter_sheet.dart:37`），加一个可选 `bool expandKeyword = false`，打开时把关键词组塞进 `FilterExpandedNotifier` 的展开集合并 `autofocus` 输入框（展开态本来就是 `Set<String>`，键名 `'keyword'`，见 `filter_providers.dart` 的 `FilterExpandedNotifier`，不需要新建枚举）。
2. 首页 `dashboard_screen.dart:34-48` 的 AppBar 现在只有 `leading`（头像）和 `title`（「记账」），**`actions` 完全为空**，右侧有一整片空位。在这里放一个搜索图标，点了 `Navigator.push` 到流水页并同样带上展开关键词的意图。
3. 已生效时和筛选图标一样叠一个 7×7 圆点（复用 `txlist-filter-dot` 的写法），让用户知道「我还在搜索态」。

**代价**：约 60 行（`TransactionFilterSheet.show` 加参数 15 行、两处 IconButton 30 行、圆点复用 10 行）。
**破哪些测试**：`test/features/transactions/transaction_list_screen_test.dart` 里断言 `txlist-filter-dot` 初始不存在的用例不受影响；但如果有断言「actions 里正好两个图标」需要改。`transaction_filter_sheet_test.dart` 的 `openSheet` 需要多一个 `expandKeyword: true` 用例。

### P0-2　「数据管理」计数页

**现状**：竞品账本详情页把「交易 0 笔 / 项目 7 个 / 分类 58 个 / 商家 0 个 / 标签 5 个」列成一张表，是那一屏最有信息量的部分。我们没有任何地方能看到这些数字。`ledger_settings_screen.dart` 只有四个入口（分类 / 账户 / 项目 / 周期），全是「去配置」，没有「看家底」。

**改法**：
1. 在 `ledger_settings_screen.dart` 顶部（四个入口之上）插一张「家底」卡：交易 N 笔 · 账户 N 个 · 分类 N 个 · 项目 N 个 · 标签 N 个 · 快照 N 份。
2. 每行右侧数字用 `MoneyText` 同族的等宽数字样式（不加金额符号），点整行进对应页面。
3. 新增一个 `ledgerStatsProvider`（`FutureProvider`），一条 SQL 出全部计数：`SELECT (SELECT COUNT(*) FROM transactions) AS tx, (SELECT COUNT(*) FROM accounts) AS acc, ...`。别写五个 DAO 方法再 `Future.wait`，一次往返比五次便宜，也不会出现「交易数比分类数晚到 200ms」的跳数。
4. 空库时这张卡改成一个空态：「还没有任何数据，记第一笔开始」+ 按钮直跳记账页。

**代价**：约 130 行（provider 35 行 + 卡片 70 行 + 空态 25 行），0 张表变更。
**破哪些测试**：`test/features/settings/ledger_settings_screen_test.dart` 的「四类结构入口按动的频率从上到下排」断言用的是 `getTopLeft().dy` 比较，插入新卡片不会破坏相对顺序，但需要补一个新用例验证计数正确。

### P0-3　标签管理页 + 记账页标签入口

**现状**：`transaction_model.dart:56` 注释写得很清楚「tags 在 DB 中以 JSON 数组字符串存储，模型层用 List 暴露」，`:255` 有手写 JSON 编解码，DAO 关键词搜索专门 `OR tags LIKE ?`。**但全项目 grep `tags` 的结果里，没有一处是 UI 输入**：只有模型层、DAO、筛选面板的局部变量名撞词。

**改法**：
1. 记账页（`add_transaction_screen.dart`，备注框 `:1259` 那一行下面）加一行「标签」，样式复用 `QuickPickPill` 的胶囊：已选标签实心主色、未选槽色，右侧一个「+」打开输入。
2. 输入支持逗号/空格分隔一次多个，自动 trim + 去重，单标签上限 12 字。
3. 新建 `tag_manage_screen.dart`：列出所有用过的标签及各自笔数（`SELECT tags FROM transactions` 在 Dart 侧展开计数即可，标签总量是几百级，不值得为它建表），支持改名（批量更新所有含该标签的流水）与删除。
4. 入口挂在 `ledger_settings_screen.dart` 第五行「标签」。

**代价**：约 220 行（记账页输入 60 行 + 管理页 120 行 + 入口与 provider 40 行）。
**注意**：改标签是批量写，必须包在一个事务里（沿用 `transaction_dao.dart` 现有的 `database.transaction` 写法），否则改到一半失败会留下一半旧标签一半新标签。
**破哪些测试**：`add_transaction_rules_test.dart` 里「日期胶囊和类型条排在同一行」的 `dy` 断言不受影响（标签行在更下面）；但记账页纵向高度变了，`tools/ui_shots/capture_test.dart` 的 03/16 两张图需要重拍。

### P0-4　月度总预算 + 分类预算 + 首页环形进度

**现状**：只有项目预算。`project_calculator.dart:163 hasBudget` / `:166 budgetRemainingCents` / `:172 budgetUsage` / `:179 isOverBudget` / `:183`（80% 接近阈值）这套算法很完整，但它只服务于「一个项目投了多少钱、回了多少」。**日常生活的「这个月还剩多少能花」完全没有。** 竞品首页那张环形进度卡就是干这个的。

**改法**：
1. 新表 `budgets`：`id / scope('total'|'category') / category_id / amount_cents / period('month') / created_at`，`kDatabaseVersion` 5 → 6，写迁移（建表 + 索引 `scope, category_id`）。
2. `BudgetCalculator`：`spentCents`（当月该 scope 的支出合计，`type = expense` 且 `date` 落在月内）、`remainingCents`、`usage`（0..∞）、`isOver`。**全程 int 分，`usage` 只在展示层转 double**，与 `project_calculator` 保持同一套纪律。
3. 首页 `SummaryCard` 下方加一张预算卡：环形进度（`CustomPainter` 画弧，不要引第三方图表库）+ 中间「还剩 ¥N」+ 下方「已花 ¥N / 预算 ¥N」+ 超支时环变 `error` 色并把中间文案改成「超支 ¥N」。
4. 设置页新增「预算」入口：总预算一个数字输入 + 分类预算列表（可加可删）。没设预算时首页不显示这张卡，不占位。

**代价**：约 400 行（DDL 与迁移 40 行 + DAO 90 行 + calculator 70 行 + 首页环形卡 110 行 + 设置页 90 行）。这是本方案里唯一动数据库的一条。
**破哪些测试**：所有 `sqfliteFfiInit` 的测试都会跑迁移，需确认迁移在空库与 v5 库上都能过；`dashboard` 相关截图（01/15）要重拍。

### P1-1　复盘页「分类支出排行」可切维度

**现状**：`analytics_screen.dart` 的排行段只按分类聚合。竞品的「定制统计」允许把同一批数据换维度看。

**改法**：排行卡标题右侧加一个四段小切换（分类 / 项目 / 账户 / 标签），切换只改 `GROUP BY` 的列，图表与配色不变。四个维度都是 `transactions` 上已有的列（`category_id` / `project_id` / `account_id` / `tags`），**不需要新查询能力，只是把 `transaction_dao` 里那条聚合 SQL 的 group 列参数化**。

**代价**：约 150 行。**破测试**：`analytics_screen_test.dart`（12 个用例）里若断言了排行卡结构需补一个切换用例。

### P1-2　账户子类型与信用卡额度

**现状**：`accounts.kind` 只有 `asset` / `liability` 两值。竞品的「存款记账」核心是「这笔钱在哪个口袋、是不是信用卡」。

**改法**：`accounts` 加 `subtype('cash'|'debit'|'credit'|'wallet'|'investment')` 与 `credit_limit_cents`（仅 credit 用）。信用卡账户在账户页显示「已用 / 额度」与使用率条，还款走现有的 transfer（信用卡 → 储蓄），不新增交易类型。

**代价**：约 260 行（迁移 30 + 编辑对话框 90 + 账户卡 80 + 计算 60）。**优先级 P1**：它让「负债」从抽象的两个字变成看得见的额度条。

### P1-3　操作日志（把单步撤销升级成历史）

**现状**：删除/修改后 5 秒内可撤销（`app-toast` 的 `action.label == '撤销'`），过了就没了。竞品的「操作日志 / 数据时光机」是完整历史。

**改法**：新表 `operation_logs`：`id / kind('create'|'update'|'delete'|'restore') / entity('transaction'|'account'|'category'|'project') / entity_id / before_json / after_json / at`。写操作在同一个 `database.transaction` 里落一条日志。设置页加「操作日志」页，按时间倒序列出，每条可「回滚到这一步」（只支持单条逆操作，不做全局时间旅行 —— 全局回滚和快照恢复语义会打架）。

**代价**：约 280 行。**风险**：日志表会随使用无限增长，需要保留策略（比如只留最近 500 条，或 90 天）。这条要慎重，建议放在 P1 末尾做。

### P2-1　主题色（4-6 套主色）

**现状**：只有明暗两档，主色写死在 `AppTheme` 的 `ColorScheme` 里。

**改法**：`AppTheme` 的 `ColorScheme` 改成接受一个 `seedColor` 参数，设置页给 6 个色点（蓝 / 青 / 紫 / 橙 / 绿 / 玫红），选中存 `SharedPreferences` 或现有的键值存储。

**代价**：约 200 行，但**会动全部 40 张 golden 截图**（主色变了，所有主色元素都变），所以放在最后，等 UI 稳定了再做。

### P2-2　图片附件

**改法**：`transactions` 加 `attachment_path TEXT`（只存相对路径，文件放应用私有目录 `attachments/`，不进数据库 BLOB —— 一张 3MB 的照片塞进 sqlite 会让备份包膨胀十倍）。记账页备注下面加一个「拍照/相册」按钮，详情页显示缩略图，点开全屏。

**代价**：约 300 行 + 需要 `image_picker` 依赖。**注意**：坚果云备份包要把 `attachments/` 一起打包，否则换机后图片全丢 —— 这条会牵连 `backup_data_engine`，属于「便宜不了」的那类。

### P2-3　拆分交易

**改法**：`transactions` 加 `parent_tx_id`。父笔不参与统计（`SUM` 时排除 `parent_tx_id IS NOT NULL` 且 `parent_tx_id` 指向的父笔不重复计），子笔各自挂分类与金额，金额之和必须等于父笔 —— 用 `CHECK` 约束做不到（跨行），在应用层校验并在保存前算一次合计。

**代价**：约 550 行，且**会污染所有金额聚合查询**（`transaction_dao` 里每一处 `SUM(amount)` 都要加排除条件），是全方案风险最高的一条。建议等预算与标签稳定后再说。

### P2-4　CSV 导入

**现状**：只有导出（`csv_exporter.dart:15 CsvExporter` / `:42 build` / `:82 suggestFileName`）。

**改法**：`file_picker` 选文件 → 按表头映射到我们的字段 → 预览前 20 行让用户确认列映射 → 导入时按「日期 + 金额 + 备注」去重 → 整批在一个事务里写。

**代价**：约 700 行（解析 + 映射 UI + 去重 + 错误报告）。竞品那句「智能识别，无需模板，支持 99% 账单文件」听着诱人，但那是拿服务端模型在猜；本地做只能做「列映射向导」，宣传上不要学它那句。

### P2-5　日历视图

**现状**：无。`_DayHeader`（`transaction_list_view.dart:398`）只是列表里的日期分隔条。

**改法**：新页 `calendar_screen.dart`，月历格子里显示当日净额（正绿负红、极小字号），点某天跳到那天的流水。数据用现有 `transaction_dao` 的按日聚合即可。

**代价**：约 350 行。**收益中等**：它好看，但记账的人真正天天看的是列表。排在 P2。

---

## 四、明确不学的部分

| 竞品做法 | 为什么不学 |
| --- | --- |
| 底部五 tab（首页/账户/统计/更多/我的） | 我们已经是「首页 + 抽屉 + push」的成熟结构（`main.dart:108` 直接返回 `DashboardScreen`，全 App 无 `NavigationBar`），五 tab 会推翻全部导航与 40 张截图，换来的只是少点两下。**保持抽屉**。 |
| 「更多」页四宫格（往来 / 计划 / 预算 / 存钱） | 四宫格是给「功能多到放不下」的 App 用的。我们的入口只有 9 个，抽屉一屏放得下，再套一层宫格只是多一次点击。 |
| 会员价目、权益九宫格、兑换码 | 不做会员。 |
| 多币种 / 汇率 sparkline | 单币种本地记账，汇率页对用户没有决策价值。 |
| 商家（merchant）独立表 | 「商家」和「备注」在我们的数据模型里是同一件事。多一张表就要多一套选择器、管理页、合并逻辑，收益是「同一家店能统计」，而备注关键词搜索已经能覆盖 80% 的场景。 |
| 手册页（12 条图文教程） | 教程是「功能复杂到需要解释」的症状。真到了需要它的那天，说明前面某处设计没做好。 |

---

## 五、分批路线

| 批次 | 内容 | 预计行数 | 动数据库 | 破截图 |
| --- | --- | --- | --- | --- |
| **V7** ✅ | P0-1 搜索入口 + P0-2 数据管理页 + P0-3 标签 | 实做约 1,640 行（原估 410） | 否 | 03/16（记账页）、34/34b（账本设置），实破 0 张、新增 4 张 |
| **V8** ✅ | P0-4 月度总预算 + 分类预算 + 首页环形（P1-1 排行切维度未做，并入 V9） | 实做约 2,646 行（原估 550） | 是（v5→v6，两张表） | 01/15（首页），实破 0 张、新增 3 张 |
| **V9** ✅ | P1-1 排行四维度切换 + P1-2 账户子类型 + P1-3 操作日志 | 实做约 3,900 行（原估 540，含 P1-1 并入） | 是（v6→v7，加两列一张表） | 06/17（分析页），实破 0 张、新增 4 张 |
| **V10** ✅ | P2-导入（CSV 导入三段式）+ 备份白名单补齐与往返一致性 | 实做约 1,730 行（原估 2100 里的导入一项） | 否（不加表不加列，v7 不动） | 实破 0 张、新增 3 张 |
| **V11+** | P2 剩余（主题色 / 附件 / 拆分 / 日历） | 约 1800 行 | 是 | 全部 |

每批结束照旧跑四件套：`dart format --set-exit-if-changed lib test tools` → `flutter analyze`（0 error 0 warning）→ `flutter test` → `bash tools/shots.sh`，并同步 README 与 docs 里的数字。

---

## 六、一句话总结

竞品最值得学的不是那些会员功能本身，而是**它对「数据长什么样」这件事的执念**：账本详情页把五个计数摊开、分类行挂「N 笔交易」、预算卡直接把剩余金额画成环。我们的数据层比它扎实（int 分、事务原子性、快照回滚、CSV 导出、坚果云同步一个不少），但**用户看不见自己的数据**。

所以第一步不是加功能，是**把已经有的东西露出来**：搜索、计数、标签。这三件做完，用户对「我的账本」的感知会立刻不一样，而代码几乎没风险。
