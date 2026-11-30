import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/app/theme_mode_provider.dart';
import 'package:ledger/core/backup/auto_backup_scheduler.dart';
import 'package:ledger/core/backup/backup_data_engine.dart';
import 'package:ledger/core/backup/backup_orchestrator.dart';
import 'package:ledger/core/backup/backup_providers.dart';
import 'package:ledger/core/backup/sync_log_dao.dart';
import 'package:ledger/core/crypto/aes_security_helper.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/network/webdav_client_adapter.dart';
import 'package:ledger/core/network/webdav_error_mapper.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/core/network/webdav_service.dart';
import 'package:ledger/features/settings/presentation/settings_screen.dart';
import 'package:ledger/features/budget/data/budget_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_draft_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_plan_model.dart';
import 'package:ledger/features/transactions/data/models/template_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/recurring_draft_dao.dart';
import 'package:ledger/features/transactions/data/recurring_plan_dao.dart';
import 'package:ledger/features/transactions/data/template_dao.dart';
import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';

/// 指令 15：静默自动备份 + 设置中心。
///
/// 这里守四条线：
/// 1. 日志表不会无限长（append 之后按时间升序砍掉最旧的，留 100 条）；
/// 2. 恢复是破坏性动作，覆盖之前必须先往云端存一份救命快照；
/// 3. 连续记账不能变成连续上传（15 秒防抖 + 5 分钟冷却）；
/// 4. 设置页里那个「清空账本」必须过二次确认，且清完补回默认账户/分类。
///
/// 数据库统一用 NoIsolate 的 ffi 工厂：testWidgets 的 FakeAsync 等不到独立
/// isolate 里的真实 I/O，会卡死在 pumpAndSettle。

/// 可脚本化的假 WebDAV 客户端（与 backup_orchestrator_and_screen_test.dart 同构）。
class _FakeClient implements WebDavClientAdapter {
  _FakeClient();

  @override
  String baseUri = 'https://dav.jianguoyun.com/dav/';

  final List<String> calls = <String>[];
  final Map<String, Uint8List> files = <String, Uint8List>{};
  final Set<String> directories = <String>{};

  /// 写入时抛出的异常（用来验证「快照失败也不阻断恢复」）。
  Object? writeError;

  @override
  Future<void> ping() async {
    calls.add('ping');
  }

  @override
  Future<List<WebDavRemoteEntry>> list(String path) async {
    calls.add('list:$path');
    final List<WebDavRemoteEntry> entries = <WebDavRemoteEntry>[];
    for (final MapEntry<String, Uint8List> entry in files.entries) {
      final String parent = entry.key.substring(0, entry.key.lastIndexOf('/'));
      if (parent != path) continue;
      entries.add(WebDavRemoteEntry(
        name: entry.key.split('/').last,
        path: entry.key,
        isDirectory: false,
        sizeBytes: entry.value.length,
        modifiedAt: DateTime(2026, 11, 28, 22, 30, 0),
      ));
    }
    return entries;
  }

  @override
  Future<void> ensureDirectory(String path) async {
    calls.add('mkdir:$path');
    directories.add(path);
  }

  @override
  Future<void> writeBytes(String path, Uint8List data) async {
    calls.add('write:$path');
    final Object? error = writeError;
    if (error != null) throw error;
    files[path] = Uint8List.fromList(data);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    calls.add('read:$path');
    final Uint8List? stored = files[path];
    if (stored == null) {
      throw const WebDavException('文件不存在', code: WebDavErrorCode.notFound);
    }
    return stored;
  }

  @override
  Future<void> remove(String path) async {
    calls.add('remove:$path');
    files.remove(path);
  }

  @override
  Future<void> downloadTo(String path, String localPath) async {
    calls.add('download:$path');
    final Uint8List? stored = files[path];
    if (stored == null) {
      throw const WebDavException('文件不存在', code: WebDavErrorCode.notFound);
    }
    await File(localPath).writeAsBytes(stored);
  }
}

DateTime _fixedClock() => DateTime(2026, 11, 28, 22, 30, 0);

const String _remoteBackupPath =
    'MyPersonalApp/backups/ledger-20261128-223000.enc';
const String _safetyBackupPath =
    'MyPersonalApp/backups/safety-before-restore-20261128-223000.enc';

