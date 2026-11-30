import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// dio 由 webdav_client 传递带入，这里只用它造 DioException 假响应。
// ignore: depend_on_referenced_packages
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/backup/backup_data_engine.dart';
import 'package:ledger/core/backup/backup_orchestrator.dart';
import 'package:ledger/core/backup/sync_log_dao.dart';
import 'package:ledger/core/crypto/aes_security_helper.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_client_adapter.dart';
import 'package:ledger/core/network/webdav_credentials.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/core/network/webdav_service.dart';
import 'package:ledger/features/settings/presentation/backup_and_sync_screen.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';

/// 指令 14：备份编排器 + 云端备份设置页。
///
/// 这里守的是四条不能破的线：
/// 1. 明文只活在系统临时目录，且无论成功失败都要被删掉；
/// 2. 恢复失败（口令错、包坏、下载断）时本地库一个字节都不能动；
/// 3. 云端文件必须真的能用同一口令解开，不是「写了个字节数组上去」；
/// 4. 恢复是破坏性操作，二次确认按钮在勾选之前必须是灰的。
///
/// 数据库用 NoIsolate 的 ffi 工厂：testWidgets 的 FakeAsync 等不到独立
/// isolate 里的真实 I/O，会卡死在 pumpAndSettle。

/// 构造一个「像 webdav_client 抛出来的」Dio 异常。
///
/// webdav_client 的 newResponseError（utils.dart:57）就是包成
/// DioException(type: badResponse, error: statusMessage)，所以测试必须按这个
/// 形状造，否则测的是一个生产上永远不会出现的异常类型。
DioException _httpError(int statusCode) {
  final RequestOptions options = RequestOptions(path: '/dav/');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response<dynamic>(
      requestOptions: options,
      statusCode: statusCode,
      statusMessage: 'status $statusCode',
    ),
  );
}

/// 可脚本化的假客户端（与 test/core/webdav_service_test.dart 里同构）。
class FakeWebDavClient implements WebDavClientAdapter {
  FakeWebDavClient({
    this.onPing,
    this.onList,
    this.onWrite,
    this.onRead,
    this.onRemove,
    this.onEnsureDirectory,
    this.onDownload,
  });

  Object? Function()? onPing;
  Object? Function(String path)? onList;
  void Function(String path, Uint8List data)? onWrite;
  Uint8List Function(String path)? onRead;
  void Function(String path)? onRemove;
  void Function(String path)? onEnsureDirectory;
  void Function(String path, String localPath)? onDownload;

  @override
  String baseUri = 'https://dav.jianguoyun.com/dav/';

  /// 调用轨迹：用来断言「先写后删」这类顺序要求。
  final List<String> calls = <String>[];

  /// 远端文件表（key 为完整路径）。
  final Map<String, Uint8List> files = <String, Uint8List>{};

  /// 远端目录集合。
  final Set<String> directories = <String>{};

  @override
  Future<void> ping() async {
    calls.add('ping');
    final Object? error = onPing?.call();
    if (error != null) throw error;
  }

  @override
  Future<List<WebDavRemoteEntry>> list(String path) async {
    calls.add('list:$path');
    final Object? error = onList?.call(path);
    if (error != null) throw error;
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
    onEnsureDirectory?.call(path);
    directories.add(path);
  }

  @override
  Future<void> writeBytes(String path, Uint8List data) async {
    calls.add('write:$path');
    onWrite?.call(path, data);
    files[path] = Uint8List.fromList(data);
  }

  @override
  Future<Uint8List> readBytes(String path) async {
    calls.add('read:$path');
    final Uint8List? custom = onRead?.call(path);
    if (custom != null) return custom;
    final Uint8List? stored = files[path];
    if (stored == null) throw _httpError(404);
    return stored;
  }

  @override
  Future<void> remove(String path) async {
    calls.add('remove:$path');
    onRemove?.call(path);
    files.remove(path);
  }

  @override
  Future<void> downloadTo(String path, String localPath) async {
    calls.add('download:$path');
    onDownload?.call(path, localPath);
    final Uint8List? stored = files[path];
    if (stored == null) throw _httpError(404);
    await File(localPath).writeAsBytes(stored);
  }
}

DateTime _fixedClock() => DateTime(2026, 11, 28, 22, 30, 0);

