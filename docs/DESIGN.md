# 设计

> 这份文档是数据结构的唯一说明书：表怎么建、字段什么意思、为什么要这样建。
> 代码里的真源是 [`lib/core/database/ddl.dart`](../lib/core/database/ddl.dart)；两边不一致时以代码为准，
> 但请顺手把这里改掉。
>
> 历史沿革：这份文档原本是立项时写给编码助手的工程说明书（开头有一段 "你是本项目的主开发工程师…"
> 的角色设定，DDL 里的金额还是 `REAL`、只有 5 张表）。开源整理时重写：去掉角色设定，
> schema 按当前 `kDatabaseVersion = 8` 的真实结构重列，加上了这八轮迭代里真正踩出来的判断。

## 1. 项目定位

本地优先（Local-First）、零后端、强隐私的个人记账 App。数据只在手机上，备份只进用户自己的
WebDAV 目录，且是 AES-256 密文。

四条设计原则（立项时定的，至今没变）：

1. **绝对离线与隐私优先**：不架设任何云端业务服务器，不采集任何使用数据。
2. **三秒极速记账**：手动记一笔必须能在 3 秒内完成，内置支持连加连减的大字号数字键盘。
3. **双轨数据隔离**：日常开销与副业项目完全隔离，项目单独算回本与 ROI，大额投资不污染日常预算。
4. **AI-Ready 字段预留**：`transactions.source_type / raw_input / tags` 三列从第一天就在，
   现在分别被自动记账、语音解析和批量标记用上了。

## 2. 技术栈

| 层 | 选型 | 为什么 |
|---|---|---|
| UI | Flutter (Material 3) | 单套代码双端，深色模式跟随系统 |
| 状态 | `flutter_riverpod` ^2.6.1 | AsyncNotifier 天然表达「加载中 / 有值 / 出错」，编译期依赖注入，测试可整体替换容器 |
| 存储 | `sqflite` ^2.4.1 | 本地关系库，事务、索引、聚合全都有；测试用 `sqflite_common_ffi` 跑真库 |
| 密钥 | `flutter_secure_storage` ^11.2.0 | 主密钥进 Keychain / Keystore，不进数据库、不进 SharedPreferences |
| 加密 | `encrypt` ^5.0.3 + `pointycastle` ^3.9.1 + `crypto` ^3.0.8 | AES-256-CBC + PBKDF2-HMAC-SHA256 + HMAC-SHA256 |
| 同步 | `webdav_client` ^1.2.2 | 对接用户自己的 WebDAV（坚果云实测可用），不需要自建服务端 |
| 表达式 | `math_expressions` ^2.6.0 | 自定义键盘的四则运算 |

## 3. 数据库

`kDatabaseVersion = 8`，库文件 `app_database.db`，12 张表。

### 3.0 金额为什么是 INTEGER

立项文档里所有金额写的都是 `REAL`。第一版实现就改成了 `INTEGER`，单位「分」。

理由只有一句：`REAL` 是 IEEE754 double，`0.1 + 0.2 != 0.3`。累加几千笔之后余额必然出现残差，
和明细对不上。记账软件里差一分钱，用户就再也不信它了。

换算全部收敛在 `lib/core/money.dart`：`Money.fromYuan()` 是唯一的元→分入口，
做四舍五入后立刻转 `int`，之后一路整数加减。模型层对外仍用「元」的 `double`，
但那个 `double` 只在展示和输入层出现。

**没有升版本**：v1 从未发布，不存在线上库，直接在 v1 内重定义比补一段无法被真实数据验证的
`REAL → INTEGER` 迁移脚本更安全。旧库由 `AppDatabase.open()` 的 schema 自检拦下并给出处置提示。

### 3.1 逐表说明

建表顺序即 `createTableStatements` 的顺序，保证外键引用目标已存在。

#### accounts —— 资产账户

```sql
CREATE TABLE accounts (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    balance INTEGER DEFAULT 0,        -- 单位：分
    icon TEXT,
    is_active INTEGER DEFAULT 1,
    kind TEXT DEFAULT 'asset' CHECK(kind IN ('asset', 'liability')),
    created_at INTEGER NOT NULL,
    subtype TEXT DEFAULT 'cash' CHECK(subtype IN ('cash', 'debit', 'credit', 'wallet', 'investment')),
    credit_limit_cents INTEGER DEFAULT 0,
    bill_day INTEGER DEFAULT 0 CHECK(bill_day BETWEEN 0 AND 28),
    due_day  INTEGER DEFAULT 0 CHECK(due_day  BETWEEN 0 AND 28)
);
```

