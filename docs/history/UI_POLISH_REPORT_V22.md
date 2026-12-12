# V22 遗留收口批：导入回路、日志三件事、口径记忆与概览卡情绪

> 版本 `0.3.1+28` ｜ `lib` 179 文件 48,961 行 ｜ `test` 123 文件 30,132 行 ｜ 1260 用例全绿 ｜ 73 张截图
> 静态分析 558 条全部 info 级，0 error 0 warning。
> （本报告写于 V22 收尾时；之后的 V23 玻璃批把规模推到 lib 180 文件 49,386 行 / test 124 文件 30,451 行 / 1272 用例 / 559 条 info，见 `docs/GLASS_MORPHISM_REPORT_V1.md`。）
> 数据库 schema 由 v7 升到 v8（只加两列，纯默认值）。

## 一、这批为什么是「遗留」而不是「新功能」

V20 盘点表里还剩 L7~L17 十一条（`docs/KNOWN_ISSUES_REPORT_V20.md`）。它们不是被人忘了，
是当时判断「先把数据安全和界面收口做完再碰」。这批把它们一次收掉十条，只剩 L15 刻意不动。

分三组看的理由很简单：**它们各自都能独立验收，但共享同一批测试夹具**。

1. **导入回路（L7 / L8）** —— 一次导入的两个失败方向：导错了怎么办、导对了想核对怎么办。
2. **日志三件事（L10 / L11 / L12 / L13）** —— 日志以前只记流水，现在记账本结构；
   记多了就得能筛（L10）、能看懂（L12）、能数（L13）。这三条必须一起做，
   否则「日志变多了」只是把噪音堆高。
3. **口径与视觉（L9 / L14 / L16 / L17）** —— 账单周期、分类用量月份、复盘口径记忆、
   概览卡情绪色。四条都在回答同一个问题：**这些数字属于哪个时间、代表什么状态**。

## 二、导入回路（L7 / L8）

### 2.1 L7：导入前快照从「勾选框」变成「两条分开的后路」

**原来的问题**：确认框里一个「先存一份快照再导入」的勾选框，勾上就存。
但它只覆盖了一种失败：**导错了**（文件选错、列映射错）。
更常见的是另一种 —— 导进来了，但不确定对不对。以前没人管，用户只能自己去流水页翻。

**改法一：取消勾选时明说代价**（`csv_import_screen.dart:398-415`）
点掉勾选框之后才出现的红字：「不存快照就没有回退点：导入错了只能一条条手动删。」
只在状态变化时出现，因为常驻的警告读第二次就变成装饰。

**改法二：成功提示同时带两条路**（`csv_import_screen.dart:277-294`）
SnackBar 只放得下一个动作，所以：

- 动作位给「看这几笔」（L8，见下）；
- 快照信息并进同一句文案：「导入了 12 笔；已存快照「导入前 · 3 月 12 日」可回滚」。

不弹第二条 SnackBar 的理由写在代码注释里：两条会互相顶掉，第一条的动作就按不着了。

### 2.2 L8：导完直接看「刚进来的这几笔」

三处改动：

| 位置 | 改动 |
| --- | --- |
| `csv_import_service.dart:402` | `CsvImportResult.importedIds`：真正入库的流水 id，按 CSV 行序 |
| `transaction_filter.dart:70` | 筛选条件多一维 `ids`（集合），只留这些 id |
| `transaction_dao.dart:372` | 按 id 集合查，走 `IN (...)` |
| `csv_import_screen.dart:318` | `_openImported`：先把筛选条件换成 `TransactionFilter(ids: ...)` 再跳页 |

两个决定值得记：

**为什么先设条件再跳页**：流水页读的是当前筛选状态。反过来做（先进去再改条件）
用户会先看到全量列表再被筛一下，中间那一帧闪过去就是「我什么都没点，列表自己变了」。

