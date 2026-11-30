import 'dart:convert';
import 'dart:io';

import '../crypto/aes_security_helper.dart';
import '../network/webdav_error_mapper.dart';
import '../network/webdav_service.dart';
import 'backup_data_engine.dart';
import 'sync_log_dao.dart';

/// 备份/恢复过程中的编排层异常（指令 14）。
///
/// 与 [WebDavException] 分开：那是「网络说了什么」，这是「整个流程在哪一步
/// 停下」。UI 需要的是后者 —— 用户不关心 Dio 还是 Socket，他要知道
/// 「加密没做完」还是「解密密码错了」。
class BackupOrchestrationException implements Exception {
  const BackupOrchestrationException(
    this.message, {
    required this.stage,
    this.cause,
  });

  /// 可直接展示的中文原因。
  final String message;

  /// 停在哪一步。
  final BackupStage stage;

  /// 底层异常（WebDavException / InvalidPasswordException / ...）。
  final Object? cause;

  @override
  String toString() => message;
}

/// 编排流程的各个阶段，用于错误归因与测试断言。
enum BackupStage {
  export,
  writeTemp,
  encrypt,
  upload,
  listRemote,
  download,
  decrypt,
  import,
  cleanup,
}

/// 一次成功备份的完整结果。
class BackupRunResult {
  const BackupRunResult({
    required this.upload,
    required this.recordCount,
    required this.plainBytes,
    required this.encryptedBytes,
    required this.elapsed,
    required this.logId,
    required this.tempFilesRemoved,
  });

  /// 上传层的结果（文件名、远端路径、被清理掉的旧备份名）。
  final BackupUploadResult upload;

  /// 备份里四张表的记录总数。
  final int recordCount;

  /// 加密前的明文 JSON 字节数。
  final int plainBytes;

  /// 加密后的密文字节数。
  final int encryptedBytes;

  /// 全流程耗时（导出 → 上传完成）。
  final Duration elapsed;

  /// 写进 sync_logs 的日志 id（日志写失败时为 null）。
  final String? logId;

  /// 临时文件是否全部清理干净。false 表示磁盘上可能残留明文。
  final bool tempFilesRemoved;

  String get fileName => upload.fileName;

  @override
  String toString() => 'BackupRunResult($fileName, $recordCount 条, '
      '$encryptedBytes B, 临时文件已清理: $tempFilesRemoved)';
}

/// 一次成功恢复的完整结果。
class RestoreRunResult {
  const RestoreRunResult({
    required this.remotePath,
    required this.summary,
    required this.recordCount,
    required this.elapsed,
    required this.logId,
    required this.tempFilesRemoved,
    this.safetyBackupFileName,
    this.safetyBackupCreated = false,
  });

  /// 被拉取的远端路径。
  final String remotePath;

  /// 导入结果（各表条数）。
  final ImportSummary summary;

  /// 恢复后的记录总数。
  final int recordCount;

  final Duration elapsed;

  final String? logId;

  final bool tempFilesRemoved;

  /// 恢复前自动上传的「救命快照」文件名（指令 15）。
  ///
  /// 为 null 表示快照没做成——此时 [safetyBackupCreated] 为 false，调用方
  /// 应该在结果页提醒用户「这次覆盖没有安全网」。
  final String? safetyBackupFileName;

  /// 救命快照是否成功上传。
  final bool safetyBackupCreated;

  @override
  String toString() => 'RestoreRunResult($remotePath, $recordCount 条, '
      '临时文件已清理: $tempFilesRemoved, '
      '救命快照: ${safetyBackupFileName ?? '未创建'})';
}

/// 备份全链路编排器（指令 14）。
///
/// 把「导出 JSON → 加密 → 上传」与「下载 → 解密 → 导入」两条链路封成一个
/// 事务性的黑盒。上层（UI / 定时任务）只调两个方法，不需要知道临时文件、
/// 加密格式、日志表的存在。
///
/// 【临时文件策略】明文 JSON 只存在于系统临时目录，且在任何情况下都会在
/// finally 语义的清理里删掉（包括加密失败、上传失败、程序抛异常）。明文记账
/// 数据落在临时目录里没人清理，比备份失败严重得多。
///
/// 【恢复的原子性】解密必须先于清库。顺序是：下载 → 解密 → 校验 JSON 可读
/// → 才允许 importFromJson(clearExisting: true)。任何一步失败，本地库一个
/// 字节都没动过。
class BackupOrchestrator {
  BackupOrchestrator({
    required BackupDataEngine engine,
    required WebDavService service,
    SyncLogDao? logDao,
    Directory? tempDir,
    DateTime Function()? clock,
  })  : _engine = engine,
        _service = service,
        _logDao = logDao,
        _tempDir = tempDir,
        _clock = clock ?? DateTime.now;

