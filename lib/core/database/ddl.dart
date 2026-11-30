// 数据库 DDL 定义（唯一建表真相来源）
//
// 对应《个人离线加密记账 App (MVP) 全栈工程设计与需求主文档》3.0 节。
//
// 【金额类型偏离说明】主文档 3.0 把 amount / balance / initial_investment 写成 REAL。
// 指令 02 起统一改为 INTEGER，单位为「分」。理由：REAL 是 IEEE754 double，
// 无法精确表示 0.1，累加几千笔后余额必然出现残差，对不上明细。
// 换算全部收敛在 lib/core/money.dart，模型层对外仍是「元」的 double。

/// 当前 schema 版本。
///
/// 金额类型重构**没有**升版本：v1 从未发布、不存在线上库，直接在 v1 内重定义
/// 比补一段无法被真实数据验证的 REAL->INTEGER 迁移脚本更安全。
/// 旧库由 AppDatabase.open() 里的 schema 自检拦下并给出明确处置提示。
///
/// v2（指令 21）：categories 增加 is_archived —— 分类支持「隐藏归档」。
/// 加列而不是删分类，是因为删除会打断历史流水的外键：
/// 用户翻到三个月前那笔账，分类栏会变成空白。
///
/// v3（指令 22）：
/// - accounts.kind：资产 / 负债信用类。净值 = 资产合计 − 负债合计，
///   没有这一列就只能把信用卡欠款当正资产加进去，净值永远虚高。
/// - projects.budget_cents：阶段投入预算上限（支出口径），0 表示不设。
/// - projects.profit_target_cents：利润目标（净收益口径），0 表示不设。
///   加上既有的 initial_investment，项目就有「投入 / 回本 / 利润」三个节点。
/// - templates：快捷记账模板（预填金额/分类/账户/归属/备注）。
/// - recurring_plans：周期账单计划（每周 / 每月固定日）。
/// - snapshots：本地快照，payload 存整包 JSON，用于关键操作前后回滚。
///
/// v4（指令 23）：
/// - projects.break_even_basis：回本口径（fixed / cumulative / mixed）。
///   同一个「净收益追平投入」，在三种口径下不是同一件事：
///   - fixed：投入是一次性砸下去的（摊位押金、设备、首批进货），
///     净收益追平它就叫回本，进度条成立；
///   - cumulative：投入是每天持续发生的（每天进货、每天出摊），
///     「累计支出」本身在涨，拿净收益去比一个会跟着涨的分母，
///     进度条只会永远卡在 0 附近 —— 这种项目要的是「今天赚没赚」，
///     不是「回本百分之几」；
///   - mixed：先砸一笔启动成本，之后每天还有小额持续投入，
///     两种都有。这里同样不给进度条：把持续投入算进分母会让进度条失真，
///     不算进去又会让「已回本」提前亮，两种都错，不如只给日维度指标。
///   老项目一律落成 fixed：升级前它们的语义就是「一次性投入」，
///   升级不该悄悄改变任何已有项目的判定。
/// v5（指令 23 二②）：recurring_drafts —— 周期账单的「待确认草稿」。
///
/// 为什么不直接把到期的计划当草稿：计划本身是**规则**（每周三 ￥35），
/// 草稿是**某一期具体要记的那笔钱**。把规则当草稿会让用户改一次规则
/// 就改写掉历史上所有还没确认的期次；而且「已忽略」这个状态没地方放。
///
/// 为什么单独建表而不是给 transactions 加 status 列：
/// transactions 的每一行都参与余额计算（TransactionDao 写行必同步改余额），
/// 加一个「不算钱」的状态等于在余额聚合里到处加 WHERE 条件，
/// 漏一处就是余额错账。草稿不碰 accounts.balance，确认时才真正走一次
/// insertTransaction，余额只有一条写入路径。
///
/// v6（V8 预算批）：月度预算。
///
/// 为什么是「每月一行」而不是「一条规则 + 生效月份」：
/// 预算不是规则，是**这个月我打算花多少**这个决定本身。用户十月设 3000、
/// 十一月设 2500，两件事都该被原样记住 —— 用一条会滚动的规则去表达，
/// 翻回十月看到的会是十一月的数字，历史就假了。
///
/// 为什么分类预算单独一张表而不是塞进 categories：
/// 分类是结构（一年动一次），预算是月度决策（每月动）。塞进 categories
/// 就得每月改一次结构表，而且「这个月没给餐饮设预算」和「餐饮没预算」
/// 会混成同一个 NULL。
///
/// 两张表都不存「已用金额」：已用是派生量，存下来就会和 transactions
/// 对不上（删一笔流水忘了改预算表的已用数）。每次现算，走索引。
///
/// v7（V9 三项批）：
/// - accounts.subtype：账户子类型（cash / debit / credit / wallet / investment）。
///   kind 只回答「这笔钱算资产还是算负债」，回答不了「这是一张信用卡还是一张
///   储蓄卡」。两者的区别不在净值里，在**日常语义**里：信用卡要显示额度与
///   可用余额，投资账户的余额会波动，现金账户不可能是负数。只靠 kind 两个
///   值去猜这些，猜一次错一次。
///   新列一律先落成 'cash'：升级前所有账户都没有类型信息，现金是唯一不带
///   任何附加语义的中性值（储蓄卡会让人以为有利息，投资会让人以为在浮亏）。
/// - accounts.credit_limit_cents：信用额度，单位分，0 表示不设。
///   只对 credit 子类型有意义，但**不**做「非信用卡必须为 0」的约束：
///   用户可能先把储蓄卡额度记下来，再改类型；强行清零会让他白填一次。
///   额度不参与净值计算 —— 它是「还能刷多少」的旁证，不是资产。
/// - operation_logs：本地操作日志。
///   为什么单独建表而不是塞进 sync_logs：sync_logs 记的是「和坚果云同步
///   成没成功」，是外部通道的状态；这里记的是「这台手机上谁动了哪笔账」，
///   两者生命周期、清理策略、查看入口全都不一样，合表后每个查询都要加
///   WHERE 区分来源。
///   为什么日志里存 summary 文本而不是只存字段 diff：事后翻账的人要的是
///   「删掉了 ￥35.00 的餐饮支出」，不是 {"amount":3500,"type":"expense"}。
///   diff 只作为 detail 附带保存，供将来做撤销用。
const int kDatabaseVersion = 8;

