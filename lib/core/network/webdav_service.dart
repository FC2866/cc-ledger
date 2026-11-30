import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'webdav_client_adapter.dart';
import 'webdav_credentials.dart';
import 'webdav_error_mapper.dart';

/// 三级连通性测试中的一级（指令 13）。
class ConnectionProbeStep {
  const ConnectionProbeStep({
    required this.label,
    required this.ok,
    required this.detail,
    required this.elapsed,
    this.error,
  });

  /// 这一级在做什么（给用户看的短句）。
  final String label;

  /// 是否通过。
  final bool ok;

  /// 结果说明：成功时描述验证到什么，失败时是映射后的中文原因。
  final String detail;

  /// 这一级耗时。
  final Duration elapsed;

  /// 失败时的结构化错误。
  final WebDavException? error;

  ConnectionProbeStep copyWith({
    bool? ok,
    String? detail,
    Duration? elapsed,
    WebDavException? error,
  }) {
    return ConnectionProbeStep(
      label: label,
      ok: ok ?? this.ok,
      detail: detail ?? this.detail,
      elapsed: elapsed ?? this.elapsed,
      error: error ?? this.error,
    );
  }
}

/// 三级连通性测试的完整结果。
class ConnectionTestResult {
  const ConnectionTestResult({
    required this.steps,
    required this.baseUrl,
    required this.remoteDir,
    required this.totalElapsed,
    required this.testedAt,
  });

  /// 按执行顺序排列的三级结果（失败时后续级别不再执行，长度会小于 3）。
  final List<ConnectionProbeStep> steps;

  /// 被测的服务器地址。
  final String baseUrl;

  /// 探针写入的远端目录。
  final String remoteDir;

  /// 总耗时。
  final Duration totalElapsed;

  /// 测试时刻。
  final DateTime testedAt;

  /// 三级全过才算连通。
  bool get ok =>
      steps.length == WebDavService.probeStepCount &&
      steps.every((ConnectionProbeStep step) => step.ok);

  /// 第一个失败步骤；全过时为 null。
  ConnectionProbeStep? get failedStep {
    for (final ConnectionProbeStep step in steps) {
      if (!step.ok) return step;
    }
    return null;
  }

  /// 可直接展示给用户的一句话。
  String get summary {
    final ConnectionProbeStep? failed = failedStep;
    if (failed == null) {
      return '连接成功：云端目录可读可写，可以开始同步';
    }
    return '${failed.label}失败：${failed.detail}';
  }

  /// 是否因为「凭据错误」失败（UI 据此直接跳去改密码）。
  bool get isAuthFailure =>
      failedStep?.error?.code == WebDavErrorCode.unauthorized;
}

/// 云端一份加密备份的描述（指令 13）。
class WebDavBackupInfo {
  const WebDavBackupInfo({
    required this.name,
    required this.remotePath,
    required this.sizeBytes,
    required this.createdAt,
    required this.modifiedAt,
  });

  /// 文件名，形如 `ledger-20261128-223000.enc`。
  final String name;

  /// 远端完整路径。
  final String remotePath;

  /// 字节大小。
  final int sizeBytes;

  /// 从文件名解析出的时间（解析不出来时退化为服务端 mtime）。
  final DateTime createdAt;

  /// 服务端返回的最后修改时间，可能为 null。
  final DateTime? modifiedAt;

  @override
  String toString() => 'WebDavBackupInfo($name, $sizeBytes B, $createdAt)';
}

/// 上传结果（指令 13）。
class BackupUploadResult {
  const BackupUploadResult({
    required this.fileName,
    required this.remotePath,
    required this.uploadedBytes,
    required this.deletedNames,
    required this.remainingCount,
    required this.renamedForCollision,
  });

  /// 最终上传的文件名。
  final String fileName;

  /// 远端完整路径。
  final String remotePath;

  /// 上传的字节数。
  final int uploadedBytes;

  /// 本次因超出保留份数而被删掉的旧备份文件名。
  final List<String> deletedNames;

  /// 上传并清理后云端剩下的备份份数。
  final int remainingCount;

  /// 是否因为「同一秒已有同名文件」而把时间戳往后挪了。
  final bool renamedForCollision;

