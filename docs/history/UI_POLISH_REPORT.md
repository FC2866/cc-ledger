# UI 三项落地验证报告（B1 / C2 / D1）

> 版本 `0.2.0+9`（versionCode 9），产物 `dist/ledger-0.2.0+9-release.apk`（60 MB）。
> 三项来自 `docs/UI_POLISH_PLAN_V2.md` 的首批落地：B1 键盘遮挡、C2 流水行分类色、D1 趋势图点选。

---

## 一、B1：记一笔的键盘不再吃掉第一下点击

### 问题（改前）

`add_transaction_screen.dart` 里的遮罩是一个 `Positioned.fill` 的 `GestureDetector`
（`behavior: opaque`），盖在全部内容之上。键盘展开时点备注，第一下只被遮罩吃掉用来收键盘，
要连点两次才聚焦。第二层问题是 `TextField.onTap` 在 `setState` 重建**之前**触发，
收起键盘那次重建会把刚点亮的焦点冲掉。

### 改法

| 位置 | 改动 |
| --- | --- |
| `add_transaction_screen.dart:564` | 遮罩拆成两层：收起扳机 `GestureDetector`（key `add-tx-pad-scrim`，无 child）放到内容区 `Stack` 最底层；压暗层 `ColoredBox(α0.12)` 包 `IgnorePointer` 放到内容之后，只做视觉 |
| `add_transaction_screen.dart:150-158` | 新增 `_kPadRowHeight = 56`、`_kPadHeight = 278`、`_kContentBand = 56`、`_kPadMinWindow = 132` |
| `add_transaction_screen.dart:271` | 新增 `_padWindowHeight(viewportHeight)`：够高给整高，太矮收敛到 132 的下限，中间取剩余空间 |
| `add_transaction_screen.dart:545-551` | 内容区的 `LayoutBuilder` 提到 `Expanded > Stack` 的外层 —— 键盘窗口高度要按内容区高度算，而键盘浮层是同一层 `Stack` 的 `Positioned` |
| `add_transaction_screen.dart:286` | 新增 `_revealNoteAfterPad()`：展开键盘后 `addPostFrameCallback` 里 `animateTo(maxScrollExtent)`，把备注滚进视野 |
| `add_transaction_screen.dart:306-310` | 新增 `_handleNoteTap()`：先收键盘，`hasFocus` 为真直接返回，否则下一帧 `requestFocus()` |
| `add_transaction_screen.dart:690` | 键盘窗口小于整高时，内部套一层 `SingleChildScrollView`，键不缩小、只滚动 |

### 实测（`flutter test` 里临时测量，测完已删）

| 尺寸 | 内容区高 | 备注位置 | 键盘上沿 | 展开态点备注 |
| --- | --- | --- | --- | --- |
| 390×844 | 561 | 435-479 | 507 | `focused=true` ✓ |
| 360×640 | 357 | 231-275 | 303 | `focused=true` ✓ |
| 320×480 | 197 | 208-252 | 280 | `focused=true` ✓ |

320×480 收起态备注本来就在折叠线下方（内容区只有 197px），用户要先滚一点 —— 这不是 bug，
展开态反而因为自动滚到底而可见可点。**结论：三种尺寸都是一次点击就聚焦。**

---

## 二、C2：流水行的分类色身份

### 问题（改前）

首页和明细页每一行的图标饼都是同一个灰底（`surfaceContainerHighest` α0.55）配同一个灰图标。
六个分类看起来一模一样，扫列表只能读文字。

### 改法

新文件 `lib/shared/utils/category_tint.dart`（70 行）：

- `hueOf(String? iconKey)`：用 **FNV-1a 32 位**散列（初值 `0x811c9dc5`，每字节 `hash ^= unit` 后
  `hash = (hash * 0x01000193) & 0xffffffff`），取 `hash % 360` 当色相。
  **不能用 `String.hashCode`** —— Dart 不保证它跨版本稳定，升级 SDK 会让全 App 换色。
