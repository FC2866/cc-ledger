# V21 收口批：数据安全闭环、界面五处收口与验证基线

> 版本 `0.3.1+28` ｜ `lib` 172 文件 46,670 行 ｜ `test` 121 文件 29,673 行 ｜ 1233 用例全绿 ｜ 73 张截图
> 静态分析 522 条全部 info 级，0 error 0 warning。

## 一、这批为什么叫「收口」

V20 收尾时留了 24 条未解决项（`docs/KNOWN_ISSUES_REPORT_V20.md` 的 I1~I7 与 L1~L17）。
这批一口气做完了其中**三组必须同时动**的工作，因为它们共享同一批文件、同一套验收：

1. **数据安全闭环** —— I5（清空本地数据报外键 787）、L6（备份漏表）、L5（PBKDF2 参数没写进文件头）。
   三件事共用 `backup_data_engine.dart` 的一次 `formatVersion` 升级，分三次做就是三次版本冲突。
2. **界面收口** —— I1 页头顶到状态栏、I2 复盘页缺资产口径、I3 趋势图只能柱、
   I4 设置页像一张长清单、I6 抽屉里一半入口和底部 tab 重复。
3. **验证** —— 补测试、重出截图、把 README 与三份 docs 的基线数字对齐。

**这批一个新功能都没加。** 全部改动都是「原本该对的地方不对」，收口的意思是：把它们一次做对，
而不是再往上叠一层。

## 二、数据安全闭环

### 2.1 I5：清空本地数据报 787 FOREIGN KEY constraint failed

**根因**：`settings_screen.dart` 的 `_clearAllData()` 只删四张表 ——
`transactions` / `projects` / `accounts` / `categories`。但 `ddl.dart` 里
`templates`（:100）、`recurring_plans`（:120）、`recurring_drafts`（:169）各带三到四个外键
指向账户 / 分类 / 项目，`category_budgets`（:210）带 `category_id`。
删 `accounts` 的那一刻，这几张表还有行指着它，SQLite 直接抛 787。

**修法**：一个事务内按依赖序删九张表 ——

```
recurring_drafts → recurring_plans → templates → transactions
→ category_budgets → budget_months → projects → accounts → categories
```

然后插入种子账户与种子分类。**没有 `PRAGMA foreign_keys = OFF`**：关掉外键只是让报错消失，
留下的是「账户没了、草稿还指着它」的半截库，下次读草稿时在更远的地方炸。

快照（`snapshots`）与操作日志（`operation_logs`）**不删** —— 前者是用户的回滚保险，
后者是这台设备上发生过什么，两者都不属于「账本数据」。清空按钮的副标题也同步改了：
「流水、账户、分类、项目、周期账单、模板全部删除，不可撤销」。

> 同一个漏洞在 `backup_data_engine.dart:160` 的 `tableOrder` 里也有一份（只六张表），
> 由 L6 一起修掉了。

### 2.2 L6：备份漏掉三张表，格式版本 1 → 2

**根因**：`tableOrder` 六表，`templates` / `recurring_plans` / `recurring_drafts` 不在包内。
换机恢复后用户攒的快捷模板、每月房租计划、以及待确认草稿全部消失，而这些恰恰是「配起来最费时」的东西。

**为什么这次必须升 `formatVersion`**。v10 加预算两张表时没升，理由是读取端对缺席表按空处理——
那条理由在这里不成立：`recurring_drafts.plan_id` 有外键指向 `recurring_plans`。
旧包缺这两张表，恢复出来是「计划也没了、草稿也没了」，而用户看到的提示是「已恢复 N 条记录」。
静默丢数据比报错严重得多，所以：

- `formatVersion = 2`，`minReadableFormatVersion = 1`；
- `_readHeader` 只拒收**比自己新**的包（「备份来自更新的格式（vX > 本机 v2），请先升级 App」）
  与**比自己旧太多**的包（「格式版本 vX 太旧（最低可读 v1）」）；
- `ImportSummary` 加三项计数与 `sourceFormatVersion`，`bool get isLegacy`；
- 恢复页对旧包补一句交代：「账户、分类、项目与流水已全部恢复，但快捷模板、周期账单与
  待确认草稿当时还不在备份范围里」。**旧包要能读，但用户得知道自己少了什么。**

