import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'aes_security_helper.dart';

/// 主密码在系统安全存储里的落点（指令 12）。
///
/// 分两层，**都不落明文到磁盘**：
/// - 系统钥匙串（Android Keystore / iOS Keychain / Windows DPAPI）存一个
///   随机 32 字节主密钥，用户看不见也不需要知道；
/// - 用户自己设的同步口令**不存**，只在同步时输入，用完即弃。
///
/// 为什么不让用户的主密码当数据库密钥：主密码要背得住才不会被写在便利贴上，
/// 而背得住的密码熵低。随机 32 字节密钥的熵是满的，用户口令只用来保护
/// 「导出/同步包」，两者职责分离。
class MasterKeyStore {
  MasterKeyStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// 主密钥的存储键。
  static const String keyName = 'ledger.master_key.v1';

  /// 用户口令校验用的盐。
  static const String saltName = 'ledger.master_salt.v1';

  /// 读取主密钥；不存在时生成并写入。
  ///
  /// 首次调用会写钥匙串，之后每次都是读。**不会**把密钥写进任何日志。
  Future<Uint8List> ensureMasterKey() async {
    final String? existing = await _storage.read(key: keyName);
    if (existing != null && existing.isNotEmpty) {
      return Uint8List.fromList(base64Decode(existing));
    }
    final Uint8List fresh =
        AesSecurityHelper.randomBytes(AesSecurityHelper.keyLength);
    await _storage.write(key: keyName, value: base64Encode(fresh));
    return fresh;
  }

  /// 读取主密钥，不存在返回 null（不生成）。
  Future<Uint8List?> readMasterKey() async {
    final String? existing = await _storage.read(key: keyName);
    if (existing == null || existing.isEmpty) return null;
    return Uint8List.fromList(base64Decode(existing));
  }

  /// 读取或生成固定盐（用户口令派生用）。
  Future<Uint8List> ensureSalt() async {
    final String? existing = await _storage.read(key: saltName);
    if (existing != null && existing.isNotEmpty) {
      return Uint8List.fromList(base64Decode(existing));
    }
    final Uint8List fresh =
        AesSecurityHelper.randomBytes(AesSecurityHelper.saltLength);
    await _storage.write(key: saltName, value: base64Encode(fresh));
    return fresh;
  }

  /// 用主密钥加密一段字节（密钥不出钥匙串的最小化用法）。
  Future<Uint8List> encryptWithMasterKey(List<int> plain) async {
    final Uint8List key = await ensureMasterKey();
    return AesSecurityHelper.encryptBytes(plain, base64Encode(key));
  }

  /// 用主密钥解密。
  Future<Uint8List> decryptWithMasterKey(List<int> package) async {
    final Uint8List? key = await readMasterKey();
    if (key == null) {
      throw const InvalidPasswordException('本机没有主密钥，无法解密（可能换了设备或清过应用数据）');
    }
    return AesSecurityHelper.decryptBytes(package, base64Encode(key));
  }

  /// 清空（仅用于「重置全部数据」）。
  Future<void> wipe() async {
    await _storage.delete(key: keyName);
    await _storage.delete(key: saltName);
  }

  /// 生成一个用户可抄写的恢复码（32 位 Base32，约 160 bit 熵）。
  ///
  /// 恢复码是「主密钥丢失」时的唯一退路：它和主密钥等价，所以展示一次、
  /// 让用户抄在纸上，绝不再从界面里读出来。
  static String generateRecoveryCode([Random? random]) {
    const String alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    final Random rng = random ?? Random.secure();
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < 32; i++) {
      if (i > 0 && i % 8 == 0) buffer.write('-');
      buffer.write(alphabet[rng.nextInt(alphabet.length)]);
    }
    return buffer.toString();
  }

  /// 恢复码归一化：去分隔符、转大写。用户抄写时常带空格和连字符。
  static String normalizeRecoveryCode(String code) {
    return code.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
  }
}