/// 数据库文件名。
const String kDatabaseFileName = 'app_database.db';

/// 快捷记账模板表。
///
/// amount 为 0 表示「只预填其余字段，金额留空」——摆摊每天金额不同，
/// 强行预填一个数字反而要用户每次先删掉。
const String _createTemplates = '''
CREATE TABLE templates (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    type TEXT NOT NULL CHECK(type IN ('expense', 'income', 'transfer')),
    amount INTEGER DEFAULT 0,
    category_id TEXT REFERENCES categories(id),
    account_id TEXT REFERENCES accounts(id),
    target_account_id TEXT,
    project_id TEXT REFERENCES projects(id),
    note TEXT,
    sort_order INTEGER DEFAULT 0,
    use_count INTEGER DEFAULT 0,
    created_at INTEGER NOT NULL
)''';

/// 周期账单计划表。
///
/// next_due_at 落库而不是每次现算：首页横幅每次冷启动都要判断「有没有到期」，
/// 现算等于把所有计划连同日期运算跑一遍；存一列就能直接 WHERE 索引。
const String _createRecurringPlans = '''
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
)''';

/// 本地快照表。
///
/// payload 存的是**整包 JSON**（与灾备导出同构），不是数据库文件：
/// 二进制热拷贝会拿到撕裂的文件，而且换 schema 就再也读不回来。
/// 只存最近的若干条，由 SnapshotDao.prune 控制，避免把手机塞满。
const String _createSnapshots = '''
CREATE TABLE snapshots (
    id TEXT PRIMARY KEY,
    label TEXT NOT NULL,
    reason TEXT NOT NULL,
    payload TEXT NOT NULL,
    account_count INTEGER DEFAULT 0,
    category_count INTEGER DEFAULT 0,
    project_count INTEGER DEFAULT 0,
    transaction_count INTEGER DEFAULT 0,
    size_bytes INTEGER DEFAULT 0,
    created_at INTEGER NOT NULL
)''';