`tableOrder` 现在是九表，`snapshots` / `operation_logs` / `sync_logs` 刻意不进包：
快照的 `payload` 是整包 JSON，进包会指数级嵌套；后两者记录的是「这台设备上发生过什么」，
搬到新设备上是错的。

### 2.3 L5：PBKDF2 参数写进文件头，迭代次数 10,000 → 210,000

**根因**：`decryptBytes` 的迭代次数由调用方传，文件里没存。`defaultIterations` 是编译期常量，
所以「哪天调高迭代次数」= 「旧备份全部解不开」。而且 10,000 次对 PBKDF2-HMAC-SHA256 来说
早已低于当代建议（OWASP 2023 起是 600,000 起步）。

**修法**：包头从 v1 升到 v2，魔数从 `MY_APP_ENC_V1` 换成 `MY_APP_ENC_V2`，
中间插 4 字节大端迭代次数。

| 段 | v1 偏移 | v2 偏移 | 长度 |
| --- | --- | --- | --- |
| 魔数 | 0 | 0 | 13 |
| 迭代次数（uint32 BE） | — | 13 | — / 4 |
| salt | 13 | 17 | 16 |
| iv | 29 | 33 | 16 |
| 密文 | 45 | 49 | N |
| HMAC-SHA256 tag | 45+N | 49+N | 32 |

```
headerLength    = 13 + 16 + 16 = 45   （v1，旧包）
headerLengthV2  = 13 + 4 + 16 + 16 = 49
```

**为什么用魔数换版本，而不是加一个版本字节**：魔数本身就是版本号，多一个字节就多一处
「读到一半才发现不匹配」的可能；而且旧版解密器看到 `MY_APP_ENC_V2` 会立刻抛
`NotAnEncryptedFileException`，比在错位上算出乱码再说「口令错误」诚实。

**兼容三条线**：

1. 读包时按魔数判断 —— v2 从包头读迭代次数，v1 回落 `legacyIterations = 10000`，
   注释里写着「这是历史事实，不许改」。
2. `encryptBytes` 默认写 v2 头 + `defaultIterations = 210000`。
3. `master_key_store.dart` 用同一对函数加解密本地主密钥 —— 它的旧数据也是 v1 包头，
   靠第 1 条自动读出。**这条线不修，老用户升级后连本地主密钥都解不开。**

`release_integrity_test.dart` 里专门钉了一个「v1 老包必须仍能读」的用例：
手工拼 V1 魔数 + salt + iv + 密文 + tag，用 `legacyIterations` 派生密钥，
断言能解回原文、错口令抛 `InvalidPasswordException`。
## 三、界面五处收口

### 3.1 I1：页头顶到状态栏 —— 让位只由壳层做一次

**根因**：四个 tab 页对 SafeArea 的处理各不相同 —— 首页 `dashboard_screen.dart:77` 与流水页
`transaction_list_screen.dart:140` 各自包了 `SafeArea(bottom: false)`，复盘页
`analytics_screen.dart:116-138` 与设置页 `settings_screen.dart:123-131` 什么都没包。
结果后两页的大标题直接压在状态栏下面。

**修法**：把 SafeArea 提到唯一知道「被谁装着」的地方 —— `home_shell.dart` 的壳层：

```dart
Stack(children: <Widget>[
  SafeArea(bottom: false, child: IndexedStack(index: _index, children: const <Widget>[...])),
  Positioned(left: 0, right: 0, bottom: 0, child: _FloatingTabBar(...)),
])
```

`bottom: false` 是必须的：底部留白由 `_FloatingTabBar` 自己算
（`_bottomGap + MediaQuery.viewPaddingOf(context).bottom`），壳层再让一次会变成双倍。

首页与流水页里那两层原有 SafeArea **没有删**：SafeArea 会把 `MediaQuery.padding` 置零，
内层再包一次自动退化成无操作，留着是零成本的防御 —— 万一哪天这两个页面被单独 push 出来
（不进壳），它们自己仍然会正确地让位。

### 3.2 I2：复盘页只有流量，没有存量

原来的复盘页从头到尾讲的是「这段时间进出多少」：趋势、构成、环比、日热力图、逐月对比、排行。
**没有一个地方回答「现在手上还剩多少」** —— 而这正是看完所有这些图之后最想问的那一句。