- `kind`（v3）：只回答「这笔钱算资产还是算负债」。净值 = 资产合计 − 负债合计；
  没有这一列就只能把信用卡欠款当正资产加进去，净值永远虚高。
- `subtype`（v7）：回答「这是一张信用卡还是一张储蓄卡」。两者的区别不在净值里，在日常语义里 ——
  信用卡要显示额度与可用余额，投资账户余额会波动，现金账户不可能是负数。
  新列一律先落成 `'cash'`：现金是唯一不带附加语义的中性值。
- `credit_limit_cents`（v7）：只对 `credit` 有意义，但**不**约束非信用卡必须为 0 ——
  用户可能先把额度记下来再改类型。额度不参与净值计算，它是「还能刷多少」的旁证。
- `bill_day` / `due_day`（v8）：取值夹在 0~28。29~31 号在二月不存在，
  「每月 31 号出账」这类设置一年会漏两个月；与其在代码里到处兜底，不如在入口就不允许。
  注意迁移只能加 DEFAULT、加不了 CHECK，所以写入路径必须自己夹住范围
  （见 `AccountDao.setBillingCycle`）。
- **列序有意义**：新列一律追加在末尾。`ALTER TABLE ADD COLUMN` 只能加在末尾，
  建表顺序与迁移顺序不一致时，新装的库和升级的库列序会不同，而 `PRAGMA table_info` 按列序返回。

#### categories —— 收支分类

```sql
CREATE TABLE categories (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    type TEXT NOT NULL CHECK(type IN ('expense', 'income')),
    icon TEXT,
    sort_order INTEGER DEFAULT 0,
    is_archived INTEGER DEFAULT 0        -- v2
);
```

`is_archived`（v2）而不是删除：删除会打断历史流水的外键，用户翻到三个月前那笔账，
分类栏会变成空白。归档的分类不出现在记账下拉里，但历史照常显示。

#### projects —— 专项项目

```sql
CREATE TABLE projects (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    initial_investment INTEGER DEFAULT 0,      -- 分
    budget_cents INTEGER DEFAULT 0,            -- v3，0 表示不设
    profit_target_cents INTEGER DEFAULT 0,     -- v3，0 表示不设
    status TEXT DEFAULT 'active' CHECK(status IN ('active', 'archived')),
    include_in_global INTEGER DEFAULT 0,
    break_even_basis TEXT DEFAULT 'fixed' CHECK(break_even_basis IN ('fixed', 'cumulative', 'mixed')),
    created_at INTEGER NOT NULL
);
```

`break_even_basis`（v4）—— 回本口径。同一个「净收益追平投入」，在三种口径下不是同一件事：

- `fixed`：投入是一次性砸下去的（摊位押金、设备、首批进货），净收益追平它就叫回本，进度条成立；
- `cumulative`：投入是每天持续发生的（每天进货、每天出摊），「累计支出」本身在涨，
  拿净收益去比一个会跟着涨的分母，进度条只会永远卡在 0 附近 —— 这种项目要的是「今天赚没赚」；
- `mixed`：先砸一笔启动成本，之后每天还有小额持续投入。同样不给进度条：
  把持续投入算进分母会失真，不算进去又会让「已回本」提前亮，两种都错，不如只给日维度指标。

老项目一律落成 `fixed`：升级前它们的语义就是「一次性投入」，升级不该悄悄改变任何已有项目的判定。

#### transactions —— 交易明细

```sql
CREATE TABLE transactions (
    id TEXT PRIMARY KEY,
    amount INTEGER NOT NULL,                       -- 分，恒为正，方向由 type 决定
    type TEXT NOT NULL CHECK(type IN ('expense', 'income', 'transfer')),
    category_id TEXT REFERENCES categories(id),
    account_id TEXT REFERENCES accounts(id),
    target_account_id TEXT,
    project_id TEXT REFERENCES projects(id),
    date INTEGER NOT NULL,
    note TEXT,
    source_type TEXT DEFAULT 'manual',             -- manual / auto_capture / voice / csv
    raw_input TEXT,
    tags TEXT,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
```

