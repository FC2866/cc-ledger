# UI 精修报告 V8 · 预算体系批

> 基线：`0.2.2+12`。本批在 V7 之上（853 用例 / 44 张截图）新增月度预算与分类预算，
> 数据库从 v5 升到 v6，新增两张表。交付后基线：**912 用例 / 83 个测试文件 / 319 条 info（0 error 0 warning）/ 47 张 golden 截图**。

---

## 一、总览

| # | 改动 | 类型 | 主要文件 | 净增行 |
| --- | --- | --- | --- | --- |
| 1 | `kDatabaseVersion` 5 → 6 | 迁移 | `lib/core/database/ddl.dart:70` | +18 |
| 2 | 新表 `budget_months`（每月一行） | 迁移 | `lib/core/database/ddl.dart:173` | +8 |
| 3 | 新表 `category_budgets`（月 × 分类唯一） | 迁移 | `lib/core/database/ddl.dart:189` | +12 |
| 4 | 新索引 `idx_category_budgets_category` | 迁移 | `lib/core/database/ddl.dart:332` | +3 |
| 5 | `v6TableStatements` / `v6IndexStatements` / `migrationStatements[6]` | 迁移 | `lib/core/database/ddl.dart:321/332/379` | +14 |
| 6 | 金额列 INTEGER 断言补两张表 | 迁移 | `lib/core/database/ddl.dart:387` | +2 |
| 7 | `Money.tryParseCents` 纯整数解析 | 纯函数 | `lib/core/money.dart:39` | +32 |
| 8 | `BudgetMonthModel` / `CategoryBudgetModel` | 数据 | `lib/features/budget/data/models/budget_models.dart`（新，148 行） | +148 |
| 9 | `BudgetDao`（月额度 / 分类预算 / 已花口径） | 数据 | `lib/features/budget/data/budget_dao.dart`（新，233 行） | +233 |
| 10 | `BudgetHealth` / `BudgetSnapshot` | 纯函数 | `lib/features/budget/domain/budget_status.dart`（新，104 行） | +104 |
| 11 | `budgetSnapshotProvider` / `budgetConfiguredProvider` | 状态 | `lib/features/budget/presentation/providers/budget_providers.dart`（新，75 行） | +75 |
| 12 | `budgetDaoProvider` | 状态 | `lib/app/providers.dart` | +4 |
| 13 | 预算设置页（总额度 + 分类预算 + 两个弹层） | UI | `lib/features/budget/presentation/budget_settings_screen.dart`（新，685 行） | +685 |
| 14 | `BudgetRing` / `CategoryBudgetBars` | UI | `lib/features/budget/presentation/widgets/budget_ring.dart`（新，287 行） | +287 |
| 15 | 首页摘要卡接入预算环 | UI | `lib/features/dashboard/presentation/widgets/summary_card.dart` | +5 |
| 16 | 账本设置新增「计划」组 + 预算入口 | UI | `lib/features/settings/presentation/ledger_settings_screen.dart` | +12 |
| 17 | 建表测试 9 张 → 11 张 | 测试 | `test/core/database/app_database_test.dart` | +3 |
| 18 | 发布完整性测试钉住 v6 | 测试 | `test/release_integrity_test.dart` | +10 |
| 19 | 六份新测试文件 + 账本设置测试补 2 例 | 测试 | 见第四节 | +59 例 |
| 20 | 三张截图 + 预算种子 | 截图 | `tools/ui_shots/capture_test.dart` | +48 |

净增：`lib` 126 → **132 文件 / 32,582 → 34,261 行**（+1,679）；`test` 77 → **83 文件 / 21,304 → 22,271 行**（+967）；用例 853 → **912**（+59）。

---

## 二、v5 → v6 Schema

### 2.1 为什么是两张表，不是一张 `budgets`

竞品方案里原本写的是单表 `budgets(id, scope, category_id, amount_cents, period)`，落地时改成两张。原因是 `scope='total'` 时 `category_id` 必须为 NULL，而 SQLite 的 `UNIQUE(scope, category_id)` 在 NULL 上不生效 —— 同一份「月度总额度」能插进去无数行，谁是对的？改成两张表之后：

- `budget_months` 以 `month` 为主键，**一个月一行，天然唯一**，改额度就是 `ConflictAlgorithm.replace`；
- `category_budgets` 有真实的 `UNIQUE(month, category_id)`，分类必须存在（外键指向 `categories`），不可能出现「没有分类的分类预算」。

### 2.2 `budget_months`