  @override
  String toString() => 'BackupUploadResult($fileName, $uploadedBytes B, '
      'deleted: $deletedNames, remaining: $remainingCount)';
}

/// 坚果云 WebDAV 业务层（指令 13）。
///
/// 只做四件事：测连通、传备份、列备份、拉备份。所有网络异常都在这里被
/// [WebDavErrorMapper] 翻译成中文 [WebDavException]，调用方（UI）不需要认识
/// `DioException` 或 `SocketException`。
class WebDavService {
  WebDavService({
    required WebDavClientAdapter client,
    DateTime Function()? clock,
    Random? random,
  })  : _client = client,
        _clock = clock ?? DateTime.now,
        _random = random ?? Random.secure();

  /// 用一份凭据直接构造生产服务（内部建真实客户端）。
  factory WebDavService.forCredentials(
    WebDavCredentials credentials, {
    DateTime Function()? clock,
    Duration connectTimeout = const Duration(seconds: 15),
  }) {
    return WebDavService(
      client: RealWebDavClient(
        baseUrl: credentials.normalizedBaseUrl,
        user: credentials.user,
        appPassword: credentials.appPassword,
        connectTimeout: connectTimeout,
      ),
      clock: clock,
    );
  }

  final WebDavClientAdapter _client;
  final DateTime Function() _clock;
  final Random _random;

  /// 应用在坚果云上的根目录（不污染用户其它文件）。
  static const String remoteRootDir = 'MyPersonalApp';

  /// 备份目录。
  static const String backupsDir = '$remoteRootDir/backups';

  /// 探针文件名。
  static const String probeFileName = '.probe';

  /// 探针文件的字节数（指令要求 1 KB）。
  static const int probeSizeBytes = 1024;

  /// 云端保留的定期备份份数上限。
  static const int maxBackupCount = 10;

  /// 云端保留的救命快照份数上限（指令 16）。
  ///
  /// 3 份足够覆盖「连点两次恢复都搞砸了」这种情况；再多只是占地方 ——
  /// 快照的价值只在刚覆盖完的几十分钟内。
  static const int maxSafetyBackupCount = 3;

  /// 三级连通性测试的级数。
  static const int probeStepCount = 3;

  /// 备份文件名前缀。
  static const String backupPrefix = 'ledger-';

  /// 备份文件名后缀。
  static const String backupSuffix = '.enc';

  /// 覆盖本地数据之前自动上传的「救命快照」前缀（指令 15）。
  ///
  /// 单独一个前缀的理由很实际：恢复失败时用户要在云端一眼认出「刚刚那份自动
  /// 快照」，而不是在一堆 `ledger-` 里按时间戳翻。也正因为前缀不同，
  /// [parseBackupTimestamp] 必须同时认识两种命名，否则救命快照在列表里会消失。
  static const String safetyBackupPrefix = 'safety-before-restore-';

  /// `safety-before-restore-YYYYMMDD-HHmmss.enc` 的严格匹配。
  static final RegExp safetyBackupNamePattern =
      RegExp(r'^safety-before-restore-(\d{8})-(\d{6})\.enc$');

  /// `ledger-YYYYMMDD-HHmmss.enc` 的严格匹配（不接受 `ledger-2026.enc` 之类的近似名）。
  static final RegExp backupNamePattern =
      RegExp(r'^ledger-(\d{8})-(\d{6})\.enc$');

  /// 把时间格式化成备份文件名。
  static String formatBackupFileName(DateTime time) {
    final String y = time.year.toString().padLeft(4, '0');
    final String mo = time.month.toString().padLeft(2, '0');
    final String d = time.day.toString().padLeft(2, '0');
    final String h = time.hour.toString().padLeft(2, '0');
    final String mi = time.minute.toString().padLeft(2, '0');
    final String s = time.second.toString().padLeft(2, '0');
    return '$backupPrefix$y$mo$d-$h$mi$s$backupSuffix';
  }