**为什么只留 ids、其它条件一律清掉**：否则「只看这 12 笔」会被上个月的日期区间或
某个关键词挡住，用户看到 0 笔 —— 刚导完就显示「没有记录」，那是最吓人的一种空。

## 三、日志三件事（L10 / L11 / L12 / L13）

### 3.1 L11：分类 / 项目 / 标签的增删改也进日志

**为什么这条必须先做**：L10 是「给日志加筛选」。可日志里当时只有流水那几种动作，
筛选条做出来只有三颗胶囊能点，等于给一个空抽屉装锁。

**新增文案**（`operation_log_text.dart:189` 起）：

| 方法 | 输出 |
| --- | --- |
| `categoryCreated(name, typeWord)` | 新建了支出分类「餐饮」 |
| `categoryUpdated(name, fields)` | 改了分类「餐饮」的名称、图标 |
| `categoryArchived(name, archived)` | 归档了分类「餐饮」 / 恢复了分类「餐饮」 |
| `categoryDeleted(name)` | 删除了分类「餐饮」 |
| `projectCreated/Updated/Deleted` | 同构，对象是项目 |
| `projectArchived(name, archived)` | 归档了项目「摆摊副业」 |
| `projectScopeChanged(name, included)` | 把项目「摆摊副业」计入了全盘汇总 / 移出了全盘汇总 |
| `tagRenamed(from, to, count)` | 把 12 笔的标签「外卖」改成了「餐饮」 |
| `tagDeleted(tag, count)` | 从 12 笔上摘掉了标签「外卖」 |

**最关键的一个开关：`writeLog` 默认 `false`。**

第一版把默认值设成 `true`，全量测试一次炸出 **24 个失败** —— 每一个测试夹具
（种 4 个账户、15 个分类）都顺手写了十几条日志，把所有 `logDao.list()` 的条数断言打乱。
这不是测试脆，是设计错：**DAO 不该替调用方决定「这次写算不算用户的操作」**。
CSV 导入时会补建分类，五行「新建了分类」会把「导入了 40 笔」淹掉。

所以现在：DAO 一律默认不写，`writeLog: true` 全部出现在 provider / 页面 ——
`category_providers.dart` 的 add/update/setArchived/delete、`project_providers.dart` 的五个动作、
`tag_manage_screen.dart:131` 与 `:170`。

**另外两个细节**：

- `update` 的字段 diff 只比「真的会变的那几项」。分类不比 `is_archived`（归档走 `setArchived`，
  否则一次点击两条日志）；项目不比 `status` 与 `include_in_global`（各有专门方法）。
- `delete` 一定先 `getById` 把名字读出来再删 —— 删完只剩 uuid，那条日志等于没写。
- `ProjectDao` 的构造参数从 `Database?` 放宽到 `DatabaseExecutor?`：项目 DAO 被别的事务调用时，
  传 `Transaction` 才能共享同一个原子边界。15 个测试文件全传 `Database`，放宽后全兼容。

### 3.2 L10：日志页三条筛选

**判据与状态**（`lib/features/logs/domain/log_filter.dart`）：

- `LogTimeRange { all / today / week / month }`，`sinceMs(now)` 按**本地自然日**算 ——
  today = 今天 00:00，week = 往前 6 天的 00:00，month = 往前 29 天的 00:00。
  不是 `now - 168h`：那样早上八点会漏掉昨晚十一点的记录。
- `LogFilter { action, targetType, range }`，`copyWith` 用 `Object keep` 哨兵区分「不改」与「改成 null」。

**DAO**（`operation_log_dao.dart:56` 起）：`listFiltered` / `countFiltered`，
clauses 列表按需拼 `action = ?` / `target_type = ?` / `created_at >= ?`，没有条件就不带 `WHERE`。

**UI**（`operation_log_screen.dart:393` 的 `_LogFilterBar`）：三行横向胶囊，每行第一个是「全部」。
选中项填 `primary α0.14` 底 + `α0.45` 边。空结果分叉：有筛选时是「没有符合条件的记录」+
「清除筛选」按钮；没筛选时还是原来的「还没有操作记录」。

