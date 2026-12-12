# 首次发布文案（T5.4）

> 用途：把仓库推出去时直接复制。重点永远是同一句——**零后端，备份进你自己的网盘**。
> 不要讲功能数量。功能表在 README 里，讲数量只会被当成又一个记账 App。

---

## 一、V2EX（节点：分享创造 / 程序员）

**标题**：做了一个零后端的记账 App，数据只在自己手机和自己网盘里

**正文**：

我是个记了三年账、换了四个 App 的人。每一次换都卡在同一件事：账本在别人的服务器上。

我只需要三件事：能快速记一笔、能按月看花了多少、备份别丢。这三件事都不需要一个账号。

所以我写了 CC记账。它的设计只有一个约束——**没有任何服务器**。

- 没有注册、没有登录、没有手机号。装上就能记。
- 数据在手机本地的 SQLite 里。
- 备份加密后传到你自己的 WebDAV（坚果云之类）。密钥不离开手机。
- 加密：AES-256-CBC + PBKDF2（210,000 轮），容器格式写在文档里，你可以自己解。
- 没有埋点、没有崩溃上报。飞行模式下功能完整。

技术上是 Flutter + SQLite + Riverpod，Android。四段式界面（记账 / 复盘 / 流水 / 设置），有一个自动记账的无障碍服务——它在**本机**解析通知和界面文本，截图和原文都不上传。

仓库：https://github.com/FC2866/cc-ledger
APK 在 Releases 里，65 MB，三个 ABI 通用包。
MIT 许可，代码随便用；名称和图标不跟着授权。

1554 个测试全绿。如果你 clone 下来跑不通，那是我的问题，提 issue。

---

## 二、少数派（Matrix / 社区投稿）

**标题**：一个没有服务器的记账 App：我把账本拿回了自己手里

**正文**：

记账 App 的商业模式通常决定它必须联网：云同步要服务器，服务器要钱，钱要么来自订阅，要么来自你的数据。

我不想要这两样。于是这个 App 从第一行代码起就没有后端。

**它怎么存**

一条账目就是 SQLite 里的一行。金额一律存整数「分」，不用浮点——0.1 + 0.2 那种误差在账本里是不可接受的。

**它怎么备份**

导出时把整个库打成加密容器：PBKDF2 用你的口令派生密钥（210,000 轮），AES-256-CBC 加密，容器头里写清迭代次数和盐。然后通过 WebDAV 传到你自己的网盘。

服务端拿到的是一坨密文。换手机时把容器下回来，输同一个口令就还原了。

**它不做什么**

- 不做多端实时同步——那需要服务器，正是我要去掉的东西。
- 不做理财建议——它不猜你的风险偏好。
- AI 分析默认关闭，开了也只把脱敏后的分类统计发出去。

**自动记账**

用 Android 无障碍服务读支付成功页的文本，在本机解析出金额、商户、时间。截图不留、原文不上传。不支持的应用它就不记，宁可不记也不错记。

仓库和 APK：https://github.com/FC2866/cc-ledger

---

## 三、Reddit r/FlutterDev

**Title**: I built a zero-backend expense tracker — no accounts, no server, encrypted backups to your own WebDAV

**Body**:

Every expense tracker I tried wanted an account. The data lived on someone else's server, and the export was a CSV that lost all structure.

So the constraint for this project was simple: **no backend at all**.

- Local SQLite, no sync server, no auth. Install and start logging.
- Money stored as integer cents, never floating point.
- Backups: PBKDF2 (210,000 iterations) → AES-256-CBC → uploaded to *your* WebDAV. The server only ever sees ciphertext. The container format is documented, so you can decrypt it yourself with a script if you want.
- No telemetry, no crash reporting, works in airplane mode.

**Stack**: Flutter 3.50, sqflite, Riverpod, Android. Four-tab UI. There is an optional accessibility-service based auto-capture that parses payment-confirmation screens **on device** — no screenshots stored, no text uploaded.

**Tests**: 1554 passing, flutter analyze clean at error/warning level. CI runs format + analyze + test (golden screenshots are deliberately excluded — font rendering differs on Linux runners and they would always fail).

Repo: https://github.com/FC2866/cc-ledger — MIT, APK in Releases.

Happy to answer anything about the encryption container, the auto-capture parsing rules, or why I didn't use drift/hive.

---

## 四、发布时机与顺序

1. **先 Reddit，后国内**。r/FlutterDev 对「没有服务器」这个约束反应最快，也最容易挑技术问题——早一天收到反馈，早一天改。
2. **V2EX 和少数派隔一天发**。同一批人两边都在，同一天发会被当成刷屏。
3. **每条渠道发完 48 小时内回每一条评论**。开源第一版最贵的不是 star，是第一条 issue 有没有人回。

## 五、不要做的事

- 不要在标题里写「开源」「免费」——那是结论不是卖点，卖点是「没有服务器」。
- 不要贴功能数量截图九宫格。三张够。
- 不要在正文里放二维码。GitHub 链接就够了。
- 不要承诺路线图。第一个版本只承诺「提 issue 我会回」。
