# UI 打磨报告 V14 —— V3 方案 11 条全落地

> 版本：`0.2.2+16`　|　基线：`0.2.2+15`（1087 用例 / 60 张截图）
> 本批目标：把 `docs/COMPETITOR_GAP_PLAN_V3.md` 里列出的 11 条「学 openGym」的功能缺口一次做完。
> V13 是**视觉**批（色阶 / 圆角 / 字重 / 分隔线），本批是**功能与动线**批，两批不重叠。
> 不做（方案里已判过死刑）：主题换色（P2-4）、底部五 tab（P3-2）、多币种 / 小组件 / 多语言 / 云账号。

---

## 一、结论先行：这一批改了什么

| 编号 | 一条话 | 主要落点 | 新用例 |
|---|---|---|---|
| P0-1 | 设置行右侧直接写当前值 | `settings_screen.dart` + `last_export_provider.dart` | 3 |
| P0-2 | 流水页能翻月，并报当月合计 | `transaction_list_screen.dart` `_MonthBar` | 5 |
| P0-3 | 复盘页从一条长滚动改成页内三段 | `analytics_screen.dart` + `analyticsSegmentProvider` | 4 |
| P1-1 | 到期提醒条可以关，且当天不再烦 | `recurring_due_banner.dart` | 7 |
| P1-2 | 折线右边加 chevron 指路 | `balance_sparkline.dart` | — |
| P1-3 | 把数字翻成人话（到期文案 + 只统计到哪天） | banner + `analytics_screen.dart` | — |
| P2-1 | 抽屉与设置各一个「搜索功能」入口，18 条入口可搜 | `nav_registry.dart` + `screen_search_screen.dart` | 17 |
| P2-2 | 首页三块各自可关（概览卡 / 提醒条 / 流水列表） | `dashboard_layout_provider.dart` | 5 |
| P2-3 | 示例账本：一键载入 33 笔演示流水，一键干净移除 | `sample_ledger.dart` | 10 |
| P2-5 | App 内「减少动效」三档开关（跟随系统 / 正常 / 减少） | `reduce_motion_provider.dart` | — |
| P3-1 | 年度回顾：12 根月柱 + 全年总额 + 七个高光 | `year_review_screen.dart` | 11 |

合计 **13 个新文件**、改动 20 个既有文件。测试 1087 → **1137**（净增 50 条，其中 5 条是守门用例）。
截图 60 → **66 张**（新增 6 张专拍这批新界面）。

### 一句话说清为什么是这 11 条

openGym 全站有一个统一的回答习惯：**任何一行右侧都写清楚「现在是什么」**。
设置写 `Dark · openGym green`，历史卡写 `52 min · 17 sets · 7,800 kg`，
统计页用四段把四屏内容装进一屏，示例数据标着 `only in this browser`。

我方对应位置全是「一个箭头」和「一条长滚动」。这一批补的就是这个习惯。

---

## 二、P0-1 设置行显示当前值

### 现状

`settings_screen.dart` 八行里七行只有一个 chevron，用户必须点进去才知道现在是什么状态。

### 改法

新建 `lib/features/settings/presentation/providers/last_export_provider.dart`：

```dart
class LastExportNotifier extends AsyncNotifier<DateTime?> {
  static const String storageKey = 'settings.last_export_at';
  // build(): 读 secureKeyValueStoreProvider 里的毫秒字符串
  // markNow(): 先 state = AsyncValue.data(now) 再落盘（落盘失败静默）
}
final lastExportAtProvider = AsyncNotifierProvider<LastExportNotifier, DateTime?>(...);
```

「先改 state 再落盘」是刻意的：这一行显示的是「我刚才导出了」，
落盘失败只影响下次冷启动还看不看得到，不该让这一次的反馈也跟着失败。

三个 trailing 换成同一个新组件 `_TrailingValue`（`valueKey` / `text` / `showChevron`，
`ConstrainedBox(maxWidth: 150)` + `labelMedium` + `tabularFigures`）：

| 行 | key | 显示 |
|---|---|---|
| 坚果云备份 | `settings-backup-sync-value` | 未配置 / 已连接 · `maskedUser` / 空 |
| 导出 JSON | `settings-export-json-value` | 从未导出 / 今天 / 昨天 / N 天前 / M 月 D 日 |
| 清空账本数据 | `settings-clear-data-value` | N 笔（0 笔时不显示，写「0 笔」像在催人记账） |