新建 `lib/features/analytics/presentation/widgets/asset_snapshot_card.dart`，插在 overview 段最前面：

| 位置 | 内容 |
| --- | --- |
| 首行 | 「现在手上」+「N 个账户 · M 个欠款」 |
| 主数字 | 净值（资产 − 负债），`MoneyText` 带 `negativeOnly` 符号，负债时走 `expense` 色 |
| 底行三格 | 资产 / 负债 /「本月结余」或「YYYY 年结余」（`MoneySign.always`，+/− 是信息本身） |

三个决定：

- **数据复用 `compare.current`，不重查库**。那是同一个窗口，重查会多两次 IO，
  还可能因为查询时刻不同而和下面的对比卡差一笔。
- **没搬首页那张摘要卡**。首页摘要卡跟着 `dashboardMonthProvider` 走，还带迷你折线与预算块；
  搬过来会和复盘页自己的月份状态打架。资产卡只读 `accountListNotifierProvider`，无状态。
- **三个小格子故意不画槽底**。一排三个压在槽里会变成三张卡，而这块本身已经是卡片了。

`period == null` 时只有结余那格留白（`--`），不画 `+￥0.00` ——「还没算出来」和
「一无所有」是两件事。

### 3.3 I3：趋势图从「只能柱」变成柱 / 线两档

原注释写的是：「记账数据每月只有一进一出两个数，折线在两点之间连出来的斜线没有含义。」
**这条理由只在只有两个月时成立**。6 个月、12 个月时，斜率读的是「变化有多快」，
那是有信息量的。

- 新建 `lib/features/analytics/domain/analytics_chart_style.dart`：`enum AnalyticsChartStyle { bar, line }`。
  **放 domain 不放 presentation** —— provider 要存它，provider import presentation 会把依赖方向弄反。
- 状态放 `analyticsChartStyleProvider`（`analytics_providers.dart`），
  **不放 TrendChart 自己的 State**：切年口径时外层 `when` 会换一棵子树，内部状态跟着丢，
  用户切了折线翻一下年就退回柱子。
- `TrendChart` 加 `style` / `onStyleChange` 两个参数与 `static const int minPointsForLine = 3`。
  点数不足时连线档**置灰而不是隐藏** —— 藏起来用户不知道有这个东西。
- 切换时 `_grow.forward(from: 0)` 重放生长动画，图例右侧是 `_StyleToggle` 胶囊
  （key `trend-style-bar` / `trend-style-line`）。
- `_TrendPainter` 新增 `_paintLines` / `_line`：两条独立折线，每段按 `progress` 做小数插值
  （`Offset.lerp`），面积用同色 `0.14 → 0.02` 渐变闭合到零线，描线 2px 圆头，
  数据点 r2.4 实心 + r1.2 白心。

**为什么不画一条净值线**：收入 8000 / 支出 7900 与收入 100 / 支出 0 会被净值抵成同一条线，
那是撒谎。

### 3.4 I4：设置页从「一张长清单」变成六张分组卡

原来是橙色小标题 + 一串平铺 `ListTile` + `Divider`，整页读起来像一份清单。
新增 `_GroupCard`（`settings_screen.dart:855` 起）：

```
Padding(12, 2, 12, 18)
  → DecoratedBox(AppTheme.panelDecoration)
    → ClipRRect(radiusCard)
      → Material(type: MaterialType.transparency)
        → Column[行, Divider(hairline), 行, ...]
```

四个细节，都是踩出来的：

1. **`Material` 那层不能省**。第一版没有它，`flutter test` 直接抛
   `ListTile background color or ink splashes may be invisible`（15 次）——
   `ListTile` 的水波纹画在最近的 `Material` 祖先上，中间的 `DecoratedBox` 底色会盖住它。
2. **`ClipRRect` 必须在 `DecoratedBox` 里面**，否则浅色那层极轻投影会被一起剪掉。
3. **行间分隔只在浅色下给 hairline**：`AppTheme.hairlineBorder` 深色返回 `BorderSide.none`，
   `.color` 就是 null —— 1px 灰边在 `#0F1115` 上会画成表格线。深色靠色阶分层。
4. **所有 `ValueKey` 一字未改**。`settings-theme-mode` / `settings-search` /
   `settings-clear-data` 等十几个 key 是测试与截图脚本的锚点，改一个红一片。