- `amount` **恒为正**，方向由 `type` 决定。允许负数会让「支出 50」和「收入 −50」
  两种表示同时存在，聚合时必然有人漏判。
- `target_account_id` 只在转账时有值（转出 `account_id`、转入 `target_account_id`）。
- 转账不计入项目盈亏：钱只是从左手到右手。

#### sync_logs —— WebDAV 同步日志

```sql
CREATE TABLE sync_logs (
    id TEXT PRIMARY KEY,
    sync_time INTEGER NOT NULL,
    status TEXT NOT NULL,
    file_name TEXT NOT NULL,
    error_message TEXT
);
```

#### templates —— 快捷记账模板（v3）

```sql
CREATE TABLE templates (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    type TEXT NOT NULL CHECK(type IN ('expense', 'income', 'transfer')),
    amount INTEGER DEFAULT 0,        -- 0 表示只预填其余字段，金额留空
    category_id TEXT REFERENCES categories(id),
    account_id TEXT REFERENCES accounts(id),
    target_account_id TEXT,
    project_id TEXT REFERENCES projects(id),
    note TEXT,
    sort_order INTEGER DEFAULT 0,
    use_count INTEGER DEFAULT 0,
    created_at INTEGER NOT NULL
);
```

`amount = 0` 表示「只预填其余字段」：摆摊每天金额不同，强行预填一个数字反而要用户每次先删掉。

#### recurring_plans —— 周期账单计划（v3）

```sql
CREATE TABLE recurring_plans (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    type TEXT NOT NULL CHECK(type IN ('expense', 'income', 'transfer')),
    amount INTEGER NOT NULL,
    category_id TEXT REFERENCES categories(id),
    account_id TEXT REFERENCES accounts(id),
    target_account_id TEXT,
    project_id TEXT REFERENCES projects(id),
    note TEXT,
    frequency TEXT NOT NULL CHECK(frequency IN ('weekly', 'monthly')),
    day_of_week INTEGER,
    day_of_month INTEGER,
    next_due_at INTEGER NOT NULL,
    last_run_at INTEGER,
    is_enabled INTEGER DEFAULT 1,
    created_at INTEGER NOT NULL
);
```

`next_due_at` 落库而不是每次现算：首页横幅每次冷启动都要判断「有没有到期」，
现算等于把所有计划连同日期运算跑一遍；存一列就能直接走索引。

#### snapshots —— 本地快照（v3）

```sql
CREATE TABLE snapshots (
    id TEXT PRIMARY KEY,
    label TEXT NOT NULL,
    reason TEXT NOT NULL,
    payload TEXT NOT NULL,          -- 整包 JSON，与灾备导出同构
    account_count INTEGER DEFAULT 0,
    category_count INTEGER DEFAULT 0,
    project_count INTEGER DEFAULT 0,
    transaction_count INTEGER DEFAULT 0,
    size_bytes INTEGER DEFAULT 0,
    created_at INTEGER NOT NULL
);
```

`payload` 存**整包 JSON** 而不是数据库文件：二进制热拷贝会拿到撕裂的文件，而且换 schema 就再也读不回来。
只存最近若干条，由 `SnapshotDao.prune` 控制。

#### recurring_drafts —— 周期账单待确认草稿（v5）

```sql
CREATE TABLE recurring_drafts (
    id TEXT PRIMARY KEY,
    plan_id TEXT REFERENCES recurring_plans(id),
    name TEXT NOT NULL,
    type TEXT NOT NULL CHECK(type IN ('expense', 'income', 'transfer')),
    amount INTEGER NOT NULL,
    category_id TEXT REFERENCES categories(id),
    account_id TEXT REFERENCES accounts(id),
    target_account_id TEXT,
    project_id TEXT REFERENCES projects(id),
    note TEXT,
    due_at INTEGER NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending', 'ignored')),
    created_at INTEGER NOT NULL
);
```

为什么不直接把到期的计划当草稿：**计划是规则**（每周三 ￥35），**草稿是某一期具体要记的那笔钱**。
把规则当草稿会让用户改一次规则就改写掉历史上所有还没确认的期次；而且「已忽略」这个状态没地方放。

