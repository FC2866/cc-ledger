# UI 打磨报告 V18：把三张重复的卡换成一张说得清结构的图

> 版本基线 `0.2.6+23` · 2026-12 · 覆盖范围：首页概览区、复盘页总览段

## 一、这次为什么改

用户的原话是：「主页有问题，本周、这个月、和连续记账，其实是同一种功能，高度重复了，
仅保留一个连续记账即可，主页增加一个扇形可视化视图，可切换周或者月来展示支出和收入类型，
在复盘中设置一个更详细的扇形可视化视图，日周月年都有的那种」。

这句话里有两个判断，都成立：

1. **那三张卡确实是同一件事的三种画法。** 本周横条画的是「这一周记了几天」，
   月热条画的是「这个月记了几天」，连续记账画的是「到今天连着记了几天」——
   三个都在回答「我最近有没有在记」，只是时间窗不同。三张卡加起来占掉大半个首屏，
   把真正该在第一屏的「这个月花在哪」挤到下面去了。
2. **概览卡只给了两个总额，没给结构。** 支出 3824.50 这个数字，看完不知道该动哪里；
   而「餐饮占了 61%」是能直接变成行动的。

所以这一轮做的不是加卡，是**换问题**：把「我还在记吗」收成一张（连续记账，
它是唯一一个「今天不做就会掉」的指标），空出来的位置放「钱花在哪」。

## 二、首页：一张能切周 / 月的构成卡

`lib/features/analytics/presentation/widgets/breakdown_card.dart` 是首页与复盘页共用的同一张卡。
首页给它两档尺度（周 / 月）、`keyPrefix: 'home-breakdown'`、`margin: fromLTRB(16,0,16,12)`；
复盘页给它四档（日 / 周 / 月 / 年）、`margin: EdgeInsets.zero`、`donutSize: 140`。

卡的结构从上到下四层：

- **标题 + 窗口标签**：标题随收支切换（`钱花在哪` / `钱从哪来`），窗口标签写明是哪一段
  （`2026 年 12 月` / `11 月 30 日 – 12 月 6 日`）。这一行是必须的：一张只写着「支出构成」
  的环，读者会默认它是一整月，实际可能是这一周。
- **右上收支切换**：自绘等宽胶囊，不用 `SegmentedButton` —— 后者内边距随文字长度变化，
  两档宽度不等，切档时整排会横跳。
- **尺度条**：同样自绘胶囊。首页只给 `周` / `月`，复盘页给 `日 / 周 / 月 / 年`。
  首页不给四档，是因为这张卡不能比它上面的概览卡还高。
- **环 + 图例**：`DonutChart`（手写，`lib/shared/widgets/donut_chart.dart`）在左，
  图例在右，`LayoutBuilder` 在 `maxWidth < 300` 时改成上下排。图例每行是
  「色点 + 名称 + 占比 + 金额」，点一行选中该瓣，再点取消。

### 环本身

`DonutChart` 是手写的 `CustomPainter`，不是引第三方库，理由有三条：

1. 选中态要能单独加粗一瓣、其余压暗到 α0.32 —— 现成库大多只支持 hover 高亮。
2. 环心要放三行文字（合计 / 金额 / 笔数），选中时换成该类的名称与占比。
3. 入场动画按 `AppTheme.motionChart`（420ms）扫开，`didUpdateWidget` 在瓣数或总额变化时重放。

扇区之间留 `0.028` 弧度的缝，且缝宽不超过该瓣的 40%（`min(gapRadians, sweep * 0.4)`）——
小瓣如果按固定缝宽切，会被缝吃掉一半，看起来像没画。

## 三、复盘页：同一张卡，四档尺度

放在「总览」段，位置是**趋势图之后、对比卡之前**：

- 趋势回答「这半年在往哪走」，
- 构成回答「这个月具体花在哪」，
- 对比回答「比上个月好在哪」。

从「走向」到「结构」再到「变化」，逐级收窄，读者的注意力不用来回跳。

不放「明细」段：那一段的尺度是月（本月每天 / 逐月对比），塞进日与年两个口径会打架。

四档的锚点由 `breakdownAnchorFor` 决定：日与周在当前月时锚在今天，翻到历史月时锚在月末 ——
历史月的月初常常是空的，锚在 1 号点开就是一片空环。月与年直接取所选月份。

## 四、域层：分组与截断都是纯函数

`lib/features/analytics/domain/category_breakdown.dart` 不依赖 Flutter，只有四条规则值得记住：

1. **窗口左闭右开。** `breakdownWindowEnd` 返回的是下一段的起点，不是「最后一毫秒」。
   月末 23:59:59.999 那笔账不会因为取整被丢到上个月。
2. **周从周一起。** `DateTime.weekday` 里周一 = 1，直接 `d - (weekday - 1)` 就是本周一；
   按周日开头算的话，周日那天的账会滑到下一周。
3. **转账不进构成。** 钱从左口袋到右口袋，不是花掉了。转账仍然计入 `count` 之外的统计口径，
   但不进任何一瓣。
