# 开源规划 · 记账（Ledger）

> 这份文档是本项目从「本地私有仓库」走到「GitHub 上可被信任、可被贡献的开源项目」的全程路线图。
> 每一阶段都有明确的产物和验收标准，做完一项勾一项。执行时以本文档为准，不临时改道。

---

## 0. 怎么用这份文档

- **阶段不可跳**：阶段一没做完就碰阶段四，等于把 1.9GB 垃圾和真实姓名推上公网，且无法回滚。
- **每个任务都有验收**：不是「做过了」，是「能用一个命令证明做完了」。
- **六个决策先拍板**（第 2 节）：这六项决定了后面所有文件的写法，先定再动手。

---

## 1. 现状体检（2026-12-12 实测）

### 1.1 体积：1.9GB 里只有 12MB 是源码

| 目录 | 体积 | 是否该进仓库 |
|---|---|---|
| `build/` | 1.4G | 否，已 gitignore |
| `build_locked_16276/` | 348M | 否，**未 gitignore** |
| `dist/` | 66M（含 65M APK） | 否，已 gitignore，改走 Release 附件 |
| `tools/` | 43M（其中 `ui_shots/failures` 42M） | 部分，**failures 必须清** |
| `artifacts/` | 25M（102 张截图） | 否，已 gitignore，精选后进 docs |
| `lib` + `test` + `android` + `ios` + `assets` + `docs` | ≈ 12M | 是 |

结论：真正的源码量很小，膨胀全部来自过程产物。**开源第一件事不是写 README，是把这 1.9GB 挡在门外。**

### 1.2 git：一个提交，541 处未提交改动

- 提交历史：仅 `5af2293 chore: 首次纳入版本控制（Flutter 记账 App，401 个文件）`
- 工作区：209 个已修改 + 332 个未跟踪 = **541 处改动没进版本控制**
- 远端：**空**
- 分支：`main`
- 已跟踪文件：401 个
- 提交身份：`FC2866 <130945448+FC2866@users.noreply.github.com>`（GitHub noreply 邮箱，可直接用于公开提交，不泄漏真实邮箱）

**关键判断**：只有一个提交，意味着历史零价值、零包袱。最省事的做法不是 `filter-repo` 清洗历史，而是**把这一条提交直接 amend 成干净树** —— 历史仍然是「1 个 Initial commit」，但内容全是清理后的。

### 1.3 会误提交的八类垃圾

`.probe_*` 全系列（png / mp4 / xml / 目录，12 项）、`.tmp-shots/`、`.tmp_fmt/`、`.tmp_summary.txt`、`_dom.png`、`_push_via_api.mjs`（**另一个项目的推送脚本，与记账无关**）、`build_locked_16276/`、`tool/`（与 `tools/` 重复）。

### 1.4 必须处理的泄漏点

| 类型 | 位置 | 处理 |
|---|---|---|
| 真实姓名（个人收款人） | `README.md` 1 处、`test/features/auto_capture/auto_capture_test.dart` 3 处、`CandidateTextExtractor.kt` 1 处 | 已换成「王小明（**明）」占位名 |
| 本机绝对路径 | `tools/build_apk.sh`、`tools/gen_branding.py`、`tools/shots.sh`、`docs/RELEASE_CHECKLIST.md:14` 与 `:106`、`docs/UI_SHOTS.md`、`docs/MOTION_PLAN_V1.md`、`android/gradle.properties:7` 注释 | 已改成脚本自定位 + 环境变量 |
| 签名字段 | `android/key.properties`（未入库，正确）、`keys/upload-keystore.jks`（未入库，正确） | 保持不入库，只留 `.example` |
| 开发方式泄漏 | `个人离线加密记账 App (MVP) 全栈工程设计与需求主文档.md` 开头是「System Prompt for DeepSeek / Coding Agent」 | 重写为 `docs/DESIGN.md`，去掉提示词头 |

### 1.5 缺失的开源门面（七类全无）

`LICENSE` / `CHANGELOG` / `CONTRIBUTING` / `SECURITY` / `CODE_OF_CONDUCT` / `.github/`（Issue 模板、PR 模板、CI）—— `ops_glob` 全部返回空。

### 1.6 文档口径互相矛盾（六处）