**一处文案退让**：`LogTimeRange.today` 的标签原本写「今天」，和日志按天分组的日期头撞词 ——
屏幕上有两个「今天」，分不清哪个是筛选。改成「今日」。

**为什么仍然不做关键字搜索**：日志是给人看的摘要，不是全文档案。
这句话原本写在页面顶部当「不做筛选」的理由，现在改写成「不做搜索」的理由。

### 3.3 L12：账户改动画出「改前 → 改后」

`AccountDao.editAccount` 一直在写 detail：
`{fields, before{name,icon,kind,subtype,credit_limit_cents,bill_day,due_day,is_active}, after{...}}`。
缺的只是把它读出来。

新建 `lib/features/logs/domain/log_detail_diff.dart`：

- `LogDetailLine { label, before, after }`，`text` 输出 `改前 → 改后`，空端写 `—`；
- `parseDetailLines(String? detail)`：jsonDecode 失败或结构不符就返回空列表（**绝不抛**，
  旧的日志行 detail 可能是别的形状）；优先用 `detail['fields']` 定顺序，没有就取两端不同的键；
- `_formatValue` 按字段走：分字段 `Money.formatCents`、`kind` → 资产/负债、
  `subtype` → `AccountSubtype.label`、`is_active` → 启用/停用、`bill_day`/`due_day` → `未设` / `每月 N 日`。

`_LogRow` 在摘要下面加一块灰底明细（key `log-detail`），每行左栏 62px 放字段名。

### 3.4 L13：家底页第十个数字

`LedgerStats` 加 `logs`，`ledgerStatsProvider` 的 `Future.wait` 末尾多查一次 `operationLogDao.count()`。
界面在「自动化与存档」之后单独一组「操作日志」，值后面带单位「条」。

唯一需要额外表达的是上限：`operation_log_dao.dart` 顶部提出 `const int kLogArchiveLimit = 2000`，
`prune()` 与家底页读同一个常量。到上限时行尾补一句「已到上限，更早的记录会被裁掉」——
否则用户看到数字卡在 2000 不动，会以为统计坏了。

## 四、口径与视觉（L9 / L14 / L16 / L17）

### 4.1 L9：信用卡账单周期（schema v7 → v8）

**两列**：`bill_day`（账单日）与 `due_day`（还款日），`INTEGER DEFAULT 0`，0 = 没设，取值 1~28。

**为什么封顶 28**：29~31 号在二月不存在。「每月 31 号出账」这类设置一年会漏两个月，
与其在代码里到处兜底（月末退到 28），不如在入口就不允许。新装库的 DDL 带 `CHECK(bill_day BETWEEN 0 AND 28)`。

**迁移只能加 DEFAULT，加不了 CHECK** —— 这是 SQLite 的限制（`ALTER TABLE ADD COLUMN` 的 CHECK 不可靠）。
所以写入路径 `AccountDao.setBillingCycle` 自己夹住 1~28，`release_integrity_test.dart:382` 之后
专门钉了这一点：迁移语句里 `isNot(contains('CHECK'))`。

**展示**（`account_list_screen.dart:494-507`）：只在 `hasBillingCycle` 时出现，和额度那行同档字号 ——
都是「这张卡怎么用」的说明，不是钱本身。只设了其中一天就只写一天，**不替用户补齐另一天**：
设了出账日却没设还款日是真的还没想好，猜一个「20 天后」是编数据。

**净值与可用额度口径完全没动**：账单周期只是展示与提醒用的元数据，不进任何金额计算。

### 4.2 L14：分类用量跟着月份走

**原来的问题**：`categoryUsageProvider` 写死查当月。春节那个月没用的「年货」分类，
三月打开还写着「本月未用」，其实上个月用了十几次。