  /// 从文件名解析时间；不符合命名规范时返回 null。
  static DateTime? parseBackupTimestamp(String fileName) {
    final RegExpMatch? match = backupNamePattern.firstMatch(fileName) ??
        safetyBackupNamePattern.firstMatch(fileName);
    if (match == null) return null;
    final String digits = match.group(1)! + match.group(2)!;
    final int year = int.parse(digits.substring(0, 4));
    final int month = int.parse(digits.substring(4, 6));
    final int day = int.parse(digits.substring(6, 8));
    final int hour = int.parse(digits.substring(8, 10));
    final int minute = int.parse(digits.substring(10, 12));
    final int second = int.parse(digits.substring(12, 14));
    // DateTime 会自动把 13 月、32 日这类非法值滚到下一个月/天，所以必须回读校验：
    // 一个被截断的文件名（ledger-20261399-999999.enc）不应该变成一个看起来正常的日期。
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    if (hour > 23 || minute > 59 || second > 59) return null;
    final DateTime parsed = DateTime(year, month, day, hour, minute, second);
    if (parsed.year != year ||
        parsed.month != month ||
        parsed.day != day ||
        parsed.hour != hour ||
        parsed.minute != minute ||
        parsed.second != second) {
      return null;
    }
    return parsed;
  }

  /// 把时间格式化成救命快照文件名。
  static String formatSafetyBackupFileName(DateTime time) {
    // 复用同一套时间格式化，只换前缀：两处各写一遍 padLeft 迟早会不一致。
    final String ledgerName = formatBackupFileName(time);
    final String stamp = ledgerName.substring(
      backupPrefix.length,
      ledgerName.length - backupSuffix.length,
    );
    return '$safetyBackupPrefix$stamp$backupSuffix';
  }

  /// 这个文件名是不是恢复前的自动救命快照。
  static bool isSafetyBackup(String fileName) =>
      safetyBackupNamePattern.hasMatch(fileName);

  /// 远端某个备份的完整路径。
  static String remotePathFor(String fileName) => '$backupsDir/$fileName';