| 项 | 一处说 | 另一处说 | 真值 |
|---|---|---|---|
| 用例数 | README:302 写 1437 | README:11 写 1545 | 实测 **1554** |
| 启动底色 | README:372 写 `#0F1115` | pubspec 写 `#F6F7FA` / 深色 `#0E0E10` | pubspec 为准 |
| PBKDF2 迭代 | README:383 写 10,000 且不写文件头 | 安装说明写 210,000 且写进文件头 | **以代码为准**，需现场核 |
| 金额类型 | 主文档 DDL 用 `balance REAL` | README 宣称整数「分」 | 整数分 |
| 版本基线 | `0.5.6+76` | 发布清单示例仍写 0.2.0+6 | 0.5.6+76 |
| Dart SDK | `>=3.6.0 <4.0.0` | README 环境段写 Dart 3.14.0 | 以 pubspec 为准 |

---

## 2. 六个必须先拍板的决定

| # | 决定 | 推荐 | 理由 |
|---|---|---|---|
| D1 | **许可证** | **MIT** | 最容易被采用、最省心；本项目的价值在代码与设计，不在品牌。若要防闭源商用改 AGPL-3.0，但会挡住一部分企业用户。 |
| D2 | **仓库名** | `FC2866/cc-ledger` | `ledger` 太泛（GitHub 上有大量同名）；`cc-ledger` 与 Android label「CC记账」对应，好搜。 |
| D3 | **applicationId 是否改** | **保留 `com.jisuzhang.ledger`** | 改包名 = 老用户无法覆盖升级、签名配置全部作废。开源不改包名，README 里说明来源即可。 |
| D4 | **那份中文设计主文档** | **重写为 `docs/DESIGN.md`**，原文移入 `docs/history/` 或直接不进仓库 | 原文开头是写给 AI 的系统提示词，且 DDL 已过期（`REAL`），直接公开既暴露开发方式又误导读者。 |
| D5 | **`dist/安装说明.md`（1349 行）** | 拆两份：`docs/USER_GUIDE.md`（去掉版本流水号）+ Release notes | 它是很好的用户手册，但混着「这一版带来了什么」的迭代记录，开源仓库里应只留稳定部分。 |
| D6 | **pubspec 里的 `gh-proxy.com` 镜像** | **保留 + 加注释** | 国内贡献者构建 sqlite3 需要它；注释说明海外可删，避免被当成可疑代理。 |

> 其余默认项（无需拍板，除非你要改）：英文 README 要、Issues 开、Discussions 开、Wiki 关、分支保护 main、CI 只跑 format/analyze/test（**不跑截图 golden**）。

---

## 3. 五阶段总览

| 阶段 | 目标 | 任务数 | 验收 |
|---|---|---|---|
| 一 · 仓库卫生 | 从 1.9GB / 541 改动，变成可公开的干净树 | 8 | `git status` 干净；`du -sh .git` < 10M；全库无真实姓名、无本机路径 |
| 二 · 门面七件套 | 让人一眼看懂、敢用、知道怎么贡献 | 10 | 十份标准文件齐备；README < 10K；CI 绿 |
| 三 · 代码侧改造 | 让外部机器能构建、能跑测试 | 7 | 在干净环境按 README 能 `flutter test` 全绿 |
| 四 · 首次公开发布 | 仓库上线、打第一个 Release | 6 | GitHub 上能 clone、能下载 APK、Actions 绿 |
| 五 · 发布后运营 | 让人找得到、留得住 | 5 | README 有 badge；首个 issue 模板可用 |

---

## 4. 阶段一 · 仓库卫生（8 项）

### T1.1 补全 `.gitignore`
在现有 72 行基础上，追加一段「本地调试与过程产物」：

```gitignore
# ── 本地调试与过程产物（勿入库）──
.probe_*
.tmp-shots/
.tmp_fmt/
.tmp_summary.txt
_dom.png
_session_raw.jsonl
build_locked_*/
tool/

# golden 比对失败产物：每次跑测试自动生成，几十 MB，绝不入库
tools/ui_shots/failures/
```

> `dist/`、`artifacts/`、`keys/` 已在原 .gitignore 中，不动。

