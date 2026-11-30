# 架构

> 这份文档回答一个问题：**这个 App 的数据是从哪来、到哪去、中间哪一步可能出错。**
> 目录说明只是索引，真正值得读的是第 3 节的五条设计决策 —— 改动其中任何一条之前，先读完它。

## 1. 一句话架构

Flutter 单端应用，**没有服务端**。所有状态活在本机 SQLite 里，唯一的外部依赖是用户自己的
WebDAV 目录（用来放加密备份）。没有账号、没有遥测、没有远程配置。

```
┌───────────────────────── 手机 ─────────────────────────┐
│  Flutter (Dart)                                        │
│  ┌───────────┐   ┌──────────────┐   ┌───────────────┐  │
│  │ UI 层      │──▶│ Riverpod     │──▶│ DAO 层         │  │
│  │ features/* │◀──│ Provider     │◀──│ *_dao.dart     │  │
│  └───────────┘   └──────────────┘   └───────┬───────┘  │
│         ▲                                   │          │
│         │                          ┌────────▼────────┐ │
│  ┌──────┴────────┐                 │ sqflite          │ │
│  │ 原生通道       │                 │ app_database.db  │ │
│  │ Kotlin        │                 └──────────────────┘ │
│  │ 无障碍 / 语音  │                                      │
│  └───────────────┘                                      │
└──────────────────────────┬─────────────────────────────┘
                           │ HTTPS（只在备份时）
                    ┌──────▼───────┐
                    │ 用户自己的     │
                    │ WebDAV 目录   │
                    │ 加密 .enc 文件 │
                    └──────────────┘
```

## 2. 目录分层

`lib/` 按 `app / core / features / shared` 四层分。`features/` 下每个子目录是一个业务域，
各自带 `data`（模型 + DAO）/ `domain`（纯函数）/ `presentation`（页面与组件）。

完整目录树见 [PROJECT_LAYOUT.md](PROJECT_LAYOUT.md)。这里只讲依赖方向：

```
features/*/presentation  ──▶  features/*/data  ──▶  core/*
        │                        │                  │
        └──────▶ shared/widgets  └──────────────────┘
```

三条硬约束：

1. **`core/` 不 import `features/`** —— 基础设施不认识业务。
2. **`domain/` 里不出现 `BuildContext` 和 `Database`** —— 回本进度、预算健康度这类计算
   都是纯函数，输入是数据、输出是数字，15 个单测就能把边界穷举完。
3. **金额只在 `core/money.dart` 转换** —— 别处一律用「分」的 `int`。

## 3. 五条核心设计决策

完整论证见 [DESIGN_NOTES.md](DESIGN_NOTES.md)。这里是结论版：

| # | 决策 | 一句话理由 |
|---|---|---|
| 1 | 金额全用整数「分」 | `0.1 + 0.2 != 0.3`；差一分钱，用户就再也不信这个 App |
| 2 | `accounts.balance` 是冗余字段，每次变更在事务里原子完成 | 冗余换渲染速度，代价必须用事务兜住 |
| 3 | 项目盈亏用纯函数算，不碰数据库 | 看板与详情共用一份计算，不会互相矛盾 |
| 4 | 备份加密 + 完整性校验（Encrypt-then-MAC） | 同步到自己网盘的是密文；口令错与文件坏是两句不同的提示 |
| 5 | 自动备份是防抖 + 冷却，不是「一改就传」 | 连记五笔不该传五次；只认 `paused`，不认 `inactive` |

## 4. 数据流：从一笔账到一次备份

```mermaid
sequenceDiagram
    participant U as 用户
    participant UI as 记账页
    participant P as Provider
    participant D as TransactionDao
    participant DB as SQLite
    participant S as AutoBackupScheduler
    participant W as WebDAV

    U->>UI: 输入 12+5.5，选分类
    UI->>UI: MathEvaluator 求值 → Money.fromYuan → 1750（分）
    UI->>P: 提交
    P->>D: insertTransaction(tx)
    D->>DB: BEGIN
    D->>DB: INSERT transactions
    D->>DB: UPDATE accounts SET balance = balance - 1750
    D->>DB: COMMIT
    D-->>P: 新流水
    P-->>UI: 刷新列表与汇总
    Note over S: App 退到 paused
    S->>S: 防抖 15s / 冷却 5min 判定
    S->>DB: 导出全表 JSON
    S->>S: PBKDF2 → AES-256-CBC → HMAC-SHA256
    S->>W: PUT backup_YYYYMMDD_HHmmss.enc
```

### 4.1 写一条流水的三条不变式

```
① 金额恒为正，方向由 type 决定（支出 / 收入 / 转账）
② 余额变更与流水写入在同一个 db.transaction 内，要么都成要么都不成
③ 删除走反向冲正；改账走「先冲正旧值 → 覆盖行 → 应用新值」
```

手动平账（`AccountDao.reconcileBalance`）是唯一特例：它直接 insert 流水行而**不**走
`insertTransaction`，再调 `updateBalanceAbsolute` —— 平账的语义是「把余额设成某个值」，
既写调整流水又让它再加减一次就双倍了。

## 5. 数据库

- 版本常量：`lib/core/database/ddl.dart` 的 `kDatabaseVersion = 8`。
- **12 张表**：accounts / categories / projects / transactions / sync_logs / templates /
  recurring_plans / snapshots / recurring_drafts / budget_months / category_budgets / operation_logs。
- 建表语句、索引、迁移脚本全部集中在那一个文件里，`onCreate` 与 `onUpgrade` 共用同一份文本 ——
  两处各写一遍，写歪一个字就会出现「新装的库有列、升级的库没有」这种只在老用户身上炸的 bug。
- **开库自检**：`expectedColumnTypes` 逐列检查金额列必须是 `INTEGER`。谁把 schema 改成
  `REAL`，应用启动就失败，而不是等到某天对账差一分钱才发现。

逐表字段见 [DESIGN.md](DESIGN.md#3-数据库)。

## 6. 原生侧

`android/app/src/main/kotlin/com/jisuzhang/ledger/` 下有 9 个 Kotlin 文件，只做 Dart 做不到的事：

| 文件 | 职责 |
|---|---|
| `PaymentAccessibilityService.kt` | 无障碍服务，监听支付 App 的界面变化 |
| `CandidateTextExtractor.kt` | 把界面节点里的文本抽成候选行，交给 Dart 解析 |
| `AutoCaptureBridge.kt` / `AutoCaptureChannel.kt` | PlatformChannel 桥接 |
| `AutoCapturePrefs.kt` | 原生侧读开关状态（冷启动时 Dart 还没起来） |
| `FloatingConfirmWindow.kt` / `NativeQuickOverlay.kt` | 悬浮确认窗与快捷入口 |
| `VoiceInputChannel.kt` | 语音识别通道（带 generation 代数，防上一实例的临终回调） |
| `PermissionStatusHelper.kt` | 权限状态查询 |

识别逻辑本身在 Dart 侧（`features/auto_capture/`）：原生只负责「看到什么」，判断记不记、
记多少、要不要标待核，全在可单测的 Dart 代码里。

## 7. 测试与门禁

```bash
dart format lib test tools                                        # ① 格式
flutter analyze                                                   # ② 0 error 0 warning
flutter test                                                      # ③ 全绿
bash tools/shots.sh --check                                       # ④ 102 张截图零像素差
```

第 ④ 条只在**本机同平台**有效：金截图对字体渲染敏感，Linux CI 上必然全红，所以
`.github/workflows/ci.yml` 只跑前三道。

测试分层见 [TEST_BASELINE.md](TEST_BASELINE.md)。
