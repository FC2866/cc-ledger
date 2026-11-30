import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_client_adapter.dart';
import 'package:ledger/core/network/webdav_credentials.dart';
import 'package:ledger/core/network/webdav_error_mapper.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/core/network/webdav_service.dart';

/// 构造一个「像 webdav_client 抛出来的」Dio 异常。
///
/// webdav_client 的 newResponseError（utils.dart:57）就是包成
/// DioError(type: badResponse, error: statusMessage)，所以测试必须按这个形状造，
/// 否则测的是一个生产上永远不会出现的异常类型。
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

/// 可脚本化的假客户端。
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

  /// 远端文件的大小覆盖（有些用例想伪造 list 的 size）。
  final Map<String, int> sizeOverride = <String, int>{};

  /// 远端文件的 mtime 覆盖。
  final Map<String, DateTime> mtimeOverride = <String, DateTime>{};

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
      final String name = entry.key.split('/').last;
      entries.add(WebDavRemoteEntry(
        name: name,
        path: entry.key,
        isDirectory: false,
        sizeBytes: sizeOverride[entry.key] ?? entry.value.length,
        modifiedAt: mtimeOverride[entry.key],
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

void main() {
  group('WebDavErrorMapper：状态码映射', () {
    test('401 指向「应用密码」而不是登录密码', () {
      final WebDavException e = WebDavErrorMapper.forStatus(401);
      expect(e.message, '坚果云应用密码错误，请检查是否填入第三方专用密码');
      expect(e.code, WebDavErrorCode.unauthorized);
      expect(e.statusCode, 401);
      expect(e.isRetryable, isFalse, reason: '密码错重试一百次也一样');
    });

    test('404 提示目录不存在且会自动创建', () {
      final WebDavException e = WebDavErrorMapper.forStatus(404);
      expect(e.message, '坚果云备份目录不存在，系统将自动尝试创建');
      expect(e.code, WebDavErrorCode.notFound);
    });

    test('423 提示并发锁并给出 30 秒等待', () {
      final WebDavException e = WebDavErrorMapper.forStatus(423);
      expect(e.message, '坚果云并发锁定中，请 30 秒后再试');
      expect(e.code, WebDavErrorCode.locked);
      expect(e.isRetryable, isTrue, reason: '等 30 秒就会好，值得重试');
    });

    test('507 提示空间不足', () {
      final WebDavException e = WebDavErrorMapper.forStatus(507);
      expect(e.message, '坚果云存储空间不足，请清理后重试');
      expect(e.code, WebDavErrorCode.insufficientStorage);
      expect(e.isRetryable, isFalse, reason: '不清理空间重试也没用');
    });

    test('403/409/429/5xx 都有可读文案', () {
      expect(
          WebDavErrorMapper.forStatus(403).code, WebDavErrorCode.unauthorized);
      expect(WebDavErrorMapper.forStatus(409).code, WebDavErrorCode.conflict);
      expect(
          WebDavErrorMapper.forStatus(429).code, WebDavErrorCode.rateLimited);
      expect(WebDavErrorMapper.forStatus(503).code, WebDavErrorCode.server);
      expect(WebDavErrorMapper.forStatus(599).code, WebDavErrorCode.unknown);
      expect(WebDavErrorMapper.forStatus(599).message, contains('599'));
    });

    test('DioException(badResponse) 被拆成状态码再映射', () {
      final WebDavException e = WebDavErrorMapper.map(_httpError(507));
      expect(e.code, WebDavErrorCode.insufficientStorage);
      expect(e.message, '坚果云存储空间不足，请清理后重试');
    });

    test('Socket / 超时 / TLS 各自映射', () {
      final WebDavException socket =
          WebDavErrorMapper.map(const SocketException('Connection refused'));
      expect(socket.code, WebDavErrorCode.network);
      expect(socket.message, contains('网络连接失败'));

      final WebDavException timeout =
          WebDavErrorMapper.map(TimeoutException('slow'));
      expect(timeout.code, WebDavErrorCode.timeout);
      expect(timeout.message, '网络连接超时，请检查网络');

      final WebDavException tls =
          WebDavErrorMapper.map(const HandshakeException('bad cert'));
      expect(tls.code, WebDavErrorCode.tls);
      expect(tls.message, contains('TLS'));
    });

    test('DioException 的连接类错误也走同一套文案', () {
      final RequestOptions options = RequestOptions(path: '/dav/');
      final WebDavException timeout = WebDavErrorMapper.map(DioException(
        requestOptions: options,
        type: DioExceptionType.connectionTimeout,
      ));
      expect(timeout.code, WebDavErrorCode.timeout);
      expect(timeout.message, '网络连接超时，请检查网络');

      final WebDavException refused = WebDavErrorMapper.map(DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      ));
      expect(refused.code, WebDavErrorCode.network);
    });

    test('已经是 WebDavException 的幂等返回', () {
      const WebDavException original =
          WebDavException('原样', code: WebDavErrorCode.locked);
      expect(WebDavErrorMapper.map(original), same(original));
    });
  });

  group('凭据存储', () {
    test('未配置时 read 返回 null，配置后三项都在', () async {
      final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore();
      final WebDavCredentialStore credentials =
          WebDavCredentialStore(storage: store);

      expect(await credentials.read(), isNull);
      expect(await credentials.hasCredentials, isFalse);

      await credentials.save(const WebDavCredentials(
        baseUrl: 'https://dav.jianguoyun.com/dav',
        user: 'me@example.com',
        appPassword: 'abcd-efgh-ijkl',
      ));

      final WebDavCredentials? stored = await credentials.read();
      expect(stored, isNotNull);
      expect(stored!.user, 'me@example.com');
      expect(stored.appPassword, 'abcd-efgh-ijkl');
      expect(stored.normalizedBaseUrl, 'https://dav.jianguoyun.com/dav/');
      expect(await credentials.hasCredentials, isTrue);
    });

    test('保存空密码等于删除该项，不会把空串当有效值', () async {
      final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore();
      final WebDavCredentialStore credentials =
          WebDavCredentialStore(storage: store);
      await credentials.save(const WebDavCredentials(
        baseUrl: WebDavCredentials.defaultBaseUrl,
        user: 'me@example.com',
        appPassword: 'abcd-efgh-ijkl',
      ));
      await credentials.save(const WebDavCredentials(
        baseUrl: WebDavCredentials.defaultBaseUrl,
        user: 'me@example.com',
        appPassword: '',
      ));
      expect(store.snapshot.containsKey(WebDavCredentialStore.passwordKey),
          isFalse);
      final WebDavCredentials? stored = await credentials.read();
      expect(stored!.isConfigured, isFalse);
    });

    test('clear 之后回到「从未配置」', () async {
      final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore();
      final WebDavCredentialStore credentials =
          WebDavCredentialStore(storage: store);
      await credentials.save(const WebDavCredentials(
        baseUrl: WebDavCredentials.defaultBaseUrl,
        user: 'me@example.com',
        appPassword: 'abcd-efgh-ijkl',
      ));
      await credentials.clear();
      expect(await credentials.read(), isNull);
      expect(store.snapshot, isEmpty);
    });

    test('toString 与 describe 都不泄漏密码', () async {
      const WebDavCredentials credentials = WebDavCredentials(
        baseUrl: WebDavCredentials.defaultBaseUrl,
        user: 'someone@example.com',
        appPassword: 'abcd-efgh-ijkl',
      );
      expect(credentials.toString(), isNot(contains('abcd-efgh-ijkl')));
      expect(credentials.maskedUser, 's***@example.com');
      expect(credentials.maskedPassword, isNot(contains('abcd')));

      final WebDavCredentialStore store =
          WebDavCredentialStore(storage: InMemorySecureKeyValueStore());
      await store.save(credentials);
      final Map<String, Object?> described = await store.describe();
      expect(described['passwordLength'], 'abcd-efgh-ijkl'.length);
      expect(
        described.values.map((Object? v) => '$v').join(),
        isNot(contains('abcd-efgh-ijkl')),
      );
    });
  });

  group('三级连通性测试', () {
    test('三级全过：ping → mkdir → write → read → remove', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);

      final ConnectionTestResult result = await service.testConnection();

      expect(result.ok, isTrue, reason: result.summary);
      expect(result.steps.length, WebDavService.probeStepCount);
      expect(
        result.steps.map((ConnectionProbeStep s) => s.label).toList(),
        <String>['凭据校验', '写入校验', '回读校验'],
      );
      expect(result.summary, '连接成功：云端目录可读可写，可以开始同步');
      expect(result.failedStep, isNull);
      expect(result.isAuthFailure, isFalse);
      expect(result.remoteDir, 'MyPersonalApp/backups');
      expect(result.testedAt, DateTime(2026, 11, 28, 22, 30, 0));

      expect(
        client.directories,
        containsAll(<String>['MyPersonalApp', 'MyPersonalApp/backups']),
      );
      expect(client.files.containsKey('MyPersonalApp/backups/.probe'), isFalse,
          reason: '探针必须清理干净，否则云端会一直多一个文件');
      expect(client.calls.last, 'remove:MyPersonalApp/backups/.probe');
      expect(
        client.calls.indexOf('write:MyPersonalApp/backups/.probe'),
        lessThan(client.calls.indexOf('read:MyPersonalApp/backups/.probe')),
      );
    });

    test('探针内容是 1 KB 随机字节，两次不同（能识别缓存旧内容）', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      final List<Uint8List> payloads = <Uint8List>[];
      client.onWrite = (String path, Uint8List data) {
        if (path.endsWith(WebDavService.probeFileName)) {
          payloads.add(Uint8List.fromList(data));
        }
      };
      await service.testConnection();
      await service.testConnection();
      expect(payloads.length, 2);
      expect(payloads[0].length, WebDavService.probeSizeBytes);
      expect(payloads[0], isNot(equals(payloads[1])), reason: '固定内容会被缓存层骗过');
    });

    test('第一级 401：立刻停下，不再尝试建目录/写探针', () async {
      final FakeWebDavClient client =
          FakeWebDavClient(onPing: () => _httpError(401));
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);

      final ConnectionTestResult result = await service.testConnection();

      expect(result.ok, isFalse);
      expect(result.steps.length, 1);
      expect(result.steps.single.label, '凭据校验');
      expect(result.steps.single.detail, contains('应用密码错误'));
      expect(result.isAuthFailure, isTrue);
      expect(client.calls.where((String c) => c.startsWith('write')), isEmpty);
      expect(client.calls.where((String c) => c.startsWith('mkdir')), isEmpty);
    });

    test('第二级 507：说明空间不足，并尽力清掉残留探针', () async {
      final FakeWebDavClient client = FakeWebDavClient(
        onWrite: (String path, Uint8List data) => throw _httpError(507),
      );
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);

      final ConnectionTestResult result = await service.testConnection();

      expect(result.ok, isFalse);
      expect(result.steps.length, 2);
      expect(result.steps[1].label, '写入校验');
      expect(result.steps[1].detail, '坚果云存储空间不足，请清理后重试');
      expect(result.steps[1].error!.code, WebDavErrorCode.insufficientStorage);
      expect(client.calls, contains('remove:MyPersonalApp/backups/.probe'));
    });

    test('第二级 409：上级目录不存在的文案', () async {
      final FakeWebDavClient client = FakeWebDavClient(
        onEnsureDirectory: (String path) {
          if (path == WebDavService.backupsDir) throw _httpError(409);
        },
      );
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      final ConnectionTestResult result = await service.testConnection();
      expect(result.ok, isFalse);
      expect(result.steps[1].detail, contains('409'));
      expect(result.steps[1].error!.code, WebDavErrorCode.conflict);
    });

    test('第三级回读不一致：判定为云端假写入', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      client.onRead = (String path) => Uint8List(WebDavService.probeSizeBytes);
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);

      final ConnectionTestResult result = await service.testConnection();

      expect(result.ok, isFalse);
      expect(result.steps.length, 3);
      expect(result.steps[2].label, '回读校验');
      expect(result.steps[2].detail, contains('内容不一致'));
      expect(result.steps[2].error!.message, contains('未真正落盘'));
      expect(client.calls, contains('remove:MyPersonalApp/backups/.probe'));
    });

    test('第三级 404（写入没落地）：错误被映射，探针清理不抛', () async {
      final FakeWebDavClient client = FakeWebDavClient(
        onRead: (String path) => throw _httpError(404),
      );
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      final ConnectionTestResult result = await service.testConnection();
      expect(result.ok, isFalse);
      expect(result.steps[2].error!.code, WebDavErrorCode.notFound);
    });

    test('探针删除失败不影响「连通」的结论', () async {
      final FakeWebDavClient client = FakeWebDavClient(
        onRemove: (String path) => throw _httpError(423),
      );
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      final ConnectionTestResult result = await service.testConnection();
      expect(result.ok, isTrue, reason: '清理失败只影响整洁，不影响可读写');
    });
  });

  group('备份命名与解析', () {
    test('格式化严格是 ledger-YYYYMMDD-HHmmss.enc', () {
      expect(
        WebDavService.formatBackupFileName(DateTime(2026, 11, 28, 22, 30, 0)),
        'ledger-20261128-223000.enc',
      );
      expect(
        WebDavService.formatBackupFileName(DateTime(2026, 1, 2, 3, 4, 5)),
        'ledger-20260102-030405.enc',
      );
    });

    test('解析回原时间，非法值返回 null', () {
      final DateTime? parsed =
          WebDavService.parseBackupTimestamp('ledger-20261128-223000.enc');
      expect(parsed, DateTime(2026, 11, 28, 22, 30, 0));

      expect(WebDavService.parseBackupTimestamp('ledger-2026.enc'), isNull);
      expect(WebDavService.parseBackupTimestamp('backup.enc'), isNull);
      expect(
        WebDavService.parseBackupTimestamp('ledger-20261399-999999.enc'),
        isNull,
        reason: '13 月 99 日不能让 DateTime 自动滚成合法日期',
      );
      expect(WebDavService.parseBackupTimestamp('ledger-20261128-223000.zip'),
          isNull);
    });
  });

  group('上传与保留策略', () {
    late Directory tmp;
    late File payload;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('ledger_webdav_');
      payload = File('${tmp.path}/ledger-20261128-223000.enc');
      await payload.writeAsBytes(List<int>.generate(2048, (int i) => i % 251));
    });

    tearDown(() async {
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    });

    test('上传成功：命名正确、内容一致、目录被建', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);

      final BackupUploadResult result =
          await service.uploadEncryptedBackup(payload);

      expect(result.fileName, 'ledger-20261128-223000.enc');
      expect(result.remotePath,
          'MyPersonalApp/backups/ledger-20261128-223000.enc');
      expect(result.uploadedBytes, 2048);
      expect(result.deletedNames, isEmpty);
      expect(result.remainingCount, 1);
      expect(result.renamedForCollision, isFalse);
      expect(
        client.files['MyPersonalApp/backups/ledger-20261128-223000.enc'],
        equals(await payload.readAsBytes()),
      );
      expect(client.directories, contains(WebDavService.backupsDir));
    });

    test('本地文件不存在时拒绝上传', () async {
      final WebDavService service =
          WebDavService(client: FakeWebDavClient(), clock: _fixedClock);
      await expectLater(
        service.uploadEncryptedBackup(File('${tmp.path}/nope.enc')),
        throwsA(isA<WebDavException>()),
      );
    });

    test('本地文件是空的时候拒绝上传（空备份比没备份更危险）', () async {
      final File empty = File('${tmp.path}/empty.enc');
      await empty.writeAsBytes(<int>[]);
      final WebDavService service =
          WebDavService(client: FakeWebDavClient(), clock: _fixedClock);
      await expectLater(
        service.uploadEncryptedBackup(empty),
        throwsA(isA<WebDavException>().having(
            (WebDavException e) => e.message, 'message', contains('空的'))),
      );
    });

    test('同一秒重复上传不覆盖：时间戳逐秒后移', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);

      final BackupUploadResult first =
          await service.uploadEncryptedBackup(payload);
      final BackupUploadResult second =
          await service.uploadEncryptedBackup(payload);

      expect(first.fileName, 'ledger-20261128-223000.enc');
      expect(second.fileName, 'ledger-20261128-223001.enc');
      expect(second.renamedForCollision, isTrue);
      expect(client.files.length, 2, reason: '两份都必须还在，不能覆盖');
    });

    test('超过 10 份：从最旧的开始删，保留最新 10 份', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      for (int i = 1; i <= 10; i++) {
        final String name =
            WebDavService.formatBackupFileName(DateTime(2026, 11, i, 8, 0, 0));
        client.files['MyPersonalApp/backups/$name'] = Uint8List(64);
      }
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);

      final BackupUploadResult result =
          await service.uploadEncryptedBackup(payload);

      expect(result.deletedNames.length, 1);
      expect(result.deletedNames.single, 'ledger-20261101-080000.enc');
      expect(result.remainingCount, 10);
      final List<WebDavBackupInfo> remaining = await service.listBackups();
      expect(remaining.length, 10);
      expect(remaining.first.name, 'ledger-20261128-223000.enc',
          reason: '最新的必须排第一');
      expect(
        remaining.map((WebDavBackupInfo i) => i.name),
        isNot(contains('ledger-20261101-080000.enc')),
      );
      expect(
        client.calls
            .indexOf('write:MyPersonalApp/backups/ledger-20261128-223000.enc'),
        lessThan(client.calls.indexOf(
            'remove:MyPersonalApp/backups/ledger-20261101-080000.enc')),
      );
    });

    test('一次超出很多份：按旧到新删掉全部多余', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      for (int i = 1; i <= 15; i++) {
        final String name =
            WebDavService.formatBackupFileName(DateTime(2026, 11, i, 8, 0, 0));
        client.files['MyPersonalApp/backups/$name'] = Uint8List(64);
      }
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      final BackupUploadResult result =
          await service.uploadEncryptedBackup(payload);

      expect(result.deletedNames.length, 6);
      expect(result.deletedNames.first, 'ledger-20261101-080000.enc');
      expect(result.deletedNames.last, 'ledger-20261106-080000.enc');
      expect((await service.listBackups()).length, 10);
    });

    test('云端目录不存在（404）时按「没有备份」处理，不报错', () async {
      final FakeWebDavClient client = FakeWebDavClient(
        onList: (String path) => throw _httpError(404),
      );
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      expect(await service.listBackups(), isEmpty);
    });

    test('上传遇到 507 时把映射后的异常抛给调用方', () async {
      final FakeWebDavClient client = FakeWebDavClient(
        onWrite: (String path, Uint8List data) => throw _httpError(507),
      );
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      await expectLater(
        service.uploadEncryptedBackup(payload),
        throwsA(isA<WebDavException>().having((WebDavException e) => e.code,
            'code', WebDavErrorCode.insufficientStorage)),
      );
    });

    test('只把符合命名规范的文件当备份，别动用户其它文件', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      client.files['MyPersonalApp/backups/readme.txt'] = Uint8List(10);
      client.files['MyPersonalApp/backups/ledger-20261128-223000.enc'] =
          Uint8List(10);
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      final List<WebDavBackupInfo> backups = await service.listBackups();
      expect(backups.length, 1);
      expect(backups.single.name, 'ledger-20261128-223000.enc');
    });

    test('保留份数下限校验', () async {
      final WebDavService service =
          WebDavService(client: FakeWebDavClient(), clock: _fixedClock);
      await expectLater(
          service.pruneOldBackups(keep: 0), throwsA(isA<ArgumentError>()));
    });
  });

  group('下载', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('ledger_webdav_dl_');
    });

    tearDown(() async {
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    });

    test('下载到本地：内容一致，临时 .part 不残留', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      final List<int> body = List<int>.generate(512, (int i) => i % 256);
      client.files['MyPersonalApp/backups/ledger-20261128-223000.enc'] =
          Uint8List.fromList(body);
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      final File target = File('${tmp.path}/restore.enc');

      final File saved = await service.downloadBackup(
        'MyPersonalApp/backups/ledger-20261128-223000.enc',
        target,
      );

      expect(saved.path, target.path);
      expect(await saved.readAsBytes(), equals(body));
      expect(await File('${target.path}.part').exists(), isFalse);
    });

    test('下载失败（404）时不留下半截文件', () async {
      final FakeWebDavClient client = FakeWebDavClient(
        onDownload: (String path, String localPath) => throw _httpError(404),
      );
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      final File target = File('${tmp.path}/restore.enc');
      await expectLater(
        service.downloadBackup('MyPersonalApp/backups/gone.enc', target),
        throwsA(isA<WebDavException>().having(
            (WebDavException e) => e.code, 'code', WebDavErrorCode.notFound)),
      );
      expect(await target.exists(), isFalse);
      expect(await File('${target.path}.part').exists(), isFalse);
    });

    test('空路径直接拒绝，不发请求', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      final WebDavService service =
          WebDavService(client: client, clock: _fixedClock);
      await expectLater(
        service.downloadBackup('  ', File('${tmp.path}/x.enc')),
        throwsA(isA<WebDavException>()),
      );
      expect(client.calls, isEmpty);
    });
  });

  group('随机与时间可注入（可复现）', () {
    test('同一 seed 的探针内容相同，便于回放', () async {
      final FakeWebDavClient clientA = FakeWebDavClient();
      final FakeWebDavClient clientB = FakeWebDavClient();
      final List<Uint8List> payloads = <Uint8List>[];
      void capture(String path, Uint8List data) {
        if (path.endsWith(WebDavService.probeFileName)) {
          payloads.add(Uint8List.fromList(data));
        }
      }

      clientA.onWrite = capture;
      clientB.onWrite = capture;
      await WebDavService(
              client: clientA, clock: _fixedClock, random: Random(7))
          .testConnection();
      await WebDavService(
              client: clientB, clock: _fixedClock, random: Random(7))
          .testConnection();
      expect(payloads.length, 2);
      expect(payloads[0], equals(payloads[1]));
    });
  });

  group('WebDavSyncController（Riverpod 接线）', () {
    ProviderContainer makeContainer(FakeWebDavClient client,
        {InMemorySecureKeyValueStore? store}) {
      final ProviderContainer container = ProviderContainer(overrides: [
        secureKeyValueStoreProvider.overrideWithValue(
          store ?? InMemorySecureKeyValueStore(),
        ),
        webDavClientFactoryProvider.overrideWithValue(
          (WebDavCredentials credentials) => client,
        ),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    test('未配置凭据时给出可读异常，而不是空指针', () async {
      final ProviderContainer container = makeContainer(FakeWebDavClient());
      await container.read(webDavCredentialsProvider.future);
      await expectLater(
        container.read(webDavSyncControllerProvider).testConnection(),
        throwsA(isA<WebDavException>().having((WebDavException e) => e.code,
            'code', WebDavErrorCode.unauthorized)),
      );
    });

    test('配置凭据后走的是注入的客户端（不打真实网络）', () async {
      final FakeWebDavClient client = FakeWebDavClient();
      final ProviderContainer container = makeContainer(client);
      await container.read(webDavCredentialsProvider.future);
      await container.read(webDavCredentialsProvider.notifier).save(
            const WebDavCredentials(
              baseUrl: WebDavCredentials.defaultBaseUrl,
              user: 'me@example.com',
              appPassword: 'abcd-efgh-ijkl',
            ),
          );

      final ConnectionTestResult result =
          await container.read(webDavSyncControllerProvider).testConnection();
      expect(result.ok, isTrue, reason: result.summary);
      expect(client.calls.first, 'ping');
    });

    test('退出账号后凭据回到 null', () async {
      final ProviderContainer container = makeContainer(FakeWebDavClient());
      await container.read(webDavCredentialsProvider.future);
      await container.read(webDavCredentialsProvider.notifier).save(
            const WebDavCredentials(
              baseUrl: WebDavCredentials.defaultBaseUrl,
              user: 'me@example.com',
              appPassword: 'abcd-efgh-ijkl',
            ),
          );
      expect(await container.read(webDavCredentialsProvider.future), isNotNull);
      await container.read(webDavCredentialsProvider.notifier).clear();
      expect(await container.read(webDavCredentialsProvider.future), isNull);
    });
  });
}
