# 参与贡献

谢谢愿意看这份文件。这个项目很小，作者一个人维护，所以流程尽量短：**提之前先搜，改完先跑门禁，PR 描述三句话**。

## 提 Issue 之前

1. 先用关键词搜一遍 [已有 Issue](../../issues?q=is%3Aissue)。同一个问题在同一个地方讨论，比开三个新帖有用。
2. 确认版本：设置页底部有 `0.5.6+76` 这样的版本号，报问题时请带上。
3. 能自己跑起来就先跑一遍：

```bash
flutter --version          # 需要 3.50.x / Dart 3.14.x
flutter pub get
flutter analyze
flutter test
```

## 四道门禁（本地提交前必跑）

顺序不能换，后面的会依赖前面的结果：

| # | 命令 | 通过标准 |
|---|---|---|
| 1 | `dart format lib test tools` | 输出 `0 changed`。格式化先做，否则后面 analyze 的行号会跳 |
| 2 | `flutter analyze` | **error 与 warning 都必须为 0**（info 允许存在，当前基线 708 条 info） |
| 3 | `flutter test` | 全绿。当前基线 1554 passed / 0 failed |
| 4 | `bash tools/shots.sh` 然后 `bash tools/shots.sh --check` | `--check` 退出码 0。只改逻辑没动 UI 时这一步通常也是过的 |

第 4 步的细节：`shots.sh` 会把 102 张关键界面重出到 `artifacts/ui_shots/`，`--check` 只做像素比对不写文件。
**这批 golden 不进 CI** —— 它们依赖宿主机的字体渲染与设备像素比，Linux runner 上会全红。它是提交前的自查，
不是流水线门禁。

## 改代码的约定

- **金额永远是整数分。** 不要引入 `double` 参与金额计算，不要在 SQLite 里把金额列改成 `REAL`。数据库打开时会断言
  列类型，改错不是「精度有点问题」而是启动直接失败。
- **余额变动必须在一个事务里。** 写流水、改余额、写操作日志三件事要么一起成，要么一起回滚。
- **跨页存活的状态放 provider，页面私有状态放 State。** 放在 State 里而在 `dispose()` 里忘了清，就会出现
  「切页回来还停在批量态」这类问题。注释写了要清，就得真清。
- **原生侧（Kotlin）改完要在真机上验。** 模拟器上无障碍服务的行为和真机不一样。
- **新增依赖要说明理由。** 这个项目的卖点之一是零后端、无第三方 SDK，多一个依赖就是多一份隐私表面积。

## 提交信息

```
<类型>: <一句话，中文，说清改了什么>
```

类型用这几个：`feat` / `fix` / `refactor` / `test` / `docs` / `chore` / `perf`。

例：
- `fix: 长按语音被 onTap 抢走，改成 Listener + 400ms 定时器`
- `docs: README 拆成 FEATURES / PROJECT_LAYOUT / DESIGN_NOTES`

## 提 PR

开 PR 时回答三个问题就够（模板里已经列好）：

1. 改了什么，为什么改？
2. 怎么验证的？（跑了哪些测试、在什么设备上试过）
3. 有没有破坏性变更？（数据库结构、备份格式、Android 权限）

第一次贡献的话，从标了 `good first issue` 的开始。

## 分支与合并

主分支是 `main`，始终可构建、可跑通全量测试。改动走 `feat/xxx`、`fix/xxx` 这样的短分支，
合并后删除。CI 会在 PR 上跑 format / analyze / test 三项，红了先修再说。

## 报告安全问题

不要开公开 Issue，按 [SECURITY.md](SECURITY.md) 走。

## 行为准则

参与本项目即视为同意 [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md)。