const String _remoteBackupPath =
    'MyPersonalApp/backups/ledger-20261128-223000.enc';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late BackupDataEngine engine;
  late SyncLogDao logDao;
  late FakeWebDavClient client;
  late WebDavService service;
  late Directory tempRoot;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    engine = BackupDataEngine(database: database);
    logDao = SyncLogDao(database: database);
    client = FakeWebDavClient();
    service = WebDavService(client: client, clock: _fixedClock);
    // 用独立临时目录当 orchestrator 的 tempDir，才能断言「目录被清空」。
    tempRoot = await Directory.systemTemp.createTemp('ledger_orch_test_');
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

  /// 往「云端」放一份用 [password] 加密的真实备份，返回远端路径。
  Future<String> seedRemoteBackup(String password) async {
    final ExportPayload payload = await engine.exportToJson();
    client.files[_remoteBackupPath] =
        Uint8List.fromList(encodeBackupForTest(payload.json, password));
    client.directories.add('MyPersonalApp');
    client.directories.add('MyPersonalApp/backups');
    return _remoteBackupPath;
  }

  group('BackupOrchestrator：一键备份闭环', () {
    test('导出 → 加密 → 上传 → 清理临时文件 → 记成功日志', () async {
      final BackupRunResult result =
          await buildOrchestrator().backupNow(masterPassword: 'pa55word');

      expect(result.fileName, 'ledger-20261128-223000.enc');
      expect(result.upload.remotePath, _remoteBackupPath);
      expect(client.files.containsKey(_remoteBackupPath), isTrue);
      expect(result.recordCount, greaterThan(0));
      expect(result.encryptedBytes, greaterThan(result.plainBytes),
          reason: '密文多出 45 字节头 + 32 字节 HMAC，必然比明文大');
      expect(result.tempFilesRemoved, isTrue);
      expect(tempRoot.listSync(), isEmpty, reason: '临时目录必须被清空');

      final List<SyncLogEntry> logs = await logDao.recent();
      expect(logs, hasLength(1));
      expect(logs.first.isSuccess, isTrue);
      expect(logs.first.fileName, result.fileName);
      expect(result.logId, isNotNull);
    });

    test('上传到云端的确实是能用同一口令解开的备份包', () async {
      final BackupRunResult result =
          await buildOrchestrator().backupNow(masterPassword: 'pa55word');
      final Uint8List blob = client.files[result.upload.remotePath]!;

      expect(
        utf8.decode(blob.sublist(0, AesSecurityHelper.magicLength)),
        AesSecurityHelper.magicV2,
        reason: '密文必须带自己的魔数，恢复端靠它认文件',
      );

      final Uint8List plain = AesSecurityHelper.decryptBytes(blob, 'pa55word');
      final Map<String, Object?> body =
          jsonDecode(utf8.decode(plain)) as Map<String, Object?>;
      final Map<String, Object?> header =
          body['header']! as Map<String, Object?>;
      expect(header['format'], 'ledger-backup');
      expect(header['record_count'], result.recordCount);
    });

    test('空口令在动网络之前就被拒绝', () async {
      await expectLater(
        buildOrchestrator().backupNow(masterPassword: ''),
        throwsA(isA<BackupOrchestrationException>().having(
          (BackupOrchestrationException e) => e.stage,
          'stage',
          BackupStage.encrypt,
        )),
      );
      expect(client.calls, isEmpty, reason: '口令为空不该产生任何网络请求');
      expect(tempRoot.listSync(), isEmpty);
    });

    test('上传遇到 423 并发锁：中文原因上抛，临时文件照样清理，失败也留日志', () async {
      client.onWrite = (String path, Uint8List data) => throw _httpError(423);

      BackupOrchestrationException? caught;
      try {
        await buildOrchestrator().backupNow(masterPassword: 'pa55word');
        fail('上传失败时必须抛出');
      } on BackupOrchestrationException catch (error) {
        caught = error;
      }

      expect(caught, isNotNull);
      expect(caught.stage, BackupStage.upload);
      expect(caught.message, '坚果云并发锁定中，请 30 秒后再试');
      expect(tempRoot.listSync(), isEmpty, reason: '上传失败更要清理，否则明文留在磁盘上');

      final List<SyncLogEntry> logs = await logDao.recent();
      expect(logs, hasLength(1));
      expect(logs.first.isSuccess, isFalse);
      expect(logs.first.errorMessage, contains('并发锁定'));
    });

    test('连续两次备份不会覆盖：同秒撞名会逐秒后移', () async {
      final BackupRunResult first =
          await buildOrchestrator().backupNow(masterPassword: 'pa55word');
      final BackupRunResult second =
          await buildOrchestrator().backupNow(masterPassword: 'pa55word');

      expect(first.fileName, 'ledger-20261128-223000.enc');
      expect(second.fileName, 'ledger-20261128-223001.enc');
      expect(second.upload.renamedForCollision, isTrue);
      expect(client.files, hasLength(2));
    });
  });

  group('BackupOrchestrator：从云端恢复', () {
    test('清空本地数据后，恢复把备份里的内容带回来', () async {
      final AccountDao dao = AccountDao(database: database);
      final int before = (await dao.getAll()).length;
      final String path = await seedRemoteBackup('pa55word');

      await dao.insert(const AccountModel(
        id: 'acc-scratch',
        name: '备份之后才建的账户',
        balanceCents: 12345,
        icon: 'cash',
        createdAt: 9999,
      ));
      expect((await dao.getAll()).length, before + 1);

      final RestoreRunResult result = await buildOrchestrator()
          .restoreFromRemote(remotePath: path, masterPassword: 'pa55word');

      final List<AccountModel> after = await dao.getAll();
      expect(after.length, before, reason: '恢复是覆盖，不是合并');
      expect(after.any((AccountModel a) => a.id == 'acc-scratch'), isFalse);
      expect(result.summary.cleared, isTrue);
      expect(result.summary.accounts, before);
      expect(result.tempFilesRemoved, isTrue);
      expect(tempRoot.listSync(), isEmpty);

      final List<SyncLogEntry> logs = await logDao.recent();
      expect(logs.every((SyncLogEntry e) => e.isSuccess), isTrue);
      // 指令 15：覆盖前先备份自己，所以这一轮会留下两条日志 ——
      // 一条救命快照，一条「恢复成功」。两条都该在，且都该是 success。
      expect(
        logs.map((SyncLogEntry e) => e.fileName),
        containsAll(<String>[
          'safety-before-restore-20261128-223000.enc',
          'ledger-20261128-223000.enc',
        ]),
      );
    });

    test('口令错误停在解密阶段，本地库一个字节都没动', () async {
      final String path = await seedRemoteBackup('right-password');
      final int before = (await AccountDao(database: database).getAll()).length;

      BackupOrchestrationException? caught;
      try {
        await buildOrchestrator()
            .restoreFromRemote(remotePath: path, masterPassword: 'wrong');
        fail('口令错误时必须抛出');
      } on BackupOrchestrationException catch (error) {
        caught = error;
      }

      expect(caught, isNotNull);
      expect(caught.stage, BackupStage.decrypt);
      expect(caught.message, contains('口令错误'));
      expect(caught.cause, isA<InvalidPasswordException>());
      expect((await AccountDao(database: database).getAll()).length, before,
          reason: '解密失败绝不允许走到清库那一步');
      expect(tempRoot.listSync(), isEmpty);
    });

    test('文件不是加密包：说「不是本应用生成的」而不是「口令错误」', () async {
      // 必须 >= headerLength + tagLength(77) 字节，否则先撞长度断言，
      // 报的是「口令错误」而不是「不是本应用生成的」。
      client.files[_remoteBackupPath] =
          Uint8List.fromList(List<int>.filled(200, 65));

      BackupOrchestrationException? caught;
      try {
        await buildOrchestrator().restoreFromRemote(
            remotePath: _remoteBackupPath, masterPassword: 'x');
        fail('魔数不对时必须抛出');
      } on BackupOrchestrationException catch (error) {
        caught = error;
      }

      expect(caught.stage, BackupStage.decrypt);
      expect(caught.message, contains('不是本应用生成的加密备份'));
    });

    test('解出来不是合法备份包：停在 import 之前，本地不动', () async {
      final int before = (await AccountDao(database: database).getAll()).length;
      client.files[_remoteBackupPath] = Uint8List.fromList(
        encodeBackupForTest('{"hello":"world"}', 'pa55word'),
      );

      BackupOrchestrationException? caught;
      try {
        await buildOrchestrator().restoreFromRemote(
            remotePath: _remoteBackupPath, masterPassword: 'pa55word');
        fail('内容不是备份包时必须抛出');
      } on BackupOrchestrationException catch (error) {
        caught = error;
      }

      expect(caught.stage, BackupStage.import);
      expect(caught.message, contains('备份内容校验失败'));
      expect((await AccountDao(database: database).getAll()).length, before);
    });

    test('云端 404：报下载失败', () async {
      BackupOrchestrationException? caught;
      try {
        await buildOrchestrator().restoreFromRemote(
          remotePath: 'MyPersonalApp/backups/ledger-20200101-000000.enc',
          masterPassword: 'x',
        );
        fail('远端没有这份文件时必须抛出');
      } on BackupOrchestrationException catch (error) {
        caught = error;
      }

      expect(caught.stage, BackupStage.download);
      expect(caught.message, contains('目录不存在'));
    });

    test('空路径与空口令都在动网络之前被拒绝', () async {
      await expectLater(
        buildOrchestrator()
            .restoreFromRemote(remotePath: '   ', masterPassword: 'x'),
        throwsA(isA<BackupOrchestrationException>().having(
          (BackupOrchestrationException e) => e.stage,
          'stage',
          BackupStage.download,
        )),
      );
      await expectLater(
        buildOrchestrator().restoreFromRemote(
            remotePath: _remoteBackupPath, masterPassword: ''),
        throwsA(isA<BackupOrchestrationException>().having(
          (BackupOrchestrationException e) => e.stage,
          'stage',
          BackupStage.decrypt,
        )),
      );
      expect(client.calls, isEmpty);
    });
  });

  group('BackupOrchestrator：云端备份清单', () {
    test('按时间倒序，且只认自己的命名规范', () async {
      final BackupOrchestrator orchestrator = buildOrchestrator();
      await orchestrator.backupNow(masterPassword: 'pa55word');
      await orchestrator.backupNow(masterPassword: 'pa55word');
      // 用户自己放进这个目录的其它文件不该出现在列表里。
      client.files['MyPersonalApp/backups/我的笔记.txt'] =
          Uint8List.fromList(utf8.encode('not a backup'));

      final List<WebDavBackupInfo> list =
          await orchestrator.listRemoteBackups();

      expect(list, hasLength(2));
      expect(list.first.name, 'ledger-20261128-223001.enc');
      expect(list.last.name, 'ledger-20261128-223000.enc');
    });

    test('目录还不存在时返回空列表，而不是报错', () async {
      client.onList = (String path) => throw _httpError(404);
      expect(await buildOrchestrator().listRemoteBackups(), isEmpty);
    });
  });

  group('BackupAndSyncScreen：凭据与连通性', () {
    late InMemorySecureKeyValueStore store;
    late FakeWebDavClient screenClient;

    setUp(() {
      store = InMemorySecureKeyValueStore();
      screenClient = FakeWebDavClient();
    });

    Future<void> settle(WidgetTester tester, {int frames = 20}) async {
      for (int i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> pumpScreen(WidgetTester tester) async {
      // 放大视口：这一页是一整条 ListView，默认 800x600 会把备份列表挤到屏幕外。
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            databaseProvider.overrideWithValue(database),
            secureKeyValueStoreProvider.overrideWithValue(store),
            webDavClientFactoryProvider.overrideWithValue(
              (WebDavCredentials credentials) => screenClient,
            ),
          ],
          child: const MaterialApp(home: BackupAndSyncScreen()),
        ),
      );
      await settle(tester);
    }

    Future<void> fillCredentials(WidgetTester tester) async {
      await tester.enterText(
        find.byKey(const ValueKey<String>('webdav-user-field')),
        'me@example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('webdav-password-field')),
        'app-password',
      );
      await settle(tester, frames: 4);
    }

    testWidgets('首屏：地址已预填默认值，没有备份时给的是引导而不是报错', (WidgetTester tester) async {
      await pumpScreen(tester);

      expect(find.byKey(const ValueKey<String>('webdav-config-card')),
          findsOneWidget);
      final TextField baseUrlField = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('webdav-base-url-field')),
      );
      expect(baseUrlField.controller?.text, WebDavCredentials.defaultBaseUrl);

      expect(find.byKey(const ValueKey<String>('webdav-configured-chip')),
          findsNothing);
      expect(
          find.byKey(const ValueKey<String>('connection-panel')), findsNothing);
      expect(find.byKey(const ValueKey<String>('backup-list-empty')),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey<String>('sync-log-panel')), findsOneWidget);
    });

    testWidgets('保存凭据后出现「已配置」标记，且真的写进了钥匙串', (WidgetTester tester) async {
      await pumpScreen(tester);
      await fillCredentials(tester);

      await tester.tap(find.byKey(const ValueKey<String>('webdav-save')));
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('webdav-configured-chip')),
          findsOneWidget);
      expect(find.textContaining('已保存'), findsOneWidget);
      expect(store.snapshot, isNotEmpty, reason: '保存必须落到存储层');
    });

    testWidgets('测试连接成功：三级全绿，摘要一句话说清能用了', (WidgetTester tester) async {
      await pumpScreen(tester);
      await fillCredentials(tester);

      await tester
          .tap(find.byKey(const ValueKey<String>('webdav-test-connection')));
      await settle(tester, frames: 40);

      expect(find.byKey(const ValueKey<String>('connection-panel')),
          findsOneWidget);
      expect(find.text('连接成功：云端目录可读可写，可以开始同步'), findsOneWidget);
      for (int i = 0; i < 3; i++) {
        expect(
            find.byKey(ValueKey<String>('connection-step-$i')), findsOneWidget);
      }
      // 探针必须被清掉，不能留在云端。
      expect(screenClient.files.containsKey('MyPersonalApp/.probe'), isFalse);
    });

    testWidgets('401 时把「应用密码」这条错因直接摆出来', (WidgetTester tester) async {
      screenClient.onPing = () => _httpError(401);
      await pumpScreen(tester);
      await fillCredentials(tester);

      await tester
          .tap(find.byKey(const ValueKey<String>('webdav-test-connection')));
      await settle(tester, frames: 40);

      expect(find.byKey(const ValueKey<String>('connection-summary')),
          findsOneWidget);
      expect(find.textContaining('凭据校验失败'), findsOneWidget);
      expect(find.textContaining('第三方专用密码'), findsWidgets);
    });
  });

  group('BackupAndSyncScreen：备份与恢复', () {
    late InMemorySecureKeyValueStore store;
    late FakeWebDavClient screenClient;

    setUp(() {
      store = InMemorySecureKeyValueStore();
      screenClient = FakeWebDavClient();
    });

    Future<void> settle(WidgetTester tester, {int frames = 20}) async {
      for (int i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> pumpScreen(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            databaseProvider.overrideWithValue(database),
            secureKeyValueStoreProvider.overrideWithValue(store),
            webDavClientFactoryProvider.overrideWithValue(
              (WebDavCredentials credentials) => screenClient,
            ),
          ],
          child: const MaterialApp(home: BackupAndSyncScreen()),
        ),
      );
      await settle(tester);
    }

    /// 备份/恢复链路里有真实文件 I/O 与 PBKDF2，假时钟推不动它。
    /// 每轮让真实事件循环转一小段再 pump 帧，直到 [until] 成立或用完轮数。
    Future<void> settleReal(
      WidgetTester tester, {
      bool Function()? until,
      int rounds = 50,
      int millis = 100,
      int frames = 6,
    }) async {
      for (int i = 0; i < rounds; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(Duration(milliseconds: millis));
        });
        await settle(tester, frames: frames);
        if (until != null && until()) return;
      }
    }

    Future<void> configureAccount(WidgetTester tester) async {
      await tester.enterText(
        find.byKey(const ValueKey<String>('webdav-user-field')),
        'me@example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('webdav-password-field')),
        'app-password',
      );
      await tester.tap(find.byKey(const ValueKey<String>('webdav-save')));
      await settle(tester);
    }

    testWidgets('一键备份：先问口令，成功后刷新列表并给出一条可读的结果', (WidgetTester tester) async {
      await pumpScreen(tester);
      await configureAccount(tester);

      await tester.tap(find.byKey(const ValueKey<String>('backup-now')));
      await settle(tester);
      expect(find.byKey(const ValueKey<String>('backup-password-dialog')),
          findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey<String>('backup-password-field')),
        'pa55word',
      );
      await tester
          .tap(find.byKey(const ValueKey<String>('backup-password-confirm')));
      await settleReal(
        tester,
        until: () => find.textContaining('备份完成：').evaluate().isNotEmpty,
      );

      expect(find.textContaining('备份完成：ledger-'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('backup-list-body')),
          findsOneWidget);
      expect(find.text('1 份'), findsOneWidget);
      expect(screenClient.files.keys.where((String k) => k.endsWith('.enc')),
          hasLength(1));
    });

    testWidgets('备份口令留空时不发起备份', (WidgetTester tester) async {
      await pumpScreen(tester);
      await configureAccount(tester);

      await tester.tap(find.byKey(const ValueKey<String>('backup-now')));
      await settle(tester);
      await tester
          .tap(find.byKey(const ValueKey<String>('backup-password-confirm')));
      await settle(tester, frames: 20);

      // 空口令时 confirm 不 pop：对话框留在屏幕上等人填，这本身是对的。
      expect(find.byKey(const ValueKey<String>('backup-password-dialog')),
          findsOneWidget);
      expect(
        screenClient.calls.where((String c) => c.startsWith('write:')),
        isEmpty,
        reason: '空口令不该写出任何东西',
      );
      expect(
        screenClient.calls.where((String c) => c.startsWith('mkdir:')),
        isEmpty,
        reason: '空口令连云端目录都不该碰',
      );
    });

    testWidgets('恢复前必须勾选「我明白」并输入口令，按钮才亮', (WidgetTester tester) async {
      final ExportPayload payload = await engine.exportToJson();
      screenClient.files[_remoteBackupPath] = Uint8List.fromList(
        encodeBackupForTest(payload.json, 'pa55word'),
      );

      await pumpScreen(tester);
      await configureAccount(tester);
      await tester
          .tap(find.byKey(const ValueKey<String>('backup-sync-refresh')));
      await settle(tester, frames: 30);

      await tester.tap(find.byKey(
          const ValueKey<String>('backup-restore-ledger-20261128-223000.enc')));
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('restore-confirm-dialog')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('restore-warning')),
          findsOneWidget);

      FilledButton confirmButton() => tester.widget<FilledButton>(
            find.byKey(const ValueKey<String>('restore-confirm')),
          );

      expect(confirmButton().onPressed, isNull, reason: '什么都没填时必须禁用');

      await tester.enterText(
        find.byKey(const ValueKey<String>('restore-password-field')),
        'pa55word',
      );
      await settle(tester, frames: 4);
      expect(confirmButton().onPressed, isNull, reason: '只输口令、没勾选仍然禁用');

      await tester
          .tap(find.byKey(const ValueKey<String>('restore-acknowledge')));
      await settle(tester, frames: 4);
      expect(confirmButton().onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey<String>('restore-confirm')));
      // 指令 15 之后恢复链路里多了一次「救命快照」的导出+加密+上传，
      // 真实 I/O 与 PBKDF2 的轮次翻倍，50 轮不够，给到 150 轮。
      await settleReal(
        tester,
        rounds: 150,
        until: () => find.textContaining('已恢复').evaluate().isNotEmpty,
      );

      expect(find.textContaining('已恢复'), findsOneWidget);
      expect(find.textContaining('覆盖本地全部记账数据'), findsOneWidget);
    });

    testWidgets('备份成功后同步日志面板出现这条记录', (WidgetTester tester) async {
      await pumpScreen(tester);
      await configureAccount(tester);

      await tester.tap(find.byKey(const ValueKey<String>('backup-now')));
      await settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey<String>('backup-password-field')),
        'pa55word',
      );
      await tester
          .tap(find.byKey(const ValueKey<String>('backup-password-confirm')));
      await settleReal(
        tester,
        until: () => find
            .byKey(const ValueKey<String>('sync-log-list'))
            .evaluate()
            .isNotEmpty,
      );

      expect(
          find.byKey(const ValueKey<String>('sync-log-list')), findsOneWidget);
      expect(
          find.byKey(const ValueKey<String>('sync-log-empty')), findsNothing);
    });
  });
}