/// 周期账单待确认草稿表。
///
/// amount 单位同样是「分」，且恒为正数（方向由 type 决定），与 transactions 一致 ——
/// 草稿确认时会原样拷进 transactions，两边类型不一致就等于在写库前埋一个隐式转换。
///
/// status 只有 pending / ignored 两态：确认后草稿直接删除而不是留成 confirmed，
/// 因为「已确认」的真相在 transactions 里，留一份副本迟早会跟真实流水对不上。
///
/// plan_id 可空：手动记的账也可能想「先存成草稿回头再确认」，
/// 但那种场景目前没有入口，留空列比以后加列便宜。
const String _createRecurringDrafts = '''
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
)''';

/// 月度总预算表（v6）。
///
/// 主键是 month（'YYYY-MM'），一个月最多一行 —— 用 PRIMARY KEY 而不是
/// 「查询时 ORDER BY created_at DESC LIMIT 1」来保证唯一性：后者在并发
/// 写入时会留下两行，然后「这个月预算多少」变成一个不确定的问题。
///
/// limit_cents 为 0 表示「这个月不设预算」，与「没设过」在语义上等价，
/// 所以不需要区分 NULL 与 0：设 0 等于取消。
const String _createBudgetMonths = '''
CREATE TABLE budget_months (
    month TEXT PRIMARY KEY,
    limit_cents INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
)''';

/// 分类预算表（v6）。
///
/// (month, category_id) 唯一：同一个月同一个分类只该有一个上限。
/// 用 UNIQUE 约束而不是靠代码自觉 —— 预算页允许「先删再插」，
/// 中途失败留下的重复行会让进度条画成两段。
///
/// 不建外键级联删除：分类被删时该分类的预算行会挡住删除（RESTRICT 默认），
/// 这是想要的 —— 有预算的分类应该先归档而不是删掉。
const String _createCategoryBudgets = '''
CREATE TABLE category_budgets (
    id TEXT PRIMARY KEY,
    month TEXT NOT NULL,
    category_id TEXT NOT NULL REFERENCES categories(id),
    limit_cents INTEGER NOT NULL,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    UNIQUE(month, category_id)
)''';

/// 本地操作日志表（v7）。
///
/// 只记「写」，不记「读」：翻账、看排行这些动作一天几十次，记下来只会把
/// 真正重要的几条淹掉。记的是单笔 / 批量的增删改、手动平账、预算变更、
/// 快照回滚 —— 这些都会让账目数字发生变化，事后想问「什么时候变的」。
///
/// target_id 可空：批量删除一次动 N 笔，日志只有一条，指向不了单个 id；
/// 具体动了哪几笔写在 detail 的 JSON 里。
///
/// 不建外键：日志必须比它记录的那笔账活得更久。删掉流水后还能查「谁在
/// 什么时候删的」，是这张表存在的全部理由；加外键级联删除等于自毁。
const String _createOperationLogs = '''
CREATE TABLE operation_logs (
    id TEXT PRIMARY KEY,
    action TEXT NOT NULL,
    target_type TEXT NOT NULL,
    target_id TEXT,
    summary TEXT NOT NULL,
    detail TEXT,
    amount_cents INTEGER DEFAULT 0,
    created_at INTEGER NOT NULL
)''';