/// 纯 Dart 侧等待（用于 scheduler 的真实计时器）。
Future<void> _waitUntil(
  bool Function() condition, {
  int rounds = 200,
  int millis = 10,
}) async {
  for (int round = 0; round < rounds; round++) {
    if (condition()) return;
    await Future<void>.delayed(Duration(milliseconds: millis));
  }
}

/// 构造一个假的上传结果（scheduler 测试只关心「跑了几次」，不关心内容）。
BackupRunResult _fakeRun(String fileName) {
  return BackupRunResult(
    upload: BackupUploadResult(
      fileName: fileName,
      remotePath: 'MyPersonalApp/backups/$fileName',
      uploadedBytes: 1024,
      deletedNames: const <String>[],
      remainingCount: 1,
      renamedForCollision: false,
    ),
    recordCount: 3,
    plainBytes: 900,
    encryptedBytes: 1024,
    elapsed: const Duration(milliseconds: 40),
    logId: null,
    tempFilesRemoved: true,
  );
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late _FakeClient client;
  late WebDavService service;
  late BackupDataEngine engine;
  late SyncLogDao logDao;
  late Directory tempRoot;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    client = _FakeClient();
    service = WebDavService(client: client, clock: _fixedClock);
    engine = BackupDataEngine(database: database);
    logDao = SyncLogDao(database: database);
    tempRoot = await Directory.systemTemp.createTemp('ledger_auto_test_');
  });

  tearDown(() async {
    await appDb.resetForTest();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  BackupOrchestrator buildOrchestrator() => BackupOrchestrator(
        engine: engine,
        service: service,
        logDao: logDao,
        tempDir: tempRoot,
        clock: _fixedClock,
      );

  // ------------------------------------------------------------------ prune

  group('SyncLogDao.prune：日志表不无限长', () {
    test('写满 120 条之后只剩最新 100 条，最旧 20 条被物理删除', () async {
      final DateTime base = DateTime(2026, 11, 1, 8, 0, 0);
      for (int i = 0; i < 120; i++) {
        await logDao.append(
          status: SyncLogStatus.success,
          fileName: 'ledger-$i.enc',
          syncTime: base.add(Duration(minutes: i)).millisecondsSinceEpoch,
        );
      }

      final List<Map<String, Object?>> counted =
          await database.rawQuery('SELECT COUNT(*) AS c FROM sync_logs');
      final int remaining = counted.first['c']! as int;
      expect(remaining, SyncLogDao.defaultKeepCount);
      expect(SyncLogDao.defaultKeepCount, 100);

      // 留下的是最新的：第 0 条（最早）必须没了，第 119 条必须在。
      final List<SyncLogEntry> newest = await logDao.recent(limit: 1);
      expect(newest.single.fileName, 'ledger-119.enc');
      final List<Map<String, Object?>> oldestRows = await database.query(
        'sync_logs',
        where: 'file_name = ?',
        whereArgs: <Object?>['ledger-0.enc'],
      );
      expect(oldestRows, isEmpty, reason: '最旧的 20 条应该被物理删除');
    });

    test('prune 的 keep 参数生效，且不会把表清空', () async {
      for (int i = 0; i < 12; i++) {
        await logDao.append(
          status: SyncLogStatus.success,
          fileName: 'ledger-$i.enc',
          syncTime: 1000 + i,
        );
      }
      final int deleted = await logDao.prune(keep: 5);
      expect(deleted, 7);
      expect(await logDao.recent(), hasLength(5));
      // 再来一次没有可删的，返回 0 而不是负数。
      expect(await logDao.prune(keep: 5), 0);
    });
  });

  // ------------------------------------------------------- 恢复前的救命快照

  group('restoreFromRemote：覆盖前先存救命快照', () {
    /// 往「云端」放一份真加密备份。
    Future<void> seedRemoteBackup(String password) async {
      final ExportPayload payload = await engine.exportToJson();
      client.files[_remoteBackupPath] =
          Uint8List.fromList(encodeBackupForTest(payload.json, password));
      client.directories.add('MyPersonalApp');
      client.directories.add('MyPersonalApp/backups');
    }

    test('快照文件名带 safety-before-restore- 前缀，且发生在下载之后', () async {
      await seedRemoteBackup('pa55word');
      client.calls.clear();

      final RestoreRunResult result =
          await buildOrchestrator().restoreFromRemote(
        remotePath: _remoteBackupPath,
        masterPassword: 'pa55word',
      );

      expect(result.safetyBackupCreated, isTrue);
      expect(result.safetyBackupFileName,
          'safety-before-restore-20261128-223000.enc');
      expect(client.files.containsKey(_safetyBackupPath), isTrue,
          reason: '救命快照必须真的落到云端');

      final int downloadIndex =
          client.calls.indexOf('download:$_remoteBackupPath');
      final int safetyWriteIndex =
          client.calls.indexOf('write:$_safetyBackupPath');
      expect(downloadIndex, isNot(-1));
      expect(safetyWriteIndex, isNot(-1));
      expect(safetyWriteIndex, greaterThan(downloadIndex),
          reason: '必须先确认这份备份解得开，才值得为它留退路');
    });

    test('快照里的内容是当前本地数据，用同一口令能解开', () async {
      await seedRemoteBackup('pa55word');
      final RestoreRunResult result =
          await buildOrchestrator().restoreFromRemote(
        remotePath: _remoteBackupPath,
        masterPassword: 'pa55word',
      );
      expect(result.safetyBackupCreated, isTrue);

      final Uint8List snapshotBytes = client.files[_safetyBackupPath]!;
      final File probe =
          File('${tempRoot.path}${Platform.pathSeparator}probe.enc');
      await probe.writeAsBytes(snapshotBytes);
      final File plain =
          File('${tempRoot.path}${Platform.pathSeparator}probe.json');
      // 能解开 = 这是一份真正可用的备份，不是一段没人能读的字节。
      await AesSecurityHelper.decryptDatabaseFile(probe, plain, 'pa55word');
      expect(await plain.exists(), isTrue);
      expect(await plain.readAsString(), contains('ledger-backup'));
    });

    test('快照上传失败时静默降级：恢复照常完成，结果里如实标记', () async {
      await seedRemoteBackup('pa55word');
      client.writeError = const WebDavException(
        '云端写满了',
        code: WebDavErrorCode.unknown,
      );

      final RestoreRunResult result =
          await buildOrchestrator().restoreFromRemote(
        remotePath: _remoteBackupPath,
        masterPassword: 'pa55word',
      );

      expect(result.safetyBackupCreated, isFalse);
      expect(result.safetyBackupFileName, isNull);
      expect(result.recordCount, greaterThan(0), reason: '附加保险失败不该阻断用户要的恢复');
      expect(client.files.containsKey(_safetyBackupPath), isFalse);
    });
  });

  // -------------------------------------------------------------- 自动备份节流

  group('AutoBackupScheduler：防抖与冷却', () {
    test('连续三次触发合并成一次上传', () async {
      int runs = 0;
      final AutoBackupScheduler scheduler = AutoBackupScheduler(
        resolvePassword: () async => 'pa55word',
        runBackup: (String password) async {
          runs++;
          return _fakeRun('ledger-$runs.enc');
        },
        policy: const AutoBackupPolicy(
          debounce: Duration(milliseconds: 120),
          cooldown: Duration(minutes: 5),
        ),
      );
      addTearDown(scheduler.dispose);

      // 三笔记账，间隔 20ms —— 都在防抖窗口内。
      for (int i = 0; i < 3; i++) {
        scheduler.notifyLedgerChanged();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(runs, 0, reason: '防抖窗口内一次都不该传');

      await _waitUntil(() => runs > 0);
      expect(runs, 1, reason: '三次改动只该产生一次上传');
      expect(scheduler.completedRuns, 1);
      expect(scheduler.lastRunAt, isNotNull);
    });

    test('冷却期内的改动只记标记，冷却期满补传一次', () async {
      int runs = 0;
      final AutoBackupScheduler scheduler = AutoBackupScheduler(
        resolvePassword: () async => 'pa55word',
        runBackup: (String password) async {
          runs++;
          return _fakeRun('ledger-$runs.enc');
        },
        policy: const AutoBackupPolicy(
          debounce: Duration(milliseconds: 30),
          cooldown: Duration(milliseconds: 200),
        ),
      );
      addTearDown(scheduler.dispose);

      scheduler.notifyLedgerChanged();
      await _waitUntil(() => runs == 1);
      expect(scheduler.isCooling, isTrue);

      // 冷却期里再改两次：不立刻传。
      scheduler.notifyLedgerChanged();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      scheduler.notifyLedgerChanged();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(runs, 1, reason: '冷却期内不能上传');

      // 冷却期满：补一次，且只补一次。
      await _waitUntil(() => runs >= 2);
      expect(runs, 2);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(runs, 2, reason: '补传之后不该继续重复');
    });

    test('没有口令时跳过且不写日志、不进冷却', () async {
      int runs = 0;
      final AutoBackupScheduler scheduler = AutoBackupScheduler(
        resolvePassword: () async => null,
        runBackup: (String password) async {
          runs++;
          return _fakeRun('ledger-x.enc');
        },
        policy: const AutoBackupPolicy(
          debounce: Duration(milliseconds: 20),
          cooldown: Duration(milliseconds: 500),
        ),
      );
      addTearDown(scheduler.dispose);

      scheduler.notifyLedgerChanged();
      await _waitUntil(() => scheduler.skippedRuns > 0);
      expect(runs, 0);
      expect(scheduler.skippedRuns, 1);
      expect(scheduler.isCooling, isFalse, reason: '「本就不该跑」不该占用冷却额度');
    });

    test('退到后台立刻触发，不等防抖', () async {
      int runs = 0;
      final AutoBackupScheduler scheduler = AutoBackupScheduler(
        resolvePassword: () async => 'pa55word',
        runBackup: (String password) async {
          runs++;
          return _fakeRun('ledger-$runs.enc');
        },
        policy: const AutoBackupPolicy(
          debounce: Duration(seconds: 15),
          cooldown: Duration(minutes: 5),
        ),
      );
      addTearDown(scheduler.dispose);

      scheduler.notifyLifecycle(AppLifecycleState.paused);
      await _waitUntil(() => runs == 1);
      expect(runs, 1, reason: 'paused 要抢在系统杀进程之前传一次');

      // 其它状态不该触发。
      scheduler.notifyLifecycle(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(runs, 1);
    });

    test('上传抛异常被吞掉，不冒到调用方', () async {
      final AutoBackupScheduler scheduler = AutoBackupScheduler(
        resolvePassword: () async => 'pa55word',
        runBackup: (String password) async => throw StateError('网络断了'),
        policy: const AutoBackupPolicy(
          debounce: Duration(milliseconds: 20),
          cooldown: Duration(milliseconds: 50),
        ),
      );
      addTearDown(scheduler.dispose);

      scheduler.notifyLedgerChanged();
      await _waitUntil(
          () => scheduler.isCooling || scheduler.lastRunAt != null);
      // 没有异常冒出来就是通过；completedRuns 不增加（失败不算完成）。
      expect(scheduler.completedRuns, 0);
    });
  });

  // ------------------------------------------------------------ 设置中心 UI

  group('SettingsScreen：三组内容与破坏性操作的二次确认', () {
    late InMemorySecureKeyValueStore store;

    setUp(() {
      store = InMemorySecureKeyValueStore();
    });

    Future<void> settle(WidgetTester tester, {int frames = 20}) async {
      for (int i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> pumpSettings(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            databaseProvider.overrideWithValue(database),
            secureKeyValueStoreProvider.overrideWithValue(store),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await settle(tester);
    }

    /// 【V36】本地数据四行已搬进二级页：导出、示例、清空现在都在那一页。
    /// 主页只剩一行入口，所以这些用例要多走一步。
    Future<void> openLocalData(WidgetTester tester) async {
      await tester
          .tap(find.byKey(const ValueKey<String>('settings-local-entry')));
      await settle(tester, frames: 30);
    }

    testWidgets('三组内容都在，版本号与零服务器承诺可见', (WidgetTester tester) async {
      await pumpSettings(tester);

      expect(find.byKey(const ValueKey<String>('settings-screen')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings-sync-group')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings-local-group')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings-about-group')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings-backup-sync')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings-auto-backup-switch')),
          findsOneWidget);
      expect(find.text(kAppVersion), findsOneWidget);
      expect(find.textContaining('零服务器'), findsOneWidget);
    });

    testWidgets('外观组在，三档可切换且落盘', (WidgetTester tester) async {
      await pumpSettings(tester);

      expect(find.byKey(const ValueKey<String>('settings-appearance-group')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('settings-theme-mode')),
          findsOneWidget);

      // 没存过时停在「跟随系统」—— 不替用户决定白天黑夜。
      final SegmentedButton<ThemeMode> before =
          tester.widget<SegmentedButton<ThemeMode>>(
              find.byKey(const ValueKey<String>('settings-theme-mode')));
      expect(before.selected, <ThemeMode>{ThemeMode.system});

      await tester.tap(find.text('深色'));
      await settle(tester);

      expect(store.snapshot[ThemeModeNotifier.storageKey], 'dark');
      final SegmentedButton<ThemeMode> after =
          tester.widget<SegmentedButton<ThemeMode>>(
              find.byKey(const ValueKey<String>('settings-theme-mode')));
      expect(after.selected, <ThemeMode>{ThemeMode.dark});
    });

    testWidgets('自动备份开关默认关；打开时必须先要口令，口令进钥匙串', (WidgetTester tester) async {
      await pumpSettings(tester);

      SwitchListTile switchTile() => tester.widget<SwitchListTile>(
            find.byKey(const ValueKey<String>('settings-auto-backup-switch')),
          );
      expect(switchTile().value, isFalse, reason: '默认必须关');

      await tester.tap(
          find.byKey(const ValueKey<String>('settings-auto-backup-switch')));
      await settle(tester);

      expect(
        find.byKey(const ValueKey<String>('auto-backup-password-dialog')),
        findsOneWidget,
        reason: '没存过口令时必须先问',
      );

      await tester.enterText(
        find.byKey(const ValueKey<String>('auto-backup-password-field')),
        'pa55word',
      );
      await settle(tester, frames: 4);
      await tester.tap(
          find.byKey(const ValueKey<String>('auto-backup-password-confirm')));
      await settle(tester, frames: 20);

      expect(
        store.snapshot[AutoBackupPasswordStore.storageKey],
        'pa55word',
        reason: '静默备份靠这把钥匙，必须真的落进钥匙串',
      );
      expect(store.snapshot[AutoBackupEnabledNotifier.storageKey], 'true');
    });

    testWidgets('关掉开关会把钥匙串里的备份口令一起删掉', (WidgetTester tester) async {
      store = InMemorySecureKeyValueStore(<String, String>{
        AutoBackupEnabledNotifier.storageKey: 'true',
        AutoBackupPasswordStore.storageKey: 'pa55word',
      });
      await pumpSettings(tester);

      SwitchListTile switchTile() => tester.widget<SwitchListTile>(
            find.byKey(const ValueKey<String>('settings-auto-backup-switch')),
          );
      expect(switchTile().value, isTrue);

      await tester.tap(
          find.byKey(const ValueKey<String>('settings-auto-backup-switch')));
      await settle(tester, frames: 20);

      expect(store.snapshot.containsKey(AutoBackupPasswordStore.storageKey),
          isFalse,
          reason: '不再使用的口令不该继续躺在钥匙串里');
      expect(store.snapshot[AutoBackupEnabledNotifier.storageKey], 'false');
    });

    testWidgets('清空账本：不勾选就不能点，勾了才真的清并补回默认账户', (WidgetTester tester) async {
      final AccountDao accountDao = AccountDao(database: database);
      expect(await accountDao.getAll(), isNotEmpty);

      await pumpSettings(tester);
      await openLocalData(tester);

      await tester
          .tap(find.byKey(const ValueKey<String>('local-data-clear-data')));
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('clear-data-dialog')),
          findsOneWidget);

      FilledButton confirm() => tester.widget<FilledButton>(
            find.byKey(const ValueKey<String>('clear-data-confirm')),
          );
      expect(confirm().onPressed, isNull, reason: '没勾选时必须禁用');

      await tester
          .tap(find.byKey(const ValueKey<String>('clear-data-acknowledge')));
      await settle(tester, frames: 4);
      expect(confirm().onPressed, isNotNull);

      await tester
          .tap(find.byKey(const ValueKey<String>('clear-data-confirm')));
      await settle(tester, frames: 30);

      final List<AccountModel> after = await accountDao.getAll();
      expect(after, isNotEmpty, reason: '清空后必须补回默认账户，否则连记一笔都点不下去');
      final List<Map<String, Object?>> counted =
          await database.rawQuery('SELECT COUNT(*) AS c FROM transactions');
      expect(counted.first['c'], 0);
    });

    /// V20 / I5：清空必须把带外键的五张表一起删。
    ///
    /// 改之前只删 transactions / projects / accounts / categories 四张，
    /// 而 templates、recurring_plans、recurring_drafts 各带
    /// account_id / category_id / project_id 三个外键，category_budgets
    /// 带 category_id —— DELETE FROM accounts 直接被 SQLite 拦下来，
    /// 用户看到的是「清空失败：FOREIGN KEY constraint failed (787)」。
    /// 这里先造满这五张表，再点清空，断言真清干净且补回种子。
    testWidgets('清空账本要按外键顺序删干净七张表，不能再报 787、也不能留下预算与快照',
        (WidgetTester tester) async {
      final AccountDao accountDao = AccountDao(database: database);
      final AccountModel card = (await accountDao.getAll()).first;
      final CategoryDao categoryDao = CategoryDao(database: database);
      final CategoryModel food = (await categoryDao.getAll()).first;

      // 模板 / 周期计划 / 草稿 / 分类额度：四张都可能挡住 DELETE。
      await TemplateDao(database: database).insert(
        TemplateModel.create(
          name: '进货',
          type: TransactionType.expense,
          amount: 320,
          categoryId: food.id,
          accountId: card.id,
          nowMs: 1700000000000,
          id: 'tpl-1',
        ),
      );
      final RecurringPlanModel plan = RecurringPlanModel.create(
        name: '房租',
        type: TransactionType.expense,
        amount: 3500,
        categoryId: food.id,
        accountId: card.id,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 15,
        nowMs: 1700000000000,
        id: 'plan-1',
      );
      await RecurringPlanDao(database: database).insert(plan);
      await RecurringDraftDao(database: database).insert(
        RecurringDraftModel.fromPlan(plan, nowMs: 1700000000000, id: 'draft-1'),
      );
      await BudgetDao(database: database).setCategoryBudget(
        month: '2026-11',
        categoryId: food.id,
        limitCents: 120000,
      );
      await BudgetDao(database: database).setMonthLimit(
        month: '2026-11',
        limitCents: 300000,
      );
      // 【V36】快照只塞一行假的：这条例句验的是「清空会不会把它落下」，
      // 不验快照内容，走 SnapshotDao.create 会连带导出整包 JSON 和 prune。
      await database.insert('snapshots', <String, Object?>{
        'id': 'snap-1',
        'label': '手动存档',
        'reason': 'manual',
        'payload': '{"data":{}}',
        'created_at': 1700000000000,
      });

      await pumpSettings(tester);
      await openLocalData(tester);
      await tester
          .tap(find.byKey(const ValueKey<String>('local-data-clear-data')));
      await settle(tester);
      await tester
          .tap(find.byKey(const ValueKey<String>('clear-data-acknowledge')));
      await settle(tester, frames: 4);
      await tester
          .tap(find.byKey(const ValueKey<String>('clear-data-confirm')));
      await settle(tester, frames: 30);

      expect(tester.takeException(), isNull, reason: '清空路径上不许再抛外键异常');
      // 成功也会弹一条 toast（「账本已清空」），所以这里断言的不是
      // 「没有提示」，而是「提示里没有失败字样」。
      expect(
        find.textContaining('清空失败'),
        findsNothing,
        reason: '失败分支会写「清空失败：…」，这里不该出现',
      );

      for (final String table in <String>[
        'templates',
        'recurring_plans',
        'recurring_drafts',
        'category_budgets',
        'transactions',
        // 【V36 补漏】这两张以前没在清单里：漏了 budget_months，首页预算环会
        // 继续按旧额度画；漏了 snapshots，快照页还能一键回滚回那个已经
        // 「清空」掉的旧账本 —— 都等于清空没清干净。
        'budget_months',
        'snapshots',
      ]) {
        final List<Map<String, Object?>> rows =
            await database.rawQuery('SELECT COUNT(*) AS c FROM ' + table);
        expect(rows.first['c'], 0, reason: table + ' 里应该一条不剩');
      }

      final List<AccountModel> after = await accountDao.getAll();
      expect(after, isNotEmpty, reason: '清完要补回默认账户');
      expect(
        (await categoryDao.getAll()).isNotEmpty,
        isTrue,
        reason: '清完要补回默认分类',
      );
    });

    /// V5 二③：三个导出入口各说清自己导的是什么。
    ///
    /// 原来流水页写「导出」、项目页写「导出 CSV」、这里写「导出明文 JSON」，
    /// 三处都像「把账本导出来」，可导出的范围完全不同。
    testWidgets('导出项写明是「全部账本」而不是笼统的「导出」', (WidgetTester tester) async {
      await pumpSettings(tester);
      await openLocalData(tester);

      expect(
        find.byKey(const ValueKey<String>('local-data-export-json')),
        findsOneWidget,
      );
      expect(find.text('导出全部账本 JSON'), findsOneWidget);
      expect(find.text('导出明文 JSON'), findsNothing);
    });
  });
}