**改法**：`categoryUsageProvider` 变成 `FutureProvider.family<Map<String, CategoryUsage>, DateTime>`，
参数是「那个月 1 日零点」。顶层 `DateTime monthStartOf(DateTime)` 负责归一化 ——
family 的 key 必须稳定，月中传进去会变成两个 key 查两次。

**状态**：`CategoryUsageMonth extends Notifier<DateTime>`，`shift(±1)` 与 `resetToToday()`，
`_clamp` 把上界压在当月、下界压在 1970。

**界面**：分类管理页在「收入 / 支出」切换下面加一条月份条（`_UsageMonthBar`，key `category-usage-month-*`）。
固定宽 158 —— `MonthStepper` 内部是 `Row(min) + Flexible`，直接塞进外层 `Row` 会拿到无界宽度报错。

**一处文案分叉**：`_usageLabel()` 首行改成 `count <= 0 ? (isCurrentMonth ? '本月未用' : '未使用') : ...`。
当月口径的输出一个字没变（`category_usage_label_test.dart` 的断言不用改），往前翻时才说「未使用」。

### 4.3 L16：复盘口径记忆 + 「回到现在」常驻

**存什么**：五项口径，**各存一个键**，不存整包 JSON。

```
settings.analytics.span              月 / 年
settings.analytics.chart_style       柱 / 线
settings.analytics.ranking_dimension 分类 / 项目 / 账户 / 标签
settings.analytics.breakdown_type    支出 / 收入
settings.analytics.month             YYYY-MM
```

不存整包的理由：以后加第六项时，老用户不会因为整包解析失败丢掉已有五项。
这一点有测试守着 —— 「一项存坏了只丢那一项，其余照旧」会往键里塞一个 `quarter`（已删的第三档），
断言只有 span 回默认、别的四项原样读回。

**怎么读**（`lib/main.dart`）：`main()` 里 `AppDatabase.instance.open()` 之后同步 `load()` 一次，
把 `AnalyticsPrefs` 注入 `ProviderScope` 的 override。

为什么不做 `AsyncNotifier`：十几处读口径的地方都是同步 `watch`，改成异步要多一层 `valueOrNull`，
而且首帧会先显示「月」再跳成「年」—— 用户设了年口径，每次进页面闪一下月是明显的退步。

**一个容易踩的细节**：所有口径 provider 的 `build()` 都用 `ref.read(analyticsPrefsProvider)` 而不是 `watch`。
`watch` 会在口径包被替换时重建 notifier，把用户刚选的档位冲回盘里上一版。

**哪些动作落盘、哪些不落**：

| 动作 | 落盘 | 理由 |
| --- | --- | --- |
| 切口径 / 切画法 / 切排行维度 / 翻月 | 是 | 用户的显式选择 |
| 切复盘构成档位 | 是 | 同上；但首页那张构成卡**不落**（`homeBreakdownTypeProvider` 仍是原 notifier），两页各看各的尺度 |
| `clampToNow()` | **否** | 它是切档后的校正动作，写进去会把「用户翻到 2024 年」偷偷改成当月版 |
| 选同一个值 | 否 | `super.select` 会拒同值与 transfer，被拒时不该写盘 —— 测试断言 `store.snapshot.length == 1` |

**「回到现在」**：原来 `showReset: !_atCurrentPeriod(...)` —— 得先翻走才看得见出口。
改成常驻 `IconButton`（`Icons.today_rounded`，key `analytics-reset-period`），当前周期时 `onPressed: null` 置灰。
用图标不用文字：320 窄屏那行已被「2026 年 12 月」+ 月/年胶囊占满。

**月份存未来怎么办**：`AnalyticsMonth.build()` 读到 `month` 会先 `clampToMonth`。
系统时钟往后跳过、或用户改过设备时间时，存着的月份可能超前 —— 夹回当月，不崩。

### 4.4 L17：概览卡按「够不够撑」染色

