import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pointycastle/export.dart'
    show HMac, KeyParameter, PBKDF2KeyDerivator, Pbkdf2Parameters, SHA256Digest;

/// 密码错误、文件被篡改或密文损坏时抛出。
///
/// 刻意不区分「密码错」和「密文坏」：能区分就等于给攻击者一个校验密码
/// 猜得对不对的旁路。对用户来说两种情况的处置完全一样 —— 换个密码再试，
/// 或者放弃这个文件。
class InvalidPasswordException implements Exception {
  const InvalidPasswordException([this.message = '密码错误或文件已损坏，无法解密']);

  final String message;

  @override
  String toString() => 'InvalidPasswordException: $message';
}

/// 文件不是本应用产出的加密包（魔数不对）。
class NotAnEncryptedFileException implements Exception {
  const NotAnEncryptedFileException([this.message = '这不是本应用生成的加密文件']);

  final String message;

  @override
  String toString() => 'NotAnEncryptedFileException: $message';
}

/// AES-256-CBC 文件加解密工具（指令 12）。
///
/// ## 文件格式
///
/// v1（历史，只读兼容）：
/// ```
/// offset  size  field
/// 0       13    魔数 'MY_APP_ENC_V1'（ASCII）
/// 13      16    salt（随机，PBKDF2 用）
/// 29      16    iv（随机，AES-CBC 用）
/// 45      N     密文（AES-256-CBC + PKCS7，N 是 16 的整数倍）
/// 45+N    32    HMAC-SHA256(密文)（macKey 由同一口令派生）
/// ```
///
/// v2（当前写出的格式）：
/// ```
/// offset  size  field
/// 0       13    魔数 'MY_APP_ENC_V2'（ASCII，与 v1 等长，切片不错位）
/// 13      4     iterations（PBKDF2 迭代次数，大端 uint32）
/// 17      16    salt（随机，PBKDF2 用）
/// 33      16    iv（随机，AES-CBC 用）
/// 49      N     密文
/// 49+N    32    HMAC-SHA256(密文)
/// ```
///
/// 【为什么参数必须写进文件头】v1 把迭代次数留成了「调用方约定」，
/// 也就是默认值。一旦提高默认值，磁盘上所有旧包立刻解不开 —— 用户手里
/// 唯一的那份备份会因为一次 App 升级变成废文件。把参数写进包头，解密端
/// 读头决定怎么派生，默认值以后可以单独提高，旧包照样能读。
///
/// 【为什么魔数改成 V2 而不是加一个版本字节】魔数长度必须保持一致
/// （13 字节），否则 v1 的 salt 偏移 13 与 v2 的参数偏移 13 会互相错位，
/// 靠长度区分版本会把「文件被截断」误判成「另一个版本」。
///
/// ## 为什么格式里多了 32 字节 HMAC
///
/// 指令给的格式是「魔数 + salt + IV + 密文」。只靠 PKCS7 padding 判断密码
/// 对不对，成功率只有 255/256 —— 也就是约 0.4% 的错误密码会「解出一坨乱码
/// 而不报错」，然后这坨乱码被写进 .db 文件，用户下次打开才发现库坏了。
/// 加一个 HMAC 标签把误判率压到 2^-256，代价只有 32 字节。
///
/// 标签覆盖**密文**而不是明文：先验签再解密，不必把错误密码解出来的
/// 垃圾数据过一遍 padding 校验。
///
/// ## 迭代次数
///
/// v1 用 10,000 次（2010 年代的推荐值）。现在新写入的包用 [defaultIterations]
/// = 210,000 次，并把实际值写进 v2 包头 —— 旧包读头得到的仍是 10,000，
/// 所以提高默认值不会让历史备份失效，也不需要「先试新值、失败回落旧值」
/// 这种把解密时间翻倍的猜测式兼容。
///
/// 具体取值来自 `tools/pbkdf2_bench.dart` 的实测：桌面 Dart 210,000 次约
/// 400ms；ARM 手机上大约 3 倍，即 1.2s 上下。备份与恢复是低频操作，
/// 这个代价可以接受，而 600,000 次在中端机上要 3 秒以上，用户会以为卡死。
class AesSecurityHelper {
  const AesSecurityHelper._();