六组：搜索行、外观、首页、云同步、本地数据、关于。五条 `_SectionHeader` 全部留在卡片外面。

### 3.5 I6：抽屉只留 tab 到不了的东西

原来抽屉 11 条、5 组，其中 `drawer-transactions` / `drawer-analytics` / `drawer-settings`
与底部 tab 完全重复。**重复入口的代价不是多按一次，是两个入口长出不同的肌肉记忆。**

重排后：概览卡（资产结余 + 本月支出）+ 2×2 宫格（周期账单 / 待确认草稿 / 本地快照 / 账本设置）
+ 云同步一行 + 回到本月 + 搜索行。

| 层 | 位置 | 变了什么 |
| --- | --- | --- |
| 顶部 | `_DrawerOverviewCard`（新） | 原来只有品牌与一句标语，现在补上 `drawer-balance` 与 `drawer-expense` 两个真数字 |
| 宫格 | `_DrawerQuickGrid` + `_DrawerTile`（新） | 四条并列入口，草稿带 `badgeCount` |
| 删除 | — | `drawer-transactions` / `drawer-analytics` / `drawer-settings` / `_DrawerDraftsItem` 类 |
| 跳转 | `_openPage()`（新） | 原来每条 `onTap` 自己写 `pop` + `push`，现在收成一处 |

概览卡的数字来自 `dashboardBalanceAsyncProvider` 与 `dashboardSummaryProvider`，
和首页同源 —— 抽屉里显示的数与首页对不上，比不显示更糟。

## 四、验证基线

| 项目 | 结果 |
| --- | --- |
| `dart format --set-exit-if-changed lib test tools` | 295 个文件，0 changed，退出码 0 |
| `flutter analyze lib test tools` | 522 issues，**0 error 0 warning**，6 类全部 info |
| `flutter test` | `00:55 +1233: All tests passed!` |
| `bash tools/shots.sh` | 73 张 PNG，`+73: All tests passed!` |
| 规模 | `lib` 172 文件 46,670 行；`test` 121 文件 29,673 行 |

### 522 条 info 的构成

| 规则 | 条数 | 为什么不修 |
| --- | --- | --- |
| `prefer_interpolation_to_compose_strings` | 359 | 历史代码里大量 `'a' + b` 拼金额与名字，机械改成插值会动到 300 行文案 |
| `deprecated_member_use` | 157 | 全是 `package:flutter/material.dart`；Flutter 3.50 起官方拆到 `package:material_ui`，等生态跟上 |
| `unnecessary_import` | 2 | 测试文件同时 import 了 sqflite 与 sqflite_common_ffi |
| `depend_on_referenced_packages` | 2 | `dio` 是 `webdav_client` 的传递依赖，测试里直接用了 |
| `unnecessary_nullable_for_final_variable_declarations` | 1 | 设置页 `_GroupCard` 的 `final Color? line`，nullable 是刻意的 |
| `avoid_print` | 1 | `tools/pbkdf2_bench.dart` 的一次性基准脚本 |

### 新增与重写的测试

| 文件 | 内容 |
| --- | --- |
| `test/features/analytics/asset_snapshot_card_test.dart`（新，3 例） | 净值口径、`period == null` 只留白一格、年口径标题与负号 |
| `test/features/analytics/trend_chart_test.dart`（+3 例） | 点「线」切折线并回调、两点时连线档点不动、外部指定折线直接画 |
| `test/features/dashboard/profile_drawer_test.dart`（重写入口组） | 五项入口存在、三项重复入口已消失、概览卡两个数字 |
| `test/core/backup_round_trip_test.dart`（+7 例） | 三张配置表进包 / 外键顺序 / use_count 保真 / 格式版本双向拒收 / 旧包降级 |
| `test/release_integrity_test.dart`（+5 例） | 九表顺序、加密常量、v1 老包仍能读、v2 头 49 |
| `test/core/crypto_and_backup_test.dart`（+1 例） | 包头里的迭代次数就是实际用的那个值 |
| `test/features/settings/auto_backup_and_settings_test.dart`（+1 例） | 清空账本按外键顺序删、不再报 787 |

## 五、真机核对项（模拟器验不出来的）

