# 五条核心设计决策

> 从旧 README 迁出。这五条是这个账本能不能被信任的全部依据：金额怎么存、余额怎么保证一致、
> 盈亏怎么算、备份怎么加密、自动备份什么时候上传。改动其中任何一条之前，先读这一份。

## 三、五条核心设计决策

### 1. 金额只用整数「分」，浮点数进不了账本

全库所有金额字段（`accounts.balance`、`transactions.amount`、`projects.initial_investment`）
在 SQLite 里都是 `INTEGER`，单位是分。`Money.fromYuan()` 是唯一的元→分入口，做四舍五入后立刻转 int，
之后一路整数加减。

`AppDatabase._assertMoneyColumns()` 在开库时校验这三列确实是 INTEGER 类型 —— 如果有人改 schema 改成 REAL，
应用启动就会失败，而不是等到某天对账差一分钱才发现。

> 为什么不用 `double`：`0.1 + 0.2 != 0.3`。记账软件里差一分钱，用户就再也不信这个 App 了。

### 2. 余额是冗余字段，但每次变更都在事务里原子完成

账户余额可以由流水完全推导出来，但每次渲染首页都 SUM 一遍全表，1000 条流水就卡了。
所以 `accounts.balance` 是一个**落库的冗余字段**，代价是必须保证它和流水永远一致：

```dart
// TransactionDao.insertTransaction / updateTransaction / deleteTransaction
// 全部包在 db.transaction 里：
//   支出 → balance - amount
//   收入 → balance + amount
//   转账 → 转出账户 - amount，转入账户 + amount（同一事务，要么都成，要么都不成）
```

删除流水走**反向冲正**，改流水走「先冲正旧值 → 覆盖行 → 应用新值」，同样在一个事务内。
手动平账（`AccountDao.reconcileBalance`）是个特例：它直接 `insert` 流水行而**不**走
`insertTransaction`，然后调 `updateBalanceAbsolute` —— 因为平账的语义是「把余额设成某个值」，
如果既写调整流水又让它再加减一次余额，就双倍了。这行代码在 `account_dao.dart` 里有注释钉着。

### 3. 项目盈亏用纯函数算，不碰数据库

`ProjectCalculator().calculate(project: ..., transactions: ...)` 输入项目 + 流水列表，
输出 `ProjectMetrics`（累计收入、累计支出、净收益、回本差额、进度、ROI）。没有 IO、没有状态、
不依赖 Provider。好处是：

- 15 个单测就能把回本进度、负数净收益、初始投入为 0 这些边界全穷举一遍；
- 详情页和看板页共用同一份计算，不会出现「列表说回本了，详情说没回本」；
- 转账不计入项目盈亏（钱只是从左手到右手）。

### 4. 备份是加密的，而且自带完整性校验

备份格式（`BackupDataEngine.formatTag = 'ledger-backup'`，`formatVersion = 1`）：

```
┌─ magic 'MY_APP_ENC_V1' (13B)
├─ salt  (16B)  PBKDF2 用
├─ iv    (16B)  AES-CBC 用
├─ ciphertext   AES-256-CBC + PKCS7
└─ HMAC-SHA256 tag (32B)  覆盖前面全部
```

- **密钥派生**：PBKDF2-HMAC-SHA256，默认 10,000 次迭代，派生 256 位。迭代次数是参数不是常量，
  想调到 OWASP 建议的 600,000 次只需改一个实参。
- **Encrypt-then-MAC**：解密前先验 HMAC。口令错抛 `InvalidPasswordException`，文件头魔数不对抛
  `NotAnEncryptedFileException` —— 这两种错误在界面上是两句不同的话，用户知道该重输口令还是换个文件。
- **明文层还有一道校验**：JSON header 里写了 `record_count`，导入时和实际行数比对，不符直接拒收
  （`BackupFormatException`）。文件被截断、被手工改过，都进不来。
- 导入是**一个事务**：先按 `tableOrder.reversed` 清六张表，再按 `tableOrder` 顺序插回去。
  中途失败整体回滚，不会留下半个账本。六张表是 `accounts` / `categories` / `projects` /
  `budget_months` / `category_budgets` / `transactions` —— 预算两张是 V10 才带进来的，
  因为预算是用户自己做的决定，不是能从流水重算出来的派生量。
- **每一行按白名单裁剪**（`_columns`）。白名单里没有的列导出时丢掉、导入时交给 DDL 的 DEFAULT 补，
  这个设计挡掉了 schema 演化带来的未知列，代价是白名单必须和 DDL 逐列同步维护 ——
  漏一列不会报错，只会静默降级（`accounts.kind` 曾经漏过，负债账户导出再导入就变成了资产）。
  `release_integrity_test` 现在逐列比对模型键集合与 DDL 列，`backup_round_trip_test` 用 16 条断言
  验「导出再导入之后还是同一本账」。
- `operation_logs` **刻意不进备份**：日志记的是「这台手机上的操作」，跟着账本搬到另一台机器上，
  那些「谁在什么时候改了什么」就变成了别人的历史。

### 5. 自动备份是防抖 + 冷却的，不是「一改就传」

`AutoBackupPolicy(debounce: 15s, cooldown: 5min)`：

- **防抖 15 秒**：连记五笔，只在停手 15 秒后传一次，不是传五次；
- **冷却 5 分钟**：刚传完又记一笔，不会立刻再传，等冷却结束；
- **触发时机**：只在 App 退到 `paused`（真要走人）时检查。`inactive` 会在下拉通知栏、
  切输入法时疯狂触发，`detached` 时 Dart 侧随时可能已经停了，两者都不算「用户要走了」。

第一次配置坚果云时会强制用户设一个**备份口令**，并且这个口令和 WebDAV 密码分开存 ——
WebDAV 密码泄露只丢同步权限，备份文件仍然是密文。