### T1.2 删除无关文件
- `_push_via_api.mjs` → 这是 `dsh-trending` 项目的推送脚本，移出仓库（不要只删除，先移到项目外备份）。
- `_dom.png`、`.probe_*`、`.tmp-shots/`、`.tmp_fmt/`、`.tmp_summary.txt` → 直接删。
- `build_locked_16276/`（348M）→ 删。
- `tools/ui_shots/failures/`（200 文件 42M）→ 删，并已由 T1.1 挡住。
- `tool/`（与 `tools/` 重复的 `ui_shots`）→ 删。

### T1.3 替换真实姓名
- `README.md`：1 处 → `收款人`
- `test/features/auto_capture/auto_capture_test.dart`：3 处 → `收款人`（断言里的文本同步改，跑测试确认）

### T1.4 清除本机绝对路径
- `tools/build_apk.sh`：`SRC` 改为 `SRC="$(cd "$(dirname "$0")/.." && pwd)"`；`JAVA_HOME` / `ANDROID_HOME` / `GRADLE_USER_HOME` 改为「环境变量优先，缺省用当前值并打印提示」。
- `docs/RELEASE_CHECKLIST.md:14` 与 `:106`：`cd "<本机绝对路径>"` → `cd "$(git rev-parse --show-toplevel)"`。
- `android/gradle.properties:7`：注释里的具体路径改成「项目路径含非 ASCII 字符时会失败」。

### T1.5 收敛提交历史
```bash
git add -A
git commit --amend -m "chore: 初始化仓库（Flutter 离线加密记账 App）"
```
把唯一那条提交重写成干净树。**执行前先 `git bundle create ../ledger-backup.bundle --all` 备份**。

### T1.6 核验无密钥入库
```bash
git ls-files | grep -Ei 'keystore|jks|key\.properties$|p12|\.env'
# 期望：只输出 android/key.properties.example
```

### T1.7 核验无超大文件
```bash
git ls-files -z | xargs -0 du -k | sort -rn | head -20
# 期望：最大不超过 3MB（截图/图标）
```

### T1.8 验收
- `git status` 干净
- `du -sh .git` < 10M
- 全库搜「本机盘符路径 + 本机工具链目录名 + 本机项目所在的上级目录名」三组关键字，`--exclude-dir=.git --exclude-dir=build` 后无输出（本轮实测：只剩本行自身这条说明）

---

## 5. 阶段二 · 门面七件套（10 项）

| # | 文件 | 要点 |
|---|---|---|
| T2.1 | `LICENSE` | 按 D1 选定；MIT 则填 `Copyright (c) 2026 FC2866`。 |
| T2.2 | `README.md`（重写，目标 8K） | 见下方结构。**旧 README 的「三、五条核心设计决策」「四、测试基线细目」「五、阶段交付记录」整体迁到 `docs/`，不删只移。** |
| T2.3 | `README.en.md` | 英文版，结构一致。GitHub 生态里英文 README 直接决定 star 数。 |
| T2.4 | `CHANGELOG.md` | Keep a Changelog 格式；首条 `[0.5.6] - 2026-12-xx`，把 V52/V53 两批修复写进去（付款页 0.01、给我 20 块、长按语音、流水段统一、底栏消失、长按被打断）。 |
| T2.5 | `CONTRIBUTING.md` | 四道门禁（format / analyze / 全量 test / 截图，截图仅本地）、提交信息格式、PR 要求。 |
| T2.6 | `CODE_OF_CONDUCT.md` | Contributor Covenant 2.1 中文版。 |
| T2.7 | `SECURITY.md` | 报告渠道（私密 issue 或邮箱）、支持版本、**已知安全边界**（PBKDF2 参数、WebDAV 只测坚果云、无服务端故无远端攻击面）。 |
| T2.8 | `.github/ISSUE_TEMPLATE/` | `bug_report.yml`（含设备/系统版本/是否开无障碍服务/是否开悬浮窗）、`feature_request.yml`、`config.yml`（关掉空白 issue）。 |
| T2.9 | `.github/PULL_REQUEST_TEMPLATE.md` | 三问：改了什么、怎么验证的、跑过哪几道门禁。 |
| T2.10 | `.github/workflows/ci.yml` + `dependabot.yml` | CI：`dart format --set-exit-if-changed` → `flutter analyze` → `flutter test`。**不跑 `shots.sh`**（golden 依赖本机字体渲染，Linux runner 上必然全红）。 |

