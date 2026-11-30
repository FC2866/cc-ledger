import 'dart:io';
import 'dart:typed_data';

import 'package:webdav_client/webdav_client.dart' as webdav;

/// `webdav_client` 的最小抽象（指令 13）。
///
/// ## 为什么要抽这一层
///
/// `webdav.Client` 是一个具体类，方法都是非虚的实例方法，Dart 里没法 `mock`
/// 一个具体类的方法实现（除非手写继承并覆盖全部 10 个方法，且每次升级包都要
/// 跟着改）。而本指令要求「Mock WebDAV Client 验证三级连通、上传保留策略与
/// 异常映射」——如果服务层直接 `newClient()`，测试就只能打真实网络。
///
/// 抽成接口后：
/// - 生产环境用 [RealWebDavClient] 包一层真实 `webdav.Client`；
/// - 测试环境用 Fake 实现，按脚本返回状态码/抛异常/记录调用顺序。
///
/// 接口刻意只保留服务层真正用到的 7 个方法，不多不少。
abstract class WebDavClientAdapter {
  /// 远端根地址（已归一化，带末尾斜杠）。
  String get baseUri;

  /// OPTIONS / 探活。凭据错误时抛 `DioError(statusCode: 401)`。
  Future<void> ping();

  /// 列目录。路径不存在时抛 404。
  Future<List<WebDavRemoteEntry>> list(String path);

  /// 递归创建目录（已存在视为成功）。
  Future<void> ensureDirectory(String path);

  /// 写入字节。父目录不存在时坚果云返回 409。
  Future<void> writeBytes(String path, Uint8List data);

  /// 读回字节。
  Future<Uint8List> readBytes(String path);

  /// 删除文件/目录（不存在视为成功，与服务端语义一致）。
  Future<void> remove(String path);

  /// 把远端文件流式落到本地文件。
  Future<void> downloadTo(String path, String localPath);
}

/// 远端目录项（从 `webdav.File` 归一化而来）。
///
/// 不直接用 `webdav.File`：那个类的字段全是可空，且 `mTime` 依赖服务端是否
/// 返回 `getlastmodified`，直接漏到业务层会到处写 `?? 0`。
class WebDavRemoteEntry {
  const WebDavRemoteEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.sizeBytes = 0,
    this.modifiedAt,
  });

  /// 文件名（不含目录）。
  final String name;

  /// 远端完整路径。
  final String path;

  /// 是否目录。
  final bool isDirectory;

  /// 字节大小；目录为 0。
  final int sizeBytes;

  /// 服务端最后修改时间；服务端没给就是 null。
  final DateTime? modifiedAt;

  @override
  String toString() =>
      'WebDavRemoteEntry($name, dir: $isDirectory, size: $sizeBytes, mtime: $modifiedAt)';
}

/// 生产实现：薄薄包一层 `webdav.Client`。
class RealWebDavClient implements WebDavClientAdapter {
  RealWebDavClient({
    required String baseUrl,
    required String user,
    required String appPassword,
    Duration connectTimeout = const Duration(seconds: 15),
    Duration receiveTimeout = const Duration(seconds: 60),
    bool debug = false,
  }) : _client = webdav.newClient(
          baseUrl,
          user: user,
          password: appPassword,
          debug: debug,
        ) {
    // 坚果云对单次请求有 30 秒的服务端上限，客户端超时必须比它短，
    // 否则用户要干等半分钟才看到「超时」。
    _client.setConnectTimeout(connectTimeout.inMilliseconds);
    _client.setReceiveTimeout(receiveTimeout.inMilliseconds);
    _client.setSendTimeout(receiveTimeout.inMilliseconds);
  }

  final webdav.Client _client;

  @override
  String get baseUri => _client.uri;

  @override
  Future<void> ping() => _client.ping();

  @override
  Future<List<WebDavRemoteEntry>> list(String path) async {
    final List<webdav.File> files = await _client.readDir(path);
    return files.map(_toEntry).toList(growable: false);
  }

  @override
  Future<void> ensureDirectory(String path) => _client.mkdirAll(path);

  @override
  Future<void> writeBytes(String path, Uint8List data) =>
      _client.write(path, data);

  @override
  Future<Uint8List> readBytes(String path) async {
    final List<int> bytes = await _client.read(path);
    return Uint8List.fromList(bytes);
  }

  @override
  Future<void> remove(String path) => _client.remove(path);

  @override
  Future<void> downloadTo(String path, String localPath) async {
    // 先删旧文件：read2File 是追加/覆盖语义不明，留着旧文件会让「下载失败」
    // 变成「下载成功但内容是上一次的」——这种 bug 排查起来要命。
    final File target = File(localPath);
    if (await target.exists()) {
      await target.delete();
    }
    await _client.read2File(path, localPath);
  }

  WebDavRemoteEntry _toEntry(webdav.File file) {
    final String rawPath = file.path ?? '';
    final String name = file.name ??
        (rawPath.endsWith('/')
            ? rawPath.substring(0, rawPath.length - 1).split('/').last
            : rawPath.split('/').last);
    return WebDavRemoteEntry(
      name: name,
      path: rawPath,
      isDirectory: file.isDir ?? false,
      sizeBytes: file.size ?? 0,
      modifiedAt: file.mTime,
    );
  }
}