/// 核心表的建表语句（顺序即创建顺序，保证外键引用目标已存在）。
const List<String> createTableStatements = <String>[
  // 1. 资产账户表。balance 单位：分。kind：asset（资产）/ liability（负债信用）。
  //    subtype（v7）：现金 / 储蓄卡 / 信用卡 / 电子钱包 / 投资。
  //    新列一律追加在末尾：ALTER TABLE ADD COLUMN 只能加在末尾，
  //    建表顺序与迁移顺序不一致时，新装的库和升级的库列序会不同，
  //    而 PRAGMA table_info 是按列序返回的。
  '''
CREATE TABLE accounts (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    balance INTEGER DEFAULT 0,
    icon TEXT,
    is_active INTEGER DEFAULT 1,
    kind TEXT DEFAULT 'asset' CHECK(kind IN ('asset', 'liability')),
    created_at INTEGER NOT NULL,
    subtype TEXT DEFAULT 'cash' CHECK(subtype IN ('cash', 'debit', 'credit', 'wallet', 'investment')),
    credit_limit_cents INTEGER DEFAULT 0,
    -- v8：信用卡账单周期。0 表示没设。取值限制在 1~28：
    -- 29~31 号在二月不存在，"每月 31 号出账"这类设置一年会漏两个月，
    -- 与其在代码里到处兜底（月末退到 28），不如在入口就不允许。
    bill_day INTEGER DEFAULT 0 CHECK(bill_day BETWEEN 0 AND 28),
    due_day INTEGER DEFAULT 0 CHECK(due_day BETWEEN 0 AND 28)
)''',
  // 2. 收支分类表
  '''
CREATE TABLE categories (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    type TEXT NOT NULL CHECK(type IN ('expense', 'income')),
    icon TEXT,
    sort_order INTEGER DEFAULT 0,
    is_archived INTEGER DEFAULT 0
)''',
  // 3. 专项项目表。三个金额列都是「分」，0 表示未设置。
  '''
CREATE TABLE projects (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL,
    initial_investment INTEGER DEFAULT 0,
    budget_cents INTEGER DEFAULT 0,
    profit_target_cents INTEGER DEFAULT 0,
    status TEXT DEFAULT 'active' CHECK(status IN ('active', 'archived')),
    include_in_global INTEGER DEFAULT 0,
    -- 回本口径。CHECK 与迁移里的 DEFAULT 必须一致：
    -- 迁移只能加 DEFAULT，改不了 CHECK，所以新列一律先在迁移里落成
    -- 合法默认值，再由这里收紧取值域。
    break_even_basis TEXT DEFAULT 'fixed' CHECK(break_even_basis IN ('fixed', 'cumulative', 'mixed')),
    created_at INTEGER NOT NULL
)''',
  // 4. 交易明细表。amount 单位：分，恒为正数，方向由 type 决定。
  '''
CREATE TABLE transactions (
    id TEXT PRIMARY KEY,
    amount INTEGER NOT NULL,
    type TEXT NOT NULL CHECK(type IN ('expense', 'income', 'transfer')),
    category_id TEXT REFERENCES categories(id),
    account_id TEXT REFERENCES accounts(id),
    target_account_id TEXT,
    project_id TEXT REFERENCES projects(id),
    date INTEGER NOT NULL,
    note TEXT,
    source_type TEXT DEFAULT 'manual',
    raw_input TEXT,
    tags TEXT,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
)''',
  // 5. 坚果云 WebDAV 同步日志表
  '''
CREATE TABLE sync_logs (
    id TEXT PRIMARY KEY,
    sync_time INTEGER NOT NULL,
    status TEXT NOT NULL,
    file_name TEXT NOT NULL,
    error_message TEXT
)''',
  // 6-8. v3 新增：模板 / 周期账单 / 快照。
  _createTemplates,
  _createRecurringPlans,
  _createSnapshots,
  // 9. v5 新增：周期账单待确认草稿。
  _createRecurringDrafts,
  // 10-11. v6 新增：月度总预算 / 分类预算。
  _createBudgetMonths,
  _createCategoryBudgets,
  // 12. v7 新增：本地操作日志。
  _createOperationLogs,
];

/// v3 新增三张表的建表语句（onCreate 与迁移共用同一份文本）。
///
/// 抽成常量而不是各写一遍：onCreate 和 onUpgrade 写歪一个字，
/// 就会出现「新装的库有列、升级的库没有」这种只在老用户身上炸的 bug。
const List<String> v3TableStatements = <String>[
  _createTemplates,
  _createRecurringPlans,
  _createSnapshots,
];

/// 索引语句（增补，不改变表结构）。
const List<String> createIndexStatements = <String>[
  'CREATE INDEX idx_transactions_date ON transactions(date DESC)',
  'CREATE INDEX idx_transactions_project ON transactions(project_id)',
  'CREATE INDEX idx_transactions_account ON transactions(account_id)',
  'CREATE INDEX idx_transactions_type_date ON transactions(type, date DESC)',
  'CREATE INDEX idx_categories_type ON categories(type, sort_order)',
  'CREATE INDEX idx_sync_logs_time ON sync_logs(sync_time DESC)',
  'CREATE INDEX idx_templates_sort ON templates(sort_order, created_at)',
  'CREATE INDEX idx_recurring_due ON recurring_plans(is_enabled, next_due_at)',
  'CREATE INDEX idx_snapshots_time ON snapshots(created_at DESC)',
  'CREATE INDEX idx_operation_logs_time ON operation_logs(created_at DESC)',
  'CREATE INDEX idx_operation_logs_action ON operation_logs(action, created_at DESC)',
];