为什么不给 `transactions` 加一个 `status` 列：每一行流水都参与余额计算（写行必同步改余额），
加一个「不算钱」的状态等于在余额聚合里到处加 `WHERE`，漏一处就是余额错账。
草稿不碰 `accounts.balance`，确认时才真正走一次 `insertTransaction` —— 余额只有一条写入路径。

`status` 只有 `pending` / `ignored`：确认后草稿直接删除而不是留成 `confirmed`，
因为「已确认」的真相在 `transactions` 里，留一份副本迟早对不上。

#### budget_months —— 月度总预算（v6）

```sql
CREATE TABLE budget_months (
    month TEXT PRIMARY KEY,          -- 'YYYY-MM'
    limit_cents INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);
```

为什么是「每月一行」而不是「一条规则 + 生效月份」：预算不是规则，是**这个月我打算花多少**
这个决定本身。十月设 3000、十一月设 2500，两件事都该被原样记住 —— 用一条会滚动的规则去表达，
翻回十月看到的会是十一月的数字，历史就假了。

`PRIMARY KEY(month)` 而不是「查询时 ORDER BY created_at DESC LIMIT 1」：
后者在并发写入时会留下两行，然后「这个月预算多少」变成一个不确定的问题。
`limit_cents = 0` 与「没设过」等价，所以不区分 NULL 与 0：设 0 等于取消。

#### category_budgets —— 分类预算（v6）

```sql
CREATE TABLE category_budgets (
    id TEXT PRIMARY KEY,
    month TEXT NOT NULL,
    category_id TEXT NOT NULL REFERENCES categories(id),
    limit_cents INTEGER NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    UNIQUE(month, category_id)
);
```

`UNIQUE(month, category_id)` 而不是靠代码自觉：预算页允许「先删再插」，
中途失败留下的重复行会让进度条画成两段。

两张预算表都**不存「已用金额」**：已用是派生量，存下来就会和 `transactions` 对不上
（删一笔流水忘了改预算表的已用数）。每次现算，走索引。

#### operation_logs —— 本地操作日志（v7）

```sql
CREATE TABLE operation_logs (
    id TEXT PRIMARY KEY,
    action TEXT NOT NULL,
    target_type TEXT NOT NULL,
    target_id TEXT,
    summary TEXT NOT NULL,
    detail TEXT,
    amount_cents INTEGER DEFAULT 0,
    created_at INTEGER NOT NULL
);
```

- 只记「写」，不记「读」：翻账、看排行一天几十次，记下来只会把真正重要的几条淹掉。
- 为什么不塞进 `sync_logs`：`sync_logs` 记的是「和 WebDAV 同步成没成功」，是外部通道的状态；
  这里记的是「这台手机上谁动了哪笔账」。两者生命周期、清理策略、查看入口全不一样。
- 存 `summary` 文本而不是只存字段 diff：事后翻账的人要的是「删掉了 ￥35.00 的餐饮支出」，
  不是 `{"amount":3500,"type":"expense"}`。diff 作为 `detail` 附带保存，供将来做撤销用。
- **不建外键**：日志必须比它记录的那笔账活得更久。删掉流水后还能查「谁在什么时候删的」，
  是这张表存在的全部理由。
- 刻意**不进备份**：日志跟着账本搬到另一台机器，那些「谁在什么时候改了什么」就变成了别人的历史。

### 3.2 索引

```
idx_transactions_date        ON transactions(date DESC)
idx_transactions_project     ON transactions(project_id)
idx_transactions_account     ON transactions(account_id)
idx_transactions_type_date   ON transactions(type, date DESC)
idx_categories_type          ON categories(type, sort_order)
idx_sync_logs_time           ON sync_logs(sync_time DESC)
idx_templates_sort           ON templates(sort_order, created_at)
idx_recurring_due            ON recurring_plans(is_enabled, next_due_at)
idx_snapshots_time           ON snapshots(created_at DESC)
idx_drafts_status_due        ON recurring_drafts(status, due_at)
idx_category_budgets_category ON category_budgets(category_id)
idx_operation_logs_time      ON operation_logs(created_at DESC)
idx_operation_logs_action    ON operation_logs(action, created_at DESC)
```