- `background(context, iconKey)`：前景色 α0.16；转账固定 `brandViolet` α0.16；空键走中性灰。
- `foreground(context, iconKey)`：`HSLColor.fromAHSL(1, hue, isDark ? 0.42 : 0.45, isDark ? 0.62 : 0.40)` ——
  深色更亮、饱和度更低，同一色相在深底上不刺眼。

三处接入：

| 文件 | 位置 | 改动 |
| --- | --- | --- |
| `transaction_tile.dart` | `:73` / `:80` / `:163` | 40×40 圆饼底色与图标色都走 `CategoryTint`；`_tintKey` getter（转账返回 `'transfer'`，否则 `category?.icon`） |
| `category_selector.dart` | `_CategoryTile` | 未选中底色走 `CategoryTint.background`，图标色未选中走 `foreground`、选中仍是 `scheme.primary`（选中态优先级不能被分类色抢走） |
| `analytics_screen.dart` | `_RankRow` | 占比条的 `valueColor` 改 `AlwaysStoppedAnimation(CategoryTint.foreground(...))`，排行条和列表里的分类对上颜色 |

截图 `01-dashboard.png` / `05-transaction-list.png`：餐饮绿、交通紫、购物红、居住蓝、娱乐粉、
工资黄绿，六行六个色相且互不撞。

---

## 三、D1：趋势图点选

### 问题（改前）

「最近 6 个月」的双柱图是纯展示：点不动，也没有数值。要看某个月的准确数字，
只能靠下面「逐月对比」一段往下翻。

### 改法（`trend_chart.dart`，577 行）

- `TrendChart` 从 `StatelessWidget` 改 `StatefulWidget`，新增 `selectedMonth`（受控）与
  `onMonthTap` 两个参数；内部另存 `_innerSelected`，`selectedMonth ?? _innerSelected` 决定高亮。
  `didUpdateWidget` 里外部换了月份就丢掉内部态，避免两套状态打架。
- `_handleTap`（`:58`）：按 `slot = width / points.length` 算命中第几根；**再点同一根 = 取消选中**
  （`:67` 只有 `!same` 才回调外部），否则气泡会一直挡着最高的那根柱。
- ~~气泡 `_ValueBubble`~~（V24 已撤掉）：原先是宽 132 的浮层压在选中那根柱顶上，
  横向 `_bubbleLeft` 夹在画布内，纵向 `_bubbleTop` 贴柱顶、放不下夹回 0 ——
  柱子一高就整块盖住最高的两根，而高度正是这张图要看的东西。
  现改为画布上方的定高读数行 `_TrendReadout`（key 仍是 `trend-bubble`），
  见 `docs/UI_REPORT_V24.md`。
- 未选中的月份整体压到 35%（`_bar` 的 `dim`，`:533`）、月份标签 α0.4（`:507`），
  选中的那根留在前面。
- 图例行在有选中时多一条「点柱切换月份」（`:201`），把交互教给用户，不靠猜。
- 复盘页接入：`onMonthTap` 里 `analyticsMonthProvider.notifier.setMonth(...)` ——
  **点柱即切月**，「本月 vs 上月」「分类支出排行」「逐月对比」三段一起变，标题栏的月份也跟着走。

### 踩坑（留在代码注释里）

气泡里 `Row + Spacer + MoneyText` 在定宽 132 的容器里会溢出 1px
（`A RenderFlex overflowed by 1.00 pixels on the right`），改成
`SizedBox(width: 6) + Expanded(MoneyText(textAlign: right))`。

---

## 四、四件套

```
$ dart format lib test tools
Formatted 167 files (1 changed) in 0.31 seconds.

$ flutter analyze lib test tools
260 issues found. (ran in 1.4s)      # error 0 / warning 0，全是 info

$ flutter test
00:21 +711: All tests passed!

$ bash tools/shots.sh
== PNG 张数: 34                     # 34 张全过
```

### 260 条 info 的构成

