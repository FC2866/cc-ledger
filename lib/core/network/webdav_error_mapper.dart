import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

/// WebDAV 错误的语义分类（指令 13）。
enum WebDavErrorCode {
  /// 401 / 403：凭据错误或无权限。
  unauthorized,

  /// 404：远端路径不存在。
  notFound,

  /// 409：父目录不存在，或路径冲突。
  conflict,

  /// 423：坚果云并发写锁（30 秒）。
  locked,

  /// 429：请求过于频繁。
  rateLimited,

  /// 507：云端空间不足。
  insufficientStorage,

  /// 5xx：服务端故障。
  server,

  /// Socket / DNS / 连接被拒。
  network,

  /// 连接或读写超时。
  timeout,

  /// TLS 握手或证书问题。
  tls,

  /// 其它无法归类的错误。
  unknown,
}

/// 面向用户的 WebDAV 异常。
///
/// 与 `DioException` / `SocketException` 的区别：那些是**传输层**的类型，
/// 界面层不该 `switch` 它们。这个类只携带「能直接显示给用户的一句话」+ 可判定的
/// 错误码（`code`），让 UI 可以决定是否给「重试」按钮。
class WebDavException implements Exception {
  const WebDavException(
    this.message, {
    required this.code,
    this.statusCode,
    this.cause,
  });

  /// 可直接展示的中文提示。
  final String message;

  /// 语义分类，供 UI 判断是否可重试。
  final WebDavErrorCode code;

  /// 原始 HTTP 状态码（非 HTTP 错误时为 null）。
  final int? statusCode;

  /// 原始异常，仅用于日志/调试，**不展示**。
  final Object? cause;

  /// 是否值得让用户点「重试」。
  ///
  /// 密码错、空间不足、凭据无效这类错误，重试一百次也一样，必须让用户先去改配置。
  bool get isRetryable {
    switch (code) {
      case WebDavErrorCode.locked:
      case WebDavErrorCode.rateLimited:
      case WebDavErrorCode.server:
      case WebDavErrorCode.network:
      case WebDavErrorCode.timeout:
        return true;
      case WebDavErrorCode.unauthorized:
      case WebDavErrorCode.notFound:
      case WebDavErrorCode.conflict:
      case WebDavErrorCode.insufficientStorage:
      case WebDavErrorCode.tls:
      case WebDavErrorCode.unknown:
        return false;
    }
  }

  @override
  String toString() => message;
}

/// 把 `webdav_client` / `dio` / `dart:io` 抛出的各种异常翻译成中文（指令 13）。
///
/// ## 为什么必须有这一层
///
/// `webdav_client` 的错误处理极薄：它把所有非 2xx 响应统一包成
/// `DioError(type: DioErrorType.badResponse, error: resp.statusMessage)`
/// （见 `utils.dart:57 newResponseError`），`statusMessage` 通常是空串或
/// `"Unauthorized"`。也就是说 `e.toString()` 长这样：
///
/// ```
/// DioException [bad response]: This exception was thrown because the response
/// has a status code of 401 and RequestOptions.validateStatus was configured
/// to throw for the returned status code.
/// ```
///
/// 把这句话直接弹给用户等于什么都没说。而且 401 有**两种完全不同**的原因
/// （填了登录密码 / 应用密码过期），只有业务层知道该提示哪一种，所以映射必须
/// 放在这一层，而不是塞进 `webdav_client` 的 catch 里。
class WebDavErrorMapper {
  const WebDavErrorMapper._();

  /// 把任意异常翻译成 [WebDavException]。
  ///
  /// 已经是 [WebDavException] 的原样返回（幂等），这样上层可以放心地在
  /// 多个 `catch` 里重复调用。
  static WebDavException map(Object error) {
    if (error is WebDavException) {
      return error;
    }
    if (error is DioException) {
      return _fromDio(error);
    }
    if (error is SocketException) {
      return WebDavException(
        '网络连接失败，请检查手机是否联网、坚果云是否可访问',
        code: WebDavErrorCode.network,
        cause: error,
      );
    }
    if (error is HandshakeException) {
      return WebDavException(
        '安全连接（TLS）握手失败，可能是系统时间不正确或网络被劫持',
        code: WebDavErrorCode.tls,
        cause: error,
      );
    }
    if (error is TlsException) {
      return WebDavException(
        '安全连接（TLS）建立失败，请检查系统时间或更换网络',
        code: WebDavErrorCode.tls,
        cause: error,
      );
    }
    if (error is TimeoutException) {
      return WebDavException(
        '网络连接超时，请检查网络',
        code: WebDavErrorCode.timeout,
        cause: error,
      );
    }
    if (error is HttpException) {
      return WebDavException(
        '网络请求失败：${error.message}',
        code: WebDavErrorCode.network,
        cause: error,
      );
    }
    if (error is FileSystemException) {
      return WebDavException(
        '本地文件读写失败：${error.message}',
        code: WebDavErrorCode.unknown,
        cause: error,
      );
    }
    return WebDavException(
      '云端操作失败：$error',
      code: WebDavErrorCode.unknown,
      cause: error,
    );
  }