分类预算表已经有 `(month, category_id)` 的唯一索引，单独再建 `month` 索引在 SQLite 里是冗余的
（前缀可以复用），所以只补真正需要的「按分类反查」。

### 3.3 迁移

`migrationStatements` 是一个 `Map<int, List<String>>`：key 是目标版本号，value 是升级到该版本要跑的语句。
v1 是初始版本，没有迁移。

| 版本 | 内容 |
|---|---|
| 2 | `categories.is_archived` |
| 3 | `accounts.kind`、`projects.budget_cents`、`projects.profit_target_cents` + templates / recurring_plans / snapshots 三张表 |
| 4 | `projects.break_even_basis` |
| 5 | recurring_drafts 表 + `idx_drafts_status_due` |
| 6 | budget_months / category_budgets 两张表 + 索引 |
| 7 | `accounts.subtype`、`accounts.credit_limit_cents` + operation_logs 表与索引 |
| 8 | `accounts.bill_day`、`accounts.due_day` |

两条纪律：

1. **所有 `ADD COLUMN` 都带常量默认值**，且默认值必须精确等于升级前的语义。
   例：`kind` 落 `'asset'`、`break_even_basis` 落 `'fixed'`、`bill_day` 落 0。
   升级不该悄悄改变任何已有数字或判定。
2. **顺序有意义**：v7 先加列再建表。反过来也能跑，但「加列失败」比「建表失败」更可能发生
   （老库上偶尔有手工改过的 `accounts`），先跑容易失败的那步，出错时事务里还没建任何新表，回滚面更小。

### 3.4 开库自检

`expectedColumnTypes` 只覆盖金额列 —— 它们是唯一会静默出错（不报错、只算错账）的类型变更。
开库时逐列比对 `PRAGMA table_info`，对不上直接失败。

## 4. 核心算法

### 4.1 项目盈亏与回本

对某个 `project_id` 关联的流水：

```
累计收入 I = Σ amount（type = 'income'）
累计支出 E = Σ amount（type = 'expense'）
净收益   N = I − E
回本差额 B = initial_investment − N
```

**未回本**（`N < initial_investment`）：

```
进度 P = max(0, N / initial_investment × 100%)
```

界面：进度条 + 「还差 B 元回本」。

**已回本**（`N ≥ initial_investment`）：

```
纯利润 = N − initial_investment
ROI    = 纯利润 / initial_investment × 100%
```

界面：「已回本」勋章 + 累计纯利润与 ROI。

以上全部在 `ProjectCalculator` 这个纯函数里算：没有 IO、没有状态、不依赖 Provider。
好处是 15 个单测就能把回本进度、负数净收益、初始投入为 0 这些边界全穷举；
详情页和看板页共用同一份计算，不会出现「列表说回本了，详情说没回本」。

`initial_investment = 0` 时不做除法，直接按「已回本」处理 —— 没有投入的项目没有「回本」这个概念。

### 4.2 全局视角过滤

首页与流水页的三种视角，落到 SQL 上只差一个条件：

```sql
-- A 仅个人日常（默认）：排除所有专属项目
SELECT * FROM transactions WHERE project_id IS NULL ORDER BY date DESC;

-- B 全盘汇总：日常 + 所有项目
SELECT * FROM transactions WHERE 1=1 ORDER BY date DESC;

-- C 指定单项目
SELECT * FROM transactions WHERE project_id = ? ORDER BY date DESC;
```

### 4.3 预算健康度

```
已花 = Σ amount（本月，type = 'expense'，按分类过滤时再加 category_id）
占比 = 已花 / limit_cents
```

三档：正常（< 80%）、预警（80%~100%）、超支（> 100%）。已花**只算支出**，
收入不进分母也不进分子 —— 一个月赚两万再花一万五，不是「预算用了 75%」。

## 5. 备份与加密

### 5.1 备份包格式

导出的**明细 JSON** 而不是 SQLite 文件本身。两个理由：

1. 二进制文件换版本就没法读（schema 一变全废），JSON 至少还能人工救；
2. 数据库文件可能正被连接持有，热拷贝会得到撕裂的文件。

```json
{
  "header": {
    "format": "ledger-backup",
    "format_version": 1,
    "schema_version": 8,
    "app_version": "<kAppVersion>",
    "export_timestamp": 1732800000000,
    "record_count": 42,
    "tables": ["accounts", "categories", "projects", "transactions"]
  },
  "data": { "accounts": [], "categories": [], "projects": [], "transactions": [] }
}
```

