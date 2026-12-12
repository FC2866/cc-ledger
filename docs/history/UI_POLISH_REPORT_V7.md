# V7 落地批 · 落地验证报告

> 基线：0.2.2+12（V6 精修批后）。本批按 `docs/COMPETITOR_GAP_PLAN_V1.md` 的 V7 规划执行，
> 只做「功能或字段已经存在、但前台没有入口」和「数据家底看不见」这两类，**没有改数据库表结构**。
> 目标是把已经躺在库里的东西露出来，不是加新表。

## 一、总览

| # | 项 | 类型 | 主要文件 | 净增 |
| --- | --- | --- | --- | --- |
| 一-1 | 首页顶栏搜索入口 | 新入口 | `dashboard_screen.dart` | +14 行 |
| 一-2 | 搜索页 | 新页面 | `transaction_search_screen.dart` | 201 行 |
| 一-3 | 搜索状态与查询 | 新 provider | `search_providers.dart` | 66 行 |
| 二-1 | 五个 DAO 的 `count()` | 数据层 | `account_dao` / `category_dao` / `project_dao` / `template_dao` / `recurring_plan_dao` | 各 +7 行 |
| 二-2 | 家底统计 provider | 新 provider | `ledger_stats_providers.dart` | 117 行 |
| 二-3 | 数据管理页 | 新页面 | `ledger_stats_screen.dart` | 246 行 |
| 三-1 | 标签编解码公开化 | 数据层 | `transaction_model.dart` | +12 行 |
| 三-2 | 标签聚合 / 改名 / 删除 | 数据层 | `transaction_dao.dart` | +158 行 |
| 三-3 | 标签计数与排序 | 新 provider | `tag_providers.dart` | 37 行 |
| 三-4 | 标签输入弹层 | 新组件 | `tag_picker_sheet.dart` | 221 行 |
| 三-5 | 记账页标签行 | 新组件 | `tag_field.dart` | 142 行 |
| 三-6 | 记账页接入 | 改页面 | `add_transaction_screen.dart` | +54 行 |
| 三-7 | 标签管理页 | 新页面 | `tag_manage_screen.dart` | 312 行 |
| 三-8 | 账本设置挂两个入口 | 改页面 | `ledger_settings_screen.dart` | +23 行 |

生产代码净增约 **1,640 行**，新增 8 个文件、改 10 个文件，**零新增依赖、零表结构变更**。

## 二、逐项

### 一-1 / 一-2 / 一-3 搜索

**为什么是图标不是输入框。** 390 宽的屏上，标题「记账」占 40，头像 40，输入框要打中文至少
要 180 才不至于写两个字就看不见前面 —— 排不下。所以顶栏只放一个放大镜，点进去是整页搜索。
顶栏右侧原来是空的（`actions` 为空），这块位置本来就浪费着。

**为什么不复用 `transactionFilterProvider`。** 那个 provider 是「流水明细页的常驻筛选」，
用户关掉筛选面板它还在，下次进明细页仍然生效。搜索是一次性临时查询：退出就该消失。
复用一个常驻状态会让用户以为「我搜了一下，结果账被筛掉了」。所以搜索自己一套 `SearchKeyword`，
且是 `autoDispose` —— 离开搜索页自动清空，不需要在 `dispose()` 里手动清。

**为什么关键词走 `family` 参数而不是读 provider。** 第一版是 `FutureProvider` 读
`searchKeywordProvider`，实测打字时会闪：从「早」改成「早餐」的两帧之间，新 provider 实例
还在 loading，而 `AsyncValue` 会保留上一份 `data`，屏幕上先出现「早」的结果再跳到「早餐」的。
改成 `FutureProvider.autoDispose.family<List<TransactionModel>, String>` 之后，每个关键词
各自一个 element，旧词的 data 没有机会顶到屏幕上。

**空关键词不查库。** `if (keyword.isEmpty) return const <TransactionModel>[];` —— 不把整本账
倒出来当结果。进页先给一句引导语（「备注、标签、金额都能搜。比如「进货」「房租」「68」。」），
不放「最近搜索」：为一个引导语加一张表不划算。

**结果条。** 命中时顶部一行 `N 笔 · 含「关键词」`，比单纯的列表多一层确认 —— 用户需要知道
「这是筛选结果，不是全部」。这行 `maxLines: 1` + 省略号，长关键词不会把行撑成两行。

### 二-1 / 二-2 / 二-3 家底

九个数字：交易 / 账户 / 分类 / 项目 / 标签 / 快捷模板 / 周期规则 / 待确认草稿 / 本地快照。
分三组：流水、结构、自动化与存档。

**为什么不写一条 SQL 数完。** 九个数来自七张表，拼成一条 `UNION ALL` 也能跑，但五个 DAO
各自多一个 `count()` 更符合现有分层：DAO 只管自己那张表，provider 负责并发聚合。
`ledgerStatsProvider` 里 `Future.wait<Object>` 一次并发十一个查询，不是串行十一次。