/// v3 新增索引（同样 onCreate / 迁移共用）。
const List<String> v3IndexStatements = <String>[
  'CREATE INDEX idx_templates_sort ON templates(sort_order, created_at)',
  'CREATE INDEX idx_recurring_due ON recurring_plans(is_enabled, next_due_at)',
  'CREATE INDEX idx_snapshots_time ON snapshots(created_at DESC)',
];

/// v5 新增表的建表语句（onCreate 与迁移共用同一份文本，理由同 v3）。
const List<String> v5TableStatements = <String>[
  _createRecurringDrafts,
];

/// v5 新增索引。
///
/// 首页横幅每次冷启动都要查「有没有待确认的草稿」，
/// 走 (status, due_at) 就只碰索引不碰表。
const List<String> v5IndexStatements = <String>[
  'CREATE INDEX idx_drafts_status_due ON recurring_drafts(status, due_at)',
];

/// v6 新增表的建表语句（onCreate 与迁移共用同一份文本，理由同 v3）。
const List<String> v6TableStatements = <String>[
  _createBudgetMonths,
  _createCategoryBudgets,
];

/// v6 新增索引。
///
/// 预算页与首页环形都要「查这个月的分类预算」，走 (month) 就只碰索引；
/// 分类预算表已经有 (month, category_id) 的唯一索引，单独再建一个
/// month 索引在 SQLite 里是冗余的 —— 前缀可以复用。所以这里只补一条
/// 真正需要的：按分类反查（分类管理页显示「这个分类有没有预算」）。
const List<String> v6IndexStatements = <String>[
  'CREATE INDEX idx_category_budgets_category ON category_budgets(category_id)',
];

/// v7 新增表的建表语句（onCreate 与迁移共用同一份文本，理由同 v3）。
const List<String> v7TableStatements = <String>[
  _createOperationLogs,
];

/// v7 新增索引。
///
/// 日志页永远是「最近 N 条」，走 created_at DESC 只碰索引；
/// 第二条件 (action, created_at DESC) 是给「只看删除」这类筛选用的 ——
/// 日志条数会随时间涨，全表扫一遍再排序在两年后会明显变慢。
const List<String> v7IndexStatements = <String>[
  'CREATE INDEX idx_operation_logs_time ON operation_logs(created_at DESC)',
  'CREATE INDEX idx_operation_logs_action ON operation_logs(action, created_at DESC)',
];

/// v7 新增列的迁移语句。
///
/// 两处 ADD COLUMN 都带常量默认值，旧行自动落成「现金 / 不设额度」，
/// 与升级前的语义完全一致 —— 升级不会悄悄改变任何已有账户的净值：
/// kind 没有被动过，净值口径只认 kind。
const List<String> v7ColumnStatements = <String>[
  "ALTER TABLE accounts ADD COLUMN subtype TEXT DEFAULT 'cash'",
  'ALTER TABLE accounts ADD COLUMN credit_limit_cents INTEGER DEFAULT 0',
];

/// v8 新增列的迁移语句（信用卡账单周期）。
///
/// 两处 ADD COLUMN 都落成 0 = 没设，与升级前语义一致：升级前所有账户
/// 都没有账单周期这个概念，升级后也不该凭空冒出一个「每月 1 号出账」。
const List<String> v8ColumnStatements = <String>[
  'ALTER TABLE accounts ADD COLUMN bill_day INTEGER DEFAULT 0',
  'ALTER TABLE accounts ADD COLUMN due_day INTEGER DEFAULT 0',
];