| 规则 | 条数 | 说明 |
| --- | --- | --- |
| `prefer_interpolation_to_compose_strings` | 168 | 历史代码的 `'a' + b` 拼接，机械改会动 170 多行文案 |
| `deprecated_member_use`（material.dart） | 88 | Flutter 3.50 起官方把 Material 拆到 `package:material_ui`，全项目统一保留旧导入 |
| `unnecessary_import` | 2 | 测试文件同时 import sqflite 与 sqflite_common_ffi |
| `depend_on_referenced_packages` | 2 | `dio` 是 `webdav_client` 的传递依赖，测试里直接用了 |

### 新增/补充的测试（711 = 687 + 24）

| 文件 | 用例 | 覆盖 |
| --- | --- | --- |
| `test/shared/utils/category_tint_test.dart` | 9 | 散列稳定性、空键中性灰、转账固定紫、8 个常见键至少散出 7 个色相、深浅同色相但深色更亮、底色是前景 α0.16 |
| `test/features/dashboard/transaction_tile_tint_test.dart` | 5 | 两分类底色不同、底色等于 `CategoryTint.background`、未分类不冒散列色、转账固定紫 |
| `test/features/analytics/trend_chart_test.dart` | 7 | 点第 4 根回调 9 月、点首末两根得 6 与 11 月、浮出 `trend-bubble` 且文本正确、再点同一根收起且不再回调、受控 `selectedMonth` 直接高亮、外部换月后内部态让位、空数据走空态不画 canvas |
| `test/shared/widgets/category_selector_test.dart` | +2 | 不同图标键底色不同、选中后底色仍是 `primary` α0.16 |
| `test/features/analytics/analytics_screen_test.dart` | +1 | 点趋势图第 1 根柱，整页标题切到 5 个月前的月份 |

### 测试里的一个坑

连续两次 `pumpWidget(MaterialApp(theme: ...))` 时 `MaterialApp` 内部走 `AnimatedTheme`，
同一帧 `Theme.of` 仍返回旧主题；`Builder` 在两次 pump 之间位置相同还会被复用。
解法是包 `Theme(data: AppTheme.dark/light, child: Builder(...))`，并在 builder 里**当场取色存成
`Color` 变量**，不存 `context`。

---

## 五、APK

| 项 | 值 |
| --- | --- |
| 文件 | `dist/ledger-0.2.0+9-release.apk` |
| 大小 | 60 MB |
| versionCode / versionName | `9` / `0.2.0`（`aapt dump badging` 核对一致） |
| applicationId | `com.jisuzhang.ledger` |
| minSdk / targetSdk | 24 / 36 |
| 签名 | v2 ✓ v3 ✓ |
| 签名证书 SHA-256 | `5871926ed2620b98e44ce63c9fdfad361d58e45056d83304968da055e771e198` |

六处版本号已同步：`pubspec.yaml:4`、`README.md:9`、`docs/RELEASE_CHECKLIST.md:7`、
`lib/features/settings/presentation/settings_screen.dart:24`（`kAppVersion`）、
`lib/core/backup/backup_data_engine.dart:70`（注释示例）与 `:83`（`appVersion` 默认值）。

---

## 六、改了哪些文件

| 文件 | 行数 | 性质 |
| --- | --- | --- |
| `lib/shared/utils/category_tint.dart` | 70 | 新增 |
| `lib/features/analytics/presentation/widgets/trend_chart.dart` | 308 → 577 | 重写（点选 + 气泡 + 降透明） |
| `lib/features/transactions/presentation/screens/add_transaction_screen.dart` | 1254 | 改结构（遮罩分层 + LayoutBuilder 上提 + 焦点时序） |
| `lib/features/dashboard/presentation/widgets/transaction_tile.dart` | 219 | 接入分类色 |
| `lib/shared/widgets/category_selector.dart` | 443 | 接入分类色 |
| `lib/features/analytics/presentation/screens/analytics_screen.dart` | 429 | 接入点选联动 + 排行条上色 |
| 测试 | 160 + 123 + 149 + 两处补充 | 新增 3 个文件、补 3 个用例组 |

仓库不是 git 仓库，没有 diff 可看；上面是文件级清单，配合本报告的行号可以逐处核对。