  final BackupDataEngine _engine;
  final WebDavService _service;
  final SyncLogDao? _logDao;

  /// 临时目录；null 表示用系统临时目录。
  final Directory? _tempDir;

  final DateTime Function() _clock;

  /// 临时目录名前缀，便于在系统临时目录里认出并人工清理。
  static const String tempPrefix = 'ledger_backup_';

  /// 一键备份：导出 → 写临时 JSON → 加密成 .enc → 上传 → 清理 → 记日志。
  ///
  /// 抛 [BackupOrchestrationException]（已翻译中文，带 [BackupStage]）。
  Future<BackupRunResult> backupNow({
    required String masterPassword,
    String? fileNameOverride,
  }) async {
    if (masterPassword.isEmpty) {
      throw const BackupOrchestrationException(
        '备份口令不能为空',
        stage: BackupStage.encrypt,
      );
    }
    final Stopwatch watch = Stopwatch()..start();
    Directory? workDir;
    File? plainFile;
    File? encFile;
    bool cleaned = false;
    String fileNameForLog = '';

    try {
      // 1. 导出全量 JSON。
      final ExportPayload payload;
      try {
        payload = await _engine.exportToJson();
      } catch (error) {
        throw BackupOrchestrationException(
          '导出数据失败：$error',
          stage: BackupStage.export,
          cause: error,
        );
      }

      // 2. 建独立临时目录（而不是往系统临时目录里散两个文件）：
      //    恢复失败时整目录删掉，不会有半截文件漏网。
      workDir = await Directory(_tempDirPath()).create(recursive: true);

      plainFile = File('${workDir.path}${Platform.pathSeparator}payload.json');
      try {
        await plainFile.writeAsString(payload.json, flush: true);
      } catch (error) {
        throw BackupOrchestrationException(
          '写入临时备份文件失败：$error',
          stage: BackupStage.writeTemp,
          cause: error,
        );
      }

      // 3. 加密。输出文件放在同一临时目录，上传完立刻删。
      encFile = File('${workDir.path}${Platform.pathSeparator}payload.enc');
      try {
        await AesSecurityHelper.encryptDatabaseFile(
          plainFile,
          encFile,
          masterPassword,
        );
      } catch (error) {
        throw BackupOrchestrationException(
          '加密备份失败：$error',
          stage: BackupStage.encrypt,
          cause: error,
        );
      }
      final int plainBytes = await plainFile.length();
      final int encryptedBytes = await encFile.length();

      // 4. 上传（含保留策略清理）。文件名由服务层按上传时刻生成。
      final BackupUploadResult upload;
      try {
        upload = await _service.uploadEncryptedBackup(
          encFile,
          fileNameOverride: fileNameOverride,
        );
      } on WebDavException catch (error) {
        throw BackupOrchestrationException(
          error.message,
          stage: BackupStage.upload,
          cause: error,
        );
      } catch (error) {
        throw BackupOrchestrationException(
          '上传备份失败：$error',
          stage: BackupStage.upload,
          cause: error,
        );
      }
      fileNameForLog = upload.fileName;

      watch.stop();
      // 5. 清理临时文件（明文优先）。
      cleaned = await _dispose(plainFile, encFile, workDir);

      final String? logId = await _logDao?.append(
        status: SyncLogStatus.success,
        fileName: upload.fileName,
        syncTime: _clock().millisecondsSinceEpoch,
      );

      return BackupRunResult(
        upload: upload,
        recordCount: payload.recordCount,
        plainBytes: plainBytes,
        encryptedBytes: encryptedBytes,
        elapsed: watch.elapsed,
        logId: logId,
        tempFilesRemoved: cleaned,
      );
    } catch (error) {
      watch.stop();
      cleaned = await _dispose(plainFile, encFile, workDir);
      await _logDao?.append(
        status: SyncLogStatus.failure,
        fileName: fileNameForLog,
        errorMessage: _messageOf(error),
        syncTime: _clock().millisecondsSinceEpoch,
      );
      if (error is BackupOrchestrationException) rethrow;
      throw BackupOrchestrationException(
        '备份失败：$error',
        stage: BackupStage.upload,
        cause: error,
      );
    }
  }

