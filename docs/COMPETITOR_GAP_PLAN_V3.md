# 对标 openGym 的改进方案（V3）

> **对照对象**：[openGym](https://github.com/DuarteSantos8/openGym)（AGPL-3.0，自托管健身追踪 App，v1.4.5）。在线 demo：<https://opengym.ch/demo/>（真应用 + 示例数据，可免登录点）。
> **对照方式**：读仓库 README 与 `frontend/src/` 结构，逐屏点开 demo（首页 / 复盘 / 计划 / 训练 / 动作库 / 历史 / 设置 / 外观子页），共 9 屏实拍。
> **本方案基线**：`0.2.2+14` · lib 145 文件 38,819 行 · test 103 文件 26,143 行 · 1082 个用例 · 60 张截图。
> **状态：11 条已全部落地**（`0.3.1+31` / lib 180 文件 49,343 行 / test 124 文件 1,273 用例 / 73 张截图），落地报告见 `docs/UI_POLISH_REPORT_V14.md`。
> V16 之后的界面结构改造见 `docs/UI_POLISH_REPORT_V16.md`；卡片身份色与栅格化见 `docs/UI_POLISH_REPORT_V17.md`；首页与复盘页的扇形构成图见 `docs/UI_POLISH_REPORT_V18.md`；复盘页的时间口径（月 / 年与月份选择面板）见 `docs/UI_POLISH_REPORT_V19.md`；下一轮的 6 条用户问题与 17 条遗留见 `docs/KNOWN_ISSUES_REPORT_V20.md`。
> **前提不变**：不做会员板块、不做付费墙、不做云账号体系。openGym 本身也没有这三样，所以这次是同类产品对照，不是竞品抄作业。

---

## 一、结论先行：如果只做三件事

| # | 做什么 | 为什么是它 | 成本 |
|---|---|---|---|
| 1 | **设置行直接显示当前值** | openGym 全站做法：每一行右侧写着「Dark · openGym green」「Fixed Week · Mon」「v1.4.5」，不用点进去才知道现在是什么状态。我方 `settings_screen.dart` 八行里七行只有一个箭头。全篇最便宜、感知最强的一条。 | 约 60 行，0 新依赖 |
| 2 | **流水页补月份切换 + 当月合计** | 现在流水页只有「6 笔 · 个人日常」，没有「这个月一共花了多少、进了多少」，也不能翻月。首页能翻月、复盘能翻月、流水不能 —— 三个地方三种行为。openGym 的 History 每张卡都自带「52 min · 17 sets · 7,800 kg」。 | 约 110 行 |
| 3 | **复盘页从一条长滚动改成页内分段** | openGym 的 Stats 用 `Overview / Body / Lifts / Effort` 四段把四屏内容装进一屏。我方复盘页现在是五个 `_SectionTitle` 一路滚到底，想只看排行要滑三段。V12 说的「不拆页」可以继续不做，但页内分段是另一回事。 | 约 130 行 |

这三条加起来约 300 行、约 10 个新用例、破 3 张截图（`05-transaction-list`、`06-analytics`、`07-settings`）。

---

## 二、openGym 的做法逐条判断

| openGym 的做法 | 我方现状 | 判断 |
|---|---|---|
| 设置每行右侧显示当前值 | 只有箭头（`settings_screen.dart:118-196`） | **学**。P0-1 |
| History 每张卡自带时长/组数/容量三元摘要 | 流水页只有总笔数（`transaction_list_screen.dart:167-177`），无月合计、无翻月 | **学**。P0-2 |
| Stats 二级分段（Overview/Body/Lifts/Effort） | 复盘页五个 `_SectionTitle` 单页长滚动（`analytics_screen.dart:60`） | **学（页内分段，不拆页）**。P0-3 |
| 设置项可搜（整宽 Search…） | 无（设置 8 项 + 抽屉 9 项，全靠记位置） | **学，但降级**：先做抽屉 + 设置的统一搜索入口，不做全站搜索。P2-1 |
| 首页卡片右上 × 可关 / Hide until next month | `RecurringDueBanner` 是唯一常驻条，`pending == 0 && due.isEmpty` 时 shrink，无关闭（`recurring_due_banner.dart:65`） | **学**。P1-1 |
| 功能搬家后原地留一句指路（Now in Stats, next to Muscle balance） | 抽屉改版后没有留任何指路 | **学**，成本极低。P1-2 |
| 把数字翻译成人话（About 2× a blue whale / 1 more rep for a record） | 环比已有「较上月 +12%」（`summary_card.dart:371` `_DeltaLine`）、预算环已有「日均 ￥42 · 12 天」（`budget_ring.dart:134`） | **部分已有，继续补**。P1-3 |
| Modules：整块功能可关，数据不删 | 无（grep `modules|featureToggle` 0 命中） | **降级学**：只做首页卡片显隐，不做全模块开关。P2-2 |
| Demo 账号 Example data, only in this browser | `seed_data.dart:9` 明确「不预置任何交易流水」，无示例模式 | **学**，作为试用/截图/教学入口。P2-3 |
| 年度回顾（Your year in openGym） | 无 | **缓做**。P3-1 |
| Accent color 九色圆点换主色 | 全手写色阶，`brandBlue` 写死在 `app_theme.dart:24`，深色 `_darkScheme` 直接用它当 primary（`:578-580`） | **不做**，理由见 P2-4。 |
| Motion 分段（Like the phone / Less） | 已有 `reduceMotion(context)`（`lib/shared/utils/motion.dart:22`）读系统开关，但没有 App 内开关 | **可选**，见 P2-5。 |
| 底部五 tab + 中间大圆形主操作 | 只有 FAB「记一笔」（`dashboard_screen.dart:66-71`） | **不做**，理由见 P3-2。 |
| Swipe 左滑删除 + Undo | 已有（`transaction_list_view.dart` 5 处撤销、`batch_action_bar.dart` 3 处） | **已具备**。 |
| 双列卡片网格（动作库 / 历史） | 项目页卡片列表、分类页四列网格 | **已具备**。 |
| 空态插画 + 一句话 + 主按钮 | `EmptyStateWidget` 覆盖 14 个页面 | **已具备**。 |
| 骨架屏 | `lib/shared/widgets/skeleton_box.dart` 33 处 + 复盘/首页 | **已具备**。 |
| 每个目标解释为什么是这个数 | 预算环日均有了；分类占比有了；周期账单到期条没有解释 | **部分已有**，P1-3 补。 |
| 多币种 / 桌面小组件 / 26 语言 / Passkeys / 多端合并 / 进度照片 / MCP / webhooks | 我方单币种、无小组件、中文单语、本地单机、无照片、无 MCP | **不做**，全部超出本地单机记账的范围。 |

---

## 三、逐条方案

### P0-1　设置行直接显示当前值

**现状**

- `lib/features/settings/presentation/settings_screen.dart:118-125`「坚果云备份与恢复」`trailing: const Icon(Icons.chevron_right)`
- `:126-136`「静默自动备份」是 `SwitchListTile`（开关本身就是状态，不用改）
- `:153-166`「导出全部账本 JSON」`trailing` 只有 spinner / chevron
- `:167-179`「清空账本数据」无 trailing
- `:185-196`「版本」已经是 `trailing: Text(kAppVersion)` —— 全页唯一一个显示值的地方
- 外观段是 `SegmentedButton`（`:81-109`），选中态自带，不用改

**改法**

1. 新增 `_ValueText(String text, {String? key})`：`bodySmall` + `onSurfaceVariant` + `tabularFigures`，`maxLines: 1` + `overflow: ellipsis`，右侧留 4px 再跟 chevron。
2. 三处 `trailing` 改成 `Row(mainAxisSize: min)[_ValueText(...), Icon(chevron_right)]`：
   - 「坚果云备份与恢复」→ 读 `webDavServiceProvider`（`lib/core/backup/backup_providers.dart:59`，FutureProvider<WebDavService>）：能拿到配置就显示「已连接 · 用户名」，否则「未配置」。**注意它是 FutureProvider**，要用 `.valueOrNull` 而不是 `.value`，加载中显示空串而不是「未配置」（否则会闪一下）。
   - 「导出全部账本 JSON」→ 显示上次导出时间（新增 `lastExportAtProvider`，存 `flutter_secure_storage` 同层的一个轻量 key，不引新依赖）；从未导出显示「从未导出」。
   - 「清空账本数据」→ 显示「N 笔」（复用 `ledgerStatsProvider`，`lib/features/settings/presentation/ledger_stats_screen.dart:29` 已在 watch 它，避免再查一次库）。
3. 「关于」段补一行「数据存储」→ 值「仅本机」（对应 openGym 的 Everything / demo 卡上的 only in this browser）。

**代价**：约 60 行（含一个 provider 与一个 `_ValueText`）。0 新依赖。

**会破什么**

- `test/features/settings/auto_backup_and_settings_test.dart:483-527` 只断言 key 存在与 `find.text(kAppVersion)`，**不破**。
- 新增断言要注意：`find.text('未配置')` 这类短词会在别处撞车，一律用 key 断言（`settings-backup-sync-value` 等）。
- 截图 `07-settings.png` 会变（**必重拍**）。

---

### P0-2　流水页补月份切换 + 当月合计

**现状**

- `lib/features/transactions/presentation/screens/transaction_list_screen.dart:167-177` `_CountBar` 文案是 `value.length + ' 笔 · ' + _scopeLabel(selection)` —— **全量笔数，不分月**
- 该页没有月份步进器（`month` 在该文件只命中 `:295` 的 `_shortDate`）
- 首页有 `_MonthStepper`（`summary_card.dart`），复盘有 `MonthStepper`（`analytics_screen.dart:73-75`），流水没有 → 三处三种行为
- 日分组头已经带当日合计（截图 `05` 里的「今天 1 笔 −35.00」），但**没有月合计**

**改法**

1. 流水页顶部（`_CountBar` 之上）加一行 `MonthStepper`，但**默认值是 null = 全部时间**，不是当月 —— 流水页的主要用途是翻旧账，默认锁当月会让用户以为数据没了。步进器左侧标签写「全部时间」时点箭头才进入按月模式。
2. `TransactionFilter` 已有 `startDate/endDate`（`lib/features/transactions/domain/transaction_filter.dart:25,28`），月份切换只需 `setFilter(filter.copyWith(startDate: 月初ms, endDate: 次月初ms - 1))`，**不用改 DAO**。
3. `_CountBar` 文案改成两段：`N 笔 · 支出 ￥X · 收入 ￥Y`（转账不计入，与 `draftTotalCents` 口径一致），`_scopeLabel` 挪到第二行小字或去掉（账本名首页已经有了）。
4. 空月份不显示空态插画，显示「11 月没有流水」+「回到全部时间」按钮 —— 空态要和「真的一笔都没有」区分开（这是 openGym Rest day / Tap to plan something 的思路）。

**代价**：约 110 行。

**会破什么**

- `test/features/transactions/transaction_list_screen_test.dart` 里对 `txlist-meta-bar` 文案的断言（若有 `' 笔 · '` 字面匹配）要改。
- `test/shared/ui_touchup_test.dart` 若断言了 meta bar 位置，需复核。
- 截图 `05-transaction-list.png`、`21-transaction-list-light.png`（**必重拍**）。
- 风险：`filtered` 为真时已经有一条 `_FilterSummaryBar`（`:178-189`），月份切换与筛选条会**同时出现两行**。护栏：按月模式下 `_FilterSummaryBar` 的 `parts` 去掉日期段（`describe()` 已支持传 `dateLabel: null`）。

---

### P0-3　复盘页页内分段

**现状**

- `lib/features/analytics/presentation/screens/analytics_screen.dart:60` `ListView(key: 'analytics-body')`
- 五个段标题依次：`最近 N 个月`（`:80`，`TrendChart` key `analytics-trend-chart`）、`本月 vs 上月`（`:116`，`_CompareCard` key `analytics-compare-card`）、`这个月每天`（`:128`，`MonthHeatmap`）、`支出排行`（`:140`，`analytics-ranking`）、`逐月对比`（`:203`，`MonthCompareGrid`）
- `_SectionTitle`（`:216`）只是 `Padding + Text`，没有折叠/锚点能力

**改法**

1. 在 `MonthStepper` 下面加一个整宽 `SegmentedButton`（三段）：**总览**（趋势图 + 本月 vs 上月）/ **明细**（热力图 + 逐月对比）/ **排行**（支出排行，含四维切换）。
2. 用 `IndexedStack` 保留三段状态（滚动位置、排行维度选择），不要 `switch` 重建 —— 切回来发现维度被重置比不能切更烦。
3. 段内不再需要「最近 N 个月」这类导航性标题，只留解释性副标题。
4. `RankingDimension` 四维切换条（`ranking-dimension-bar`）留在「排行」段内。

**代价**：约 130 行（主要是拆 `ListView` 的 children 与包 `IndexedStack`）。

**会破什么**

- `test/features/analytics/analytics_screen_test.dart`：`analytics-screen` 与 `analytics-body` 的 key 保留；但所有「滚到某段再断言」的用例要改成「先切段」。已知涉及 `:287` compareGrid、`:297/:298` thisRow/lastRow、`:314-356` 热力图点击 —— 这几组需要先 tap 分段再断言。
- 截图 `06-analytics.png`、`17-analytics-light.png`、`25-analytics-light-320.png`、`32-analytics-heatmap.png`、`33-analytics-heatmap-light-320.png`、`45-analytics-ranking-account.png`（**六张全重拍**）。
- 风险：`IndexedStack` 会把三段同时 build，`TrendChart` 的入场动画（`_grow`）会在不可见时跑完，切过去看不到动画。护栏：`TrendChart` 加 `active` 参数，未激活时不启动动画（它已有 `AnimationController`，加个 `if (!active) return` 即可）。

---

### P1-1　首页常驻条可关闭

**现状**

- `lib/features/transactions/presentation/widgets/recurring_due_banner.dart:65` `if (pending == 0 && due.isEmpty) return const SizedBox.shrink();` —— 只有没内容时消失，有内容就一直在
- 没有 × 按钮，没有「今天不再提示」
- 全库 grep `dismiss|不再显示|隐藏此卡` 只命中 `transaction_list_view.dart`（滑动删除相关），**没有卡片关闭机制**

**改法**

1. 右侧 `chevron_right`（`:116-120`）左边加一个 24px 的 `IconButton(Icons.close_rounded)`，key `dashboard-recurring-banner-dismiss`。
2. 点击后写入 `flutter_secure_storage` 的 `banner.dismissed.<yyyy-mm-dd>`，当天不再显示（跨天自动失效 —— 周期账单是「今天到期」，明天该提醒还是要提醒）。
3. 关闭时给 `SnackBar`：「今天不再提醒」+「撤销」动作（撤销就删掉那个 key）。**必须带撤销**，否则用户手滑就丢了一天的提醒。
4. 抽屉里「周期账单」入口不变 —— 关的是提示条，不是功能。

**代价**：约 45 行。

**会破什么**

- 无既有测试断言 banner 的持久性（`test/features/dashboard/` 下无 `recurring_due_banner_test.dart`），**不破**。
- 截图 `01-dashboard.png` 会多一个 ×（**必重拍**）。

---

### P1-2　功能搬家留指路

**现状**：抽屉（`profile_drawer.dart:77/110/119/128`）四组九项，首页顶栏只剩一个头像。用户如果记得「以前这里有个账户按钮」，现在没有任何提示告诉他去抽屉。

**改法**：抽屉每一项的副标题已经是说明（「全部记录，按天分组」），够用。**真正缺的是摘要卡 → 复盘的指路**：迷你折线 `BalanceSparkline` 可点（`onTap: AnalyticsScreen.push`），但没有视觉暗示。在折线右侧加一个 12px 的 `chevron_right`，颜色 `onSurfaceVariant.withValues(alpha: 0.5)`。

**代价**：约 8 行。**会破什么**：`test/features/dashboard/balance_sparkline_test.dart` 若断言子组件数量需复核；截图 `01-dashboard.png`（同 P1-1 一起重拍）。

---

### P1-3　把数字说成人话（继续补）

**已有**：环比「较上月 +12%」（`summary_card.dart:371` `_DeltaLine`，未知时不画箭头）、预算环「日均 ￥42 · 12 天」（`budget_ring.dart:134`）、分类「3 笔 · 75%」（`category_manage_screen.dart` `_usageLabel`）。

**缺三处**：

1. **趋势图空月**：`analytics.dart:108` `monthlyTrend` 会给无数据月份补 0 点（注释写明是为了不让折线连过去），但图上没有「这个月还没到」的说明。截图 `06` 里 11 月只有一根柱，其余全空，读者第一反应是「数据丢了」。改法：`TrendChart` 在当前月及以后的柱位上方加一个极淡的「—」，或在图下一行小字写「只统计到 12 月 2 日」。
2. **周期账单到期条**：现在写「1 笔周期账单今天到期」，没说金额。改成「房租 ￥2800 今天到期」（`due.first` 已有 `name` 与 `amountCents`）。
3. **流水页月合计**（P0-2 已含）。

**代价**：约 40 行。**会破什么**：趋势图无空月断言，不破；banner 文案变了，`recurring_due_banner` 相关 `find.text` 断言要改。

---

### P2-1　抽屉 + 设置统一搜索（降级版）

**现状**：设置页 4 段 8 项（`settings_screen.dart:65-200`），抽屉 4 组 9 项（`profile_drawer.dart:77-135`）。找「自动备份」要先想「在设置还是抽屉」。

**改法**：在抽屉 `drawer-today` 之下加一个 40px 的假搜索框（`InkWell` 不是 `TextField`），点开一个全屏 `showSearch` 风格页面，数据源是**手写的一张 17 项清单**（title / keywords / route），不做运行时反射。匹配规则：包含匹配 + 拼音首字母（`zdbf` → 自动备份）。

**代价**：约 150 行（含 17 项清单与一个 `SearchDelegate`）。

**会破什么**：`test/features/dashboard/profile_drawer_test.dart:169-289` 断言了抽屉各项 key 与宽度（`:113` `closeTo(390 * 0.66)`、`:143` 320 屏），加搜索框不改宽度，**不破**；但若加在头部会让 `drawer-today`（`:426`）位置下移，涉及 `:286-289` 的 `measure()` 高度断言，**可能破**。护栏：搜索框放在 `drawer-today` 之下。

---

### P2-2　首页卡片显隐（Modules 的降级版）

**现状**：首页 body 写死三块（`dashboard_screen.dart:72-80`）：`SummaryCard` / `RecurringDueBanner` / `_TransactionList`。摘要卡内部三指标也写死（`summary_card.dart:110/140/162`）。

**改法**：设置页「外观」段下加一个「首页显示」子页，三个 `SwitchListTile`：摘要卡 / 待办提示条 / 最近流水。**只做显隐，不做数据删除**（openGym 的 Modules 也是这个承诺）。

**代价**：约 80 行（一个 provider + 一个子页 + 首页三处 if）。

**会破什么**：截图 `01/13/14/15/23`（首页五张）在默认全开时**不变**，不破；只有用户主动关掉才变。

---

### P2-3　示例账本

**现状**：`lib/core/database/seed_data.dart:9` 明确「不预置任何交易流水，也不预置专项项目 —— 那是用户数据，不能凭空生成」。这个判断是对的，**不能改首次启动的种子**。

**改法**：设置 → 本地数据 → 新增「载入示例账本」：一次性插入 30 笔跨 3 个月的流水 + 2 个项目 + 1 个预算，全部打 `isSample = true` 标记（`transactions` 表加一列，或用一个保留的 `source` 值）。同页提供「移除示例账本」按钮，按标记物理删除，**绝不碰真实数据**。

**代价**：约 160 行（含 DDL 一列 + 30 笔 fixture + 两个按钮）。

**会破什么**：`lib/core/database/ddl.dart` 加列要走迁移（现有迁移版本要 +1），`test/core/` 下迁移测试要补一条。风险中等。

---

### P2-4　主题换色（建议不做）

**为什么不做**

- `app_theme.dart:24` `brandBlue = 0xFFA8C7FA` 不只是主色：`_darkScheme` 直接把它当 `primary`（`:579`），`onPrimary` 是 `onBrand`（`:580`），FAB 主题在深色下也用它（`:467-468`），`category_tint.dart:22` 的转账色是 `brandViolet`。换主色等于**同时换掉主色、FAB、转账色、抽屉渐变、选中胶囊**，且深色下 `onBrand = 0xFF0B1220` 的对比度是按这个浅蓝算的 —— 换成绿色或粉色，文字对比度会直接掉到 3:1 以下。
- 我方色阶是手写的两套（`_lightScheme:537`、`_darkScheme:578`），不是 `fromSeed` 现算。注释里写得很清楚：`fromSeed` 会给出发灰的色板，所以刻意手写。手写色板 + 运行时可换色 = 要为每个 accent 各写一套，或退回 `fromSeed`（等于放弃现在的观感）。
- 收益：换个颜色。代价：整套色板重构 + 十几处对比度重算 + 60 张截图全重拍。

**如果非做不可**：只做「强调色」—— 换 FAB、选中胶囊、进度条三处，主色与文字色不动。成本约 120 行，收益有限。

---

### P2-5　动效开关（可选）

**现状**：`lib/shared/utils/motion.dart:22` 已经读系统开关（`disableAnimations` / `accessibleNavigation`），`:28` 提供「把时长收成零」的统一入口，`EntryFade` / `PressableScale` / `SkeletonBox` 都在用。**只缺一个 App 内开关**（有些用户不想改系统设置）。

**改法**：`reduceMotion()` 里多读一个 `appReduceMotionProvider`（存 `flutter_secure_storage`），任一为真即减弱。设置页外观段加一个 `SwitchListTile`「减少动效」。

**代价**：约 35 行。**会破什么**：无。

---

### P3-1　年度回顾（缓做）

`analytics.dart` 已有 `monthlyTrend`（`:108`）、`categoryBreakdown`（`:150`）、`compareMonths`（`:190`）、`dailySpend`（`:206`）—— 数据层够用，缺的是一个独立页面（12 个月汇总 + 最强月份 + 最贵分类 + 最长连续记账天数）。

成本约 250 行 + 5 个用例。**建议放到 12 月中做**，作为年底彩蛋，现在做没人看。

---

### P3-2　底部五 tab（不做）

openGym 的 `Home / Plan / Start / Stats / Exercises` 五 tab + 中间大圆按钮，是健身 App 的标准形态（训练是高频、多入口）。记账 App 的主操作只有一个「记一笔」，而且已经在右下 FAB 上。改成五 tab 会把抽屉里 9 个入口重新摊开，破掉 `profile_drawer_test.dart` 全套（`:113/:143` 宽度、`:169-289` 九项 key）与至少 10 张截图，收益是「看起来更像一个 App」。

**结论：不做。** 如果将来真要做，先做 P0-1/P0-2/P0-3，把信息架构理顺再谈导航形态。

---

## 四、口径与坑

| 坑 | 说明 |
|---|---|
| 月份口径三处不一 | 首页跟 `dashboardMonthProvider`（可翻月）、复盘跟自己的 `MonthStepper`、流水**没有月份**。P0-2 做完后要统一到 `TransactionFilter.startDate/endDate` 这一个口径，别再各存一个 `DateTime`。 |
| 转账不计入合计 | `draftTotalCents`（`recurring_due_banner.dart:133`）与 `monthlyTrend`（`analytics.dart:132` 的 `case transfer: break`）都跳过转账。P0-2 的月合计必须同样跳过，否则「支出 ￥X」会和复盘页对不上。 |
| 空月份 vs 空账本 | 现在是同一个 `EmptyStateWidget`（`dashboard_screen.dart:193-198` 文案「这个视角还没有流水」）。P0-2 要区分：翻到没数据的月份说「11 月没有流水」，一笔都没有才说「记一笔」。 |
| `IndexedStack` 与入场动画 | 见 P0-3 的护栏：不可见段不启动动画。 |
| 设置值文案复用 | `find.text('未配置')` 这类短词在别处也会出现，测试一律用 key 断言。 |
| 抽屉高度断言 | `profile_drawer_test.dart:286-289` 有 `measure()` 高度断言，往抽屉里塞东西要放在 `drawer-today` 之下。 |

---

## 五、分批与验收

| 批 | 内容 | 代码量 | 新用例 | 重拍截图 |
|---|---|---|---|---|
| **批 1** | P0-1 设置当前值 + P1-2 折线指路 | 约 70 行 | 约 3 例 | 2 张（07、01） |
| **批 2** | P0-2 流水月份与月合计 + P1-3 人话三处 | 约 150 行 | 约 5 例 | 2 张（05、21） |
| **批 3** | P0-3 复盘页内分段 | 约 130 行 | 约 4 例（改 6 例） | 6 张 |
| **批 4** | P1-1 提示条可关 + P2-5 动效开关 | 约 80 行 | 约 4 例 | 1 张 |
| **批 5**（可选） | P2-1 抽屉搜索 / P2-2 卡片显隐 / P2-3 示例账本 | 约 390 行 | 约 10 例 | 0 张（默认不变） |

**每批完成后固定跑四件套**：`dart format --set-exit-if-changed lib test tools` → `flutter analyze lib test tools`（0 error 0 warning）→ `flutter test`（全绿）→ `bash tools/shots.sh`（张数对得上）。

**建议顺序**：批 1 → 批 2 → 批 3。批 1 最便宜且立刻能感觉到；批 2 修的是三个地方三种行为；批 3 观感最大但破测试最多。

---

## 六、待定

1. **做哪几批**：批 1 / 批 2 / 批 3 / 批 4 / 批 5，或全做。建议先批 1 + 批 2（合计约 220 行，破 4 张截图）。
2. **流水页月份默认值**：全部时间（推荐，翻旧账优先）还是当月（与首页一致）？
3. **复盘页分段命名**：总览 / 明细 / 排行（推荐）还是趋势 / 对比 / 排行？
4. **示例账本要不要做**：它会给 `ddl.dart` 加列并触发一次迁移，是这份方案里唯一有数据风险的一条。