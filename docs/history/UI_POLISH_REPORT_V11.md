# 报告 V11 —— 收尾批（导入前快照确认 / 复制路径 / 三处导出提示带动作）

> 基线：`0.2.2+12`。本批前 `lib` 143 文件 37,629 行 / `test` 96 文件 25,145 行 / 1043 用例 / 54 张截图；
> 本批后 `lib` 143 文件 37,920 行 / `test` 96 文件 25,238 行 / 1047 用例 / 56 张截图。
> 数据库仍是 v7（不加表、不加列），备份格式 `format_version` 仍是 1 —— 这一批不碰数据层，只补「敢不敢按下去」。

V10 把路修成了双向，V11 补的是**按下去之前的最后两秒**。

导入是唯一一个「一次写很多行、写完不能逐条撤」的操作。V10 的预检卡已经把「能进几笔、坏在哪、
要建哪些分类」说清楚了，但预检卡说的是**数据**，用户真正怕的是**后果**：这几十笔写进去之后，
发现导错文件了怎么办？V10 的答案是「没有 undo」，而一句「不能撤销」的提示语谁都会写 —— 
写完之后用户仍然只按一个键，那就等于没写。所以这一批把后悔药做进了流程本身。

---

## 一、总览

| 文件 | 改动 | 行数 |
| --- | --- | --- |
| `lib/shared/utils/export_helper.dart` | 加 `copyPath(String)`：写剪贴板，失败返回 false 不抛 | 75（净 +9） |
| `lib/features/settings/presentation/csv_import_screen.dart` | 导入前确认框（笔数 / 不能撤销 / 默认先存快照）、`_ImportConfirmResult`、`_CopyPathButton`、`_showNoFileDialog` | 732（净 +250） |
| `lib/features/transactions/presentation/screens/transaction_list_screen.dart` | 导出成功提示加「复制路径」动作 | 净 +4 |
| `lib/features/projects/presentation/project_detail_screen.dart` | 同上 | 净 +4 |
| `lib/features/settings/presentation/settings_screen.dart` | `_snackSuccess` 扩展 `actionLabel` / `onAction`；JSON 导出提示带「复制路径」 | 净 +12 |
| `test/features/settings/csv_import_screen_test.dart` | 6 例 → 10 例（确认框 2、快照 2） | 263（净 +93） |
| `tools/ui_shots/capture_test.dart` | `pasteCsv` 复用 + 2 个用例（51 / 52） | 1117（净 +37） |

净增：`lib` 约 +250 行、`test` +93 行，另截图脚本 +37 行。

---

## 二、导入前快照：把「不能撤销」换成「可以先存一份」

### 2.1 为什么不是「导入后撤销」

导入的粒度是「一批」，不是「一笔」。做撤销意味着要么给每批打一个 `batch_id` 并支持整批回滚（等于把
批量删除的复杂度再翻一倍），要么维护一份「导入前的库镜像」。而本地快照**已经是那份镜像** —— 
`snapshot_dao.create()` 走的就是同一套 `exportToJson`，回滚走的是 `importFromJson(clearExisting: true)`。
再做一个并行机制，只会多一套要维护、要测、要在换机后仍然对得上的东西。

所以这一批不做 undo，改做**事前存档**：确认框里直接给一个勾选项，默认是开的。

### 2.2 顺序不能反

```dart
if (choice.saveSnapshot) {
  snapshot = await ref.read(snapshotListProvider.notifier).createSnapshot(
    reason: kSnapshotReasonBeforeImport,
    label: '导入前 · ' + plan.importable.toString() + ' 笔',
  );
}
final CsvImportResult result = await service.execute(plan);
```

快照在 `execute` **之前**建。顺序反过来（先导入再存档）有两个后果：存档里已经是被污染的状态，
回滚回去还是错的；导入中途抛异常时，连「导入前」这个状态都留不下来。

`reason` 用的是 V10 就有的 `kSnapshotReasonBeforeImport`（`snapshot_model.dart:122`），
快照列表里显示为「导入前」，和手动存档、回滚前存档并列，用户一眼分得清哪份是干什么的。

### 2.3 为什么用 `_ImportConfirmResult` 而不是 `bool?`

确认框有三种出口：取消、确认但不存快照、确认并存快照。`bool?` 能表达三种状态，但 `null` 和 `false`
在调用点长得太像 —— `if (ok == true)` 和 `if (ok != false)` 差一个字符，语义差一个「会不会把取消当成写入」。
所以用一个两字段的小类：返回 `null` 就是取消，返回对象就一定要写入，`saveSnapshot` 只说要不要存档。

```dart
class _ImportConfirmResult {
  const _ImportConfirmResult({required this.saveSnapshot});
  final bool saveSnapshot;
}
```

### 2.4 文案：说会发生什么，不说按了个键

| 位置 | 文案 |
| --- | --- |
| 标题 | 确认写入 |
| 第一行 | 即将写入 N 笔流水。 |
| 第二行 | 写入之后不能撤销，只能靠快照回滚。 |
| 勾选项 | 先存一份快照再导入（默认勾选） |
| 按钮 | 再想想 / 写入 |