**判据**（`lib/features/dashboard/domain/summary_tone.dart`，不 import material，可纯单测）：

```
balance == null                       → neutral   （数据没到，不表态）
balance < 0                           → negative  （透支）
expense <= 0                          → positive  （这个月还没花，支出当不了尺子）
balance * 2 < expense * 3（< 1.5 倍）  → tight     （再花一个月就归零）
其它                                  → positive
```

**为什么用「余额 / 本月支出」而不是月均**：月均要么翻半年流水（多两次 IO），要么自己缓存一份；
而用户此刻问的是「照这个月这么花，我还能撑几天」。本月支出就在手上，且天然随季节变化 ——
过年那个月支出高，判据自动变敏感，这是对的。

**阈值 1.5 倍**：取 1 会让月末那几天天天跳红，取 3 又太钝 —— 余额只够花一个月的人不会觉得自己还行。

**配色**（`summary_tone_palette.dart`，单独一个文件）：

| 档 | 深色 | 浅色 |
| --- | --- | --- |
| positive | `AppTheme.incomeColor` 收入绿 | 同左 |
| tight | `#E8B25C` 琥珀 | `#B4761A` 压暗版 |
| negative | `error α0.75` 与黑 blend | `error α0.85` 与黑 blend |
| neutral | `onSurfaceVariant` | 同左 |

不直接返回 `scheme.error` 那个 Color：深色主题的 error 是提亮版，太饱和会把整块卡压成警告条。
染色只要色相，所以统一降一档饱和度，深浅各给一个。

**落笔**（`AppTheme.tintedPanelDecoration`）：

- 深色：`Color.alphaBlend(tint α0.18, 卡底)` → 卡底，`stops [0, 0.7]` 顶到底收干净；
- 浅色：`tint α0.10` → `tint α0.04`，整块极淡；
- 边是 `hairlineBorder α0.5`，深浅都有；投影只在浅色（`0x0D1A1B21` blur16 offset(0,4)）——
  **色相只解释「情绪」，高度还是边和影解释**。

**只在数据都到了之后才染色**：首帧 balance 是 null 时走 neutral；
否则会先闪一下绿再跳红，那比一直灰着更像是「出事了」。

## 五、验证基线

### 5.1 四道闸门

| 闸门 | 命令 | 结果 |
| --- | --- | --- |
| 格式 | `dart format --set-exit-if-changed lib test tools` | 304 个文件 0 changed，退出码 0 |
| 静态分析 | `flutter analyze lib test tools` | 558 issues，**0 error 0 warning** |
| 测试 | `flutter test` | `00:44 +1260: All tests passed!` |
| 截图 | `bash tools/shots.sh` | 73 张 PNG，`00:13 +73: All tests passed!` |

### 5.2 558 条 info 的构成

| 条数 | 规则 | 说明 |
| --- | --- | --- |
| 390 | `prefer_interpolation_to_compose_strings` | 历史 `'a' + b` 拼接，机械改成插值会动 300 行文案 |
| 159 | `deprecated_member_use` | Flutter 3.50 起 Material 拆包，全项目统一保留旧导入 |
| 3 | `unnecessary_import` | 测试同时 import sqflite 与 sqflite_common_ffi |
| 2 | `depend_on_referenced_packages` | `dio` 是 `webdav_client` 的传递依赖 |
| 2 | `curly_braces_in_flow_control_structures` | V22 两处单行 `if` 为压行宽没加大括号 |
| 1 | `unnecessary_nullable_for_final_variable_declarations` | 设置页 `_GroupCard` 的 `final Color? line` |
| 1 | `avoid_print` | `tools/pbkdf2_bench.dart` 一次性基准脚本 |

### 5.3 测试增量：1233 → 1260（+27）