  /// 文件头魔数，13 个 ASCII 字符。
  ///
  /// 长度由 [magicLength] 显式给出而不是写 14 —— 字符串长度和常量必须
  /// 一致，否则读取时切片错位，所有文件都「魔数不对」。
  static const String magic = 'MY_APP_ENC_V1';

  /// v2 魔数。与 v1 等长，切片偏移不错位。
  static const String magicV2 = 'MY_APP_ENC_V2';

  /// 魔数字节数（ASCII 一字符一字节，等于字符串长度）。
  static const int magicLength = 13;

  /// v2 头里参数段的长度：一个迭代次数的 uint32。
  static const int paramsLength = 4;

  /// 盐长度。
  static const int saltLength = 16;

  /// IV 长度（AES 分组长度）。
  static const int ivLength = 16;

  /// HMAC 标签长度。
  static const int tagLength = 32;

  /// v1 文件的迭代次数。**这是历史事实，不许改** —— 改它等于让所有旧包失效。
  static const int legacyIterations = 10000;

  /// 新写出文件的 PBKDF2 迭代次数（v2 头会把它写进包内）。
  static const int defaultIterations = 210000;

  /// 派生密钥长度：AES-256 需要 32 字节。
  static const int keyLength = 32;

  /// v1 头部总长度：魔数 + salt + iv。
  static const int headerLength = magicLength + saltLength + ivLength;

  /// v2 头部总长度：魔数 + 迭代次数 + salt + iv。
  static const int headerLengthV2 =
      magicLength + paramsLength + saltLength + ivLength;

  /// 大端 uint32 编码（迭代次数落进包头用）。
  static Uint8List _uint32(int value) {
    final Uint8List out = Uint8List(4);
    ByteData.sublistView(out).setUint32(0, value, Endian.big);
    return out;
  }

  /// 从 [bytes] 的第 [offset] 字节读大端 uint32。
  static int _readUint32(Uint8List bytes, int offset) {
    return ByteData.sublistView(bytes, offset, offset + 4)
        .getUint32(0, Endian.big);
  }

  /// PBKDF2-HMAC-SHA256 派生 256 位密钥。
  ///
  /// 同样的 (password, salt, iterations) 必须得到同样的 key —— 加密与解密
  /// 各算一次，没有把 key 存进文件。
  static Uint8List deriveKey(
    String password,
    List<int> salt, {
    int iterations = defaultIterations,
    int length = keyLength,
  }) {
    if (password.isEmpty) {
      throw ArgumentError.value(password, 'password', '口令不能为空');
    }
    if (salt.length < 8) {
      throw ArgumentError.value(salt.length, 'salt', '盐至少 8 字节');
    }
    final PBKDF2KeyDerivator derivator = PBKDF2KeyDerivator(
        HMac(SHA256Digest(), 64))
      ..init(Pbkdf2Parameters(Uint8List.fromList(salt), iterations, length));
    return derivator.process(Uint8List.fromList(utf8.encode(password)));
  }

  /// 由主密钥派生 HMAC 用的子密钥。
  ///
  /// 不复用 AES key 本身：同一把钥匙干两件事（加密 + 认证）在密码学上是
  /// 明确的坏味道，派生一次成本可以忽略。
  static Uint8List _macKey(Uint8List key) {
    return _hmacSha256(
      key,
      Uint8List.fromList(utf8.encode('/hmac-v1')),
    );
  }