4. **超过 6 类合并成「其他 N 类」。** 7 个以上的扇区颜色开始难分辨，图例也要滚。
   合并后 `share` 之和仍然严格等于 1（有测试钉住），否则环与图例的读数会对不上。

同额时按 `key` 升序排 —— 不按的话，两次打开同一个月的配色顺序会不一样。

## 五、验证

```
dart format lib test tools   →  284 files (0 changed)
flutter analyze lib test tools →  482 issues, 0 error, 0 warning
flutter test                 →  00:31 +1187: All tests passed!
bash tools/shots.sh          →  74 张 PNG
```

相比 V17（454 issues / 1164 用例），这一轮 +28 条 info（新文件各一条 `deprecated_member_use`），
用例 +23（域层 12 + 构成卡 3 + 下钻条件 6 + 图例箭头 2）。

新增测试：

- `test/features/analytics/category_breakdown_test.dart`（12 例）：窗口换算 4 例 + 分组 8 例。
- `test/features/analytics/breakdown_card_test.dart`（5 例）：有数据 / 空数据 / 加载中 / 给下钻回调时画箭头 / 不给时不画。
- `test/features/analytics/breakdown_navigation_test.dart`（6 例）：下钻条件的三种 null（未分类 / 其他 N 类 / 空窗口）+ 窗口闭区间 + 收入口径。
- `test/features/dashboard/dashboard_rhythm_cards_test.dart` 重写：删掉两卡的 5 个用例，
  新增「首页构成卡」4 例 + 「构成窗口」1 例。

## 六、改了哪几张图

| 编号 | 文件 | 变化 | 要盯什么 |
| --- | --- | --- | --- |
| 68 | `68-dashboard-breakdown.png` | 新增（原本周横条） | 环带与图例金额是否同一份数；周/月两档胶囊是否等宽；环心「合计 + 笔数」有没有被扇区压住 |
| 69 | `69-analytics-breakdown.png` | 新增（原月热条） | 四档尺度条是否一行放得下；与首页那张是否看得出是同一个组件 |
| 70 | `70-dashboard-streak.png` | 位置变了（上移） | 连续记账现在是概览卡下方第一张，34 号大数字与五个里程碑方块照旧 |

## 七、七个坑

1. **`fold<int>` 赋给 `double`** 报 `invalid_assignment`。环的总额必须 `fold<double>(0, (double sum, DonutSlice s) => sum + s.value)`。
2. **`tools.remove` 不在 SDK 里**，`ops_load_sdk(['remove'])` 报 `nextTurn: true` 但本轮用不了 —— 删文件走 shell。
3. **`CategoryModel` 的 `create` 工厂** 用命名参数（`name` / `type` / `icon` / `sortOrder`），不是 `createFromCents` 那种；
   构造器本身是 `const CategoryModel({required id, required name, required type, icon, sortOrder = 0, isArchived = false})`。
4. **测试里给 `onScaleChange: null`** 编译不过（参数是非空函数类型）；写 `(BreakdownScale _) {}` 又因为外层 `const` 报 `Not a constant expression` —— 去掉 `const`。
5. **页面变长后 `switchTo` 会失败**：构成卡插进去之后复盘页超出 600px 测试视口，分段控件被 ListView 回收，`tap` 报 `Found 0 widgets`。
   修法是先循环 `drag(body, Offset(0, 300))` 把控件拖回视口再点。
6. **加载态不能落进空态那句话**：`data == null && loading` 时如果直接走到 `isEmpty` 分支，会先显示「这段时间还没有支出」，
   然后数据到了再跳成环 —— 那句话是结论，不是占位。所以单独给一块同高的 `正在算…`。
7. **下钻条件不能只带分类**。只带 `categoryIds` 跳过去会变成「全时段餐饮」—— 用户在图上看到 ￥128，
   跳过去看见 ￥9,800，第一反应是数字错了。窗口要按左闭右开换算成闭区间：`end` 是下一段的起点，
   减 1 毫秒才是这个窗口的最后一笔（`TransactionFilter.endDate` 是闭区间）。

## 八、还没做的

- **构成卡的下钻只做了「图例行尾箭头」这一条路。** 点环上的一瓣仍然只是高亮，
  不会跳走 —— 环是圆形的，点偏一点就误触，把导航挂在环上会让人不敢点。
  箭头走 `lib/features/analytics/presentation/breakdown_navigation.dart` 的
  `breakdownFilterOf`，带窗口 + 类型 + 分类三件条件；「未分类」与「其他 N 类」
  没有箭头，因为它们分别表达不了「不属于任何分类」与「这几类的并集」。
- **没有「环比」的扇区对比。** openGym 那种「这一类比上月多了 30%」的提示，现在只在下面的对比卡里有总额口径。
- **环的颜色来自 `CategoryTint` 的散列色相，不是设计指定色板。** 这一轮只做了「同图内不相撞」
  （`_paletteOf` 按 26 度最小间隔挪色相，最多试 24 次），色盲友好与跨图配色一致性都还没有。
  真要做，得把分类色从「按图标键算」改成「用户可指定的分类色板」，那是数据模型层面的改动。