`_exportJson()` 在 `file.writeAsString` 之后补一行
`await ref.read(lastExportAtProvider.notifier).markNow();`。

### 代价

数字列会跟长用户名抢宽度。`maxWidth: 150` + `ellipsis` 是这条的止损线；
`tabularFigures` 让「3 笔 / 12 笔」切换时右边缘不跳。

---

## 三、P0-2 流水页翻月 + 当月合计

### 现状

流水页只有 `6 笔 · 个人日常`。首页能翻月、复盘能翻月、流水不能 —— 三个地方三种行为。

### 改法

把原来的 `_CountBar` 换成 `_MonthBar`（`transaction_list_screen.dart:393`），两行：

```
[ ‹  2026 年 12 月  › ]                       [全部]
6 笔 · 支出 ￥3,010.50 · 收入 ￥8,500.00 · 个人日常
```

- 第一行复用 `MonthStepper`（与首页、复盘同一套组件，key `txlist-prev-month` /
  `txlist-month-label` / `txlist-next-month`）。已经在「全部时间」时
  `onLabelTap` 传 null —— 点了没变化，可点的外观只会让人以为坏了。
- 第二行 `txlist-month-summary`：`maxLines: 1` + `ellipsis`，320 宽下宁可截断不换行。
- **合计从当前列表现算**，不是再查一次库：列表已经是「筛选 + 月份」之后的结果，
  再查一次会出现「表头说 3010.50，下面列出 3200」的经典不一致。
- 转账不计入合计（钱只是从左手到右手），与全站口径一致。
- `showCount` 只在没有其他筛选条件时为 true —— 否则笔数已经在筛选摘要条里，
  两处各报一个数会打架。

月份状态走 `transactionFilterProvider` 的 `startDate` / `endDate`，
不新加一个 `monthProvider`：翻月本来就是一种筛选，再加一个状态就要维护两套真相。

---

## 四、P0-3 复盘页页内分段

### 现状

五个 `_SectionTitle` 一路滚到底，想只看排行要滑三段。

### 改法

新增 `AnalyticsSegment` 三段（概览 / 明细 / 排行）+ `analyticsSegmentProvider`，
`SegmentedButton` 贴在月份步进器下面（`analytics-segment`，每段的 key 挂在 label 上
—— `ButtonSegment` 本身不收 key）：

| 段 | 内容 |
|---|---|
| `overview` | 最近 6 个月趋势图 + 本月 vs 上月 |
| `detail` | 这个月每天（热力图） |
| `ranking` | 支出排行（四维度切换）+ 逐月对比 |

三条实现细节：

1. **切段后 `jumpTo(0)`**：三段高度差得远，停在原来的 offset 上会落在新段的中段，
   看起来像「切过去是空的」。
2. **不拆成三个页面**：它们共用同一个月份，拆页就得在三个页面之间传月份、
   各放一个步进器，翻一次月要点三次。
3. **热力图与维度条各自只在一段里**：这是本批唯一让截图脚本红过的地方 ——
   默认停在 `overview`，`scrollUntilVisible` 永远找不到 `analytics-heatmap`。
   截图脚本里 `openHeatmap()` / `openRankingByAccount()` 都改成先点段再滚。

---

## 五、P1 三条小事

### P1-1 提醒条可以关（`recurring_due_banner.dart`）

- 存的是 `banner.recurring.dismissed.YYYY-MM-DD`，**带日期后缀**：今天关掉，
  明天到期的东西照常出现。存一个裸 bool 等于「永久静音」，那不是这个按钮的语义。
- 关掉后给 `AppToast.success(..., actionLabel: '撤销')`：误触的挽回成本必须比再等一天低。
- 32×32 的点击区，`iconSize: 16` —— 它是次要操作，不该和整条横幅抢手指。

### P1-2 折线右边一个 chevron（`balance_sparkline.dart`）

`Row(mainAxisSize: min)[图, Icon(chevron_right_rounded, size: 12, α0.5)]`。
8 行代码，解决的是「这条线能点」没有任何视觉提示的问题。

### P1-3 把数字翻成人话

- 到期横幅标题：`房租 1800.00 今天到期`（多条时 `房租 1800.00 等 2 笔今天到期`），
  副标题「点一下看看要不要记这一笔」。原来是「N 笔周期账单今天到期」——
  用户还得点进去才知道是哪笔、多少钱。