### 5.2 加密容器

```
┌─ magic 'MY_APP_ENC_V1' (13B)
├─ salt  (16B)  PBKDF2 用
├─ iv    (16B)  AES-CBC 用
├─ ciphertext   AES-256-CBC + PKCS7
└─ HMAC-SHA256 tag (32B)  覆盖前面全部
```

- **密钥派生**：PBKDF2-HMAC-SHA256，默认 10,000 次迭代，派生 256 位。迭代次数是参数不是常量，
  想调到 OWASP 建议的 600,000 次只需改一个实参（代价是每次备份多几秒）。
- **Encrypt-then-MAC**：解密前先验 HMAC。口令错抛 `InvalidPasswordException`，
  文件头魔数不对抛 `NotAnEncryptedFileException` —— 界面上是两句不同的话，
  用户知道该重输口令还是换个文件。
- **明文层还有一道校验**：header 里的 `record_count` 与实际行数比对，不符直接拒收。
  文件被截断、被手工改过，都进不来。

### 5.3 导入的原子性

导入是**一个事务**：先按 `tableOrder.reversed` 清六张表，再按 `tableOrder` 顺序插回去。
中途失败整体回滚，不会留下半个账本。

六张表：accounts / categories / projects / budget_months / category_budgets / transactions。
预算两张是后来才带进来的 —— 预算是用户自己做的决定，不是能从流水重算出来的派生量。

**每一行按白名单裁剪**（`_columns`）。白名单里没有的列导出时丢掉、导入时交给 DDL 的 DEFAULT 补。
这个设计挡掉了 schema 演化带来的未知列，代价是白名单必须和 DDL 逐列同步维护 ——
漏一列不会报错，只会静默降级（`accounts.kind` 曾经漏过，负债账户导出再导入就变成了资产）。
`release_integrity_test` 现在逐列比对模型键集合与 DDL 列。

### 5.4 自动备份策略

`AutoBackupPolicy(debounce: 15s, cooldown: 5min)`：

- **防抖 15 秒**：连记五笔，只在停手 15 秒后传一次。
- **冷却 5 分钟**：刚传完又记一笔，不会立刻再传。
- **触发时机只认 `paused`**：`inactive` 会在下拉通知栏、切输入法时疯狂触发；
  `detached` 时 Dart 侧随时可能已经停了。两者都不算「用户要走了」。

备份口令与 WebDAV 密码**分开存**：WebDAV 密码泄露只丢同步权限，备份文件仍然是密文。

## 6. 界面规范

三条至今仍在执行的：

1. **极速记账页**：顶部大字号金额输入框，实时求值 `12+5.5`；键盘上方是项目归属标签栏；
   自定义数字键盘含 `0-9 . + - C` 和保存键，不弹系统键盘。保存后回主页。
2. **专项项目看板**：头部卡片显示项目名、初始投入、累计收入与支出；
   进度条按 `break_even_basis` 决定显示还是退化成日维度指标。
3. **首页**：顶栏显示当前视角下的本月支出、收入与资产结余；视角过滤器控制三块卡片的数据源。

视觉规范的现状（玻璃拟态、动效三档、减弱透明效果）见 [UI_VISUAL_SYSTEM_V4.md](UI_VISUAL_SYSTEM_V4.md)。

## 7. 开发路线（回看）

立项时排的五期，实际都落地了，顺序基本没变：

1. 基础设施：`lib/` 分层、`sqflite` 开库、5 张核心表、Model 与 DAO。
2. 核心业务与 DAO 单测：`TransactionDao` / `ProjectDao`，盈亏算法与过滤查询。
3. 极速记账 UI：自定义键盘、表达式解析、录入页。
4. 项目看板与筛选：Project Hub、回本进度条、首页全局过滤器。
5. AES 加密与 WebDAV 同步。

之后是 6 次大版本（0.2 → 0.5.6）叠上来的：模板 / 周期账单 / 快照 / 预算 / 操作日志 /
CSV 导入 / 自动记账 / 语音记账 / 复盘体系。逐版的改动见 [`CHANGELOG.md`](../CHANGELOG.md)。