  /// 三级连通性测试（指令 13 的核心）。
  ///
  /// 三级各验证一件事，缺一不可：
  /// 1. **PROPFIND/OPTIONS**：凭据对不对、域名通不通。只过这一级只能说明
  ///    「账号密码没错」，完全不能说明能备份——只读挂载、目录不存在、配额满
  ///    都在这一级之后才暴露。
  /// 2. **PUT 探针**：目录能不能建、写权限有没有、配额满没满（507 在这一级）。
  /// 3. **GET 回读比对**：写进去的是不是真的写进去了。企业代理、坚果云的
  ///    缓存层、某些同步盘的「假写入」都会让 PUT 返回成功而 GET 拿回旧内容。
  ///
  /// **不会抛异常**：任何一级失败都收进 [ConnectionTestResult]，UI 直接展示
  /// 「第几级失败、为什么」。探针文件无论成败都会尽力删除。
  Future<ConnectionTestResult> testConnection() async {
    final Stopwatch total = Stopwatch()..start();
    final List<ConnectionProbeStep> steps = <ConnectionProbeStep>[];
    final String baseUrl = _client.baseUri;
    final String probePath = '$backupsDir/$probeFileName';

    // ---- 第一级：凭据与网络 ----
    final Stopwatch s1 = Stopwatch()..start();
    try {
      await _client.ping();
      s1.stop();
      steps.add(ConnectionProbeStep(
        label: '凭据校验',
        ok: true,
        detail: '服务器可达，账号与应用密码有效',
        elapsed: s1.elapsed,
      ));
    } catch (error) {
      s1.stop();
      final WebDavException mapped = WebDavErrorMapper.map(error);
      steps.add(ConnectionProbeStep(
        label: '凭据校验',
        ok: false,
        detail: mapped.message,
        elapsed: s1.elapsed,
        error: mapped,
      ));
      total.stop();
      return ConnectionTestResult(
        steps: steps,
        baseUrl: baseUrl,
        remoteDir: backupsDir,
        totalElapsed: total.elapsed,
        testedAt: _clock(),
      );
    }

    // ---- 第二级：建目录 + 写探针 ----
    final Stopwatch s2 = Stopwatch()..start();
    final Uint8List payload = _buildProbePayload();
    try {
      await _client.ensureDirectory(remoteRootDir);
      await _client.ensureDirectory(backupsDir);
      await _client.writeBytes(probePath, payload);
      s2.stop();
      steps.add(ConnectionProbeStep(
        label: '写入校验',
        ok: true,
        detail: '已创建 $backupsDir 并写入 ${payload.length} 字节探针文件',
        elapsed: s2.elapsed,
      ));
    } catch (error) {
      s2.stop();
      final WebDavException mapped = WebDavErrorMapper.map(error);
      steps.add(ConnectionProbeStep(
        label: '写入校验',
        ok: false,
        detail: mapped.message,
        elapsed: s2.elapsed,
        error: mapped,
      ));
      // 写入失败也要试着清掉可能残留的半截探针，但清理失败不影响结论。
      await _silentRemove(probePath);
      total.stop();
      return ConnectionTestResult(
        steps: steps,
        baseUrl: baseUrl,
        remoteDir: backupsDir,
        totalElapsed: total.elapsed,
        testedAt: _clock(),
      );
    }

    // ---- 第三级：回读比对 + 清理 ----
    final Stopwatch s3 = Stopwatch()..start();
    try {
      final Uint8List echo = await _client.readBytes(probePath);
      if (!_bytesEqual(echo, payload)) {
        s3.stop();
        steps.add(ConnectionProbeStep(
          label: '回读校验',
          ok: false,
          detail: '写入 ${payload.length} 字节但读回 ${echo.length} 字节且内容不一致，'
              '云端可能有代理缓存或写入被拦截',
          elapsed: s3.elapsed,
          error: const WebDavException(
            '探针回读内容与写入不一致，云端写入可能未真正落盘',
            code: WebDavErrorCode.unknown,
          ),
        ));
      } else {
        s3.stop();
        steps.add(ConnectionProbeStep(
          label: '回读校验',
          ok: true,
          detail: '读回 ${echo.length} 字节，内容与写入完全一致',
          elapsed: s3.elapsed,
        ));
      }
    } catch (error) {
      s3.stop();
      final WebDavException mapped = WebDavErrorMapper.map(error);
      steps.add(ConnectionProbeStep(
        label: '回读校验',
        ok: false,
        detail: mapped.message,
        elapsed: s3.elapsed,
        error: mapped,
      ));
    } finally {
      await _silentRemove(probePath);
    }

    total.stop();
    return ConnectionTestResult(
      steps: steps,
      baseUrl: baseUrl,
      remoteDir: backupsDir,
      totalElapsed: total.elapsed,
      testedAt: _clock(),
    );
  }

