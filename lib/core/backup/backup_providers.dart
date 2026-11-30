import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auto_capture/domain/capture_draft_pool.dart';

import '../../app/providers.dart';
import '../network/webdav_credentials.dart';
import '../network/webdav_error_mapper.dart';
import '../network/webdav_providers.dart';
import '../network/webdav_service.dart';
import '../network/secure_key_value_store.dart';
import 'auto_backup_scheduler.dart';
import 'backup_data_engine.dart';
import 'backup_orchestrator.dart';
import 'sync_log_dao.dart';

/// 备份引擎（挂在当前数据库连接上）。
final Provider<BackupDataEngine> backupEngineProvider =
    Provider<BackupDataEngine>((Ref ref) {
  return BackupDataEngine(database: ref.watch(databaseProvider));
});

/// 灾备控制器：导出 / 导入，导入成功后 bump 账目版本号。
class BackupController {
  const BackupController(this._ref);

  final Ref _ref;

  BackupDataEngine get _engine => _ref.read(backupEngineProvider);

  Future<ExportPayload> export() => _engine.exportToJson();

  Future<ImportSummary> import(String json, {bool clearExisting = true}) async {
    final ImportSummary summary =
        await _engine.importFromJson(json, clearExisting: clearExisting);
    _ref.read(ledgerRevisionProvider.notifier).bump();
    return summary;
  }

  Future<ImportSummary> inspect(String json) => _engine.inspect(json);
}

final Provider<BackupController> backupControllerProvider =
    Provider<BackupController>(BackupController.new);

/// 同步日志读写。
final Provider<SyncLogDao> syncLogDaoProvider = Provider<SyncLogDao>((Ref ref) {
  return SyncLogDao(database: ref.watch(databaseProvider));
});

/// 最近若干条同步日志（新的在前）。每次 [ledgerRevisionProvider] 变化都会重读。
final FutureProvider<List<SyncLogEntry>> recentSyncLogsProvider =
    FutureProvider<List<SyncLogEntry>>((Ref ref) {
  ref.watch(ledgerRevisionProvider);
  return ref.watch(syncLogDaoProvider).recent(limit: 5);
});

/// 用当前凭据构造好的 [WebDavService]。
///
/// 放在 FutureProvider 里而不是普通 Provider，是因为凭据本身是异步读钥匙串的。
/// 未配置时抛 [WebDavException]（而不是返回 null），让调用方只有一条错误路径。
final FutureProvider<WebDavService> webDavServiceProvider =
    FutureProvider<WebDavService>((Ref ref) async {
  final WebDavCredentials? credentials =
      await ref.watch(webDavCredentialsProvider.future);
  if (credentials == null || !credentials.isConfigured) {
    throw const WebDavException(
      '还没有配置坚果云账号，请先填写账号与应用密码',
      code: WebDavErrorCode.unauthorized,
    );
  }
  final WebDavClientFactory factory = ref.watch(webDavClientFactoryProvider);
  return WebDavService(client: factory(credentials));
});

/// 备份全链路编排器（依赖凭据 → 服务 → 引擎 + 日志）。
final FutureProvider<BackupOrchestrator> backupOrchestratorProvider =
    FutureProvider<BackupOrchestrator>((Ref ref) async {
  final WebDavService service = await ref.watch(webDavServiceProvider.future);
  return BackupOrchestrator(
    engine: ref.watch(backupEngineProvider),
    service: service,
    logDao: ref.watch(syncLogDaoProvider),
  );
});

/// UI 层的唯一入口：所有会改动数据的操作都在这里收口。
///
/// 恢复成功后必须 bump 账目版本号 —— 这是「编排器是纯 Dart 类、不认识
/// Riverpod」的代价，也是它的好处：编排逻辑可以脱离容器单测。
class BackupSyncController {
  const BackupSyncController(this._ref);

  final Ref _ref;

  Future<BackupOrchestrator> _orchestrator() =>
      _ref.read(backupOrchestratorProvider.future);

  /// 三级连通性测试（不走编排器，直接打服务层）。
  Future<ConnectionTestResult> testConnection() async {
    final WebDavService service = await _ref.read(webDavServiceProvider.future);
    return service.testConnection();
  }

  /// 列出云端备份（最新在前）。
  Future<List<WebDavBackupInfo>> listBackups() async {
    final BackupOrchestrator orchestrator = await _orchestrator();
    return orchestrator.listRemoteBackups();
  }