「再想想」而不是「取消」：取消说的是操作，再想想说的是**你还有时间**。这一批的所有文案都遵守这条 —— 
导出成功的提示给的是「复制路径」而不是「确定」，弹窗给的是「知道了」而不是「关闭」。

### 2.5 导入失败时，把快照的名字写进错误里

```dart
final String hint = snapshot == null
    ? ''
    : '（导入前已存快照「' + snapshot.label + '」，可以去本地快照回滚）';
```

导入是逐条 `insertTransaction`，中途失败时前几条已经进库了。这时候用户最需要知道的是「我能退回到哪」，
而不是「失败了」。错误提示里带上快照名，用户就不用去猜该回滚到哪一份。

---

## 三、复制路径：为什么不是「打开所在文件夹」

导出成功后，用户手上只有一个路径字符串，而 Android 上「找到那个文件」是整条链路上最难的一步。
直觉答案是加一个「打开所在文件夹」按钮，但这条路在我们这个工程里走不通：

- 打开目录要 `FileProvider` + `<provider>` 声明 + `Intent.ACTION_VIEW`，还要处理「没有文件管理器能接」的情况；
- 导出目录是 `getDatabasesPath()`，**在国产 ROM 上经常被整个隐藏**（文件管理器里看不见 `databases` 目录），
  给了按钮也打不开，用户点下去只会得到「无法打开」；
- 加一个 `open_filex` 之类的插件只为这一件事，不划算 —— 和 V10 不加 `file_picker` 是同一个判断。

所以给的是**复制路径**：粘到文件管理器的地址栏就能到，代价只是用户多按一次粘贴。

```dart
static Future<bool> copyPath(String path) async {
  try {
    await Clipboard.setData(ClipboardData(text: path));
    return true;
  } catch (_) {
    return false;
  }
}

三处导出成功提示都带上了这个动作（`AppToast.success` 支持 `actionLabel` / `onAction`，
带动作时停留 5 秒而不是默认 2 秒 —— 2 秒不够用户读完再决定按不按）：

| 位置 | 提示 | 动作 |
| --- | --- | --- |
| 流水页导出 | 已导出到 `<path>` | 复制路径 |
| 项目详情导出 | 已导出到 `<path>` | 复制路径 |
| 设置页 JSON 导出 | 已导出到 `<path>` | 复制路径 |

导入页多一条路：从导出目录挑文件的面板头部也有「复制路径」，面板里直接写着「导出目录：`<path>`」。
一个 CSV 都没有时不弹空面板，改弹说明框 —— 面板空着打开，用户会以为是加载失败。

---

## 四、逐项

### 4.1 导入确认框

`_confirmBeforeImport(CsvImportPlan plan)` 用 `StatefulBuilder` 管勾选态，`AlertDialog` 的 key 是
`csv-import-confirm-dialog`，三个可点位置分别是 `csv-import-confirm-snapshot` / `csv-import-confirm-cancel` /
`csv-import-confirm-ok`。返回 `_ImportConfirmResult?`。

### 4.2 复制路径

`ExportHelper.copyPath` 一处实现，四个调用点（三处导出成功提示 + 导入页目录面板）。
导入页的 `_CopyPathButton` 是 `TextButton.icon` + `Icons.copy_rounded`（`AppTheme.iconSm`），
单独抽成组件是因为它出现在两个地方（面板头部与空目录弹窗），样式必须一致。

### 4.3 空目录弹窗

`_showNoFileDialog()`：标题「这个目录里还没有 CSV」，正文先给两条出路（回流水页导出一次 / 直接粘贴文本），
再解释「有些系统会把下面这个目录藏起来，复制路径粘到文件管理器就能打开」，最后是路径本身。
路径用 `SelectableText`（key `csv-import-no-file-path`）而不是 `Text` —— 用户长按就能自己复制，
不必依赖那个按钮。按钮是「知道了 / 复制路径」，按复制会先关弹窗再 toast。

---

## 五、踩坑

### 5.1 新增确认框把旧测试打破了

`csv_import_screen_test.dart` 的「点导入后真的写进库」在加确认框后直接失败：它点完执行按钮就断言库里多了一笔，
而现在的流程停在确认框上。全量跑的时候是 `00:20 +1036 -1`。
修法是抽一个 `executeAndConfirm(tester)`：点执行 → settle 10 帧 → 点「写入」→ settle 24 帧。
**24 帧不是随手写的**：写入之后要 toast、要清预检卡、要让 `AsyncNotifier` 重建，帧数不够断言会读到中间态。

### 5.2 Dart 的嵌套引号插值会截断字符串

```dart
// 报 Unterminated string literal + Expected to find ','
'即将写入 ${plan.importable} 笔流水。'
// 这样写没事，但一旦条件表达式里再套单引号就会断
'即将写入 ${plan.importable} 笔流水。${plan.hasIssues ? '其中还有问题行。' : ''}'
```

必须先把条件提成局部变量 `countLine`，再插进字符串。这是这一批唯一一个纯语法级的坑，但它会伪装成
「括号没配对」，第一眼看不出根因在引号。

### 5.3 import 层级

`lib/features/settings/presentation/` 到 `lib/features/transactions/` 是 4 级（`../../../../`），
写成 3 级全部 `Target of URI doesn't exist`。同文件里其他 import 已经是 4 级，照着抄不会错。

