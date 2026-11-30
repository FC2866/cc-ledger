# 发布前 CheckList

> 这份文档回答一个问题：**手里这个 commit 能不能上架？**
> 每一条都写成「可以照着做/照着核对」的形式，不写「请注意安全性」这种没法验收的话。
>
> 适用对象：CC记账（`package:ledger`，Flutter，纯本地存储）。
> 当前版本基线：以 `pubspec.yaml` 的 `version:` 行为准，这里不另存一份 —— 抄两份，改漏一处就对不上。

---

## 0. 一页速览（发布前 15 分钟照这个走）

```bash
cd "$(git rev-parse --show-toplevel)"

# ① 静态检查必须 0 error 0 warning
flutter analyze

# ② 全部测试必须全绿（当前基线 1437 例）
flutter test

# ③ 打包配置自检（不依赖 Android SDK）
flutter test test/release_integrity_test.dart

# ④ 真机构建（需要 Android SDK / macOS）
flutter build apk --release --obfuscate --split-debug-info=build/symbols
flutter build appbundle --release
flutter build ipa --release --export-method app-store
```

四步里任何一步不是「全绿」，**不要**进入提审流程。没有例外。

---

## 1. 版本与标识符规范

### 1.1 版本号：语义化 X.Y.Z+Build

```yaml
# pubspec.yaml
version: 0.2.0+6
#        │ │ │ └─ Build Number（Android versionCode / iOS CFBundleVersion）
#        │ │ └─── Patch：修 bug，不改行为
#        │ └───── Minor：加功能，向后兼容
#        └─────── Major：破坏性变更（数据结构 / 备份格式）
```

规则：

| 场景 | 改哪一位 | 示例 |
| --- | --- | --- |
| 修一个显示错位、错别字 | Z | `0.2.0+2` → `0.2.1+3` |
| 新增一个功能页 | Y | `0.1.1+2` → `0.2.0+3` |
| 改了备份 JSON 格式 / 数据库 schema | X | `0.2.0+3` → `1.0.0+4` |
| 仅重新打包（配置变了，代码没变） | 只 +Build | `0.2.0+2` → `0.2.0+3` |

**Build Number 必须单调递增**，且**永远不能回退**。应用商店一旦见过 `+5`，`+4` 就再也传不上去，Android 会直接拒收、iOS 报 "The bundle version must be higher than the previously uploaded version"。

**改了备份格式或数据库 schema 时，必须同步改 `kDatabaseVersion`（lib/core/database/ddl.dart:55）和 `BackupDataEngine.formatVersion`（lib/core/backup/backup_data_engine.dart:94）**，并在 `migrationStatements` 里补上迁移语句。这两个常量各自被 test/release_integrity_test.dart 钉死，改漏了测试会红 —— 这是故意的。

### 1.2 标识符（一旦上架就改不动）

| 平台 | 字段 | 当前值 | 定义位置 |
| --- | --- | --- | --- |
| Android | applicationId | `com.jisuzhang.ledger` | android/app/build.gradle.kts（`namespace` + `defaultConfig.applicationId`） |
| Android | debug 后缀 | `.debug` | 同上，`debug` 构建自动追加，可与正式版共存 |
| iOS | PRODUCT_BUNDLE_IDENTIFIER | `com.jisuzhang.ledger` | ios/Runner.xcodeproj/project.pbxproj（3 处 Debug/Release/Profile） |
| iOS | 测试 target | `com.jisuzhang.ledger.RunnerTests` | 同上 |

发布前逐条核对：

- [ ] Android 与 iOS 的包名**完全一致**（不一致会导致分享链接、深链、后续迁移工具全部失效）
- [ ] `com.jisuzhang.ledger` 未被他人占用（Play Console / App Store Connect 建应用时会直接告诉你）
- [ ] 反写域名归属：`jisuzhang.com` 若不归你所有，商店审核可能要求解释；如有自己域名，建议改成 `com.你的域名.ledger`
- [ ] 已上架后**绝不修改** applicationId / bundle id（改 = 全新应用，老用户拿不到更新，数据也不会跟过去）

### 1.3 展示名称与本地化