### README 新结构（旧版 52.9K → 新版 ≤10K）

```
1. 标题 + 一句话定位 + 4 个 badge（CI / License / Release / Flutter）
2. 三张截图（docs/screenshots/ 精选）
3. 为什么做这个（100 字，回答「又一个记账 App？」）
4. 功能（表格，18 项，保留原表但压缩说明）
5. 隐私与安全（重点章节：零后端、AES-256-CBC + PBKDF2、备份只进你自己的 WebDAV）
6. 技术栈（表格）
7. 快速开始（环境 / 构建 / 测试 / 截图门禁）
8. 项目结构（代码块）
9. 已知边界（诚实列出：单机单用户、iOS 未接真机、WebDAV 只测坚果云、PBKDF2 参数）
10. 贡献 / 许可 / 致谢
→ 深入阅读：docs/DESIGN.md · docs/ARCHITECTURE.md · docs/USER_GUIDE.md · CHANGELOG.md
```

### 截图精选
从 `artifacts/ui_shots/` 的 102 张里挑 8 张（首页 / 记一笔 / 复盘四段 / 流水 / 预算 / 备份），压成宽 780 的 png 放 `docs/screenshots/`，README 里放 3 张、其余在 `docs/screenshots/README.md` 索引。

---

## 6. 阶段三 · 代码侧改造（7 项）

| # | 项 | 改动 |
|---|---|---|
| T3.1 | `pubspec.yaml` description | 改英文：`A local-first, zero-backend personal ledger. AES-256 encrypted backups to your own WebDAV.` |
| T3.2 | sqlite3 hook 注释 | 在 `gh-proxy.com` 那行上方加注释：默认走国内镜像加速，海外用户可删掉前缀。 |
| T3.3 | `tools/build_apk.sh` 参数化 | T1.4 已完成：`SRC` 自定位、`BUILD_DIR` 落 `$TMPDIR/ledger_apk`、`JAVA_HOME`/`ANDROID_HOME`/`GRADLE_USER_HOME` 环境优先、apksigner 取 build-tools 最大版本；再补：非 Windows 直接 `flutter build apk`。 |
| T3.4 | `tools/shots.sh` | 已在 T1.4 完成：flutter 定位只剩 `FLUTTER_ROOT/bin/flutter` → `PATH` 里的 `flutter` → 报错退出。 |
| T3.5 | 版本号单一来源 | 现在 `build_apk.sh` 用 sed 改五处（pubspec / settings_screen.dart / backup_data_engine.dart ×2 / README / RELEASE_CHECKLIST）。改成「`pubspec.yaml` 是唯一真源，界面版本号用 `package_info_plus` 读，或生成 `lib/generated/version.dart`」。README 与清单不再写死版本号。 |
| T3.6 | `docs/ARCHITECTURE.md` | 从旧 README 的「目录结构」+「五条核心设计决策」提炼，补数据流图（Mermaid）。 |
| T3.7 | `docs/DESIGN.md` | 按 D4 重写：去掉 system prompt 头，DDL 改成当前真实 schema（从 `lib/**/database*.dart` 导出）。 |

---

## 7. 阶段四 · 首次公开发布（6 项）

### T4.1 在 GitHub 建仓
- Owner `FC2866`，Name 按 D2，**Public**，**不要**勾选任何初始文件（README/LICENSE/gitignore 都不要）。
- 建完立刻记下 URL。

### T4.2 配置远端并推送
```bash
git remote add origin git@github.com:FC2866/cc-ledger.git
git branch -M main
git push -u origin main
```
> 若 HTTPS 推不上去（本项目历史上遇到过 TLS 问题），改用 SSH；仍不行再用 Git Data API 推送。

### T4.3 仓库设置
- Description：`Local-first, zero-backend personal ledger. Encrypted backups to your own WebDAV. Flutter · 1554 tests.`
- Topics：`flutter` `ledger` `personal-finance` `offline-first` `privacy` `encryption` `webdav` `android` `material3` `riverpod`
- 开启 Issues、Discussions；关闭 Wiki、Projects（暂时）。
- 分支保护 `main`：要求 PR + CI 通过。
- Social preview：用 `artifacts/brand_preview.png` 或重做一张 1280×640。

