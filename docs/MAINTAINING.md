# 维护节奏

> 这份文档写给接手的人，也写给半年后忘了细节的自己。
> 它只回答一个问题：**这个仓库怎么一直保持能用。**

---

## 一、每次改动都要过的四道门禁

顺序不能换。前三道快，最后一道慢。

| # | 命令 | 通过标准 | 大概耗时 |
|---|---|---|---|
| 1 | `dart format lib test tools` | `0 changed`（若有多文件变更，先跑一遍再提交） | 2 s |
| 2 | `flutter analyze` | `error` 与 `warning` 各 0；`info` 不计（当前 708 条） | 4 s |
| 3 | `flutter test` | 全绿，当前基线 **1554 passed / 139 文件** | 70 s |
| 4 | `bash tools/shots.sh` 然后 `bash tools/shots.sh --check` | 102 张逐像素一致 | 6 min |

第 4 道只在**动了界面**时才需要。它依赖本机字体渲染，所以**永远不进 CI**。

CI 只跑前三道里的前两道 + `flutter test`，见 `.github/workflows/ci.yml`。

### CI runner 与本机不一样，两处必须迁就

**时区。** GitHub 的 Ubuntu runner 跑在 UTC，本机在东八区。任何依赖「本地偏移非零」的断言都会在 CI 上翻车：
首跑就是 `test/features/projects/project_daily_chart_test.dart` 那条 `todayStart % Duration.millisecondsPerDay != 0` 挂了，
因为 UTC 里本地零点恰好就是 0 点。

写这类断言时只验证**语义**，不验证**数值特征**：

```dart
// 别写死要求 offset 存在，用区间与构造方式证同一件事
expect(todayStart, lessThanOrEqualTo(now.millisecondsSinceEpoch));        // 没取到未来
expect(now.difference(DateTime.fromMillisecondsSinceEpoch(todayStart)),
       lessThan(const Duration(days: 1)));                                // 没取到昨天
expect(DateTime.fromMillisecondsSinceEpoch(todayStart).isUtc, isFalse);   // 走的是本地构造
if (now.timeZoneOffset != Duration.zero) { /* 有偏移的机器上再顺带证一次 */ }
```

**字体与像素比。** Linux runner 的字体渲染与 Windows 不同，golden 截图必然全红 —— 所以第四道门禁永不进 CI。

---

## 二、发布一个版本

```bash
bash tools/build_apk.sh
```

这一个命令做完全部：

1. 把 `pubspec.yaml` 的 build 号 +1（语义版本 patch 位不改，手动改）
2. 同步五处版本号，并逐处回读校验（`pubspec.yaml` / 设置页 `kAppVersion` / 备份引擎 `appVersion` ×2 / README / 发布清单）
3. 构建 release APK，收产物到 `dist/ledger-<version>-release.apk`，删掉旧包
4. 同步 `dist/安装说明.md` 的版本号、包名、大小、MD5、SHA-256
5. `apksigner verify -v --print-certs` 验签，输出证书指纹

跑完必须人工确认三件事：

- **证书 SHA-256 与上一版一致**（否则老用户无法覆盖安装）
- 包大小没有异常膨胀（当前 65.40 MB / 68,576,722 字节）
- `grep -rn '0\.5\.[0-9]*+' README.md docs/RELEASE_CHECKLIST.md` 五处已同步

然后：

```bash
git add -A && git commit -m "chore: release 0.5.x+NN"
git tag -a v0.5.x -m "v0.5.x"
git push origin main && git push origin v0.5.x
gh release create v0.5.x dist/ledger-0.5.x+NN-release.apk \
  --notes-file docs/RELEASE_NOTES_v0.5.x.md --latest
```

---

## 三、CHANGELOG 怎么写

Keep a Changelog 格式，只写三件事：**用户能感知的变化、修了哪个具体的错、破坏性变更**。

```markdown
## [0.5.7] - 2026-xx-xx

### 新增
- 一句话说清用户能做什么新的事

### 修复
- 现象 + 真因。写「长按说话已松手还在录，因为同一手势挂了两套判定」，不写「修复语音问题」

### 破坏性变更
- 有就写，没有就删掉这一节
```

**不要把内部重构写进 CHANGELOG。** 用户不关心你把 State 挪进了 provider。

---

## 四、issue 怎么处理

| 标签 | 什么时候用 |
|---|---|
| `bug` | 能复现的功能错误。**必须先要版本号 + 机型 + 复现步骤**，缺任一项就是 `question` |
| `enhancement` | 新功能建议。不承诺排期，只承诺「会看」 |
| `question` | 用法疑问、装不上、不知道怎么备份 |
| `good first issue` | 边界清楚、不需要懂全部架构、半小时能改完的 |
| `wontfix` | 与「零后端」定位冲突的请求（云同步、账号体系、社交功能）一律归这里，附一句理由 |
| `documentation` | 文档错误或缺失 |
| `performance` | 卡顿、启动慢、内存问题 |

**响应时限**：安全相关 7 天（见 `SECURITY.md`），普通 issue 尽力而为但**不要承诺 SLA**——承诺了做不到，比不承诺更伤人。

---

## 五、PR 怎么审

三个必答问题（`.github/PULL_REQUEST_TEMPLATE.md` 里已列）：

1. 改了什么，为什么
2. 怎么验证的（有没有新增测试）
3. 跑过哪几道门禁

除此之外只看三件事：

- **金额是否仍用整数「分」** —— 任何 `double` 参与金额运算的 PR 直接打回
- **跨表写入是否在事务里** —— 转账、批量操作、平账这三处尤其
- **有没有引入联网** —— 这是这个项目的立身之本，任何新的网络请求都要在 PR 里说明去向

---

## 六、依赖更新

Dependabot 每周一开 PR（`.github/dependabot.yml`）。

处理原则：

- **patch / minor 直接合**（Flutter SDK 与 sqflite 除外，要先跑全量测试）
- **major 先读 changelog**，判破坏性变更，不盲合
- **`flutter` SDK 版本钉死在 CI 里**（`FLUTTER_VERSION: "3.50.1"`），升之前在本地跑完四道门禁

---

## 七、什么时候该停下来

这四条是这个项目的边界，越过去就变成另一个产品了：

1. **要加服务器** —— 不加。加了就不是它了。
2. **要加账号体系** —— 不加。
3. **要把数据发到第三方做分析** —— 不做。AI 分析是用户主动开、且只发脱敏分类统计。
4. **要做付费墙** —— 不做。MIT 已经授权出去了，改不了。

有人提这些需求时，用 `wontfix` 关掉并附一句理由。**不要**为了礼貌而含糊。

---

## 八、每季度的体检

- [ ] `git ls-files | wc -l` 有没有异常膨胀
- [ ] `du -sh .git` 是否仍小于 20 MB（当前 9.3 MB）
- [ ] `flutter analyze` 的 `info` 数量有没有失控（当前 708）
- [ ] `dart pub outdated` 看一眼哪些卡住了
- [ ] README 里的版本号、用例数、包大小是否仍是真值
- [ ] Actions 最近 20 次运行有没有反复红的 job

最后一条尤其重要：**CI 红了三次以上的 job，要么修，要么删掉。** 常年红的 CI 等于没有 CI。