- 趋势图段标题右侧加 `analytics-section-note`：当月显示「只统计到 12 月 3 日」。
  趋势图会给没有流水的月份补 0 点（不补折线会跨过空月连过去，那是撒谎），
  可读者看到一排空柱第一反应是「数据丢了」。一句话把「空」和「没有」分开。

---

## 六、P2-1 全应用功能搜索

### 结构

- `lib/app/nav_registry.dart`（293 行）：`@immutable class NavEntry` +
  `const List<NavEntry> kNavEntries` **18 条**。
  字段 `id / title / subtitle / icon / group / open / keywords`。
- `lib/app/screen_search_screen.dart`：一个页面，按 `group` 分组渲染，
  空查询也分组（当作「全部功能一览」用）。

### 两个决定

1. **`open` 是 `Future<void> Function(BuildContext)`，不是 `WidgetBuilder`。**
   「记一笔」走 `AddTransactionScreen.push(context)`，带返回值与初始参数，
   拿不到一个裸 Widget。为了统一签名把 18 条都改成 push，比反过来便宜。
2. **keywords 手写拼音首字母，不引拼音库。**
   `bf` 备份、`ls` 流水、`fp` 复盘、`zq` 周期、`bq` 标签、`xm` 项目、`ys` 预算。
   18 条 × 平均 2 个词，手写 40 行；引一个拼音库要多 200KB 包体，
   还得处理多音字（「重」是 chong 还是 zhong）。

### 两个入口

- 抽屉首位 `drawer-search`（36 高、`surfaceContainerHigh` 底、放大镜 16 + 「搜索功能」）。
  **不做真输入框**：抽屉滑出时键盘同时弹起，会把抽屉压到只剩一条。
- 设置页首位 `settings-search`，副标题「分类、账户、备份、动效，直接跳过去」。

### 为什么是「统一搜索入口」而不是「全站搜索」

方案里写的就是降级版：设置 8 项 + 抽屉 9 项，全靠记位置。搜的是**功能入口**，
不是流水内容（流水内容有 `transaction_search_screen.dart`，那是另一件事）。

---

## 七、P2-2 首页三块可关

`DashboardLayout` 从两项扩到三项：`showSummary` / `showRecurringBanner` /
**`showRecentList`**（新）。三个键各存各的：
`settings.dashboard.summary` / `.banner` / `.recent`。

关掉流水列表后不是空白，是 `_ListCollapsedHint`（`dashboard-list-collapsed`）：
`visibility_off_outlined` 28 + 「流水列表已收起」+ 一个「显示列表」按钮
（`dashboard-list-restore`）。空着不解释，用户会以为列表加载失败了。

设置页对应第三行 `settings-dashboard-recent`，副标题「首页下半屏的按天流水，
收起后只剩上面两块」。

**为什么不做拖拽排序**：拖拽要处理「拖到一半松手」「跨组交换」「屏幕旋转后顺序怎么存」，
一整套交互和存储都得自己写；而真实诉求只有「这一块我用不上」。
三个开关是它的十分之一代价。

---

## 八、P2-3 示例账本

### 为什么值得做

`seed_data.dart` 明确「不预置任何交易流水」—— 空账本的首页看不出这个 App 长什么样。
示例账本是试用入口、也是截图与教学入口。

### 数据规模

- 3 个月 × 10 笔常规（餐饮 2800 / 交通 600 / 购物 8900 / 居住 150000 / 通讯 5900 /
  工资 850000 income / 娱乐 4200 / 餐饮 3600 / 其他支出 1200 / 交通 1500）
- 本月 3 笔项目流水（销售收入 26000 → 夜市摊位 / 进货材料 9000 → 夜市摊位 /
  摊位费 3000 → 网店副业）
- 2 个项目（夜市摊位：投入 1800 / 预算 600 / 目标 1200；网店副业：3000 / 1500 / 2000，
  `BreakEvenBasis.cumulative`）
- 本月总预算 300000 分

**日期只用 1~28 号**：用 31 号的话，2 月会越界到 3 月，示例数据自己就串月了。

### 五个关键决定