### T4.4 打 tag + Release
```bash
git tag -a v0.5.6 -m "v0.5.6"
git push origin v0.5.6
```
Release 正文 = `CHANGELOG.md` 首条 + 安装说明摘要；附件上传 `ledger-0.5.6+76-release.apk`（65.4MB，远低于 GitHub 2GB 单文件上限）+ SHA256。

### T4.5 校验 Actions
CI 第一次跑必须绿。若 `flutter test` 在 Ubuntu runner 上因字体/时区失败，按失败项修（常见：golden 测试要在 CI 里排除、时区相关断言要固定 `TZ`）。

### T4.6 冷启动验收
换一台干净机器（或 `docker run ubuntu`）按 README 走一遍：`flutter pub get` → `flutter test` → 全绿，才算真的能被人用。

---

## 8. 阶段五 · 发布后运营（5 项）

| # | 项 | 做法 |
|---|---|---|
| T5.1 | README 顶部 badge 生效 | CI / License / Release / Flutter 四个，指向真实链接 |
| T5.2 | 写一篇「为什么我做了这个」 | 放 `docs/WHY.md` 并在 README 链；比功能列表更能换 star |
| T5.3 | issue 分流标签 | `bug` / `enhancement` / `question` / `good first issue` / `wontfix` |
| T5.4 | 首次发布渠道 | V2EX / 少数派 / Reddit r/FlutterDev —— 重点讲「零后端 + 备份进自己网盘」，不要讲功能数量 |
| T5.5 | 定期维护节奏 | 每批改动走四道门禁 + CHANGELOG + tag；不追 star，追 issue 关闭率 |

---

## 9. 风险清单（八条坑，按踩到的概率排序）

1. **把 `build/` / `build_locked/` 推上去** → 仓库变 1.9GB，GitHub 直接拒收或 clone 一分钟。**T1.1/T1.2 必须先做完。**
2. **golden 截图进 CI** → Linux runner 字体渲染与 Windows 不同，102 张全红，CI 永远红。**CI 只跑 format/analyze/test。**
3. **真实姓名 / 本机路径进历史** → amend 之前必须清；amend 之后发现还要再改，就得 force push（此时还没公开，无所谓，但公开后就麻烦了）。
4. **keystore 误入库** → 谁拿到都能给你发「更新」，用户的加密备份密码会被钓鱼。`.gitignore` 已有 `keys/` `*.jks`，T1.6 必须核验。
5. **APK 当仓库文件提交** → 65MB × 每次改动，仓库半年就废。**只走 Release 附件。**
6. **`publish_to: "none"` 忘了留** → `flutter pub publish` 会推到 pub.dev，包名 `ledger` 已被占。
7. **README 里的过期数字** → 1437 例 vs 1554 例这种矛盾会让第一个访客立刻失去信任。发布前用脚本核一遍数字。
8. **许可证与品牌名冲突** → 代码 MIT，但「CC记账」名称与图标不随之授权；在 README 末尾加一句商标声明即可。

---

## 10. 排期建议

| 批次 | 内容 | 预估 |
|---|---|---|
| 第 1 批 | 阶段一全 8 项 + 验收 | 一次会话内可完成 |
| 第 2 批 | 阶段二 T2.1–T2.7（LICENSE / README 中英 / CHANGELOG / CONTRIBUTING / CoC / SECURITY） | 一次会话 |
| 第 3 批 | 阶段二 T2.8–T2.10（.github 全套）+ 阶段三全 7 项 | 一次会话 |
| 第 4 批 | 阶段四全 6 项（建仓 → 推送 → Release → CI 绿） | 需要你在 GitHub 侧配合 |
| 第 5 批 | 阶段五（运营） | 长期 |

---

## 附：执行原则

1. **每批改动结束都跑四道门禁**：`dart format` → `flutter analyze`（error/warning 为 0）→ `flutter test` 全量 → `bash tools/shots.sh` 后 `--check`。
2. **删文件前先备份**：`_push_via_api.mjs`、中文设计主文档、旧 README 都要先存到仓库外。
3. **提交信息用 Conventional Commits**：`chore:` / `docs:` / `feat:` / `fix:` / `ci:`。
4. **不追功能，追「能被别人跑起来」**：开源第一版的成功标准是「陌生人 clone 下来 10 分钟能跑通测试」，不是功能多。