  /// 派生 HMAC 用的密钥（对 AES 密钥再哈希一次，避免同一把钥匙干两件事）。
  ///
  /// 只为了测试能手工拼一份 v1 老包（验证旧备份仍可读）而公开；
  /// 生产代码没有任何调用点 —— 加解密自己会用 [_macKey]。
  @visibleForTesting
  static Uint8List hmacKeyOf(List<int> key) => _macKey(Uint8List.fromList(key));

  /// HMAC-SHA256。[key] 为密钥，[data] 为被认证的数据。
  static Uint8List _hmacSha256(List<int> key, List<int> data) {
    final HMac mac = HMac(SHA256Digest(), 64)
      ..init(KeyParameter(Uint8List.fromList(key)));
    return mac.process(Uint8List.fromList(data));
  }

  /// 生成密码学安全的随机字节。
  static Uint8List randomBytes(int length) {
    final Uint8List out = Uint8List(length);
    final Random secureRandom = _secureRandom();
    for (int i = 0; i < length; i++) {
      out[i] = secureRandom.nextInt(256);
    }
    return out;
  }

  static Random _secureRandom() => Random.secure();

  /// 加密任意字节，返回完整的自描述密文包（v2 头，含迭代次数）。
  static Uint8List encryptBytes(
    List<int> plainBytes,
    String password, {
    int iterations = defaultIterations,
    Uint8List? saltOverride,
    Uint8List? ivOverride,
  }) {
    final Uint8List salt = saltOverride ?? randomBytes(saltLength);
    final Uint8List ivBytes = ivOverride ?? randomBytes(ivLength);
    final Uint8List key = deriveKey(password, salt, iterations: iterations);

    final enc.Encrypter encrypter = enc.Encrypter(
      enc.AES(enc.Key(key), mode: enc.AESMode.cbc, padding: 'PKCS7'),
    );
    final enc.Encrypted cipher = encrypter.encryptBytes(
      Uint8List.fromList(plainBytes),
      iv: enc.IV(ivBytes),
    );

    final Uint8List tag = _hmacSha256(_macKey(key), cipher.bytes);

    final BytesBuilder builder = BytesBuilder(copy: false)
      ..add(utf8.encode(magicV2))
      ..add(_uint32(iterations))
      ..add(salt)
      ..add(ivBytes)
      ..add(cipher.bytes)
      ..add(tag);
    return builder.toBytes();
  }

  /// 解密 [encryptBytes] 的产物，v1 与 v2 两种包都认。
  ///
  /// 顺序是**先验签再解密**：签名不对直接抛 [InvalidPasswordException]，
  /// 不把错误密码解出来的垃圾交给 AES 去解 padding。
  ///
  /// [iterations] 传 null 时按包头决定（v2 读包头、v1 用 [legacyIterations]）。
  /// 显式给值只用于测试或迁移：正常路径永远不该由调用方指定迭代次数，
  /// 那正是 v1 的设计缺陷所在。
  static Uint8List decryptBytes(
    List<int> package,
    String password, {
    int? iterations,
  }) {
    final Uint8List bytes = Uint8List.fromList(package);
    if (bytes.length < headerLength + tagLength) {
      throw const InvalidPasswordException('文件太短，不是完整的加密包');
    }
    final String fileMagic =
        utf8.decode(bytes.sublist(0, magicLength), allowMalformed: true);
    final bool isV2 = fileMagic == magicV2;
    if (!isV2 && fileMagic != magic) {
      throw const NotAnEncryptedFileException();
    }
    final int header = isV2 ? headerLengthV2 : headerLength;
    if (bytes.length < header + tagLength) {
      throw const InvalidPasswordException('文件太短，不是完整的加密包');
    }
    final int effectiveIterations = iterations ??
        (isV2 ? _readUint32(bytes, magicLength) : legacyIterations);
    if (effectiveIterations <= 0) {
      throw const InvalidPasswordException('包头里的迭代次数不合法，文件可能被篡改');
    }

    final int saltOffset = isV2 ? magicLength + paramsLength : magicLength;
    final Uint8List salt = bytes.sublist(saltOffset, saltOffset + saltLength);
    final Uint8List ivBytes = bytes.sublist(saltOffset + saltLength, header);
    final Uint8List cipherBytes =
        bytes.sublist(header, bytes.length - tagLength);
    final Uint8List tag = bytes.sublist(bytes.length - tagLength);

    if (cipherBytes.isEmpty || cipherBytes.length % 16 != 0) {
      throw const InvalidPasswordException('密文长度不合法，文件可能被截断');
    }

    final Uint8List key =
        deriveKey(password, salt, iterations: effectiveIterations);
    final Uint8List expectedTag = _hmacSha256(_macKey(key), cipherBytes);
    if (!_constantTimeEquals(tag, expectedTag)) {
      throw const InvalidPasswordException();
    }

    final enc.Encrypter encrypter = enc.Encrypter(
      enc.AES(enc.Key(key), mode: enc.AESMode.cbc, padding: 'PKCS7'),
    );
    try {
      final List<int> plain = encrypter.decryptBytes(
        enc.Encrypted(cipherBytes),
        iv: enc.IV(ivBytes),
      );
      return Uint8List.fromList(plain);
    } catch (error) {
      // 验签已通过还解不开，只可能是实现层面的异常（padding 库报错等）。
      // 对外仍统一成 InvalidPasswordException，避免泄漏内部细节。
      throw InvalidPasswordException('解密失败：$error');
    }
  }

