# 极速记账 · CC记账

**个人离线加密记账 App。Local-first，零后端：没有账号，没有服务器，数据只在你自己的手机上，备份只进你自己的 WebDAV（坚果云实测可用）。**

[![CI](https://img.shields.io/github/actions/workflow/status/FC2866/cc-ledger/ci.yml?branch=main&label=CI)](https://github.com/FC2866/cc-ledger/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter)](https://flutter.dev)
[![Release](https://img.shields.io/github/v/release/FC2866/cc-ledger?label=release&color=success)](../../releases)

| 首页 | 记一笔 | 复盘 |
|---|---|---|
| ![首页](docs/screenshots/home.png) | ![记一笔](docs/screenshots/add-transaction.png) | ![复盘](docs/screenshots/analytics.png) |

更多截图见 [docs/screenshots/](docs/screenshots/README.md)。

---

## 为什么做这个

记账工具最该做到的事，是让人敢把真实的钱记进去。市面上大多数记账 App 要么把数据放在自己服务器上，
要么塞进账号体系、会员墙、广告位。这里反过来：**没有一个金额用浮点数表示，没有一次余额更新不包在事务里，
没有一份备份明文上云**。你甚至可以把手机一直飞行模式用一整年，它照样完整可用。

## 它做什么

| 能力 | 一句话 |
|---|---|
| 多账户 | 微信 / 支付宝 / 银行 / 现金开箱即用，可按类型（储蓄卡 / 信用卡 / 电子钱包 / 投资）算可用额度 |
| 三种记法 | 支出、收入、转账（双账户原子记账，要么都成要么都不成），支持项目归属与标签 |
| 预算 | 月度总额 + 分类上限，首页一条通宽进度条 + 三档健康度 |
| 项目看板 | 给副业单独建项目，看累计收入 / 支出 / 净收益，回本三口径（一次性 / 持续 / 混合） |
| 周期账单 | 每周 / 每月固定日自动到期，一键入账或先生成草稿待确认 |
| 快捷模板 | 常用收支存模板，一键带入再微调 |
| 多维筛选与批量 | 时间 / 类型 / 分类 / 账户 / 项目 / 金额区间 / 关键词组合；批量改归属、账户、分类或删除，事务内原子冲正 |
| 自定义键盘 | 内置四则运算表达式求值（`1200/3+58` 直接出结果），不弹系统键盘 |
| 手动平账 | 实际与账面不符时一键对齐，差额生成 `system_adjustment`，不污染正常账目 |
| 复盘 | 日 / 周 / 月 / 年四档尺度、扇形构成、四维度支出排行、逐月对比、年度回顾 |
| CSV 导入导出 | 认表头不认列序，金额读整数分，坏行单独列出，同名同额同备注自动判重，写入前先存快照 |
| 本地快照 | 关键操作前自动存档，一键回滚到某个时间点 |
| 操作日志 | 每笔改动留一行，按天分组可筛可查；只写本机，**不进备份不同步** |
| 加密灾备 | 一键导出到 WebDAV，退到后台静默备份，可从云端恢复到任意新机器 |
| 自动记账 | Android 无障碍服务读付款页，弹出确认卡；只认微信 / 支付宝的**付款**页，转账红包不算 |
| 语音记账 | 长按说一句话填回输入框（不自动发送，方言和金额必错几个字，留给你看一眼） |
| 示例账本 | 一键载入 3 个月 33 笔演示流水 + 2 个项目 + 本月预算，随时一键移除 |

完整说明与技术选型理由见 [docs/FEATURES.md](docs/FEATURES.md)。

## 隐私与安全

- **零后端**：没有注册、没有登录、没有遥测、没有第三方 SDK 上报。App 里唯一的网络请求就是你自己填的 WebDAV 地址。
- **金额全是整数**：SQLite 里所有金额列为 `INTEGER`，单位「分」。开库时校验列类型，改成 `REAL` 会直接启动失败。
- **备份是密文**：`AES-256-CBC` + `PBKDF2-HMAC-SHA256`（210,000 次迭代，参数写在文件头里）+ `HMAC-SHA256`。
  先验 MAC 再解密，口令错与文件损坏是两个不同的错误提示。
- **口令与 WebDAV 密码分开存**：云端凭据泄露只丢同步权限，备份文件仍是密文。
- **主密钥进 Keystore / Keychain**（`flutter_secure_storage`），不进数据库、不进 SharedPreferences。
- **日志不进备份**：换台机器恢复账本，不会把别人的操作历史一起带过去。

细节见 [docs/DESIGN_NOTES.md](docs/DESIGN_NOTES.md)。

## 技术栈

| 层 | 选型 |
|---|---|
| UI | Flutter 3.50 · Material 3 · 深色模式跟随系统 |
| 状态 | `flutter_riverpod` ^2.6.1（AsyncNotifier + 编译期依赖注入，测试可整体替换容器） |
| 存储 | `sqflite` ^2.4.1（本地关系库，测试用 `sqflite_common_ffi` 跑真库） |
| 密钥 | `flutter_secure_storage` ^11.2.0 |
| 加密 | `encrypt` + `pointycastle` + `crypto` |
| 同步 | `webdav_client` ^1.2.2 |

## 快速开始

环境：Flutter 3.50.1 stable / Dart 3.14.0 以上，Android SDK 21+。国内网络建议先设镜像：

```bash
export PUB_HOSTED_URL=https://pub.flutter-io.cn
export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
```

```bash
flutter pub get
flutter run                      # 真机或模拟器
flutter test                     # 全量用例
flutter analyze                  # 必须 0 error 0 warning
```

打签名包（脚本自定位工程根，工具链走环境变量：`JAVA_HOME` / `ANDROID_HOME` / `GRADLE_USER_HOME` / `FLUTTER_ROOT`）：

```bash
bash tools/build_apk.sh            # 自动 +1 build 号并同步五处引用，产物落 dist/
bash tools/build_apk.sh --split    # 按 ABI 拆分
```

UI 截图门禁（本地跑，CI 上不跑，原因见下）：

```bash
bash tools/shots.sh            # 全量重出到 artifacts/ui_shots/
bash tools/shots.sh --check    # 只比对，有像素差异退出码非 0
```

> **为什么截图不放进 CI**：golden 依赖本机字体渲染与设备像素比，Linux runner 上必然全红。
> 截图是给人和本地提交前自查用的，不是给流水线的。

## 项目结构

```
lib/
├── app/         入口、壳层导航、全局 Provider、主题
├── core/        金额、数据库与 DDL、加密、备份、CSV、WebDAV
├── features/    dashboard / transactions / projects / analytics / budget
│                logs / settings / auto_capture 八个业务域
└── shared/      复用组件与工具
test/            纯函数 / 数据层 / 加密备份 / 网络 / 状态 / UI / 端到端 / 发布完整性
tools/           打包、截图、品牌图生成、PBKDF2 基准
```

完整树见 [docs/PROJECT_LAYOUT.md](docs/PROJECT_LAYOUT.md)。测试分层见 [docs/TEST_BASELINE.md](docs/TEST_BASELINE.md)。

## 已知边界

- **单机单用户**：没有多端冲突解决，靠「一台机器一份数据 + 云端备份覆盖」。两台机器同时记账会互相覆盖。
- **WebDAV 只实测过坚果云**：标准协议理论上通用，各家的路径规范与重名策略有差异。
- **iOS 未接真机验证**：开发环境没有 macOS，代码与工程配置齐全但没跑过真机。
- **自动记账依赖 Android 无障碍服务**：需要用户手动授权，部分 ROM 会限制后台读屏。
- **没有账号体系**：卸载 App 且没做过备份，数据就真的没了。

## 贡献

欢迎 issue 与 PR。动手前请读 [CONTRIBUTING.md](CONTRIBUTING.md)：四道本地门禁（`dart format` / `flutter analyze` /
`flutter test` / 截图自查）、提交信息格式、PR 三问。安全相关问题请走 [SECURITY.md](SECURITY.md)。

## 许可

[MIT](LICENSE) © 2026 FC2866

## 深入阅读

| 文档 | 内容 |
|---|---|
| [docs/README.md](docs/README.md) | 文档总索引：哪些是正式文档、哪些是过程记录 |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | 分层与依赖方向、数据流时序图、原生侧职责、门禁
| [docs/DESIGN.md](docs/DESIGN.md) | 数据模型逐表说明、核心算法、备份加密格式
| [docs/DESIGN_NOTES.md](docs/DESIGN_NOTES.md) | 五条核心设计决策：金额整数、余额事务、纯函数盈亏、加密备份、防抖备份 |
| [docs/FEATURES.md](docs/FEATURES.md) | 全部功能逐条说明与技术选型理由 |
| [docs/USER_GUIDE.md](docs/USER_GUIDE.md) | 使用手册：安装、日常记账、自动记账、备份恢复、常见问题 |
| [docs/WHY.md](docs/WHY.md) | 为什么做这个：三个决定与它不是什么 |
| [docs/LAUNCH.md](docs/LAUNCH.md) | 首次发布文案（V2EX / 少数派 / Reddit）与发布节奏 |
| [docs/MAINTAINING.md](docs/MAINTAINING.md) | 维护节奏：门禁、发版、issue 分流、审 PR 的三条红线 |
| [docs/PROJECT_LAYOUT.md](docs/PROJECT_LAYOUT.md) | 目录结构逐行注释 |
| [docs/TEST_BASELINE.md](docs/TEST_BASELINE.md) | 测试分层、用例分布、analyze info 构成演变 |
| [docs/BUILD_AND_RUN.md](docs/BUILD_AND_RUN.md) | 环境、开发命令、逐批交付记录、发布流程 |
| [docs/RELEASE_CHECKLIST.md](docs/RELEASE_CHECKLIST.md) | 发布前逐条核对清单 |
| [CHANGELOG.md](CHANGELOG.md) | 版本变更记录 |