/// 版本迁移脚本：key 为目标版本号，value 为升级到该版本要执行的语句。
///
/// v1 为初始版本，无迁移。未来新增字段时在此追加。
const Map<int, List<String>> migrationStatements = <int, List<String>>{
  // v1 -> v2：分类归档位。
  //
  // 用 ALTER TABLE 而不是重建表：SQLite 的 ADD COLUMN 带 DEFAULT 时
  // 是 O(1) 的元数据操作，不重写已有行，也不影响索引。
  2: <String>[
    'ALTER TABLE categories ADD COLUMN is_archived INTEGER DEFAULT 0',
  ],
  // v2 -> v3：账户性质、项目预算与利润目标、模板 / 周期账单 / 快照三张表。
  //
  // 三处 ADD COLUMN 都带常量默认值，旧行自动落成「资产账户 / 不设预算 / 不设目标」，
  // 与升级前的语义完全一致 —— 升级不会悄悄改变任何已有数字。
  3: <String>[
    "ALTER TABLE accounts ADD COLUMN kind TEXT DEFAULT 'asset'",
    'ALTER TABLE projects ADD COLUMN budget_cents INTEGER DEFAULT 0',
    'ALTER TABLE projects ADD COLUMN profit_target_cents INTEGER DEFAULT 0',
    ...v3TableStatements,
    ...v3IndexStatements,
  ],
  // v3 -> v4：项目回本口径。
  //
  // 老项目全部落成 'fixed' —— 升级前它们本来就是「一次性投入 + 看回本进度」
  // 的语义，默认值必须与升级前的行为完全一致，否则用户升级完发现
  // 某个项目的进度条凭空消失了。
  4: <String>[
    "ALTER TABLE projects ADD COLUMN break_even_basis TEXT DEFAULT 'fixed'",
  ],
  // v4 -> v5：周期账单待确认草稿表。
  //
  // 纯新增表，不动任何既有列：升级不会改变任何已有数字或判定。
  5: <String>[
    ...v5TableStatements,
    ...v5IndexStatements,
  ],
  // v5 -> v6：月度总预算 + 分类预算两张表。
  //
  // 纯新增表，不动任何既有列：升级不会改变任何已有数字或判定。
  // 幂等性由 CREATE TABLE 的语义保证 —— 但迁移只会在版本号小于 6 的库上
  // 跑一次，sqflite 用 PRAGMA user_version 记录，重复执行不会发生。
  6: <String>[
    ...v6TableStatements,
    ...v6IndexStatements,
  ],
  // v6 -> v7：账户子类型与信用额度两列 + 本地操作日志表。
  //
  // 顺序有意义：先加列，再建表。反过来也能跑，但「加列失败」比「建表失败」
  // 更可能发生（老库上偶尔有手工改过的 accounts），先跑容易失败的那步，
  // 出错时事务里还没建任何新表，回滚面更小。
  7: <String>[
    ...v7ColumnStatements,
    ...v7TableStatements,
    ...v7IndexStatements,
  ],
  // v7 -> v8：信用卡账单日 / 还款日两列。
  //
  // 纯加列、纯默认值，不新建表也不动索引：迁移期间没有一处数字会变。
  // 注意新装库的 CHECK 约束比迁移严（迁移只能加 DEFAULT，加不了 CHECK），
  // 所以写入路径必须自己夹住 1~28 —— 见 AccountDao.setBillingCycle。
  8: <String>[
    ...v8ColumnStatements,
  ],
};

/// schema 自检清单：列名 -> 期望的 SQLite 类型。
///
/// 只覆盖金额列——它们是唯一会静默出错（不报错、只算错账）的类型变更。
const Map<String, Map<String, String>> expectedColumnTypes =
    <String, Map<String, String>>{
  'accounts': <String, String>{
    'balance': 'INTEGER',
    'credit_limit_cents': 'INTEGER',
    'bill_day': 'INTEGER',
    'due_day': 'INTEGER',
  },
  'projects': <String, String>{
    'initial_investment': 'INTEGER',
    'budget_cents': 'INTEGER',
    'profit_target_cents': 'INTEGER',
  },
  'transactions': <String, String>{'amount': 'INTEGER'},
  'templates': <String, String>{'amount': 'INTEGER'},
  'recurring_plans': <String, String>{'amount': 'INTEGER'},
  'recurring_drafts': <String, String>{'amount': 'INTEGER'},
  'budget_months': <String, String>{'limit_cents': 'INTEGER'},
  'category_budgets': <String, String>{'limit_cents': 'INTEGER'},
};