1. **清空账本**：进设置 → 本地数据 → 清空账本数据 → 勾选 → 确认。
   要看的是「没有红屏 787」，且清完后账户与分类回到四个默认值、周期账单与模板列表为空。
2. **旧备份能恢复**：拿一个 V20 之前导出的 `ledger-backup-*.json` 导入。
   应该成功，并且提示里有「这份备份是旧格式（v1），…但快捷模板、周期账单与待确认草稿
   当时还不在备份范围里」这一句。
3. **加密包仍是密文**：导出备份后，用文本编辑器打开 `.enc` 文件，前 13 字节必须能读出
   `MY_APP_ENC_V2`，第 14~17 字节是乱码（迭代次数 210000 的大端编码是 `00 03 34 08`）。
4. **不丢主密钥**：在旧版已经设过备份口令的机器上覆盖安装，进坚果云备份页，
   不重新设口令就能直接备份 —— 这条验的是 `master_key_store` 的 v1 回落。
5. **四个 tab 的页头**：顶部状态栏透明时，首页 / 流水 / 复盘 / 设置四个页面的 34 号大标题
   都不该压到时间与电量上；刘海机上再确认一次。
6. **复盘资产卡**：净值应等于「资产 − 负债」，与流水页的账户余额合计对得上。
7. **趋势图切折线**：只有两个月数据时「线」是灰的、点不动；三个月以上能切，
   切完翻年 / 翻月不应退回柱状。
8. **设置页分组卡**：深色下不该出现 1px 灰框（那是浅色的 hairline），浅色下有极轻投影。
9. **抽屉**：顶部应显示资产结余与本月支出；不该再有「流水明细」「复盘」「通用设置」三项。
10. **删除流水后的提示**：删一笔，橙色提示应带「撤销」，5 秒后自己消失
    （`persist: false`，见 `app_toast.dart:113-121` 的 I7 修复）。

## 六、这批刻意没做的事

- **初版没重打 APK**：当时 `dist/ledger-0.2.9+26-release.apk` 是这批改动**之前**构建的，里面不含任何一条修复。
  这一点已于重打包批补上：主版本抬到 `0.3.0` 后跑 `bash tools/build_apk.sh`，产出
  `dist/ledger-0.3.0+27-release.apk`（versionCode 27，证书指纹不变，可覆盖安装）。
- **没做安全锁与生物识别**：用户明确说过这批不包含。
- **没动 L1~L4、L7~L11、L12~L17 剩余条目**：合计约 38 小时，
  其中 L9 / L10 / L11 是三个需要独立设计的功能项（不是修 bug）。
- **没清 `prefer_interpolation_to_compose_strings`**：359 条，机械改会动 300 行文案，
  收益是「静态分析数字好看」，风险是碰坏金额格式串。留到专门的一批。

## 七、重打包批（0.3.0+27）

初版没进包，这一批只做一件事：把上面所有改动装进可安装的 APK。

### 7.1 版本号怎么抬的

`tools/build_apk.sh` 只自增 Build Number（`0.3.0+26 → 0.3.0+27`），主次版本必须手工改
`pubspec.yaml`。改完再跑脚本，脚本自己把剩下五处引用同步：

| 位置 | 内容 |
|---|---|
| `pubspec.yaml:4` | `version: 0.3.0+27` |
| `lib/features/settings/presentation/settings_screen.dart:38` | `const String kAppVersion = '0.3.0+27';` |
| `lib/core/backup/backup_data_engine.dart:141` | 文档注释里的 `"app_version": "0.3.0+27"` |
| `lib/core/backup/backup_data_engine.dart:154` | `this.appVersion = '0.3.0+27'` |
| `README.md:9` / `docs/RELEASE_CHECKLIST.md:7` | 版本基线 |
| `dist/安装说明.md:3` / `:9` | 版本行与包名 |

脚本对前五处有回读校验，任一没落到新版本号上直接中止构建 —— 这条设计避免了
「设置里写 0.2.9、包里是 0.3.0」这种没人发现的错位。

### 7.2 重打包后的四道闸门

| 闸门 | 结果 |
|---|---|
| `dart format --set-exit-if-changed lib test tools` | 295 文件 0 changed，exit 0 |
| `flutter analyze lib test tools` | 522 issues，0 error 0 warning |
| `flutter test` | `00:55 +1233: All tests passed!` |
| `bash tools/shots.sh` | 73 张 PNG，`+73: All tests passed!` |

