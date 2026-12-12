# V36 全权优化批：乱识别收口、设置瘦身、体检修掉的六个真 bug

> 版本 `0.4.0+58` ｜ `lib` 240 文件 66,285 行 ｜ `test` 135 文件 33,714 行 ｜ 1437 用例全绿 ｜ 101 张截图
> 静态分析 689 条全部 info 级，0 error 0 warning ｜ 数据库 schema 未变（仍是 v8）
> 这批没有新增页面编号，没有加表；改动集中在两类：**自动记账到底该不该弹框**，和**设置页该有几段**。

## 一、这批的起点是两句用户话

第一句是「怎能乱记啊，乱识别」，配四张真机截图。四张卡全是同一个症状：

| 当时弹出来的 | 那屏实际是什么 | 金额是怎么来的 |
|---|---|---|
| 支出 ¥13129.50 | App 自己的首页 | 本月支出合计 |
| 支出 ¥16777.62 | App 自己的流水页 | 46 笔的汇总 |
| 支出 ¥14.75 | 支付宝花呗还款选择页 | 待还金额，还没按「确认还款」 |
| 支出 ¥1882.74 | 余额宝 | 「可用」余额 |

第二句是「我不希望胡乱识别信息 什么都提示记账 我不希望出现这样的情况 这是一个严重的程序问题」。
这句定下了这批的唯一判据：**宁漏不错**。漏记一笔用户会自己补，多弹一次用户会关掉这个功能。

第三句是「给整体做一个优化，自己去找，整个软件里边有没有问题，还有设置里的 UI，
有些可以做二级页面的，都做一下整理，还有逻辑上的问题，都梳理一遍」。

## 二、乱识别的三个根因

### 2.1 根因一：原生侧把整棵无障碍树压成一段

`android/app/src/main/kotlin/com/jisuzhang/ledger/CandidateTextExtractor.kt` 旧版做三件事：
深度优先走完所有节点、把文本按空格拼成一段、只要正则命中金额就上报。
**它对「这一屏在讲什么」一无所知**，所以首页的合计、流水的汇总、余额宝的可用余额，
在它眼里和一笔记账没有区别。

改法是把「抽取」和「判读」拆成两层：

```kotlin
fun extract(root: AccessibilityNodeInfo?): String? {
    val lines = walk(root)                       // 按行收集，最多 400 个节点 / 20 层
    val anchor = firstAnchorIndex(lines)         // 找不到成交锚点行
    if (anchor < 0) return null                  // ← 直接不上报
    val text = lines.subList(max(0, anchor - 5), min(lines.size, anchor + 6)).joinToString("\n")
    if (!containsMoney(text)) return null
    return text
}
```

- `ANCHORS` 二十个：支付成功 / 付款成功 / 交易成功 / 已付款 / 已支付 / 已扣款 / 扣款成功 /
  已收款 / 收款成功 / 转账成功 / 实付款 / 实付 / 付款金额 / 支付金额 / 成交价 / 到账 / 已到账 /
  退款成功 / 已退款 / 还款成功 / 已还款。
- `SUMMARY_WORDS` 二十四个：本月 / 上月 / 本周 / 上周 / 本年 / 去年 / 今日 / 昨日 / 累计 /
  总计 / 合计 / 平均 / 剩余 / 余额 / 可用 / 额度 / 预算 / 总资产 / 资产 / 收益 / 利息 / 待还 /
  应还 / 冻结。锚点行里带这些词的也不算数 —— 「本月支出 合计 ¥13129.50」同时含「合计」和「支出」，
  整行跳过。
- 只取锚点 ±5 行，拼成多行文本。**这个窗口就是「这一笔」的语义边界**，
  窗口外的广告、推荐、评价数一概不进解析器。
- 行长超过 40 字直接跳过 —— 那种行是标题或一段说明，不会是「支付成功」。

### 2.2 根因二：解析器有「第一个像金额的东西」这条兜底

`lib/features/auto_capture/domain/services/capture_text_parser.dart` 的 `extractCents` 原本三层：
强锚点 → 弱锚点 → `_collect().first`。第三层是「页面上随便哪个数」。
真机上一屏里随便哪个数，就是本月支出合计。

现在的顺序是：**先问这屏有没有在讲一笔交易，再问金额在哪**。
门禁在 `parse()` 里，金额抽取之前：

```dart
final bool hasAnchor = containsAnyWord(text, kTransactionAnchors);
if (!hasAnchor) return null;   // 判据不是像不像金额，而是这一屏有没有在讲一笔交易
```

