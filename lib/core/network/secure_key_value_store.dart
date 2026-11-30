import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 键值安全存储的最小接口（指令 13）。
///
/// `FlutterSecureStorage` 是具体类，构造时会去碰平台通道；单元测试里
/// 直接 new 它会抛 `MissingPluginException`。抽成接口后，测试用一个 Map 实现
/// 就能验证「存了什么键、删了哪些项」，而不用起 Flutter 引擎。
abstract class SecureKeyValueStore {
  Future<String?> read(String key);

  Future<void> write(String key, String value);

  Future<void> delete(String key);
}

/// 生产实现：系统钥匙串（Android Keystore / iOS Keychain / Windows DPAPI）。
class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  FlutterSecureKeyValueStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// 纯内存实现，只给测试与「诊断模式」用。
class InMemorySecureKeyValueStore implements SecureKeyValueStore {
  InMemorySecureKeyValueStore([Map<String, String>? initial])
      : _data = <String, String>{...?initial};

  final Map<String, String> _data;

  /// 当前内容快照（测试断言用）。
  Map<String, String> get snapshot => Map<String, String>.unmodifiable(_data);

  @override
  Future<String?> read(String key) async => _data[key];

  @override
  Future<void> write(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _data.remove(key);
  }
}