| 位置 | 值 | 文件 |
| --- | --- | --- |
| Android 桌面名 | CC记账 | android/app/src/main/AndroidManifest.xml `android:label` |
| iOS 桌面名 | CC记账 | ios/Runner/Info.plist `CFBundleDisplayName` |
| 默认语言 | zh_CN | Info.plist `CFBundleDevelopmentRegion` |
| 支持语言 | zh_CN, en | Info.plist `CFBundleLocalizations` |
| 打包保留语言 | zh, en | build.gradle.kts `resourceConfigurations` |

- [ ] 两端的桌面名一致（用户在两个平台看到不同名字会以为是两个 App）
- [ ] 名称长度 ≤ 6 个汉字（Android 桌面图标下约 11 个字符就会截断）

---

## 2. 密钥与签名安全

### 2.1 铁律

**签名密钥丢了，这个应用就死了。** 不是「重新打包」能解决的死 —— Google Play 允许你换一次上传密钥（需走申诉流程），App Store 则完全不允许，已上架应用将永久无法更新。所以：

- [ ] `android/key.properties` **不进版本库**（.gitignore 已包含）
- [ ] `*.jks` / `*.keystore` / `*.p12` / `*.mobileprovision` **不进版本库**（.gitignore 已包含）
- [ ] `key.properties` 里的密码**不出现在**任何聊天记录、工单、CI 日志、截图里
- [ ] 密钥文件在**至少两个物理位置**离线备份（U 盘 + 加密压缩包放网盘 ≠ 两个位置，网盘会被同步删除）

### 2.2 生成上传密钥（只需做一次）

```bash
cd "$(git rev-parse --show-toplevel)/android"
mkdir -p keys

keytool -genkey -v \
  -keystore keys/upload-keystore.jks \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias upload \
  -dname "CN=JiSuZhang, OU=Ledger, O=JiSuZhang, L=Beijing, ST=Beijing, C=CN"
```

- `-validity 10000` ≈ 27 年。商店要求密钥有效期覆盖应用生命周期，**不要用默认的 90 天**。
- 口令用密码管理器生成 20 位以上随机串，不要用「自己记得住的」。
- 生成后立刻执行 `keytool -list -v -keystore keys/upload-keystore.jks` 记录 SHA-256 指纹，存进离线备份。

### 2.3 配置 key.properties

```bash
cp android/key.properties.example android/key.properties
```

填成：

```properties
storePassword=<20 位随机串>
keyPassword=<同上，或另一个 20 位随机串>
keyAlias=upload
storeFile=../keys/upload-keystore.jks
```

`storeFile` 是**相对 android/ 目录**的路径，写成 `../keys/...` 指向 `android/keys/...`。

- [ ] `flutter build apk --release` 输出里**没有** `[ledger] WARNING: android/key.properties 不存在` 这一行 —— 出现它说明当前用的是 debug 签名，这个包传不上商店
- [ ] 装出来的正式包能覆盖安装升级（同签名才能覆盖；签名不同会报 "App not installed"）

### 2.4 签名方案

build.gradle.kts 已配置：`enableV1Signing=false`、`enableV2Signing=true`、`enableV3Signing=true`。

- V1（JAR 签名）对 minSdk 21+ 已无必要，关掉可缩短安装时间
- V2 是 Android 7.0+ 的必需项
- V3 支持密钥轮换，留着以后有用

### 2.5 iOS 侧

- [ ] Xcode → Signing & Capabilities → Team 已选，Bundle Identifier 为 `com.jisuzhang.ledger`
- [ ] Distribution Certificate（.p12）与 Provisioning Profile 已归档到离线备份
- [ ] App Store Connect 的 App-Specific Password 单独保存（自动上传用），不要与 Apple ID 主密码混用

### 2.6 发布后

- [ ] 打好的 `.apk` / `.aab` 与对应 commit 的 `build/symbols/` **一起归档**。混淆构建（`--obfuscate`）的崩溃栈必须靠 symbol 文件才能还原，丢了等于所有线上崩溃都看不懂
- [ ] 归档目录命名带版本与日期：`release/0.2.0+6_2026-11-29/`

---

## 3. 隐私与数据安全

### 3.1 产品承诺（写进商店描述，也写进代码）

