# UI 打磨报告 V19：把「看哪一段」提到页面顶上

> 版本基线 `0.2.7+24` · 2026-12 · 覆盖范围：复盘页页头、扇形构成卡、域层年口径

## 一、这次为什么改

用户的原话是：「复盘里的扇形图仅保留月和年，并且复盘页面左上角可以选择是查看月还是年，
可以单独选择是哪一年哪一月，但是只能选择过去的月份和时间」。

这句话拆开是三件事，每一件单独看都小，合起来改的是**这个页面由谁定时间**：

1. **扇形图不该有四档尺度。** V18 给了日 / 周 / 月 / 年四档，但复盘页的其它三块
   （趋势、对比、排行）全都按月说话。于是页面上同时存在两套时间：图看的是「今天」，
   排行看的是「这个月」，对比看的是「本月 vs 上月」——用户得自己在脑子里对齐。
2. **时间选择器该在页面顶上，不该在卡里。** 原来翻月靠趋势图上方的月份步进器，
   翻尺度靠构成卡里的胶囊。两个开关控制着同一批数据，还能互相矛盾
   （尺度选「周」、月份选「2026 年 12 月」，另外三块完全不知道你在看哪一周）。
3. **「未来」是死路。** 改之前 `AnalyticsMonth.shift` 没有上界，连点四下「下一月」
   就翻到明年，整页全是 0 —— 看起来像数据丢了。复盘看的是过去，未来没有可复盘的。

所以这一轮的判断是：**尺度收到页面顶上一层统一，卡里不再有第二套开关。**
页面顶上那条 = 先定口径（月 / 年），再定具体是哪一段（`< 2026 年 12 月 >`），
下面四块（趋势、构成、对比、排行）全部跟着它走。

## 二、页头：一个口径开关 + 一个段落步进器

新文件 `lib/features/analytics/presentation/widgets/period_header.dart`（约 200 行）。
一行里四件东西，顺序就是操作顺序：

```
[ 月 | 年 ]   ‹  2026 年 12 月  ›   ⌄
   ↑             ↑                  ↑
 定口径        翻一段 / 点开挑        提示「这段文字能点」
```

- **左侧「月 / 年」胶囊**：`_SpanToggle` 自绘。用自绘而不用 `SegmentedButton`
  的理由和 V18 构成卡里的收支胶囊一样 —— 后者内边距随文字长度变化，两档宽度不等，
  切档时整排会横跳。选中档是实心强调色，未选是透明。
- **中间步进器**：复用 `MonthStepper`，只借它的排版与两颗箭头。
  月口径写 `2026 年 12 月`，年口径写 `2026 年`。
- **标签可点**：`onLabelTap` 指向 `_pickPeriod`，点开就是月份面板 / 年份面板。
  末尾再给一颗 `Icons.expand_more_rounded`（key `analytics-period-pick`）——
  没有这颗箭头，中间那串年月看起来就是纯文字，没人会去点它。
- **「回到现在」**只在翻走之后出现（`showReset: !_atCurrentPeriod(month, span)`）。
  已经在当前月 / 今年时给一个点了没反应的按钮，只会让人以为坏了。

### 为什么标签不再兼「回到本月」

V18 之前 `MonthStepper.onLabelTap` 的用途是「点标签回本月」。现在标签要承担
「挑一个具体的月」——两个动作挤同一个触点，手指没法只点到一个。
于是回到本月改成末尾那颗条件出现的胶囊，标签专职挑段落。

## 三、选择面板：只允许过去

新文件 `lib/features/analytics/presentation/widgets/period_picker_sheet.dart`（223 行）。

- 月面板：头一行 `‹  2026 年  ›`（`month-picker-prev` / `month-picker-year` / `month-picker-next`），
  下面 3×4 共 12 格，每格 `M 月`（key `month-picker-<年>-<月>`）。
- 年面板：`SizedBox(height: 380)` 的 `ListView.builder`，从今年倒序排到 1970，
  今年那行右侧挂一个「今年」小字（key `year-picker-<年>`）。