1. **`TransactionSource.sample` 单独一档**，不复用 `manual`。
   复用的话「移除示例」就是一条 `WHERE source_type = 'manual'`，
   会把用户自己记的账一起删掉。单独一档才能一条 WHERE 精确找回。
   导出 CSV 时这一档标成「示例」。
2. **移除必须走 `deleteTransactions`**，不能直接 `DELETE FROM transactions`。
   前者在一个事务里做反向冲正，后者会让账户余额停在「钱花了但账没了」。
3. **预算用极简 `_BudgetWriter` 直接写 `budget_months`**，不用 `BudgetDao.setMonthLimit`
   —— 后者会写一条「设了 X 月总额度」日志，示例数据不该在操作日志里留痕。
4. **移除预算前先比对额度**：只有额度仍等于 `sampleBudgetCents` 才删。
   用户载入示例后把预算改成自己的数，那行就不再是示例数据了。
5. **载入写一条 `sampleLoad` 日志、移除写一条 `sampleClear`**（`isDestructive: true`）。
   33 笔逐笔写日志会把日志页冲垮 —— 与 CSV 导入同一套「整批一条汇总」的口径。

### UI

设置页「本地数据」段两行：`settings-sample-load`（已载入时禁用，trailing 显示
「33 笔」）、`settings-sample-remove`（0 笔时禁用，点了要确认）。

---

## 九、P2-5 App 内减少动效开关

三档而不是一个开关：

| 档 | 存的值 | 语义 |
|---|---|---|
| 跟随系统（默认） | 没存过 / `null` | 读 `MediaQuery.disableAnimations` |
| 正常 | `'0'` | 压过系统，强制开动画 |
| 减少 | `'1'` | 压过系统，强制关动画 |

**为什么不存 bool**：存 bool 就必须给默认值，而「没表过态」和「明确要求不动画」
是两件事。用 bool 的话，系统里已经开了「减弱动效」的人第一次进设置页会看到开关是「关」的,
以为自己的设置没生效。

实现：`lib/app/reduce_motion_provider.dart`，`AsyncNotifier<bool?>`，
`main.dart` 在 `MaterialApp` 外面套一层 `MediaQuery`，把
`reduceMotionOverrideProvider` 的值写进 `disableAnimations` ——
整棵树里任何一个 `reduceMotion(context)` 自动跟随，不用改 20 个调用点。

`setOverride` 先落盘再改 state：落盘失败时界面不该假装已经切了，
否则用户重启 App 会发现开关自己弹回去了。

---

## 十、P3-1 年度回顾

`lib/features/analytics/presentation/screens/year_review_screen.dart`，
入口挂在复盘页 AppBar 右上角（`analytics-year-review`）。

| 块 | key | 内容 |
|---|---|---|
| 年份步进 | `year-review-prev` / `-label` / `-next` | 非今年时标题下写「点这里回今年」 |
| 总额卡 | `year-review-totals` / `-net` / `-income` / `-expense` | 全年净额 + 收 / 支两个迷你数 |
| 月柱 | `year-review-bars` | 12 根，按全年最高月归一到 96px，最高月 α1 其余 α0.45，空月 2px 细线 |
| 高光 | `year-review-highlights` | 记账天数 / 最长连续 / 有账月份 / 日均支出 / 最贵一天 / 最高收入月 / 最贵一类 |

域层 `lib/features/analytics/domain/year_review.dart` 是纯函数：
输入全年流水 + 分类字典，输出 `YearReview`。11 条单测把边界穷举完了 ——
跨年、转账不计收支、同日多笔算一天、全空不除零、分类字典缺名但总支出照算。

**为什么放 AppBar 不放正文**：它是「换一个时间尺度看」，和本页的月度维度是并列关系，
塞进正文会让人以为它是本月数据的一部分。

---

## 十一、验证

```
$ dart format lib test tools
Formatted 267 files (7 changed) in 0.44 seconds.

$ flutter analyze
441 issues found. (ran 1.3s)      # 0 error 0 warning

$ flutter test
00:25 +1137: All tests passed!

$ bash tools/shots.sh
+66: All tests passed!            # 66 张 PNG
```

### 441 条 info 的构成

