# UI 打磨报告 V15 —— 照 openGym 做结构级重做

> 版本 0.2.3+17 ｜ lib 157 文件 42,759 行 ｜ test 111 文件 1,137 用例 ｜ 71 张截图

## 一、为什么又做一轮

V13 / V14 两轮都在动 token：圆角从 24 收到 14、深色阶换成中性灰、间距收敛成 8 的倍数、字号补了 tabularFigures。用户看完只回了一句：

> 「你再对照一下，能不能好好学习人家的界面和ui设计啊，我根本看不出来有多大变化，并且我们的好简陋」

这句话是对的。把我们的 `app_theme.dart` 和 openGym 的 `index.css` 摆在一起比，圆角完全一致（8 / 12 / 14 / 22），深色阶完全一致（#0e0e10 / #1c1c1e / #2c2c2e / #3a3a3c）。**问题从来不在 token，在结构。**

V14 结束时我们的一屏是：AppBar（22 号标题）→ 一张灰卡片 → 一串灰行 → 右下角一个雾蓝 FAB。openGym 的一屏是：34 号极粗大标题 + 13 号灰副标题 → 每张卡自带主题色 → 底部一条悬浮胶囊，中间凸起一个 62 的橙色圆按钮。

同一个屏幕，前者像「一个功能列表」，后者像「一个 App」。

## 二、这一轮做了什么（六件事）

### 1. 强调色从雾蓝换成亮橙

| | 旧 | 新 |
|---|---|---|
| 深色 primary | `#A8C7FA` 雾蓝 | `#FF9F0A` 亮橙 |
| 深色 onPrimary | `#0B1220` 深蓝黑 | `#000000` **纯黑** |
| 浅色 primary | `#2F6BFF` 亮蓝 | `#B25E00` 压暗橙 |
| 按下态 | `#86AEE4` / `#1F55D6` | `#E08A00` / `#8A4800` |
| 副色 | `#C6B7F5` 淡紫 | `#8E8CF0` 靛 |

**为什么是橙不是绿**：openGym 用 `#30d158` 绿做强调色，因为健身 App 里绿没有别的语义。在我们这里绿是**收入**（`#34C77B`），强调色一旦也是绿，「记一笔」按钮和「+1200 收入」就分不开了。橙与支出的红 `#FF453A` 在色相（30° vs 5°）与明度上都拉开，不会被误读成警告。

**为什么字是纯黑不是白**：白字压在 `#FF9F0A` 上只有 2.1:1，黑字有 9.4:1。这是 openGym `--on-acc:#000000` 那一行在做的事 —— 高饱和亮色块上必须用黑字，这是它「一眼可点」的一半原因。

**浅色为什么压暗**：`#FF9F0A` 压在 `#F6F7FA` 上只有 1.6:1，按钮会糊进页面。压到 `#B25E00` 才够 4.5:1，此时字改回纯白。

改动半径：`scheme.primary` 分布在 37 个文件 118 处，全部走 scheme，一行页面代码都没改。

### 2. 加了底部悬浮胶囊 tab bar

新文件 `lib/app/home_shell.dart`（8.8 KB）：

- `IndexedStack` 装四个常驻页（首页 / 流水 / 复盘 / 设置），切 tab 保留各自的滚动位置、筛选条件、月份选择。
- 胶囊本体：`ClipRRect(radiusPill)` + `BackdropFilter(blur 12)` + 深色 `#1C1C1E` α0.86 / 浅色白 α0.92，0.5 描边。左右各留 16，底部留 `14 + 安全区`。
- 四个 tab 等宽，中间空出一格 62 给凸起按钮。选中态是 `scheme.primary` + w700，未选是 `onSurfaceVariant` + w500 —— 颜色之外还有字重，灰度屏也分得清。
- 中央按钮 `home-tab-add`：62 的实心圆，浮在胶囊上方 18（`Positioned(top: -18)`），外圈 4 的页面底色描边把它和胶囊切开。按下缩到 0.94、压暗一档。

**为什么不用 `Scaffold.bottomNavigationBar`**：要的是「浮在内容之上、左右留白、圆角 999」的胶囊，而 bottomNavigationBar 是一条通到底的实心带。用 Stack + Positioned 才能让它真的浮起来，底下滚过去的内容从两侧缝隙里透出来。

### 3. 页头从 AppBar 换成 34 号大标题

新文件 `lib/shared/widgets/page_header.dart`：`PageHeader` + `HeaderIconButton` + `HeaderBackButton`。

- 标题 34 号 / w800 / letterSpacing −0.6，`FittedBox(scaleDown)` 兜窄屏。
- 副标题 13 号 / w500 / `onSurfaceVariant`，一行，溢出省略。
- 右侧动作是 36 的圆形图标按钮（`surfaceContainerHigh` 圆底 + 18 图标）—— AppBar 里那种裸图标在 34 号标题旁边太轻，托一层圆底才压得住。

四个页面各自的副标题（都不是标题的同义重复）：

| 页面 | 副标题 |
|---|---|
| 首页 | `12 月 3 日 · 星期四`（时间锚点，因为下面那张卡说的是「本月」） |
| 流水 | `6 笔 · 支出 3043.50 · 收入 8200.00` |
| 复盘 | `钱花在哪了，和上个月比` |
| 设置 | `外观、数据、备份都在这里` |

### 4. 数字层级从两级跳到三级