```sql
CREATE TABLE budget_months (
  month TEXT PRIMARY KEY,          -- 'YYYY-MM'，例如 '2026-11'
  limit_cents INTEGER NOT NULL DEFAULT 0,  -- 分。0 等于没设
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
)
```

**每个月一行，不是一条滚动规则。** 这样「上个月的预算」不会因为改了这个月而变，历史可回看；代价是换月要写一行，但换月本来就得写。

### 2.3 `category_budgets`

```sql
CREATE TABLE category_budgets (
  id TEXT PRIMARY KEY,
  month TEXT NOT NULL,
  category_id TEXT NOT NULL REFERENCES categories(id),
  limit_cents INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  UNIQUE(month, category_id)
)
CREATE INDEX idx_category_budgets_category ON category_budgets(category_id)
```

只给 `category_id` 建索引：`(month, category_id)` 的唯一索引前缀已经覆盖「查某月全部分类预算」这个高频查询，再给 `month` 建一条是冗余。

### 2.4 两张表都**不存已用金额**

`spent` 永远现算。理由：已用金额是流水的派生值，存下来就必须在每一次记账、改账、删账、批量冲正、快照回滚时同步更新 —— 这是五个入口，漏一个就长期错账，而且用户没有任何办法发现。现算一次 `SUM(amount)` 有 `type` + `date` 条件，走的是 `transactions` 上已有的索引，1000 条流水量级下没有可感知的延迟。

### 2.5 迁移与幂等

`migrationStatements[6] = [...v6TableStatements, ...v6IndexStatements]`，由 `AppDatabase._onUpgrade` 逐版本循环执行，缺脚本直接抛 `StateError`。幂等性由 `test/core/database/migration_v6_test.dart` 的第四条用例覆盖：把两条 `CREATE` 语句改写成 `IF NOT EXISTS` 再跑一遍，表数不翻倍、不报错。

---

## 三、逐项

### 3.1 金额解析：`Money.tryParseCents`

预算输入框要接受 `3000`、`3000.00`、`¥ 3,000`、`3000.5` 四种写法，全都要落到整数分。写 `double.parse` 再 `* 100` 会得到 `123455.99999999999` —— 这不是理论问题，用户输 `1234.56` 就可能差一分。所以逐字符解析：

- 先去掉 `¥`、`￥`、逗号、空格，处理前导 `-`；
- 按 `.` 最多切两段，多于两段返回 null；
- 元段 `int.tryParse`，分段落 `padRight(2, '0')` 后取前两位；
- `yuan * 100 + fen`，全程整数。

超过两位小数、空串、纯非数字一律返回 null，由调用方决定「按钮置灰」还是「提示格式不对」——目前是前者。

### 3.2 健康度：`BudgetHealth.of`

三档 + 未设，判断只用整数乘法：

```dart
if (limitCents <= 0) return BudgetHealth.unset;
if (spentCents > limitCents) return BudgetHealth.over;
if (spentCents * 100 >= limitCents * 80) return BudgetHealth.warning;
return BudgetHealth.healthy;
```

写成 `spent / limit >= 0.8` 会引入浮点误差：`8000 / 10000` 是 `0.8`，但 `3 / 5` 是 `0.6` 而 `4 / 5` 是 `0.7999999999999999` —— 恰好卡在边界上就会显示成「健康」。乘 100 之后全是整数，边界是确定的。

`progressOf` 同样只在最后一步转 double，且 `(raw * 10000).round() / 10000` 截到四位小数，避免环画到 99.99999% 时百分比文字显示 100% 而进度条差一丝。

### 3.3 `BudgetDao.spentCents` 的口径

```sql
SELECT SUM(amount) AS s FROM transactions
 WHERE type = 'expense' AND <scope 条件> AND date >= ? AND date < ?
```

四条口径决策：

1. **只算 `expense`。** 收入和转账不进预算 —— 收入不是花掉的钱，转账是两个自己的口袋之间搬钱。
2. **区间左闭右开。** `date >= 月初 AND date < 次月初`。写成 `<= 月末` 就必须处理「月末是 30 还是 31 还是 29」，而左闭右开只要算次月 1 号，12 月跨年也自然成立。
3. **视角跟着首页走。** `personal` 加 `AND project_id IS NULL`，`project` 加 `AND project_id = ?`，`all` 不加。个人视角下副业的支出不算进个人预算，否则「这个月还剩多少」永远是负的。
4. **`project` 模式但没选项目直接抛 `ArgumentError`。** 静默返回 0 会让用户以为预算花完了。