  /// 从云端备份恢复：下载 → 解密 → 校验 → 导入（清空现有数据）。
  ///
  /// 抛 [BackupOrchestrationException]。密码错误时 stage 为
  /// [BackupStage.decrypt]，cause 是 [InvalidPasswordException]，本地库
  /// 未做任何修改。
  Future<RestoreRunResult> restoreFromRemote({
    required String remotePath,
    required String masterPassword,
  }) async {
    if (remotePath.trim().isEmpty) {
      throw const BackupOrchestrationException(
        '没有指定要恢复的云端备份',
        stage: BackupStage.download,
      );
    }
    if (masterPassword.isEmpty) {
      throw const BackupOrchestrationException(
        '恢复口令不能为空',
        stage: BackupStage.decrypt,
      );
    }
    final Stopwatch watch = Stopwatch()..start();
    Directory? workDir;
    File? encFile;
    File? plainFile;
    bool cleaned = false;
    final String fileNameForLog = _fileNameOf(remotePath);

    try {
      workDir = await Directory(_tempDirPath()).create(recursive: true);

      // 1. 下载密文。
      encFile = File('${workDir.path}${Platform.pathSeparator}payload.enc');
      try {
        await _service.downloadBackup(remotePath, encFile);
      } on WebDavException catch (error) {
        throw BackupOrchestrationException(
          error.message,
          stage: BackupStage.download,
          cause: error,
        );
      } catch (error) {
        throw BackupOrchestrationException(
          '下载备份失败：$error',
          stage: BackupStage.download,
          cause: error,
        );
      }

      // 2. 解密。密码错在这里停下 —— 此时本地库还没被碰过。
      plainFile = File('${workDir.path}${Platform.pathSeparator}payload.json');
      try {
        await AesSecurityHelper.decryptDatabaseFile(
          encFile,
          plainFile,
          masterPassword,
        );
      } on InvalidPasswordException catch (error) {
        throw BackupOrchestrationException(
          '口令错误，这份备份解不开（本地数据没有任何改动）',
          stage: BackupStage.decrypt,
          cause: error,
        );
      } on NotAnEncryptedFileException catch (error) {
        throw BackupOrchestrationException(
          '这个文件不是本应用生成的加密备份',
          stage: BackupStage.decrypt,
          cause: error,
        );
      } catch (error) {
        throw BackupOrchestrationException(
          '解密失败：$error',
          stage: BackupStage.decrypt,
          cause: error,
        );
      }

      // 3. 先只读校验 JSON 结构，再决定要不要清库。
      //    这一步能在真正写库之前拦住「文件解开了但不是备份」的情况。
      final String json;
      try {
        json = await plainFile.readAsString();
        await _engine.inspect(json);
      } on BackupFormatException catch (error) {
        throw BackupOrchestrationException(
          '备份内容校验失败：${error.message}',
          stage: BackupStage.import,
          cause: error,
        );
      } catch (error) {
        throw BackupOrchestrationException(
          '读取备份内容失败：$error',
          stage: BackupStage.import,
          cause: error,
        );
      }

      // 4. 覆盖之前先给自己留一条退路（指令 15）。
      //    走到这里说明：口令对、文件确实是本应用的加密备份、JSON 结构合法，
      //    覆盖马上就要发生。快照失败绝不阻断恢复——用户点恢复是为了拿回数据，
      //    不该被一个附加保险卡死；成败都记进结果对象，让 UI 如实说出来。
      String? safetyFileName;
      bool safetyCreated = false;
      try {
        final BackupRunResult snapshot = await backupNow(
          masterPassword: masterPassword,
          fileNameOverride: WebDavService.formatSafetyBackupFileName(_clock()),
        );
        safetyFileName = snapshot.fileName;
        safetyCreated = true;
      } catch (_) {
        // 静默降级：本地库此刻还没动过，用户重试一次就是重来一遍。
        safetyFileName = null;
        safetyCreated = false;
      }

      // 5. 全表原子恢复。
      final ImportSummary summary;
      try {
        summary = await _engine.importFromJson(json, clearExisting: true);
      } catch (error) {
        throw BackupOrchestrationException(
          '恢复数据失败（本地库已回滚，未改动）：$error',
          stage: BackupStage.import,
          cause: error,
        );
      }

      watch.stop();
      cleaned = await _dispose(plainFile, encFile, workDir);

      final String? logId = await _logDao?.append(
        status: SyncLogStatus.success,
        fileName: fileNameForLog,
        syncTime: _clock().millisecondsSinceEpoch,
      );

      return RestoreRunResult(
        remotePath: remotePath,
        summary: summary,
        recordCount: summary.total,
        elapsed: watch.elapsed,
        logId: logId,
        tempFilesRemoved: cleaned,
        safetyBackupFileName: safetyFileName,
        safetyBackupCreated: safetyCreated,
      );
    } catch (error) {
      watch.stop();
      cleaned = await _dispose(plainFile, encFile, workDir);
      await _logDao?.append(
        status: SyncLogStatus.failure,
        fileName: fileNameForLog,
        errorMessage: _messageOf(error),
        syncTime: _clock().millisecondsSinceEpoch,
      );
      if (error is BackupOrchestrationException) rethrow;
      throw BackupOrchestrationException(
        '恢复失败：$error',
        stage: BackupStage.import,
        cause: error,
      );
    }
  }

