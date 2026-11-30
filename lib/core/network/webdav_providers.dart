import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'secure_key_value_store.dart';
import 'webdav_client_adapter.dart';
import 'webdav_credentials.dart';
import 'webdav_error_mapper.dart';
import 'webdav_service.dart';

/// 安全键值存储（生产走系统钥匙串；测试用 override 换成内存实现）。
final Provider<SecureKeyValueStore> secureKeyValueStoreProvider =
    Provider<SecureKeyValueStore>((Ref ref) => FlutterSecureKeyValueStore());

/// WebDAV 凭据仓库。
final Provider<WebDavCredentialStore> webDavCredentialStoreProvider =
    Provider<WebDavCredentialStore>((Ref ref) => WebDavCredentialStore(
          storage: ref.watch(secureKeyValueStoreProvider),
        ));

/// 当前已保存的凭据（null = 从未配置）。
class WebDavCredentialsNotifier extends AsyncNotifier<WebDavCredentials?> {
  @override
  Future<WebDavCredentials?> build() {
    return ref.watch(webDavCredentialStoreProvider).read();
  }

  /// 保存凭据并刷新状态。
  Future<void> save(WebDavCredentials credentials) async {
    state = const AsyncValue<WebDavCredentials?>.loading();
    state = await AsyncValue.guard<WebDavCredentials?>(() async {
      await ref.read(webDavCredentialStoreProvider).save(credentials);
      return credentials;
    });
  }

  /// 退出云端账号：清空钥匙串里的三项。
  Future<void> clear() async {
    await ref.read(webDavCredentialStoreProvider).clear();
    state = const AsyncValue<WebDavCredentials?>.data(null);
  }
}

final AsyncNotifierProvider<WebDavCredentialsNotifier, WebDavCredentials?>
    webDavCredentialsProvider =
    AsyncNotifierProvider<WebDavCredentialsNotifier, WebDavCredentials?>(
  WebDavCredentialsNotifier.new,
);

/// 供测试覆盖的客户端工厂：给定凭据返回一个 [WebDavClientAdapter]。
///
/// 生产环境返回真实坚果云客户端；测试注入 Fake，避免打真实网络。
typedef WebDavClientFactory = WebDavClientAdapter Function(
    WebDavCredentials credentials);

final Provider<WebDavClientFactory> webDavClientFactoryProvider =
    Provider<WebDavClientFactory>((Ref ref) {
  return (WebDavCredentials credentials) => RealWebDavClient(
        baseUrl: credentials.normalizedBaseUrl,
        user: credentials.user,
        appPassword: credentials.appPassword,
      );
});

/// 云端同步控制器：所有网络操作都从这里走，异常统一是 [WebDavException]。
class WebDavSyncController {
  WebDavSyncController(this._ref);

  final Ref _ref;

  /// 用当前凭据构造服务；未配置时抛 [WebDavException]（而不是空指针）。
  Future<WebDavService> _service() async {
    final WebDavCredentials? credentials =
        await _ref.read(webDavCredentialsProvider.future);
    if (credentials == null || !credentials.isConfigured) {
      throw const WebDavException(
        '还没有配置坚果云账号，请先填写账号与应用密码',
        code: WebDavErrorCode.unauthorized,
      );
    }
    return WebDavService(
      client: _ref.read(webDavClientFactoryProvider)(credentials),
    );
  }

  /// 三级连通性测试。
  Future<ConnectionTestResult> testConnection() async {
    final WebDavService service = await _service();
    return service.testConnection();
  }

  /// 上传加密备份并按保留策略清理。
  Future<BackupUploadResult> uploadBackup(String localPath) async {
    final WebDavService service = await _service();
    return service.uploadEncryptedBackup(File(localPath));
  }

  /// 列出云端备份（最新在前）。
  Future<List<WebDavBackupInfo>> listBackups() async {
    final WebDavService service = await _service();
    return service.listBackups();
  }

  /// 下载云端备份到本地路径。
  Future<void> downloadBackup(String remotePath, String localPath) async {
    final WebDavService service = await _service();
    await service.downloadBackup(remotePath, File(localPath));
  }
}

final Provider<WebDavSyncController> webDavSyncControllerProvider =
    Provider<WebDavSyncController>((Ref ref) => WebDavSyncController(ref));