> **所有账目只存在这台设备上。没有账号，没有云端，没有服务器。**

这句话是产品的核心卖点，也是审核时最容易被追问的点。发布前必须能当场自证：

- [ ] 全局搜索 `http` / `https` / `Dio` / `HttpClient`，确认**唯一**的网络出口是坚果云 WebDAV（`lib/core/network/webdav_service.dart`），且**只有用户主动开启自动备份并填入自己的账号**时才会发起
- [ ] 全局搜索 `firebase` / `sentry` / `umeng` / `bugly` / `amplitude` / `mixpanel` / `jpush`，结果必须为空
- [ ] `pubspec.yaml` 的 dependencies 里没有任何统计/推送/广告 SDK
- [ ] 应用在**飞行模式**下完整可用：开荒 → 记账 → 看板 → 平账 → 导出 → 还原，全流程不报错
- [ ] 卸载应用后，本地 `.db` 随之消失（未开启 `allowBackup`，已配置 `android:allowBackup="false"`）

### 3.2 Android 权限白名单

AndroidManifest.xml 当前只声明两项：

| 权限 | 用途 | 是否必需 |
| --- | --- | --- |
| `INTERNET` | 坚果云 WebDAV 备份 | 是（用户主动开启才用） |
| `VIBRATE` | 键盘与保存成功的触感反馈 | 否，但代价为零 |

- [ ] **没有** `CAMERA`（无拍照记账）
- [ ] **没有** `ACCESS_FINE_LOCATION` / `ACCESS_COARSE_LOCATION`
- [ ] **没有** `READ_EXTERNAL_STORAGE` / `WRITE_EXTERNAL_STORAGE` / `MANAGE_EXTERNAL_STORAGE`
- [ ] **没有** `READ_CONTACTS` / `READ_SMS`
- [ ] 四个 `uses-feature` 均为 `required="false"`（否则会把无摄像头设备排除在安装范围外）

这五条由 test/release_integrity_test.dart 的静态断言守着，任何人往 Manifest 里加权限，测试立刻红。

### 3.3 iOS 隐私清单

Info.plist 当前声明：

| 键 | 值 | 说明 |
| --- | --- | --- |
| `NSFaceIDUsageDescription` | 使用面容 ID 快速解锁应用 | 若启用生物识别锁 |
| `NSLocalNetworkUsageDescription` | 用于连接局域网内的备份服务 | 本地网络访问 |
| `NSAppTransportSecurity` | 仅对 `dav.jianguoyun.com` 放开 | 见下 |

- [ ] ATS **没有**全局 `NSAllowsArbitraryLoads=true` 裸奔（当前只在 `NSExceptionDomains` 里为坚果云单独开洞，且限 TLSv1.2+）
- [ ] 若后续接入其他 WebDAV 服务商，按同样方式**逐域**加白，不要图省事改成全局放开 —— 审核会直接打回

### 3.4 数据安全底线

- [ ] 备份文件默认加密（AES-256-CBC + HMAC-SHA256，见 `lib/core/crypto/aes_security_helper.dart`），口令不落盘
- [ ] 数据库金额列全部为 INTEGER（分），不存在浮点误差 —— 由 `AppDatabase._assertMoneyColumns` 在打开库时强制校验
- [ ] 删除账户前检查是否有流水（`canDeleteAccount`），不做级联删除

### 3.5 商店合规材料

- [ ] **隐私政策 URL**：即使不收集任何数据，两家商店都强制要求填一个可访问的页面。内容至少写明：收集什么（无）、存储在哪（用户设备本地）、是否共享（否）、如何删除（卸载应用即删除全部数据）
- [ ] **App Store 隐私标签**：全部选 "Data Not Collected"
- [ ] **Play 数据安全表单**：同样声明不收集、不共享
- [ ] **年龄分级**：财务类工具，通常 3+ / 全年龄
- [ ] **应用截图**：至少 2 张，覆盖看板与记账页，且截图里**不能出现真实账户余额**（用测试数据）
- [ ] **中国区上架**：需要软件著作权证书或备案号；若只发海外，跳过此项

---

## 4. 打包前必备脚本与验收项

### 4.1 四道闸门（缺一不可）