`kTransactionAnchors` 比 `kSettlementAnchors` 宽一档，多进「付款 / 支付 / 收款 / 转账 /
扫码付 / 消费 / 扣款 / 支出 / 收入 / 买单」这些动作词，因为有些页只写「付款 38.00」不写「支付成功」。

### 2.3 根因三：四个场景否决全部靠「命中词表」，没有位置概念

`parse()` 现在的否决顺序（全部在金额抽取之前）：

| 顺序 | 判据 | 拦的是什么 |
|---|---|---|
| 1 | `kPendingWords` 命中且非退款到账 | 待付款 / 立即支付 / 加入购物车 / 去结算 |
| 2 | `kRefundNoiseWords` 命中且非退款到账 | 申请退款 / 退款中 / 售后详情 / 订单关闭 |
| 3 | 断词命中且落在前 8 个字内、且无支出词、且非退款到账 | 「优惠券抵扣 ¥5.00」这类以干扰开头的屏 |
| 4 | `kRepaySceneWords` 命中且非 `kRepaySettledWords` | 最低还款 / 确认还款 / 本期应还 —— 花呗那张卡就是这条拦下的 |
| 5 | `kListPageWords` 命中 ≥ 3 个且非还款成功 | 总览 / 明细 / 排行 / 流水 / 本月支出 / 资产结余 —— 列表页、复盘页 |
| 6 | `kTransactionAnchors` 一个都不命中 | 纯浏览屏 |

第 3 条的位置条件是这一批调的：原来是「命中即否」，会把电商成交页一起否掉，
因为成交页上必然有「优惠券抵扣 ¥5.00」这种字。改成「断词落在前八个字」才否，
判的是**这一屏的主题**是不是它。

第 5 条原本拿 `kUiNoiseWords` 计数，直接踩到账单详情页 —— 淘宝账单详情同时有
「账单详情 / 支付时间 / 账单分类 / 标签 / 备注」五个界面词，会被整屏否掉。
所以拆成两张表：`kListPageWords` 十四词负责否决，`kUiNoiseWords` 五十四词**只负责把界面话从备注里剔干净**。

## 三、金额与备注：从「找到数」到「找对这一笔」

### 3.1 金额分层与限定词跳过

`extractCents` 现在是 `_cleanAnchoredCents(text) ?? _collect(text, shopping: shopping, screenNoise: true)`：

- 第一层 `_anchoredCents(kSettlementAnchors)`：锚点后 24 字窗口里第一个数；
- 第二层 `_anchoredCents(kTotalAnchors)`：合计 / 总计 / 应付 / 订单金额 / 小计；
- 第三层 `_collect(..., screenNoise: true)`：全屏候选，但剔除前面 16 字里带 `kScreenNoiseAnchors`
  （本月支出 / 总资产 / 可用 / 攒着 / 昨日收益 / 待还 …）的候选。

锚点前六字里出现限定词的也跳过，`_anchorQualifiers` 十八个：
本月 上月 本周 上周 本年 去年 今日 昨日 本日 累计 总计 合计 平均 剩余 待还 可用 冻结 本月累计。
「本月支出合计 ¥13129.50」里的锚点是「合计」，它前面两个字是「支出」，再往前是「本月」——被跳过。

### 3.2 负号金额

新增 `_signedAmount`：`(?<![0-9:.])\s?-\s?([0-9]{1,7}(?:\.[0-9]{1,2})?)(?![0-9:%])`。
原来的 `_plainAmount` lookbehind 里有 `-`，专门用来躲 `2026-05-31` 这种日期，
顺带把淘宝账单详情的 `-38.16` 也躲掉了。
新的正则只吃「独立的减号 + 数字」，日期里的减号前面是数字，仍然躲得开。

### 3.3 备注：标签 → 按行找商户 → 抹词兜底

`_noteOf` 的顺序这一批调过一次，最后是这样：

1. **标签取值** `_labelledValue`：`kMerchantLabels` 十一个（商户全称 / 商户名称 / 商品名称 /
   商品说明 / 服务项目 / 收款方 / 付款方 / 商户 / 店铺 / 卖家 / 商家 / 商品 / 服务），
   取到行尾或 `|`。最长优先排列，「商品说明」必须排在「商品」前面。
   标签后必须紧跟分隔符（空格、冒号、竖线、破折号、逗号），否则 `付款方` 会吃掉 `付款方式 网商银行…`。