| 文件 | 例数 | 钉住什么 |
| --- | --- | --- |
| `test/features/analytics/analytics_prefs_test.dart`（新） | 10 | 五项口径各存一键 / 一项坏了不连坐 / transfer 不落盘 / 月份序列化与 6 个非法输入 / 四键同写 / 首页那张不落 / 选同值不写 / 注入初值 / 未来月份夹回当月 |
| `test/features/dashboard/summary_tone_test.dart`（新） | 17 | 判据五档与边界（1.5 倍、余额 0、支出 0）/ 深浅两套四档不透明且互不相同 / 概览卡 decoration 真染上去了 / 数据没到时是中性面 |
| `test/features/logs/operation_log_screen_test.dart` | +2 | 筛选条三行存在、清空后回全量 |
| `test/features/logs/log_filter_test.dart`（新） | — | 时间窗按自然日算、`copyWith` 哨兵能区分「不改」与「改成 null」 |
| `test/features/settings/category_usage_*` | +2 | 月份切换后用量跟着变、当月仍输出「本月未用」 |
| `test/release_integrity_test.dart` | +1 | schema v8 的两列与「迁移里不能有 CHECK」 |

### 5.4 顺带修掉的三处基线漂移

1. `backup_data_engine.dart` 的 `_columns['accounts']` 漏了 `bill_day` / `due_day` ——
   这是 `verifyRoundTrip()` 开始报 issues 的根因。漏了会让换机后账单日回归 0、还款提醒不响。
2. `test/release_integrity_test.dart` 的 `kDatabaseVersion` 断言 7 → 8，迁移键集合加 8。
3. `test/core/database/app_database_test.dart` 的 accounts 列序断言补 v8 两列；
   `migration_v7_test.dart` 两处 `getVersion() == 7` 改成 `kDatabaseVersion`（以后再升版本不用再来改）。

## 六、真机核对项

| # | 怎么做 | 该看到什么 |
| --- | --- | --- |
| 1 | 设置 → 清空本地数据 | 不报 787；toast 说「流水、账户、分类、项目、周期账单、模板全部删除」 |
| 2 | 先导出备份 → 清库 → 再导入 | 模板、周期计划、草稿都回来了；提示里说明「备份来自 v2 格式」 |
| 3 | 用旧版（0.2.9）导出的备份导入 | 能读；提示里说明少了模板/周期计划/草稿 |
| 4 | 账户列表 → 信用卡 → 编辑 | 账单日 / 还款日两个选择器；只选一个时列表那行也只写一天 |
| 5 | 把账单日设成 31 号 | 选不到（上限 28） |
| 6 | 分类管理 → 月份条往前翻 | 用量数字跟着变；翻回当月时提示文案从「未使用」变回「本月未用」 |
| 7 | 复盘页切口径为「年」、画法为「折线」、翻到 2024 年 → 杀进程重进 | 还是年 / 折线 / 2024 年 |
| 8 | 复盘页在当前周期点右上那个日历图标 | 点不动（置灰）；翻走后变亮，点了回当月 |
| 9 | 首页概览卡：把余额改成正数且远大于本月支出 | 卡面泛绿；改成负数后泛红；月初还没花钱时也泛绿 |
| 10 | 首页概览卡首帧（冷启动） | 不闪色：先中性面，数据到了才上色 |
| 11 | 日志页 | 三条筛选条；点「今日」只剩今天的记录；筛出空结果时有「清除筛选」按钮 |
| 12 | 改一个账户的名称 → 日志页 | 那条日志下面有「名称 现金 → 零钱」这样的改前改后 |
| 13 | 家底页 | 第十个数字「日志条数 N 条」 |
| 14 | CSV 导入 12 笔 → 点 toast 的「看这几笔」 | 直接进流水页，且只剩那 12 笔 |
| 15 | CSV 导入确认框取消勾选「先存快照」 | 出现红字说明没有回退点 |

## 七、这批刻意没做的事

1. **L15 没动**（年口径下的日热力图）。当时 V19 的取舍是：年口径只看 12 根月柱，
   「这个月每天」放进年口径要么挤成一团，要么得再开一个页面。仍记在已知问题里。