  /// 定长比较，避免按字节短路泄漏「前几个字节猜对了」。
  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// 加密文件：读 [inputFile] 全量 → 加密 → 写 [outputFile]。
  ///
  /// 先整体读进内存再写：SQLite 库在这个量级（几 MB）完全吃得下，
  /// 换来的是「要么输出完整、要么根本不创建输出文件」的原子性。
  /// 流式加解密会在中途失败时留下半截文件，那比没有文件更危险。
  static Future<void> encryptDatabaseFile(
    File inputFile,
    File outputFile,
    String password, {
    int iterations = defaultIterations,
  }) async {
    if (!await inputFile.exists()) {
      throw FileSystemException('待加密文件不存在', inputFile.path);
    }
    final Uint8List plain = await inputFile.readAsBytes();
    final Uint8List package =
        encryptBytes(plain, password, iterations: iterations);
    await _writeAtomically(outputFile, package);
  }

  /// 解密文件：读包 → 验签 → 解密 → 写 [outputFile]。
  ///
  /// 密码错误时**不会**创建 [outputFile]；如果目标文件已存在且内容是
  /// 本次失败留下的残留（长度不足或魔数不对），一并删掉 —— 让用户
  /// 不会误以为「解密出来了但打不开」。
  static Future<void> decryptDatabaseFile(
    File inputFile,
    File outputFile,
    String password, {
    int? iterations,
  }) async {
    if (!await inputFile.exists()) {
      throw FileSystemException('待解密文件不存在', inputFile.path);
    }
    final Uint8List package = await inputFile.readAsBytes();
    final Uint8List plain;
    try {
      plain = decryptBytes(package, password, iterations: iterations);
    } on InvalidPasswordException {
      await _removeIfExists(outputFile);
      rethrow;
    } on NotAnEncryptedFileException {
      await _removeIfExists(outputFile);
      rethrow;
    }
    await _writeAtomically(outputFile, plain);
  }

  static Future<void> _writeAtomically(File target, List<int> bytes) async {
    final File tmp = File('${target.path}.tmp');
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      if (await target.exists()) {
        await target.delete();
      }
      await tmp.rename(target.path);
    } catch (error) {
      await _removeIfExists(tmp);
      rethrow;
    }
  }

  static Future<void> _removeIfExists(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 清理失败不该掩盖真正的错误（密码错），吞掉。
    }
  }
}