  /// 只读地看一眼云端有哪些备份（透传给服务层，方便 UI 一处调用）。
  Future<List<WebDavBackupInfo>> listRemoteBackups() async {
    try {
      return await _service.listBackups();
    } on WebDavException catch (error) {
      throw BackupOrchestrationException(
        error.message,
        stage: BackupStage.listRemote,
        cause: error,
      );
    }
  }

  /// 删临时目录。返回「是否确认清理干净」。
  ///
  /// 明文文件先单独删一次再删目录：递归删除万一在某个平台上部分失败，
  /// 至少明文那一份已经没了。
  Future<bool> _dispose(File? plain, File? enc, Directory? dir) async {
    bool ok = true;
    for (final File? file in <File?>[plain, enc]) {
      if (file == null) continue;
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        ok = false;
      }
    }
    if (dir != null) {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {
        ok = false;
      }
    }
    return ok;
  }

  /// 进程内自增序号：同一毫秒里可能连开两个临时目录（恢复流程顺手做一次
  /// 救命快照），只用毫秒戳会撞名，后开的那个会把前一个的文件删掉。
  static int _tempSeq = 0;

  /// 建一个本次操作独占的临时目录路径。
  String _tempDirPath() {
    final String base = (_tempDir ?? Directory.systemTemp).path;
    return '$base${Platform.pathSeparator}$tempPrefix${_stamp()}_${_tempSeq++}';
  }

  String _stamp() {
    final DateTime now = _clock();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${now.millisecondsSinceEpoch}_${two(now.second)}';
  }

  static String _fileNameOf(String remotePath) {
    final int slash = remotePath.lastIndexOf('/');
    return slash < 0 ? remotePath : remotePath.substring(slash + 1);
  }

  static String _messageOf(Object error) {
    if (error is BackupOrchestrationException) return error.message;
    if (error is WebDavException) return error.message;
    if (error is InvalidPasswordException) return '口令错误，这份备份解不开';
    if (error is NotAnEncryptedFileException) {
      return '这个文件不是本应用生成的加密备份';
    }
    if (error is BackupFormatException) return error.message;
    return error.toString();
  }
}

/// 供测试与调试：把一段 JSON 直接加密成字节（不落盘）。
///
/// 生产代码不用它，但测试里要造「一份云端备份」时，这条路径最短。
List<int> encodeBackupForTest(String json, String password) {
  return AesSecurityHelper.encryptBytes(utf8.encode(json), password);
}
