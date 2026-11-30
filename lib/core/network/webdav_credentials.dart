import 'dart:convert';

import 'secure_key_value_store.dart';

/// 坚果云 WebDAV 连接凭据（指令 13）。
///
/// 三个字段：服务器地址、账号（坚果云登录邮箱）、应用密码（App Password）。
///
/// **应用密码不是登录密码。** 坚果云要求用户在网页端「账户信息 → 安全选项 →
/// 第三方应用管理」里单独生成一串形如 `xxxx-xxxx-xxxx` 的专用密码，只有它能用于
/// WebDAV。用户填登录密码会稳定收到 401，而 401 的报错文案（见
/// `WebDavErrorMapper`）必须把这一点说清楚，否则用户会以为是自己密码记错了。
class WebDavCredentials {
  const WebDavCredentials({
    required this.baseUrl,
    required this.user,
    required this.appPassword,
  });

  /// 空凭据（从未配置过）。
  static const WebDavCredentials empty = WebDavCredentials(
    baseUrl: defaultBaseUrl,
    user: '',
    appPassword: '',
  );

  /// 坚果云默认 WebDAV 根地址。
  static const String defaultBaseUrl = 'https://dav.jianguoyun.com/dav/';

  /// 服务器地址，例如 `https://dav.jianguoyun.com/dav/`。
  final String baseUrl;

  /// 账号（坚果云注册邮箱）。
  final String user;

  /// 应用密码（App Password），**不是**登录密码。
  final String appPassword;

  /// 是否已填齐必填项。空账号或空密码时不允许发起任何网络请求。
  bool get isConfigured =>
      user.trim().isNotEmpty && appPassword.trim().isNotEmpty;

  /// 补全末尾斜杠后的地址。
  ///
  /// `webdav_client` 内部用 `join(base, path)` 拼路径，它自己会 `rtrim('/')`，
  /// 但**空字符串**会让拼接结果变成 `/xxx` 这种绝对路径，`Uri.parse` 直接抛错。
  /// 所以这里统一兜底到默认地址。
  String get normalizedBaseUrl {
    final String trimmed = baseUrl.trim();
    if (trimmed.isEmpty) {
      return defaultBaseUrl;
    }
    return trimmed.endsWith('/') ? trimmed : '$trimmed/';
  }

  /// 展示用的脱敏账号：保留首字符与 @ 之后的部分。
  String get maskedUser {
    final String value = user.trim();
    if (value.isEmpty) {
      return '（未填写）';
    }
    final int at = value.indexOf('@');
    if (at <= 1) {
      return value.length <= 1
          ? '${value.substring(0, 1)}***'
          : '${value.substring(0, 1)}***${value.substring(value.length - 1)}';
    }
    return '${value.substring(0, 1)}***${value.substring(at)}';
  }

  /// 展示用的脱敏密码，永远不返回明文。
  String get maskedPassword => appPassword.isEmpty ? '（未填写）' : '••••••••';

  WebDavCredentials copyWith({
    String? baseUrl,
    String? user,
    String? appPassword,
  }) {
    return WebDavCredentials(
      baseUrl: baseUrl ?? this.baseUrl,
      user: user ?? this.user,
      appPassword: appPassword ?? this.appPassword,
    );
  }

  Map<String, String> toMap() => <String, String>{
        'base_url': baseUrl,
        'user': user,
        'app_password': appPassword,
      };

  static WebDavCredentials fromMap(Map<String, String> map) {
    return WebDavCredentials(
      baseUrl: map['base_url'] ?? defaultBaseUrl,
      user: map['user'] ?? '',
      appPassword: map['app_password'] ?? '',
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is WebDavCredentials &&
        other.baseUrl == baseUrl &&
        other.user == user &&
        other.appPassword == appPassword;
  }

  @override
  int get hashCode => Object.hash(baseUrl, user, appPassword);

  /// **不打印密码。** 这个类的实例会出现在异常栈与日志里，密码绝不能跟着走。
  @override
  String toString() => 'WebDavCredentials(baseUrl: $normalizedBaseUrl, '
      'user: $maskedUser, appPassword: <hidden>)';
}

/// 凭据的持久化层：一律走系统钥匙串，**严禁**写 SharedPreferences。
///
/// 为什么不能用 SharedPreferences：它在 Android 上是一个明文 XML、桌面端是一个
/// 明文 JSON 文件。同步凭据一旦明文落盘，任何能读应用私有目录的工具
/// （adb backup、越狱设备上的文件浏览器）都能直接拿到坚果云应用密码，
/// 进而读写用户全部云端备份。
class WebDavCredentialStore {
  WebDavCredentialStore({SecureKeyValueStore? storage})
      : _storage = storage ?? FlutterSecureKeyValueStore();

  final SecureKeyValueStore _storage;

  /// 服务器地址的存储键。
  static const String baseUrlKey = 'ledger.webdav.base_url.v1';

  /// 账号的存储键。
  static const String userKey = 'ledger.webdav.user.v1';

  /// 应用密码的存储键。
  static const String passwordKey = 'ledger.webdav.app_password.v1';

  /// 读取已保存的凭据；三项全空时返回 null（表示「从未配置过」）。
  Future<WebDavCredentials?> read() async {
    final String? baseUrl = await _storage.read(baseUrlKey);
    final String? user = await _storage.read(userKey);
    final String? password = await _storage.read(passwordKey);
    if ((baseUrl == null || baseUrl.isEmpty) &&
        (user == null || user.isEmpty) &&
        (password == null || password.isEmpty)) {
      return null;
    }
    return WebDavCredentials(
      baseUrl: (baseUrl == null || baseUrl.isEmpty)
          ? WebDavCredentials.defaultBaseUrl
          : baseUrl,
      user: user ?? '',
      appPassword: password ?? '',
    );
  }

  /// 保存凭据。空字符串按「删除该项」处理，避免把 `''` 当成有效值读回来。
  Future<void> save(WebDavCredentials credentials) async {
    await _writeOrDelete(baseUrlKey, credentials.normalizedBaseUrl);
    await _writeOrDelete(userKey, credentials.user.trim());
    await _writeOrDelete(passwordKey, credentials.appPassword.trim());
  }

  /// 清空全部凭据（「退出云端账号」）。
  Future<void> clear() async {
    await _storage.delete(baseUrlKey);
    await _storage.delete(userKey);
    await _storage.delete(passwordKey);
  }

  /// 是否已经配置过（不校验网络可达性）。
  Future<bool> get hasCredentials async {
    final WebDavCredentials? stored = await read();
    return stored != null && stored.isConfigured;
  }

  Future<void> _writeOrDelete(String key, String value) async {
    if (value.isEmpty) {
      await _storage.delete(key);
    } else {
      await _storage.write(key, value);
    }
  }

  /// 调试用的只读快照：只有「是否已配置」与脱敏后的账号，不含密码。
  Future<Map<String, Object?>> describe() async {
    final WebDavCredentials? stored = await read();
    if (stored == null) {
      return <String, Object?>{'configured': false};
    }
    return <String, Object?>{
      'configured': stored.isConfigured,
      'baseUrl': stored.normalizedBaseUrl,
      'user': stored.maskedUser,
      'passwordLength': stored.appPassword.length,
    };
  }

  /// 存储键清单（仅测试/诊断用，**不含任何密码值**）。
  String debugKeys() => jsonEncode(<String, String>{
        'base_url': baseUrlKey,
        'user': userKey,
        'password': passwordKey,
      });
}