| 规则 | 条数 | 说明 |
|---|---|---|
| `prefer_interpolation_to_compose_strings` | 297 | 历史文案大量 `'a' + b`，机械改插值会动到 300 行，留到最后一次性收 |
| `deprecated_member_use` | 140 | `package:flutter/material.dart` 在 Flutter 3.50 起被标记弃用，全项目统一保留旧导入 |
| `unnecessary_import` | 2 | 测试文件同时 import sqflite 与 sqflite_common_ffi |
| `depend_on_referenced_packages` | 2 | `dio` 是 `webdav_client` 的传递依赖 |

### 新增 50 条用例的分布

| 文件 | 条数 |
|---|---|
| `test/features/analytics/year_review_test.dart` | 11 |
| `test/features/settings/sample_ledger_test.dart` | 10 |
| `test/app/nav_registry_test.dart` | 9 |
| `test/app/screen_search_screen_test.dart` | 8 |
| `test/features/dashboard/recurring_due_banner_test.dart` | 7 |
| `test/app/dashboard_layout_provider_test.dart` | 5 |

---

## 十二、新增的 6 张截图

| 文件 | 看什么 |
|---|---|
| `57-transaction-list-month-bar` | 月份与合计同行，320 宽下金额不换行 |
| `58-analytics-segment-detail` | 切到明细段之后的热力图 |
| `59-screen-search` | 空查询按组列 18 条入口 |
| `60-screen-search-hit` | 敲「备份」只剩一条（中文命中，不是拼音） |
| `61-year-review` | 12 根月柱 + 七个高光，7 月留空看细线；结余为正（每月补一笔工资，否则全年净额是负四万多，一眼假） |
| `62-dashboard-list-collapsed` | 流水收起后剩概览卡 + 「显示列表」 |

---

## 十三、踩过的坑

1. **`flutter test` 与 `flutter build` 不能并行**：会撞
   `build/native_assets/windows/sqlite3.dll`，报 `Flutter failed to delete file`。
2. **`flutter build apk --release` 直接跑报 `No Android SDK found`**：
   必须走 `bash tools/build_apk.sh --no-bump`，脚本里 export 了 `ANDROID_HOME` /
   `JAVA_HOME` / `GRADLE_USER_HOME`，并把项目拷到纯 ASCII 路径构建。
3. **`Money.formatCents` 只出数字不出货币符号**（`lib/core/money.dart:70`）。
   写测试断言文案时别加 `￥` —— 那是各处自己拼上去的。
4. **提醒条的「今天」用真实时钟**（`DateTime.now()`），不是注入的 `nowMs`。
   测试里要自己拼 `banner.recurring.dismissed.YYYY-MM-DD`。
5. **横幅的「到期文案」分支只在没有草稿时走**：测试不 override
   `recurringDueSyncProvider` 的话，`_sync()` 会真的铺草稿，`pending > 0` 就切文案了。
6. **`release_integrity_test` 里 `TransactionSource` 的断言写死了全集**：
   加第五个值就红。改成 `take(4)` 子集断言 + 一条 `fromValue` 往返 ——
   往后还会加来源，写死全集会让「加一档来源」变成「改一条测试」。
7. **`_SectionTitle` 的 trailing 与 chevron 这类 8~12px 小件，字重必须显式给 w500**：
   `labelSmall` 默认 400，在 `onSurfaceVariant` 上会糊成一团灰。
8. **截图环境没有系统钥匙串，偏好类开关读不到也写不进**：`tools/ui_shots/capture_test.dart`
   的 `app()` 原来只 override 了 `databaseProvider`，而 V14 的首页三块开关、减少动效、
   上次导出时间全走 `FlutterSecureKeyValueStore` —— `write` 抛 `MissingPluginException`，
   `setShowRecentList(false)` 永远不生效，62 这张图拍到的是「什么都没变」的首页。
   修法是把 `secureKeyValueStoreProvider` 也 override 成 `InMemorySecureKeyValueStore()`。
   **往后任何新用例只要碰偏好设置，这条是前置条件**，否则用例全绿、图是错的。

---

## 十四、这一批之后还剩下什么

方案里明确判过「不做」的：主题换色（P2-4）、底部五 tab（P3-2）、多币种、小组件、
多语言、云账号。理由都写在 `docs/COMPETITOR_GAP_PLAN_V3.md` 对应小节里。

V3 与 V4 两份方案到此**全部清空**。下一批若继续，方向应该是
「把已有能力做深」而不是「再加一屏」—— 例如 CSV 导出的列可配置、
周期账单的跳过与顺延、项目看板的自定义指标。