2. **L1~L4 没动**：真机验收、iOS、WebDAV 兼容、多端冲突，都是要设备的活，不是代码活。
3. **初版没重打 APK**，已于重打包批补上（见第八节）。当时的判断是 schema 升到 v8 后
   先让源码稳定一轮，再一次性抬版本出包 —— 避免「同一版本号出了两个不同内容的包」。
4. **没做日志的撤销**。`detail` 里现在有完整的改前改后，理论上能拼出撤销，
   但只覆盖账户编辑与平账两类，流水那几类的 detail 形状不同，半套撤销比没有更危险。
5. **没清那 390 条 `prefer_interpolation`**。它们是文案，不是逻辑，批量替换的风险
   全在「`'￥' + 金额` 被改成 `'￥$金额'` 之后 Dart 把 `$金` 当成插值变量」这种地方，
   得单独一批带测试做。

## 八、重打包批（0.3.1+28）

这一批只做一件事：把上面十条装进可安装的 APK。

### 8.1 版本号怎么抬的

`tools/build_apk.sh` 只自增 Build Number，主次版本手工改 `pubspec.yaml`：
`0.3.0+27` → 手工改成 `0.3.1+27` → 脚本自增成 `0.3.1+28`。
schema 从 v7 升到 v8 是行为变化，所以次版本号从 `.0` 抬到 `.1`，不是只涨 Build Number。

脚本自己同步六处（前三处带回读校验，任一没落上直接中止构建）：

| 位置 | 内容 |
|---|---|
| `pubspec.yaml:4` | `version: 0.3.1+28` |
| `lib/features/settings/presentation/settings_screen.dart:38` | `const String kAppVersion = '0.3.1+28';` |
| `lib/core/backup/backup_data_engine.dart:141` | 文档注释里的 `"app_version": "0.3.1+28"` |
| `lib/core/backup/backup_data_engine.dart:154` | `this.appVersion = '0.3.1+28'` |
| `README.md:9` / `docs/RELEASE_CHECKLIST.md:7` | 版本基线 |
| `dist/安装说明.md:3` / `:9` | 版本行与包名 |

手工同步的四处：`docs/COMPETITOR_GAP_PLAN_V3.md:6`、`docs/UI_POLISH_REPORT_V20.md:3`、
`docs/UI_POLISH_REPORT_V21.md:3`、本文件头部。

### 8.2 重打包后回到四道闸门

| 闸门 | 结果 |
|---|---|
| `dart format --set-exit-if-changed lib test tools` | 304 文件 0 changed（本批未改代码，沿用上一轮） |
| `flutter analyze lib test tools` | 558 issues，0 error 0 warning（沿用上一轮） |
| `flutter test` | `00:46 +1260: All tests passed!`（抬版本后重跑） |
| `bash tools/shots.sh` | 73 张 PNG（本批未改 UI，沿用上一轮产物） |

### 8.3 产物

| 项 | 值 |
|---|---|
| 文件 | `dist/ledger-0.3.1+28-release.apk` |
| 大小 | 66,736,754 字节（63.65 MB） |
| MD5 | `929e452b04078f7d7b0adda9e9534a86` |
| SHA-256 | `9356f9ffc25b46387900c55b7a83288ce7ab1bd2c69c1ce7c430542f6b360bf3` |
| versionCode | 28 |
| ABI | 通用包，arm64-v8a / armeabi-v7a / x86_64 三架构 |
| 签名 | v2 + v3 均 Verify |
| 证书 SHA-256 | `5871926ed2620b98e44ce63c9fdfad361d58e45056d83304968da055e771e198`（与 0.3.0+27 / 0.2.9+26 完全一致） |
| 旧包 | `ledger-0.3.0+27-release.apk` 已由脚本删除 |