**「只能选过去」落在两处，不是一处：**

```dart
bool _allowed(int month) => !DateTime(_year, month)
    .isAfter(DateTime(now.year, now.month));
```

- 格子上：未来月份 `onTap: null`，文字压到 `onSurfaceVariant` α0.35。
- 年份头上：`_year >= nowYear` 时「下一年」`onPressed: null`；
  年份列表干脆不生成比今年更大的项，测试断言 `year-picker-<今年+1>` findsNothing。

另有一处结构性收口在 provider 层（见下节 `clampToMonth` / `clampToYear`）——
面板做得再严，只要 `shift` 没有上界，屏幕上那颗「下一月」照样能翻到未来。

### 面板溢出的真实缺陷与修法

第一版把 `GridView.count(crossAxisCount: 3, shrinkWrap: true)` 直接塞在 `Column` 里，
并写了 `physics: NeverScrollableScrollPhysics()`。测试视口 600 高时报：

```
A RenderFlex overflowed by 178 pixels on the bottom.
Looking up a deactivated widget's ancestor is unsafe.
```

后者是前者的连锁 —— 溢出的子树被裁掉，弹窗关掉时它的 `context` 已经不在树上。
真正的原因是 `showModalBottomSheet` 默认高度上限只到屏高的 9/16，12 格放不下。
两条一起改：

1. 两个 sheet 都加 `isScrollControlled: true`；
2. 网格外面套 `Flexible`，并**去掉** `NeverScrollableScrollPhysics` —— 让它自己滚。

## 四、域层与 provider：年口径是一次窗口换算

### `lib/features/analytics/domain/analytics_span.dart`（新建，55 行）

```dart
enum AnalyticsSpan {
  month('month', '月'),
  year('year', '年');
  ...
}
```

**为什么不复用 `BreakdownScale`**：后者是「扇形图看多长时间」，有四档，首页也用；
`AnalyticsSpan` 是「整页看月还是看年」。两者在复盘页上会退化成同一个开关，
但它们是两个概念 —— 首页的扇形图也用 `BreakdownScale`，却没有「年」这回事。

同文件里两个钳制函数是这一轮真正的护栏：

```dart
DateTime clampToMonth(DateTime month, {DateTime? now})   // 上界当月，下界 1970-01
int clampToYear(int year, {DateTime? now})               // 上界今年，下界 1970
```

### `analytics_providers.dart`

- 新增 `AnalyticsSpanNotifier`（`:53-70`），默认 `month`；
  `select()` 里改完口径立刻 `clampToNow()` —— 从年切回月时，锚点那个「月」
  可能已经被年口径用过（先翻到 2024 年、锚点仍是 12 月，回到月口径就是未来月份）。
- `AnalyticsMonth.shift(int delta)` 按口径分叉：
  年 → `DateTime(clampToYear(state.year + delta), state.month)`；
  月 → `clampToMonth(DateTime(state.year, state.month + delta))`。
- `monthlyTrendProvider` 年口径换 `Analytics.yearlyMonths(rows, year:)`；
  `monthComparisonProvider` 换 `Analytics.compareYears(rows, year:)`；
  `rankingSlicesProvider` 四个维度全部 `month: byYear ? null : month, year: byYear ? month.year : null`。
- **`build` 里写「上面写着 2026 年、下面却只排 12 月的支出，两块说的不是同一段时间」** ——
  这是年口径最容易漏的一处：排行不跟着换，页面自己打自己。

### `breakdown_providers.dart`：把「第二套开关」删掉

原来的 `AnalyticsBreakdownScaleNotifier` 整个删除，改成从口径派生：

```dart
final analyticsBreakdownScaleProvider = Provider<BreakdownScale>((Ref ref) {
  return ref.watch(analyticsSpanProvider) == AnalyticsSpan.year
      ? BreakdownScale.year
      : BreakdownScale.month;
});
```

一个状态两个出口（页头胶囊、卡里的尺度条）可以，两个状态互相竞速不行。