`spentByCategory` 在同样的 where 上多一条 `category_id IS NOT NULL` 再 `GROUP BY category_id`。没挂分类的支出不进分类预算 —— 它确实不知道该算到哪一类头上。

### 3.4 预算设置页

结构自上而下：月份行（跟着首页翻月）→ 月度总预算 → 分类预算列表 → 加一个 → 底部口径说明。

几个具体选择：

- **总预算和分类预算互不约束。** 分类上限之和可以超过总预算。硬拦会让用户没法「先把总额度定了，再慢慢拆」，而拆多了这件事本身有信息量：超支的那几类会自己变红。
- **金额弹层用 `Money.tryParseCents` 校验，解析不出来按钮就是灰的。** 不做「输入时实时格式化」，光标会跳。
- **写 0 或留空等于撤掉。** 不额外做「清除」按钮，少一个要解释的控件。
- **分类选择器只列支出分类，且剔掉已经有预算的。** 全占满时给一句 SnackBar「所有支出分类都已经有预算了」。
- **长按分类预算行 = 撤掉这条。** 没有常驻的删除按钮：撤掉是低频操作，而每一行右侧都要摆一个垃圾桶会让整页看起来像待办清单。

### 3.5 首页预算环

挂在摘要卡的收支行**下面**，不是上面。上面那条 hairline 分的是「存量（资产结余）vs 流量（本月收支）」，预算属于流量的一部分，塞进上半区会让分层失效。

环 52×52、线宽 6，中间是百分比。右侧两行：上行「本月预算 / 本月超支」，下行剩余额度。三态只改颜色不改形状：

| 健康度 | 颜色 | 文案 |
| --- | --- | --- |
| `healthy` | `scheme.primary` | 本月预算 / 剩 X |
| `warning` | `0xFFE0A030` | 本月预算 / 剩 X |
| `over` | `scheme.error` | **本月超支** / +X |
| `unset` | — | 退化成一个「设个预算」胶囊，不占环形位置 |

没设预算时**不画一个空环**。空环等于「0%」，而 0% 会被读成「一分钱没花」，与「还没设」是两件事。

动效走 `TweenAnimationBuilder` + `AppTheme.motionBase`（200ms）+ `motionCurve`，只补间 progress 一个值，`shouldRepaint` 比较 progress / tone / track 三个字段。`MediaQuery.disableAnimations` 由 `AppTheme` 的既有降级逻辑统一处理，本组件不另写分支。

### 3.6 账本设置新增「计划」组

四个组的顺序变成：结构 → 计划 → 周期 → 整理。预算排在「周期」之前，因为它是更上层的东西：先定这个月花多少，再谈固定支出。

---

## 四、测试增量

| 文件 | 用例 | 覆盖 |
| --- | --- | --- |
| `test/core/database/migration_v6_test.dart`（新） | 6 | 临时文件造 v5 库 → 以 v6 打开：两表存在、11 张表、金额列 INTEGER、老数据不丢、索引一条、重复建表幂等、close 再 open 版本不变、迁移后能直接写预算 |
| `test/features/budget/budget_dao_test.dart`（新） | 16 | 月额度幂等保留 `created_at` / 负数抛错 / 0 等于没设 / 分类预算 upsert 复用 id / 跨月隔离 / 删除范围 / `spentCents` 三种视角口径 / 月末边界 / `spentByCategory` 只回挂分类的支出 |
| `test/core/money_tryparse_test.dart`（新） | 13 | 整数元 / 一两位小数 / `¥`、`￥`、逗号、空格 / `.5` / 负数 / 空串与纯符号 / 三位小数 / 两个小数点 / 科学计数法 / 大额不丢精度 / 与 `formatCents` 回环 |
| `test/features/budget/budget_status_test.dart`（新） | 13 | 三档边界（7999/8000/10000/10001）/ 整数比较不吃浮点 / `progressOf` 封顶与夹零 / `remainingCents` 带符号 / `healthOfCategory` 各算各的 |
| `test/features/budget/budget_ring_test.dart`（新） | 4 | 未设 → 胶囊不画环 / 20% / 85% / 超支 100% 封顶 + 前缀 `+` |
| `test/features/budget/budget_settings_screen_test.dart`（新） | 5 | 空态文案 / 已花与剩余 / 超支 / 分类按上限倒序 + 两行文案 / 金额弹层的三档按钮可用性 |
| `test/features/settings/ledger_settings_screen_test.dart`（改） | 6 → 8 | 新增「计划」组存在且排在周期之前、点预算进得去 |
| `test/core/database/app_database_test.dart`（改） | 1 | 建表数 9 → 11，`containsAll` 补两张预算表 |
| `test/release_integrity_test.dart`（改） | 3 | `kDatabaseVersion == 6`、`migrationStatements.keys == {2,3,4,5,6}`、v6 脚本含两张表与索引、表清单 9 → 11 |