```bash
# 闸门 1：静态分析。要求 0 error 0 warning（info 级的历史遗留可接受）
flutter analyze

# 闸门 2：全量测试。当前基线 1437 例，必须 All tests passed
flutter test

# 闸门 3：打包契约。断言 toMap/fromMap 键名、枚举落库值、表结构、加密头布局、Manifest 权限、proguard 规则
flutter test test/release_integrity_test.dart

# 闸门 4：全链路 E2E。开荒 → 记账 → 看板 → 平账 → 导出 → 清库 → 还原，一分不差
flutter test test/e2e_integration_test.dart
```

闸门 2 已经包含 3 和 4，单列出来是为了出问题时能快速定位是哪一层。

**判据写死，不接受「差不多」：**

| 指标 | 通过标准 |
| --- | --- |
| `flutter analyze` | error = 0 且 warning = 0 |
| `flutter test` | 输出末行含 `All tests passed!`，且失败数为 0 |
| 测试总数 | 不低于上一版本（只增不减，防止「删测试让 CI 变绿」） |

### 4.2 Release 构建

```bash
# Android APK（侧载分发 / 内测）
flutter build apk --release --obfuscate --split-debug-info=build/symbols

# Android App Bundle（Google Play 必需）
flutter build appbundle --release --obfuscate --split-debug-info=build/symbols

# iOS（需 macOS + Xcode）
flutter build ipa --release --obfuscate --split-debug-info=build/symbols --export-method app-store
```

- [ ] 构建输出无 `WARNING: android/key.properties 不存在`
- [ ] `build/symbols/` 已随包归档
- [ ] APK 体积在预期范围（当前资源仅 3 张品牌图，正常 < 25 MB）
- [ ] 用 `aapt dump badging build/app/outputs/flutter-apk/app-release.apk` 核对 versionName / versionCode 与 pubspec 一致

### 4.3 真机冒烟（模拟器不算）

在一台**从未装过本应用**的安卓机 + 一台 iPhone 上，按顺序走一遍：

- [ ] 首装启动：深色底 + 居中 Logo 的启动图，无白屏闪烁
- [ ] 开荒：4 个账户、15 个分类自动就位，总资产 ￥0.00
- [ ] 记一笔支出：数字键盘可点，保存后余额立刻变
- [ ] 记一笔转账：两个账户一增一减，总资产不变
- [ ] 建项目、记项目收支：看板进度条与数字对得上手算结果
- [ ] 手动平账：生成 `system_adjustment` 流水，余额写的是绝对值
- [ ] 导出备份 → 卸载 → 重装 → 导入：金额与流水数完全一致
- [ ] 深色/浅色系统切换：界面跟随，无白底黑字刺眼
- [ ] 系统字体放大到最大：文字不截断、按钮不重叠
- [ ] 飞行模式：全部功能可用，无报错弹窗
- [ ] 杀进程后重进：数据在，页面状态合理

### 4.4 提审前最后一分钟

- [ ] `pubspec.yaml` 的 version 已递增，且 Build Number 大于商店上已有版本
- [ ] 商店描述里的功能与实际一致（尤其别写「云同步」）
- [ ] 截图与当前界面一致（改了 UI 忘换截图是常见打回原因）
- [ ] 隐私政策 URL 能打开（用无痕窗口测，别用登录态）
- [ ] 归档目录已建：`release/<version>_<date>/`，内含 apk/aab/ipa + symbols + 对应 commit hash

---

## 附：这份清单谁在守

| 项 | 守护者 |
| --- | --- |
| 权限不多加 | test/release_integrity_test.dart（静态读 Manifest） |
| 键名不改 | test/release_integrity_test.dart（toMap 键集合 == DDL 列名） |
| 枚举值不改 | test/release_integrity_test.dart（四组枚举逐值断言） |
| 备份格式不破 | test/release_integrity_test.dart + test/e2e_integration_test.dart |
| 金额算不错 | test/e2e_integration_test.dart（全链路算术对账） |
| 版本号规范 | 人工，本文件第 1 章 |

自动化的部分交给测试，剩下的靠这张纸。发布前照着走一遍，比事后回滚便宜得多。