2. **按行找商户** `_merchantNearAmount`：以金额所在行为中心 ±3 行，先往前再往后，
   取第一个 `_isMerchantLine` 的行。`_isMerchantLine` 要求：2~24 字、不含金额、
   不含三位以上连续数字、不含界面词 / 列表页词 / 成交词 / 收支词 / 噪声词 / 账户名，
   **且不含任何平台名**（抖音成交页第一行就是「抖音」，它既不是界面词也不是成交词）。
3. **抹词兜底**：抹掉收支词、噪声词、成交锚点、金额噪声词、`kUiNoiseWords`，按长度降序替换。
   如果文本是多行的、前两步都没拿到 —— **返回空字符串，不拼半句话**。
   原来那段「个人中心 搜 总览 明细 排行 流水」就是这么拼出来的。

## 四、九张真机成交截图做正向校准

用户给了九张真实支付成功页，这批把每一张都写成测试样本（`\n` 分行模拟原生窗口）：

| 样本 | 期望 |
|---|---|
| 微信 · 静水 · ¥5.50 · 捐0.50元建乡村小学图书角 | 550，备注含「静水」，**捐 0.50 不算多金额** |
| 微信 · 好又多超市 · ¥15.90 | 1590，备注「好又多超市」，分类落购物 |
| 支付宝 · 金六福珠宝 · ¥7000.00（重复两次） | 700000，**重复金额不算多金额待核** |
| 支付宝 · 清漪 · ¥888.00 | 88800 |
| 美团 · ¥18.56 · Apple Pay · 今日下单奖励 | 1856 |
| 美团 · ¥25.54 · Mastercard · 背景抖音计数 1274/301/219/246 | 2554 |
| 微信 · 美团 · ¥22.20 · 礼包待领取 | 2220，备注「美团」 |
| 抖音 · ¥15.50 · 立减优惠 -¥0.50 · 收款方 顺丰速运 | 1550，备注「顺丰速运」 |
| 淘宝账单详情 · -38.16 · 交易成功 · 商品说明 蜜雪冰城 | 3816 + **待核**「像是账单详情页，确认是刚付的这一笔」|

最后一张最能说明问题：它同时命中四个界面词，旧规则会整屏否掉；
现在的处理是**认下这笔、标一句待核**。账单详情是「已经付完了」的页面，不能当浏览页丢。

四张误判页的样本也进了测试，断言一律 `isNull`。这八个样本是这批的回归网。

## 五、设置页从十段压到八段

### 5.1 为什么是这四组

判断标准只有一条：**这一段里的东西，用户多久看一次**。
每天看的是开关（主题、首页两块）；一个月看一次的是备份；
一次配好几年不碰的是记账默认值、AI 凭据。后三类全都搬走。

| 原来 | 现在 |
|---|---|
| 记账默认值三段（账户 / 支出分类 / 收入分类）+ 说明 | 一行入口，右侧「未设」或「2 / 3」 |
| AI 分析五段（开关 / 地址 / 模型 / Key / 状态） | 一行入口，右侧「已关闭 / 缺配置 / 没填 Key / 已就绪」 |
| 本地数据三段 + 独立危险卡 | 一行入口，右侧「N 笔」 |
| 自动记账（V35 已是入口） | 不动 |

### 5.2 三个新二级页

| 文件 | 关键 key |
|---|---|
| `lib/features/settings/presentation/assistant_defaults_screen.dart` | `assistant-defaults-screen` / `-account` / `-category-expense` / `-category-income` |
| `lib/features/settings/presentation/ai_settings_screen.dart` | `ai-settings-screen` / `-enabled` / `-base-url` / `-model` / `-key` |
| `lib/features/settings/presentation/local_data_screen.dart` | `local-data-screen` / `-export-json` / `-sample-load` / `-sample-remove` / `-clear-data` |

三个页面共用 `lib/features/settings/presentation/widgets/settings_controls.dart`：
`SettingsTrailingValue`（右侧值，上限 132 宽、等宽数字、带箭头）与 `pickSetting`（底部选择弹层，
自动带一行「不设默认」）。

设置主页因此删掉了约 300 行：`_TrailingValue`、`_PickItem`、`_AssistantDefaultsGroup`、
`_AiSettingsGroup`、`_askText`、`_ExportPathDialog`、`_ClearDataDialog`，以及导出 / 示例 / 清空四个方法。

### 5.3 功能搜索跟着走

`lib/app/nav_registry.dart` 新增三条：`local-data`（组「数据」）、`assistant-defaults`（组「其他」）、
`ai-settings`（组「其他」）。「通用设置」那条的副标题从「外观、自动备份、导出、清空数据」
改成「外观、首页、备份、关于」—— 它已经不承诺导出与清空了。

## 六、体检修掉的六个真 bug