### 5.4 带动作的 toast 要自己染颜色

`AppToast.success` 的 `actionLabel` 不会自动上色，`TextButton` 在 SnackBar 的深底上默认是主题主色，
深色主题下几乎看不见。动作文字必须显式 `textColor: isDark ? scheme.primary : scheme.inversePrimary`。

---

## 六、测试增量

`test/features/settings/csv_import_screen_test.dart` 从 6 例扩到 10 例：

| # | 用例 | 断言重点 |
| --- | --- | --- |
| 5 | 点导入先弹确认框，写清笔数与「不能撤销」 | 框在、文案含「即将写入 1 笔流水」与「不能撤销」、**此时库里仍是 0 笔** |
| 6 | 确认框里按「再想想」不会写库 | count 0，且预检卡还在（不该把算好的结果丢掉） |
| 7 | 点导入后真的写进库，界面回到空态 | 走 `executeAndConfirm`，count 1 + 回到 `csv-import-idle` |
| 8 | 默认勾选先存快照 | `snapshots` 长度 1、`reason == kSnapshotReasonBeforeImport`、**`payload` 里 `"transactions":[]`** |
| 9 | 取消勾选则不存快照 | `snapshots` 为空，流水仍写入 |

第 8 条是这一批最有价值的一条：它不只验「存了快照」，还验**快照里是导入前的状态**。
断言方式是在 payload 里找 `"transactions":[]` —— 如果顺序写反了，这里会是导入后的那几笔，测试立刻红。

全量：`00:27 +1047: All tests passed!`（V10 终态 1043 → +4）。

---

## 七、四件套

```
$ dart format --set-exit-if-changed lib test tools
Formatted 240 files (0 changed) in 0.51 seconds.

$ flutter analyze lib test tools
373 issues found. (ran 1.8s)      # 0 error / 0 warning

$ flutter test
00:27 +1047: All tests passed!

$ bash tools/shots.sh
== PNG 张数: 56
```

373 条的构成与 V10 完全一致（238 / 131 / 2 / 2）：本批没有引入新的规则类别，
新文件的字符串都直接写插值，`deprecated_member_use` 的两条来自新 import 的 `material.dart`。

---

## 八、截图验证（54 → 56）

### 51 确认框

![51](../artifacts/ui_shots/51-csv-import-confirm.png)

背景是已经算好的预检卡（能导入 2 笔 / 支出合计 / 按钮「导入这 2 笔」），前景是确认框。
看三处：第一行「即将写入 2 笔流水」用的是和正文同档的字号而不是标题档 —— 它是句子不是数字，
放大反而像警告；勾选框与文案基线对齐，7 像素的差都会让它看起来像浮在半空；
「写入」是主色实心、「再想想」是纯文字，主次一眼分得清。

### 52 空目录弹窗

![52](../artifacts/ui_shots/52-csv-import-no-file.png)

路径那两行在截图里是 `<工程根>\.dart_tool\sqflite_common_ffi\databases`
（测试环境下的 `getDatabasesPath()`；真机上是 App 的 databases 目录）。
看两处：路径用等宽感的浅色而不是正文色 —— 它是要被复制的东西，不是要读的东西；
路径折行后第二行有 8 像素缩进对齐，否则读起来像两段不同的内容。

---

## 九、没动的地方

- 数据库仍是 v7，不加表不加列；备份 `format_version` 仍是 1，六表白名单不变；
- `CsvImporter` / `CsvImportService` 一行没改 —— 这一批只包了一层确认，写入逻辑与 V10 完全相同；
- 单条 `insertTransaction` 的事务边界不变：仍然是一笔一个事务，导入不是一个大事务（中途失败不该整批回滚，
  已成功的那些笔应该留着，用户能看到「进了几笔、错了几笔」）；
- `AppToast` 本身没改，只是调用点开始传 `actionLabel`。

## 十、遗留

- 导入成功后没有「查看刚导入的这几笔」的入口。数据上做得到（`execute` 返回的 id 列表没往下传），
  但要在流水页支持按 id 集合筛选，属于新功能，留给下一批；
- 复制路径在模拟器 / 桌面上会复制到 `.dart_tool` 下的路径，真机才是 App 的 databases 目录 —— 
  这是 `getDatabasesPath()` 的行为差异，不是缺陷，但截图里会看到（见 52 号图）；
- 确认框的勾选态不记忆：每次导入都默认勾上。这是有意的 —— 后悔药不该因为「上次没勾」而这次也不勾。