  /// 按 HTTP 状态码给出中文提示（指令 13 的映射表）。
  ///
  /// 单独暴露成静态方法，测试可以直接断言「码 → 文案」，不必构造 Dio 异常。
  static WebDavException forStatus(int statusCode, {Object? cause}) {
    switch (statusCode) {
      case 401:
        return WebDavException(
          '坚果云应用密码错误，请检查是否填入第三方专用密码',
          code: WebDavErrorCode.unauthorized,
          statusCode: statusCode,
          cause: cause,
        );
      case 403:
        return WebDavException(
          '坚果云拒绝访问：账号没有该目录的权限，或应用密码已被吊销',
          code: WebDavErrorCode.unauthorized,
          statusCode: statusCode,
          cause: cause,
        );
      case 404:
        return WebDavException(
          '坚果云备份目录不存在，系统将自动尝试创建',
          code: WebDavErrorCode.notFound,
          statusCode: statusCode,
          cause: cause,
        );
      case 405:
        return WebDavException(
          '坚果云不支持该操作（405），请确认地址是 WebDAV 根目录而不是网页地址',
          code: WebDavErrorCode.conflict,
          statusCode: statusCode,
          cause: cause,
        );
      case 409:
        return WebDavException(
          '坚果云目标目录的上级目录不存在，无法创建（409）',
          code: WebDavErrorCode.conflict,
          statusCode: statusCode,
          cause: cause,
        );
      case 412:
        return WebDavException(
          '云端文件已被其他设备修改，请刷新后重试（412）',
          code: WebDavErrorCode.conflict,
          statusCode: statusCode,
          cause: cause,
        );
      case 423:
        return WebDavException(
          '坚果云并发锁定中，请 30 秒后再试',
          code: WebDavErrorCode.locked,
          statusCode: statusCode,
          cause: cause,
        );
      case 429:
        return WebDavException(
          '请求过于频繁，坚果云已限流，请 1 分钟后再试',
          code: WebDavErrorCode.rateLimited,
          statusCode: statusCode,
          cause: cause,
        );
      case 500:
      case 502:
      case 503:
      case 504:
        return WebDavException(
          '坚果云服务暂时不可用（$statusCode），请稍后重试',
          code: WebDavErrorCode.server,
          statusCode: statusCode,
          cause: cause,
        );
      case 507:
        return WebDavException(
          '坚果云存储空间不足，请清理后重试',
          code: WebDavErrorCode.insufficientStorage,
          statusCode: statusCode,
          cause: cause,
        );
      default:
        return WebDavException(
          '云端操作失败（HTTP $statusCode），请稍后重试',
          code: WebDavErrorCode.unknown,
          statusCode: statusCode,
          cause: cause,
        );
    }
  }

  static WebDavException _fromDio(DioException error) {
    final Response<dynamic>? response = error.response;
    final int? status = response?.statusCode;

    // 有响应就按状态码翻译：这是信息量最大的一类。
    if (status != null) {
      return forStatus(status, cause: error);
    }

    switch (error.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return WebDavException(
          '网络连接超时，请检查网络',
          code: WebDavErrorCode.timeout,
          cause: error,
        );
      case DioExceptionType.connectionError:
        return WebDavException(
          '网络连接失败，请检查手机是否联网、坚果云是否可访问',
          code: WebDavErrorCode.network,
          cause: error,
        );
      case DioExceptionType.badCertificate:
        return WebDavException(
          '安全连接（TLS）证书校验失败，请检查系统时间或更换网络',
          code: WebDavErrorCode.tls,
          cause: error,
        );
      case DioExceptionType.cancel:
        return WebDavException(
          '操作已取消',
          code: WebDavErrorCode.unknown,
          cause: error,
        );
      case DioExceptionType.badResponse:
        // 没有 statusCode 的 badResponse 极少见（例如自定义 validateStatus），
        // 此时只能给一个保守的文案。
        return WebDavException(
          '云端返回了异常响应，请稍后重试',
          code: WebDavErrorCode.server,
          cause: error,
        );
      case DioExceptionType.unknown:
        final Object? inner = error.error;
        if (inner is SocketException) {
          return map(inner);
        }
        if (inner is TimeoutException) {
          return map(inner);
        }
        if (inner is HandshakeException || inner is TlsException) {
          return map(inner!);
        }
        return WebDavException(
          '网络请求失败：${error.message ?? '未知原因'}',
          code: WebDavErrorCode.network,
          cause: error,
        );
    }
  }
}