### `analytics.dart` 两个新静态方法

- `yearlyMonths(transactions, {required int year, DateTime? now})`：
  `lastMonth = year >= today.year ? today.month : 12` —— 今年只排到当月。
  12 月还没到就摆一排空柱，会被读成「数据丢了」。月数不固定，
  所以不能拿 `monthlyTrend`（按「最近 N 个月」回推）硬套。
- `compareYears(transactions, {required int year})`：内部 `MonthPoint sum(int y)`
  按整年窗口汇总，返回 `MonthComparison(current: sum(year), previous: sum(year - 1))`。
  两个点的 `month` 都填 1 —— 年汇总没有月份，而对比卡只读收入 / 支出 / 结余，不读 `label`。

### `analytics_ranking.dart`

`rank` 加可选 `DateTime? month, int? year`：

```dart
final DateTime windowStart = year != null ? DateTime(year) : DateTime(month!.year, month.month);
final int endMs = year != null
    ? DateTime(year + 1).millisecondsSinceEpoch
    : DateTime(windowStart.year, windowStart.month + 1).millisecondsSinceEpoch;
```

闭区间右端减 1 毫秒那套仍在调用方（`_openTargetOf`）里做，域层保持「左闭右开」。

## 五、复盘页：整页跟着口径走

`lib/features/analytics/presentation/screens/analytics_screen.dart`（约 995 行）逐处改动：

| 位置 | 月口径 | 年口径 |
| --- | --- | --- |
| 页头（`:139-161`） | `< 2026 年 12 月 >` | `< 2026 年 >` |
| 趋势标题（`:199-205`） | `最近 6 个月` | `2026 年每个月` |
| 趋势右角标（`:394-404`） | `只统计到 12 月 3 日` | `只统计到 12 月`（非今年不给） |
| 构成卡（`:246-262`） | 尺度条只有「月」是实心 | 只有「年」是实心 |
| 对比段（`:276`） | `本月 vs 上月` | `今年 vs 去年` |
| 明细段（`:294-307`） | 有「这个月每天」热力图 | 整组隐藏，只剩逐月对比 |
| 排行空态（`:340`） | `这个月还没有支出` | `这一年还没有支出` |
| 排行下钻（`:920-956`） | 当月窗口 | `DateTime(year)` ~ `DateTime(year+1)-1ms` |

明细段的日热力图是唯一「整组隐藏」的：那一块画的是 1–31 号，
年口径下留着它没有任何意义，硬塞一年的热力图又会把页面撑成一屏格子。

## 六、验证

```
dart format lib test tools     →  Formatted 291 files (1 changed)
flutter analyze lib test tools →  509 issues, 0 error, 0 warning
flutter test                   →  00:32 +1210: All tests passed!
bash tools/shots.sh            →  74 张 PNG
```

相比 V18（482 issues / 1187 用例 / lib 166 文件 45,014 行 / test 117 文件 28,329 行）：

- issues +27，全是新文件各一条 `prefer_interpolation_to_compose_strings`
  与 `deprecated_member_use`，0 error 0 warning 的基线没动；
- 用例 +23：域层口径 13 + 页头 5 + 面板 2 + 页面联调 3；
- 规模：`lib` **170 文件 45,797 行**，`test` **120 文件 28,857 行**。

新增测试文件三个：

- `test/features/analytics/analytics_span_test.dart`（13 例）：口径枚举 2 + 月份/年份钳制 4 +
  `yearlyMonths` 3（今年只排到当月、跨年不进格、转账不计与收支分列）+ `compareYears` 2
  （前后年各自汇总、去年为 0 时比率是 null）+ 年口径排行 2（整年窗口分组、月与年在同一批数据上结果不同）。
- `test/features/analytics/period_header_test.dart`（5 例）：两种口径的标签文案、点胶囊只回调口径、
  标签与末尾箭头都走 `onPick`、`prevEnabled/nextEnabled=false` 时点箭头零回调、`showReset` 开关。
