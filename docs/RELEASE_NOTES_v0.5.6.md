## CC记账 v0.5.6 — 第一个公开版本

个人离线加密记账 App。**零后端**：没有账号、没有服务器、没有遥测，数据只在你自己的手机上，备份只进你自己的 WebDAV。

### 这一版带来什么

**新增**
- 复盘页「流水」段与另外三段共用同一套页头 + 月/年步进器 + 分段控件。月份只有一处能翻，流水列表跟着复盘页的周期走（`linkedStartMs` / `linkedEndMs`）。

**修复**
- **点全选后切页，底栏再也不回来**：底栏按「选中集合非空」收起，而集合活在 provider 里跨页存活，流水页 State 的 `dispose()` 只写了 `super.dispose()`。批量态搬进 `batchModeProvider`，壳层加兜底：不在「复盘 → 流水」这一段就 `exit()`。
- **长按语音被自己打断成短按**：同一个 `GestureDetector` 上 `onTap` 与 `onLongPressStart/End` 并存，长按成立前的抖动先触发 `onLongPressCancel`，抬手又走 `onTap`。换成 `Listener` 读指针事件、400ms 定时器判长短。
- **流水段看起来像被放大了一圈**：补回 16 的横向内边距，合计与筛选 / 批量两颗图标挤进同一行。
- 微信 0.01 的个人收款成功页一笔都没记上（`if (line.length > 40) continue` 把整屏 contentDescription 连坐丢掉）
- 「我朋友给我 20 块钱现金」被记成支出（方向靠句式认，不靠词表）
- 长按语音立刻红字「没有麦克风权限」（`SpeechRecognizer.cancel()` 回调自己的 `onError`，每实例带代数丢弃旧回调）

### 安装

下载 `ledger-0.5.6+76-release.apk`（65.4 MB，arm64-v8a / armeabi-v7a / x86_64 三架构通用包）。

| 校验 | 值 |
|---|---|
| 大小 | 68,576,722 字节 |
| MD5 | `673cbd374aa6397832d01944f1538c19` |
| SHA-256 | `65294769c481d3b22fbc1168dec860a54af5fe8800b5cc0ab17a8accb283e725` |

签名证书 SHA-256 `5871926ed2620b98e44ce63c9fdfad361d58e45056d83304968da055e771e198`。

**从源码构建的包签名不同，不能覆盖安装 —— 先导出备份再卸载旧包。**

### 已知边界

- 单机单用户，没有多端冲突解决
- WebDAV 只实测过坚果云
- iOS 工程齐全但未在真机验证
- 自动记账依赖 Android 无障碍服务，部分 ROM 会限制后台读屏

完整说明见 [README](https://github.com/FC2866/cc-ledger#readme) 与 [使用手册](https://github.com/FC2866/cc-ledger/blob/main/docs/USER_GUIDE.md)。

---

**1544 个测试全绿**，`flutter analyze` 0 error 0 warning。MIT 许可。