**「在用」和「总数」分开。** 账户停用、项目归档之后，总数和还在用的数会不一样。只显示总数会让
用户困惑「我明明只有 3 个账户，怎么显示 6 个」。所以 `active != total` 时补一行说明「在用 5」。

**底部那句本机说明是必须的。** 这个 App 有坚果云备份，用户看到「交易 17 笔」很可能以为
云端也是 17 笔。底部写清「这些数字只统计这台手机上的本地数据，不含坚果云上的备份。」

### 三 标签体系

**为什么要公开 `encodeTags` / `decodeTags`。** 标签管理页要批量改写 `tags` 字段，走
「读出来 → 在 Dart 里改 → 写回」而不是 SQL 的 `REPLACE`：标签里可能有引号、逗号、反斜杠，
`_encodeTags` 是一套手写状态机，SQL 层重复实现一遍必然走样。所以把私有实现包一层公开静态方法，
实现不动。

**为什么聚合在 Dart 里做。** SQLite 要按标签分组得用 `json_each`，但 sqflite 不保证
把 json1 扩展编译进去。所以 `queryTagCounts` 只 `SELECT tags` 全表读回，在 Dart 里累加。
账本规模在几千笔这个量级，这点开销比「在某些机型上直接抛 `no such function: json_each`」划算。

**改名 / 删除各是一个事务。** 中途失败会留下「一半流水是新名、一半是旧名」的分裂状态，
而界面上又没有入口能修回。所以整批包在 `_db.transaction` 里。摘标签不改金额、不动余额，
不需要碰 `_applyBalance`。

**撞名合并。** 把「进货」改成「采买」时，如果某笔流水本来就同时挂着这两个标签，合并后要去重，
否则同一笔流水上会出现两个「采买」。

**记账页的标签行放在备注之后。** 和备注是同一层语义（都是自由文本性质的补充信息）。
放在分类下面会抢「主分类」的位置，让人以为标签也是必填。

**存 `List<String>` 不存 `Set<String>`。** 标签顺序 = 用户点选顺序。`Set` 会按哈希排，
第二次进来位置就变了。去重由 `_addTag` 里的 `toLowerCase` 比较保证。

**回填要拷贝一份。** `TransactionModel.tags` 是 `List.unmodifiable`，直接赋值给可变字段，
第一次添加标签就抛 `UnsupportedError`。所以 `_tags = List<String>.of(editing.tags);`。

**弹层先收键盘。** `_openTagPicker` 里先 `_collapsePad()` 再 `unfocus()`：键盘浮层还在时
弹层会被顶到屏幕上半部分，和「加个标签」的输入框叠在一起。

**标签建议只给 8 个。** 按笔数从多到少排，已经挂上的不重复出现，输入框有字时按包含关系过滤。
排序放在 `sortedTagListProvider` 这一层，记账页建议 / 管理页 / 搜索三处读同一份顺序。

**标签是跨视角词汇表。** `tagCountsProvider` 固定用 `LedgerScope.all`，不跟当前视角走。
跟着视角会出现「同一个标签，在个人视角 3 笔、在项目视角 1 笔」的幻觉。

## 三、三个真缺陷（写测试时揪出来的）

这三个都不是「测试写得不对」，是代码真的会崩。记在这里，因为它们的表现都是
「偶发崩溃 / 一帧闪烁」，靠手点很难稳定复现。

### 1. 搜索页 `dispose()` 里读 `ref`

```
Bad state: Cannot use "ref" after the widget was disposed.
  consumer.dart:550  ConsumerStatefulElement._assertNotDisposed
  transaction_search_screen.dart:58
```

原来在 `dispose()` 里手动 `ref.read(searchKeywordProvider.notifier).clear()`。修法：删掉那行，
provider 改成 `autoDispose` 由框架清理。**不要在 `dispose()` 里碰 `ref`** —— 这时候 element
已经标记销毁了。

### 2. 关键词切换时 `AsyncValue` 保留旧值

见上面「为什么关键词走 family」。表现是打字时结果列表闪一下旧词的结果。

### 3. 改名弹层用了已经 dispose 的 `TextEditingController`

```
A TextEditingController was used after being disposed.
  tag_manage_screen.dart:218  (TextField)
```

原来是调用方建 controller，再 `.whenComplete(controller.dispose)`。那句在 `pop` 的同一帧
就跑完了，而弹层退场动画还在跑、`TextField` 还在重建。修法：把弹层抽成独立的
`_TagNameSheet extends StatefulWidget`，controller 是 State 的 `late final` 字段，
在 `State.dispose()` 里释放。**谁用谁管生命周期**，不要跨层传递 controller。

## 四、测试增量