概览卡原来的主数字 28 / 分项 14，标签 11 —— 14 和 11 只差 3，读者分不清哪个是值哪个是名。

| 层级 | 旧 | 新 |
|---|---|---|
| 页标题 | 22（AppBar） | **34** w800 |
| 卡片主数字 | 28 w700 | **32** w800，字距 −1.2 |
| 卡片分项 | 14 w600 | **20** w700，字距 −0.4 |
| 卡片标题 | — | **17** w700（新增常量） |
| 标签 | 11 | **12** w500，字距 +0.2 |

三级之间每级至少差 8，一眼分得清「这是页名」「这是卡名」「这是值」「这是值的名字」。

### 5. 分段控件改成整宽胶囊 + 中性实底

M3 默认把选中段涂成 `secondaryContainer`（我们是紫 `#2E2A5E`）—— 一屏三段里有一段是紫的，和橙强调色打架。照 openGym 改成：选中段 `#3A3A3C` 实底 + 白字，未选段透明 + 灰字。

主题里新加 `segmentedButtonTheme`，一处改动同时覆盖复盘页三段与设置页两个三段控件。

**踩坑**：第一版把 `textStyle` 写成了裸 `TextStyle(fontSize: 13)`，`fontFamily` 是 null，引擎退回平台默认字体 —— 测试环境没有中文字形，三段文字全变成「口口」。改成从 `themed.textTheme.labelLarge` 派生才带上 family。

### 6. 四页改成「壳内嵌 / 壳外独立」双形态

每个 tab 页加 `final bool embedded`：

- `embedded: true`：不要 AppBar、不要自己的 FAB，页头交给 `PageHeader`。
- `embedded: false`（默认）：保持原来的 AppBar + FAB，页面自己就是完整的 —— 测试、深链、从别处 push 进来时走这条路。

这条设计保住了 5 个测试文件的全部锚点（`dashboard-avatar` / `dashboard-search` / `dashboard-add` / `find.text('记账')` / `txlist-filter`），一个断言都没改。

## 三、验证

```
dart format lib test tools   →  Formatted 269 files
flutter analyze lib          →  0 error 0 warning（332 info，全是既有代码的 lint）
flutter test                 →  00:27 +1137: All tests passed!
bash tools/shots.sh          →  71 张
```

新拍 5 张：

| 编号 | 文件 | 看什么 |
|---|---|---|
| 63 | `63-home-shell.png` | 深色主壳：34 号页头、胶囊浮起、中央橙圆凸出、只有首页亮 |
| 64 | `64-home-shell-list.png` | 切到流水 tab：页头换「流水明细」+ 笔数合计，胶囊高亮跟过去 |
| 65 | `65-home-shell-analytics.png` | 切到复盘 tab：页头 + 整宽分段（选中灰实底）+ 趋势图 |
| 66 | `66-home-shell-settings.png` | 切到设置 tab：无 AppBar，34 号页头压在最上 |
| 67 | `67-home-shell-light.png` | 浅色主壳：白胶囊 + 压暗橙按钮 + 白字 |

## 四、改了哪些测试

四处颜色断言（都是「钉住具体色值」那种，属于预期内的连带修改）：

- `test/app/app_theme_scale_test.dart`：浅色 primary `#2F6BFF` → `#B25E00`，用例名同步改。
- `test/shared/utils/category_tint_test.dart`：`brandViolet` → `brandSecondary`。
- `test/features/dashboard/transaction_tile_tint_test.dart`：同上。
- `test/release_integrity_test.dart`：品牌色断言从「蓝紫区间 200~260°」改成「橙区间 25~45°」。

没有改任何行为断言。

## 五、这一轮踩的坑

1. **`tools.write` 的模板字符串**：整段 Dart 代码用反引号包可以；用单引号数组 join 会在含 `'` 的行上炸（`Expected ',', got 'ident'`）。
2. **`embedded` 在 State 里要写 `widget.embedded`**：`ConsumerState` 不自动代理字段，写成裸 `embedded` 直接 `undefined_identifier`。
3. **按行替换 body 会多一个括号**：用 readFile/writeFile 切片替换 100 行 body 时，原来的 `);` 与新的 `),` 会叠一层，analyze 报 `Expected ';'` 加一串 `Unexpected text`。
4. **分段控件字体**：见上，裸 TextStyle 没有 family，中文全成方块。
5. **重复的合计**：流水页页头副标题已经写了「N 笔 · 支出 X」，`_MonthBar` 又写一遍，截图上是两行一模一样的数字。加了 `showTotals` 开关，嵌壳时关掉。
6. **胶囊挡住最后一行**：嵌壳页的 ListView 底部 padding 要加 96 + 安全区，否则滚到底会被胶囊压住（设置页、复盘页各一处）。

## 六、还没做的

- 概览卡还是一张统一灰卡。openGym 的每张卡有自己的主题色 / 渐变 / 插画（圣诞卡是绿渐变 + 树 emoji，挑战卡是橙图标 + 三条进度条）。这一步要动卡片体系，不是换色能解决的。
- 数字旁边还缺 openGym 那种拟人化比喻（`About 2× a blue whale.`）。
- 首页缺「本周 / 本月横条卡」（openGym 那排七个星期字母 + 绿点）。
- 二级页（记一笔、账户、项目、年度回顾）仍是 AppBar，页头风格还没统一。