### 6.1 清空账本漏删两张表（最贵的一个）

`_clearAllData` 的事务删了 transactions / recurring_drafts / recurring_plans / templates /
category_budgets / projects / accounts / categories，**漏了 `budget_months` 与 `snapshots`**。
后果是两个：首页预算环还按旧额度画；快照页还能回滚回已经清空的旧账本。
现在补在 `category_budgets` 之后，测试断言表清单也加上了这两张。

### 6.2 清空账本后草稿池留着死草稿

草稿池是钥匙串里独立的一段 JSON，池里 draft 的 `accountId` 指着已经删掉的账户。
点「记上」必然失败。修法是在 bump 之后 `clear()`。

### 6.3 同一条坑在恢复备份与回滚快照上又出现两次

`lib/core/backup/backup_providers.dart` 的 `restoreFromRemote` 与
`lib/features/transactions/presentation/providers/snapshot_providers.dart` 的 `restoreSnapshot`
都是整库替换，同样要清池。三处清池是同一个理由：**草稿池不属于账本，但引用账本的 id**。

### 6.4 示例账本移除时漏删当月预算

`lib/features/settings/data/sample_ledger.dart` 的 `clear` 在 `ids.isEmpty` 分支直接 return，
跳过了 `_deleteBudget`。用户先手动删掉示例流水、再点「移除示例账本」，当月示例预算会留在库里。
修法是在 return 之前补一次 `_deleteBudget`。

### 6.5 底部选择弹层缺 Material 祖先

`pickSetting` 的弹层内容带背景色 `DecoratedBox`，挡住 `ListTile` 的底色与水波，
Flutter 抛「ListTile background color or ink splashes may be invisible」六次。
包一层 `Material(type: MaterialType.transparency)` 解决。

### 6.6 文本输入弹框提前 dispose 控制器

`_askText` 在 `showDialog` 返回后立刻 `controller.dispose()`，但 future 在**退场动画开始时**就完成了，
退场那一帧 `EditableText` 还握着已销毁的控制器，报 `'attached': is not` 断言。
修法是把控制器交给 `_AiFieldDialog` 的 State 管。

### 6.7 顺带核过、确认没问题的

- 余额一致性：`transaction_dao.dart:827 _applyBalance` 是唯一实现，insert / delete / update / 批量全部走它，
  账户不存在时抛 `StateError`，交易整体回滚。
- 备份九表白名单不含 snapshots / operation_logs / sync_logs，注释写了理由（快照会指数膨胀）。
- 除零守卫八处全部到位：analytics:170 / analytics_ranking:133 / category_breakdown:319 /
  budget_status:42 / project_calculator:136,150,157,173,204。
- 时区：lib 下 `toUtc(` / `isUtc` / `DateTime.utc` 零命中，全本地时间戳。
- 数据增长有界：操作日志 prune、快照 prune、草稿池上限 12。
- 枚举 `fromValue` 十一处都带 orElse，只有 `TransactionType.fromValue` 抛 —— 那是故意的，收支/转账三态不可猜。

## 七、测试与门禁

| 门禁 | 结果 |
|---|---|
| `dart format --set-exit-if-changed lib test tools` | 377 files，0 changed |
| `flutter analyze lib test tools` | 689 issues，**0 error 0 warning** |
| `flutter test` | **1437 项 All tests passed**（40 秒） |
| `bash tools/shots.sh --check` | **101 张全部与已存截图一致** |

这批新增 19 例（`test/features/settings/settings_secondary_screens_test.dart`）与 10 例自动记账回归
（四张误判页 + 五张真机成交 + 负号金额），并从 V36 二期批的 54 例里收紧了「分类缺失不再触发待核」这条。

截图改了五张：07b / 07c / 66b / 75（设置主页四组各压成一行入口）与 60（搜索命中多出「本地数据」一行）。
读法写在 `docs/UI_SHOTS.md` 第十三批末段。

## 八、遗留

1. **误识别要真机复验**。八个样本都是按截图重建的文本，真机上无障碍树的行切分可能不同。
2. **单行文本的备注仍可能取到半句话**。原生侧现在产出的是多行文本，这条路径基本走不到；
   但若某个 App 的无障碍树只有一行，兜底分支会返回空串而不是猜。
3. 版本号还是 `0.4.0+58`，出新包时统一改（`pubspec.yaml` / `settings_screen.dart` 的 `kAppVersion` /
   `backup_data_engine.dart` 默认 appVersion / README / RELEASE_CHECKLIST 五处，`tools/build_apk.sh` 会自动同步）。