| 文件 | 用例 | 覆盖 |
| --- | --- | --- |
| `test/features/transactions/tag_dao_test.dart` | 10 | 聚合笔数、视角隔离、含逗号/引号/反斜杠的标签原样读回；改名笔数与撞名合并；删除只摘标签不动金额 |
| `test/features/transactions/add_transaction_tag_test.dart` | 5 | 默认只露一个按钮、点开弹层确认后胶囊当场出现、同标签加两次只有一个、点 × 摘掉、编辑旧流水回填 |
| `test/features/transactions/transaction_search_screen_test.dart` | 6 | 进页引导语、搜备注、搜标签、搜不到、清空按钮、空关键词不查库 |
| `test/features/settings/ledger_stats_screen_test.dart` | 4 | 空账本九个数都在、交易笔数跟着库走、在用数补说明、底部本机说明 |
| `test/features/transactions/tag_manage_screen_test.dart` | 4 | 空态文案、按笔数排序、改名改全部流水、删除要确认 |
| `test/features/settings/ledger_settings_screen_test.dart` | +3 | 「整理」组两个入口在且排在结构之后、点进家底页、点进标签页 |
| `test/features/dashboard/dashboard_search_entry_test.dart` | 2 | 顶栏搜索与头像分居两端、返回后搜索词不残留 |

**合计 +34 例，从 819 到 853。** 既有 819 例一条没改、一条没破。

**两处测试写法上的坑：**

- `test(...)` 不能用 `testWidgets(...)`：搜索 provider 的 `test` 版本如果放进 `testWidgets`，
  会报 `A Timer is still pending even after the widget tree was disposed.` —— provider 的调度
  在 FakeAsync 里没有跑完的时机。
- 种子库自带 4 个账户 15 个分类。断言家底数字要加上去：第一次写「5 个账户」实际是 6。

## 五、四件套

```
$ dart format --set-exit-if-changed lib test tools
Formatted 204 files (0 changed) in 0.37 seconds.

$ flutter analyze lib test tools
315 issues found. (ran in 1.5s)     # 0 error, 0 warning

$ flutter test
00:23 +853: All tests passed!

$ bash tools/shots.sh
== PNG 张数: 44
```

315 条 info 构成：190 `prefer_interpolation_to_compose_strings` / 121 `deprecated_member_use`
（Flutter 3.50 起 Material 拆包，全项目统一保留旧导入）/ 2 `unnecessary_import` /
2 `depend_on_referenced_packages`。本批顺手清掉自己引入的 3 条 `prefer_const_constructors`、
5 条 `unused_import`、2 条 `unnecessary_string_escapes`。

## 六、截图验证

新增 4 张，从 40 到 44：

- **37 搜索页**：顶栏输入框 + 右上 ×，结果条「1 笔 · 含「早餐」」，命中行副标题
  「11-29 · 微信钱包 · 早餐 豆浆油条」不截断，金额右对齐。
- **38 家底页**：三组标题为主色，九行数字右对齐、单位小一档，待确认草稿与快照各带一行说明。
- **39 标签页**：四行按笔数从多到少，「进货 2 笔」在最上，每行右侧铅笔 + 垃圾桶。
- **40 记账页标签**：类型三档 + 金额栏 + 分类九格 + 账户/归属两胶囊 + 备注 + 联想词 +
  标签行「打车 ×」与「+ 标签」同行，胶囊与按钮的圆角、高度、间距一致。

出图时踩到两次：37 号原本搜「进货」但种子流水的备注里没这两个字，出的是空态；
38 号原本没挂标签种子，标签显示 0。两处都在脚本里改掉了（`seedTags` 走 `update` 而不是
重新 `insert`，否则首页和明细页的截图会跟着变）。

## 七、没动的地方

- 数据库表结构、`_applyBalance`、冲正逻辑、快照回滚 —— 一个字没改。
- 记账页键盘浮层、`BatchBalancePreview`、`MoneyText`、摘要卡主次分层、`EntryFade`、
  `AppPageRoute`、空态策略、`Dismissible` 返回 false、`_handleNoteTap` 下一帧补焦点。
- 版本号与 APK（仍是 0.2.2+12，用户未要求重新打包）。

## 八、遗留

- 搜索只搜关键词，没有「搜金额区间」「搜日期」的入口。金额能在备注里搜到纯属巧合
  （`keyword` 走的是 `LIKE`），不是真的按数值比较。
- 标签没有颜色。现在统一用主色 α0.12 的底，标签多了会看起来一片蓝。竞品的标签是带色的，
  但那需要给标签加一张表，属于 V8 之后的事。
- 家底页是只读的。点进去看到「分类 15 个」但改不了，得回设置页再点分类管理。
  加跳转是十几行的事，但会让这一页从「看」变成「改」，先不做。
- 竞品方案里 V8 的预算体系（月度总预算 + 分类预算 + 首页环形）需要 v5 → v6 迁移，
  不在本批范围内。