  /// 一键备份。
  Future<BackupRunResult> backupNow(String masterPassword) async {
    final BackupOrchestrator orchestrator = await _orchestrator();
    final BackupRunResult result =
        await orchestrator.backupNow(masterPassword: masterPassword);
    _ref.read(ledgerRevisionProvider.notifier).bump();
    return result;
  }

  /// 从云端恢复（会清空本地数据）。
  Future<RestoreRunResult> restoreFromRemote({
    required String remotePath,
    required String masterPassword,
  }) async {
    final BackupOrchestrator orchestrator = await _orchestrator();
    final RestoreRunResult result = await orchestrator.restoreFromRemote(
      remotePath: remotePath,
      masterPassword: masterPassword,
    );
    _ref.read(ledgerRevisionProvider.notifier).bump();
    // 恢复是整库替换：旧账本的账户与分类都没了，而草稿池是独立存在
    // 钥匙串里的一段 JSON，池里那几条 draft 的 accountId 还指着旧 id。
    // 不清掉就会留下「点记上必然失败」的死草稿 —— 和清空账本同一个坑。
    await _ref.read(captureDraftPoolProvider.notifier).clear();
    return result;
  }
}

final Provider<BackupSyncController> backupSyncControllerProvider =
    Provider<BackupSyncController>(BackupSyncController.new);

/// 「静默自动备份」开关（指令 15）。
///
/// 默认关。这不是保守，是必要：自动上传等于把记账数据周期性发到第三方云盘，
/// 必须由用户亲手打开。开关状态存在钥匙串里（与凭据同一个存储），
/// 卸载重装才会丢，换设备不会跟着走。
class AutoBackupEnabledNotifier extends AsyncNotifier<bool> {
  /// 存储键。改这个键等于让所有老用户回到默认关闭状态。
  static const String storageKey = 'ledger.auto_backup.enabled.v1';

  @override
  Future<bool> build() async {
    final SecureKeyValueStore store = ref.watch(secureKeyValueStoreProvider);
    final String? raw = await store.read(storageKey);
    return raw == 'true';
  }

  /// 打开 / 关闭。写入失败时状态回滚成 [AsyncError]，UI 会自己显示错误。
  Future<void> setEnabled(bool enabled) async {
    state = const AsyncValue<bool>.loading();
    state = await AsyncValue.guard(() async {
      final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
      await store.write(storageKey, enabled ? 'true' : 'false');
      return enabled;
    });
  }
}

final AsyncNotifierProvider<AutoBackupEnabledNotifier, bool>
    autoBackupEnabledProvider =
    AsyncNotifierProvider<AutoBackupEnabledNotifier, bool>(
  AutoBackupEnabledNotifier.new,
);

/// 自动备份用的口令存储（指令 15）。
final Provider<AutoBackupPasswordStore> autoBackupPasswordStoreProvider =
    Provider<AutoBackupPasswordStore>((Ref ref) {
  return AutoBackupPasswordStore(
    storage: ref.watch(secureKeyValueStoreProvider),
  );
});

/// 静默自动备份调度器（指令 15）。
///
/// 三道闸门按顺序判：开关打开 → 坚果云凭据已配置 → 钥匙串里存着备份口令。
/// 任何一道不过就静默跳过（不写日志、不进冷却），因为这是「本就不该跑」，
/// 而不是「跑失败了」。
///
/// 注意 [AutoBackupScheduler] 成功后**不会** bump 账目版本号：自动备份不改
/// 任何一条数据，bump 会让看板重查一遍，还会再触发一次调度，直接打成死循环。
final Provider<AutoBackupScheduler> autoBackupSchedulerProvider =
    Provider<AutoBackupScheduler>((Ref ref) {
  final AutoBackupScheduler scheduler = AutoBackupScheduler(
    resolvePassword: () async {
      final bool enabled = ref.read(autoBackupEnabledProvider).value ?? false;
      if (!enabled) return null;
      final WebDavCredentials? credentials =
          ref.read(webDavCredentialsProvider).value;
      if (credentials == null || !credentials.isConfigured) return null;
      return ref.read(autoBackupPasswordStoreProvider).read();
    },
    runBackup: (String masterPassword) async {
      final BackupOrchestrator orchestrator =
          await ref.read(backupOrchestratorProvider.future);
      return orchestrator.backupNow(masterPassword: masterPassword);
    },
  );
  ref.onDispose(scheduler.dispose);
  // 账目一有变化就排队（15 秒防抖 + 5 分钟冷却在调度器内部）。
  ref.listen<int>(ledgerRevisionProvider, (int? previous, int next) {
    scheduler.notifyLedgerChanged();
  });
  return scheduler;
});