### 7.3 产物

| 项 | 值 |
|---|---|
| 文件 | `dist/ledger-0.3.0+27-release.apk` |
| 大小 | 66,458,126 字节（63.38 MB） |
| MD5 | `0ee84150c0548b30df803cdeae0fc0fe` |
| SHA-256 | `90fe1698f089f9b354f060cd0186cb8eb75f8c0c80acd8a58737835051dab23a` |
| versionCode | 27 |
| 签名 | v2 + v3 均 Verify |
| 证书 SHA-256 | `5871926ed2620b98e44ce63c9fdfad361d58e45056d83304968da055e771e198`（与 0.2.9+26 / 0.2.8+25 完全一致） |
| 旧包 | `ledger-0.2.9+26-release.apk` 已由脚本删除 |

证书指纹一致 + versionCode 递增 = **可直接覆盖安装，不用卸载，本地账本与已设过的备份口令都不动**。

### 7.4 这一版和上一版的实际差别

上一版（0.2.9+26）不含 V21 任何一条修复。用户能感知到的：

1. 清空账本不再弹 `FOREIGN KEY constraint failed (code 787)`
2. 备份文件里多了模板 / 周期账单 / 待确认草稿；旧包能导入，提示里会说明少了什么
3. 导出包魔数变 `MY_APP_ENC_V2`，第 14~17 字节是大端 210,000
4. 复盘与设置页的标题不再顶到状态栏，四个 tab 页头一样高
5. 复盘页最上面多一张「现在手上」资产卡
6. 趋势图右上多「柱 / 线」两个胶囊（两点数据时「线」点不动）
7. 设置页变成六张分组卡，行间有细分隔
8. 抽屉顶部换成资产结余 + 本月支出的概览卡，下面 2×2 宫格
9. 删除流水后的橙色提示带「撤销」，5 秒自己消失（I7）

### 7.5 真机实测清单

按「会丢数据 → 会锁死 → 只是难看」的优先级排，前三条不过就别往下走。

| # | 动作 | 通过标准 |
|---|---|---|
| 1 | 拿 **V20 之前**的 `.enc` 备份导入 | 能恢复，提示含「这份备份是旧格式（v1）」，账户/分类/项目/流水齐全，模板与周期账单为空但不报错 |
| 2 | 设置 → 本地数据 → 清空账本数据 | 不弹 787，账户回到默认四个，分类回到默认集，周期账单与模板列表为空，流水为 0 |
| 3 | 覆盖安装（别卸载）后打开 | 版本号显示 `0.3.0+27`，本地账本还在，之前设过的备份口令不用重设（验的是主密钥 v1 回落） |
| 4 | 设置 → 云同步 → 手动备份一次 | 成功；把产出的 `.enc` 拖到十六进制查看器，前 13 字节是 `MY_APP_ENC_V2`，第 14~17 字节是 `00 03 34 08` |
| 5 | 刘海屏/挖孔屏，四个 tab 来回切 | 复盘与设置页的「复盘」「设置」大标题不与状态栏重叠，四页页头顶边一样高 |
| 6 | 复盘页 → 看顶部资产卡 | 净值 = 资产 − 负债；三格分别对得上；切「年」口径时第三格变成「YYYY 年结余」 |
| 7 | 复盘页 → 趋势图 → 点「线」 | 变成两条折线（收入/支出各一条），有面积渐变；只有两个月数据时「线」是灰的点不动 |
| 8 | 复盘页切到年份再切回月份 | 画法保持你上次选的（不会自己跳回柱状） |
| 9 | 设置页 | 六张卡：搜索 / 外观 / 首页 / 云同步 / 本地数据 / 关于；深色下卡内没有 1px 灰线 |
| 10 | 左上头像开抽屉 | 顶部概览卡显示资产结余与本月支出；没有「流水明细」「复盘」「通用设置」三行；宫格四项点得进去 |
| 11 | 流水页删一笔 | 橙色提示带「撤销」，5 秒后自己消失，不会常驻 |
| 12 | 320px 窄屏（或用开发者选项把最小宽度调到 320dp） | 设置页分组卡与抽屉宫格不溢出、不横向滚动 |