  /// 上传一份已加密的备份，并按保留策略清理旧文件（指令 13）。
  ///
  /// 命名 `ledger-YYYYMMDD-HHmmss.enc`。同一秒内重复上传（用户连点两次）
  /// 会把时间戳逐秒后移直到不撞名，而不是覆盖——覆盖会毁掉上一份备份。
  ///
  /// [fileNameOverride] 给「恢复前的自动救命快照」用（指令 15）：调用方
  /// 传一个 `safety-before-restore-YYYYMMDD-HHmmss.enc`，本方法只负责撞名
  /// 后移与清理。传入无法解析的名字时退化为按当前时刻命名，绝不写出一个
  /// 列表页认不出来的文件。
  Future<BackupUploadResult> uploadEncryptedBackup(
    File localEncFile, {
    String? fileNameOverride,
  }) async {
    if (!await localEncFile.exists()) {
      throw WebDavException(
        '本地备份文件不存在：${localEncFile.path}',
        code: WebDavErrorCode.unknown,
      );
    }
    final Uint8List bytes = await localEncFile.readAsBytes();
    if (bytes.isEmpty) {
      throw const WebDavException(
        '本地备份文件是空的，已取消上传',
        code: WebDavErrorCode.unknown,
      );
    }

    try {
      await _client.ensureDirectory(remoteRootDir);
      await _client.ensureDirectory(backupsDir);

      // 先列一次现有备份，用来判重名与后续清理；目录不存在按空处理。
      final List<WebDavBackupInfo> existing = await listBackups();
      final Set<String> taken =
          existing.map((WebDavBackupInfo info) => info.name).toSet();

      final String? requested = fileNameOverride?.trim();
      final DateTime? requestedAt = requested == null || requested.isEmpty
          ? null
          : parseBackupTimestamp(requested);
      // 指定了名字且能被解析，就用它（救命快照必须保留自己的前缀）；
      // 指定了却解析不出来，说明调用方传错了，宁可退回默认命名也不要写脏文件。
      DateTime stamp = requestedAt ?? _clock();
      String fileName =
          requestedAt == null ? formatBackupFileName(stamp) : requested!;
      bool renamed = false;
      int guard = 0;
      while (taken.contains(fileName) && guard < 120) {
        stamp = stamp.add(const Duration(seconds: 1));
        fileName = requestedAt != null && isSafetyBackup(fileName)
            ? formatSafetyBackupFileName(stamp)
            : formatBackupFileName(stamp);
        renamed = true;
        guard++;
      }

      final String remotePath = remotePathFor(fileName);
      await _client.writeBytes(remotePath, bytes);

      // 上传成功后再清理，顺序不能反：先删旧再传新，一旦传输失败云端就少了一份。
      final List<String> deleted = await pruneOldBackups();
      // 如实报告云端现在剩几份：若某一份删除失败（被锁），remaining 会大于 10，
      // 这不是错误，是「云端还多留了一份旧的」，UI 可以提示用户稍后清理。
      final int remaining =
          (existing.length + 1 - deleted.length).clamp(0, existing.length + 1);

      return BackupUploadResult(
        fileName: fileName,
        remotePath: remotePath,
        uploadedBytes: bytes.length,
        deletedNames: deleted,
        remainingCount: remaining,
        renamedForCollision: renamed,
      );
    } catch (error) {
      throw WebDavErrorMapper.map(error);
    }
  }

  /// 列出云端备份，按时间**倒序**（最新的在前）。
  ///
  /// 目录不存在（404）视为「还没有备份」返回空列表，而不是抛异常——首次使用
  /// 的用户不该看到一条红色报错。
  Future<List<WebDavBackupInfo>> listBackups() async {
    List<WebDavRemoteEntry> entries;
    try {
      entries = await _client.list(backupsDir);
    } catch (error) {
      final WebDavException mapped = WebDavErrorMapper.map(error);
      if (mapped.code == WebDavErrorCode.notFound) {
        return <WebDavBackupInfo>[];
      }
      throw mapped;
    }

    final List<WebDavBackupInfo> backups = <WebDavBackupInfo>[];
    for (final WebDavRemoteEntry entry in entries) {
      if (entry.isDirectory) continue;
      final DateTime? parsed = parseBackupTimestamp(entry.name);
      if (parsed == null) continue; // 只认自己的命名规范，别动用户的其它文件
      backups.add(WebDavBackupInfo(
        name: entry.name,
        remotePath: entry.path.isEmpty ? remotePathFor(entry.name) : entry.path,
        sizeBytes: entry.sizeBytes,
        createdAt: parsed,
        modifiedAt: entry.modifiedAt,
      ));
    }

    backups.sort((WebDavBackupInfo a, WebDavBackupInfo b) {
      final int byTime = b.createdAt.compareTo(a.createdAt);
      if (byTime != 0) return byTime;
      return b.name.compareTo(a.name);
    });
    return backups;
  }