证书指纹一致 + versionCode 递增 = **可直接覆盖安装，不用卸载，本地账本不动**。

体积比上一版多 278,628 字节（+0.42%）：新增了日志筛选条、明细块、资产染色、月份条、
账单周期选择器这批代码与对应文案；本批删掉的只有 `csv_import_screen.dart` 一个未使用的 import，
对体积无可测量影响。

### 8.4 这一版和 0.3.0+27 的实际差别

用户能感知到的十一条，与第七节之后那节「V22 带来了什么」一一对应：

1. CSV 导入成功后 toast 的动作位是「看这几笔」，点进去只剩刚导入的那些
2. 取消勾选「先存快照」才出现「不存快照就没有回退点」的红字
3. 分类 / 项目 / 标签的增删改进日志；批量补建分类不刷屏
4. 日志页三条筛选胶囊（动作 / 对象 / 时间窗），时间窗按本地自然日算
5. 账户编辑类日志下面有「名称 现金 → 零钱」这样的改前改后
6. 家底页第十个数字「日志条数」，到 2000 条上限时有说明
7. 信用卡账户多账单日 / 还款日（1~28），只设一个就只显示一个
8. 分类用量能按月翻，翻回当月文案变回「本月未用」
9. 复盘五项口径关掉重开还在
10. 「回到现在」常驻页头，当前周期置灰
11. 概览卡按「余额撑不撑得住本月」泛绿 / 泛琥珀 / 泛红

### 8.5 真机实测清单（按「会丢数据 → 会锁死 → 只是难看」排）

| # | 动作 | 通过标准 |
|---|---|---|
| 1 | 覆盖安装（别卸载）后打开 | 版本显示 `0.3.1+28`，本地账本还在，已设过的备份口令不用重设 |
| 2 | 首次启动看 logcat | 有 `[AppDatabase] opened at … (version 8)`，没有 SQL 报错；再进一次不再跑迁移 |
| 3 | 打开账户列表、流水列表、复盘页、家底页 | 数据条数与升级前一致，没有空表、没有重复账户 |
| 4 | 导出一次备份再导入同一份 | 九张表往返一致，提示里的格式版本是 v2 |
| 5 | 设置 → 本地数据 → 清空账本 | 不报 787；回到默认四账户与默认分类 |
| 6 | CSV 导入 12 笔 → 点 toast「看这几笔」 | 直接进流水页且只有那 12 笔 |
| 7 | 日志页依次点「修改」「今日」「项目」 | 三层条件叠加生效；筛空时有「清除筛选」 |
| 8 | 改一个账户名 → 日志页 | 那条下面有「名称 A → B」 |
| 9 | 信用卡 → 编辑 → 设账单日 5 / 还款日 20 | 列表那行显示两天；改成 31 选不到 |
| 10 | 分类管理 → 月份条往前翻两次再翻回 | 用量跟着变；翻回当月文案是「本月未用」 |
| 11 | 复盘切口径「年」+ 折线 + 翻到 2024 → 杀进程重进 | 三样都还在 |
| 12 | 复盘页在当前周期点右上日历图标 | 点不动；翻走后变亮，点了回当月 |
| 13 | 首页概览卡冷启动 | 不闪色：先中性面，数据到了才上色 |
| 14 | 首页概览卡：把余额改成负数再改成远大于本月支出 | 先泛红再泛绿 |

前三条不过就别往下走 —— 它们验的是「升级会不会毁库」，其余验的是「功能有没有接上」。

---

## 九、之后的 V23 玻璃批

底栏雾化带、毛玻璃胶囊、选中药丸、八处弹层顶沿高光与「减弱透明效果」开关是紧接着的一批，
已随重打包批 `0.3.1+29` 出包（产物 `dist/ledger-0.3.1+29-release.apk`，66,802,550 字节）。
批次内容、四处取舍与 10 条真机核对项见 `docs/GLASS_MORPHISM_REPORT_V1.md`。