**合计 +59 例，从 853 到 912。** 既有 853 例一条没改断言（`app_database_test` 与 `release_integrity_test` 的两处数字是硬编码基线，属于必须跟着 schema 走的断言，已同步）。

---

## 五、四件套

```
$ dart format --set-exit-if-changed lib test tools
Formatted 216 files (0 changed) in 0.64 seconds.

$ flutter analyze lib test tools
319 issues found. (ran in 3.6s)     # 0 error, 0 warning

$ flutter test
00:32 +912: All tests passed!

$ bash tools/shots.sh
== PNG 张数: 47
```

319 条 info 构成：190 `prefer_interpolation_to_compose_strings` / 125 `deprecated_member_use` / 2 `unnecessary_import` / 2 `depend_on_referenced_packages`。比 V7 多 4 条，全部是新文件里的 `package:flutter/material.dart` 导入（`deprecated_member_use`），与全项目口径一致。

---

## 六、截图验证

新增三张（44 → 47）：

| 编号 | 内容 | 看图看什么 |
| --- | --- | --- |
| 41 | 首页摘要卡底部预算环 | 环与上面两个数字的字号档位、右侧两行的基线对齐、卡片底部余量 |
| 42 | 预算设置页（深色） | 总额度那一行的主次（¥ 4000.00 大、已花小）、两行分类预算的「剩 / 超」颜色、底部口径说明 |
| 43 | 预算设置页（浅色） | 同一套三态颜色在白底上会不会脏、分隔线是否够轻 |

种子数据按 `seedLedger` 里的真实支出算：餐饮 35、交通 12.5、购物 128、居住 2800，合计 2975.5 元。总预算 4000 元（healthy），餐饮上限 30 元（已花 35，over），购物上限 200 元（已花 128，healthy 但接近）。一张图摆出两种态。

两次出图踩的坑：

1. **41 号原本没设预算**，环退化成「设个预算」胶囊 —— 这张图就白拍了。加 `seedBudget()` 后才有 76%。
2. **42/43 原本没有分类预算**，分类段只有一句「还没设」。补两条之后才有「剩 72.00」与「超 5.00」的对比。

人工过目结论：41 的环和右侧两行基线对齐，卡片底部还有 16px 余量；42/43 的三态颜色（灰 / 橙红 / 主色）在深浅两套主题下都读得出来。

**唯一没改的观感问题**：分类预算只有两行时，两行之间是 `9 + 9` 的 padding，看起来偏松；且每行右侧的「剩 / 超」和左下的「已花」形成两个视觉锚点，眼睛要在左右之间跳。这与既有 `ListTile` 系的行高一致，改它会让整页与账户页、分类页不齐，所以留着。

---

## 七、没动的地方

- **数据库迁移的降级路径。** 只做升不降，与既有 v2→v5 的约定一致（`_onUpgrade` 里没有 down 分支）。
- **`transactions` 表结构。** 一条字段都没加。分类预算靠 `category_id` 关联，不需要在流水上存预算 id。
- **备份格式版本号。** `BackupDataEngine.formatVersion` 没动。两张新表走的是「整库导出」路径，导出 SQL 由表清单驱动，不需要改格式号。
- **`analytics` 模块。** 分类排行没接预算线（原方案 P1-1「排行切维度」推迟到 V9）。
- **V7 的搜索 / 标签 / 家底三件套。** 一行未动。

---

## 八、遗留

1. **预算不能跨月复制。** 换月之后所有分类预算从零开始。这是刻意的（每个月是独立决策），但如果用户发现每个月都要重设，需要一条「沿用上个月」的入口 —— 等真实反馈。

2. **没有「预算结转」。** 这个月剩的钱不滚到下个月。结转需要一条「上月末余额」的派生记录，属于 v7 的范畴。

3. **分类预算只有上限，没有「建议值」。** 基于过去三个月均值给一个建议数是很容易做的，但那会让用户把 App 的建议当成自己的决定。

4. **`CategoryBudgetBars` 已实现但还没接到任何页面。** 它是给「分类预算超过 3 条时首页用横条代替环形」准备的，目前分类预算的展示全在设置页。等分类预算真的被用起来（超过 3 条）再决定要不要上首页。

5. **排行切维度（P1-1）并入 V9。**