- `test/features/analytics/period_picker_sheet_test.dart`（2 例）：月份面板翻年 + 选月返回值、
  年份面板不含明年 + 「今年」标记 + 选年返回值。

`analytics_screen_test.dart` 追加 3 例（共 15 例）：切年口径后页头只写年且趋势标题换成
「YYYY 年每个月」、在当月点「下一月」是死路、切年后构成卡只剩月 / 年两档。

## 七、改了哪几张图

仍然是 74 张，编号不动，重拍：

| 编号 | 文件 | 变化 | 要盯什么 |
| --- | --- | --- | --- |
| 06 | `06-analytics.png` | 页头多出「月 / 年」胶囊与末尾箭头 | 一行放得下：胶囊 + `‹ 2026 年 12 月 ›` + 箭头，390 宽下不能被挤成两行；当前是本月时**不该**出现「回到现在」 |
| 69 | `69-analytics-breakdown.png` | 构成卡从四档变两档 | 尺度条只剩「月 / 年」且与页头同步；四瓣颜色分得开；图例金额带 ￥ 且尾有箭头 |

## 八、七个坑

1. **`showModalBottomSheet` 默认只有 9/16 屏高。** 12 格网格直接放进去，
   测试视口 600 高时溢 178px，随后报一条看着无关的
   `Looking up a deactivated widget's ancestor is unsafe`。
   修法是 `isScrollControlled: true` + 外层 `Flexible` + 让 `GridView` 自己滚。
2. **`DateTime` 不能当 `const` 基类。** 测试里想写
   `class _FixedMonth extends DateTime` 固定一个月份，编译不过（`DateTime` 构造器不是 `const`）。
   改成普通参数 `DateTime? month` + `month ?? DateTime(2026, 12)`。
3. **口径切换要把锚点收一次。** 年口径只读 `year`，`month` 字段被留着不动；
   从 2024 年切回月口径时，锚点若仍是 12 月就成了未来月。
   `select()` 里补 `clampToNow()` 一行就够，但漏了会显示一片 0。
4. **排行也要跟着换窗口。** 页头写「2026 年」、下面只排 12 月的支出，
   是这一轮最容易漏的错 —— 四个维度全部传 `year:`，测试里用同批数据比
   「月口径 1000 vs 年口径 3000」钉住。
5. **年的趋势不能拿月的回推。** `monthlyTrend(months: 6)` 是「最近 6 个月」，
   年口径要的是 1–12 月且今年只排到当月，写成两个函数比塞开关安全。
6. **两个开关控制同一件事一定会打架。** 页头选口径、卡里选尺度，两者能互相矛盾
   （卡选「周」而页面是年）。删掉 `AnalyticsBreakdownScaleNotifier` 改成派生，
   比加一句「记得同步」可靠。
7. **删旧实现要连测试一起看。** 第一版另写了 `period_picker.dart`（479 行，自带
   `PeriodPicker` / `_ModePill` / `_ArrowButton`），和新的 `period_header.dart` 功能重叠；
   留着会让后来的人不知道该改哪个。落盘前整份删掉。

## 九、还剩什么

- **口径不进持久化。** 现在每次进复盘页都是「当月 / 月口径」。
  如果用户习惯看年，每次都要点一下。要不要记住上一次的口径，是产品决定，不是技术债。
- **「回到现在」只在翻走后出现。** 从 2024 年 3 月一路点回 2026 年 12 月之后它才消失，
  中间那几次点击仍然要多点几下 —— 面板里点今年再点 12 月是更快的路，但它不明显。
- **年口径下的「这个月每天」永久缺席。** 年视图没有日粒度入口，
  想看某个月哪天花得多，得先切回月口径。这是刻意的取舍，不是漏做。
- **首页的构成卡仍然是周 / 月两档。** 它与复盘页共用 `BreakdownCard`，
  但首页没有 `AnalyticsSpan` 这层概念 —— 两边尺度不一致是有意的（首页是速览，复盘是回顾）。