  /// 删除超出保留份数的旧备份，返回被删掉的文件名（从旧到新）。
  ///
  /// 【为什么按类型分开计数】救命快照（`safety-before-restore-`）与定期备份
  /// 原本共用 10 个名额。连续恢复几次，快照就会把真正的定期备份挤出云端 ——
  /// 而快照是「刚刚覆盖前的那一版」，本来只在恢复出问题时才有用，价值随时间
  /// 迅速衰减；定期备份恰恰相反，越老越可能是唯一还留着的版本。
  /// 两类混在一起排队，等于让「临时保险」吃掉「长期存档」。
  ///
  /// 现在的规则：
  /// - 定期备份保留最新 [keepStandard] 份（默认 [maxBackupCount] = 10）；
  /// - 救命快照保留最新 [keepSafety] 份（默认 3）；
  /// - 两类各自从**最旧**开始删，互不占名额。
  ///
  /// 传 [keep] 时两类都用同一个值，保留旧的调用方式（测试与诊断用）。
  Future<List<String>> pruneOldBackups({
    int? keep,
    int keepStandard = maxBackupCount,
    int keepSafety = maxSafetyBackupCount,
  }) async {
    final int standardLimit = keep ?? keepStandard;
    final int safetyLimit = keep ?? keepSafety;
    if (standardLimit < 1) {
      throw ArgumentError.value(standardLimit, 'keepStandard', '至少保留 1 份备份');
    }
    if (safetyLimit < 1) {
      throw ArgumentError.value(safetyLimit, 'keepSafety', '至少保留 1 份救命快照');
    }

    final List<WebDavBackupInfo> backups = await listBackups();
    if (backups.isEmpty) return const <String>[];

    // listBackups 已按时间倒序（新→旧），分组后仍保持这个顺序，
    // 于是「超出 limit 的部分」天然就是最旧的那批。
    final List<WebDavBackupInfo> standard = <WebDavBackupInfo>[];
    final List<WebDavBackupInfo> safety = <WebDavBackupInfo>[];
    for (final WebDavBackupInfo info in backups) {
      (isSafetyBackup(info.name) ? safety : standard).add(info);
    }

    final List<WebDavBackupInfo> stale = <WebDavBackupInfo>[
      ...standard.skip(standardLimit),
      ...safety.skip(safetyLimit),
    ];
    if (stale.isEmpty) return const <String>[];

    // 从旧到新删：中途某一份被锁（423）时，留下的是更接近现在的那一份。
    stale.sort((WebDavBackupInfo a, WebDavBackupInfo b) =>
        a.createdAt.compareTo(b.createdAt));

    final List<String> deleted = <String>[];
    for (final WebDavBackupInfo info in stale) {
      try {
        await _client.remove(info.remotePath);
        deleted.add(info.name);
      } catch (_) {
        // 单份删除失败不该让整次上传失败：新备份已经传上去了，
        // 只是云端多留了一份旧的。抛出去反而会让用户以为上传没成功。
        continue;
      }
    }
    return deleted;
  }

  /// 下载云端备份到本地文件。
  ///
  /// 下载到临时文件再 rename，避免「下了一半」被当成完整备份。
  Future<File> downloadBackup(String remotePath, File localTargetFile) async {
    final String path = remotePath.trim();
    if (path.isEmpty) {
      throw const WebDavException(
        '没有指定要下载的云端文件',
        code: WebDavErrorCode.unknown,
      );
    }
    final File temp = File('${localTargetFile.path}.part');
    try {
      final Directory parent = localTargetFile.parent;
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      if (await temp.exists()) {
        await temp.delete();
      }
      await _client.downloadTo(path, temp.path);
      if (!await temp.exists()) {
        throw const WebDavException(
          '云端文件下载后没有落地，请重试',
          code: WebDavErrorCode.unknown,
        );
      }
      if (await localTargetFile.exists()) {
        await localTargetFile.delete();
      }
      return await temp.rename(localTargetFile.path);
    } catch (error) {
      if (await temp.exists()) {
        try {
          await temp.delete();
        } catch (_) {
          // 清理临时文件失败不影响主错误的上报。
        }
      }
      throw WebDavErrorMapper.map(error);
    }
  }

  /// 构造 1 KB 探针内容：随机字节，保证「回读比对」能识别缓存旧内容。
  ///
  /// 用固定字符串（比如全 `a`）也能过校验，但那样一个「返回上一次内容」的
  /// 缓存层也能骗过测试。带随机 nonce 才能证明这次写入真的落盘了。
  Uint8List _buildProbePayload() {
    final Uint8List payload = Uint8List(probeSizeBytes);
    for (int i = 0; i < probeSizeBytes; i++) {
      payload[i] = _random.nextInt(256);
    }
    return payload;
  }

  Future<void> _silentRemove(String path) async {
    try {
      await _client.remove(path);
    } catch (_) {
      // 探针清理失败不影响连通性结论，也不该盖住真正的错误。
    }
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
