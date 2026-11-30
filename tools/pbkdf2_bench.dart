// 一次性基准：量 Dart 侧 PBKDF2-HMAC-SHA256 的迭代成本，用来定 defaultIterations。
// 跑法：dart run tools/pbkdf2_bench.dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart'
    show HMac, PBKDF2KeyDerivator, Pbkdf2Parameters, SHA256Digest;

Uint8List derive(String password, List<int> salt, int iterations) {
  final PBKDF2KeyDerivator d = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
    ..init(Pbkdf2Parameters(Uint8List.fromList(salt), iterations, 32));
  return d.process(Uint8List.fromList(utf8.encode(password)));
}

void main() {
  final List<int> salt = List<int>.generate(16, (int i) => i * 7 % 251);
  derive('warmup', salt, 1000);
  for (final int it in <int>[10000, 100000, 210000, 310000, 600000]) {
    final Stopwatch sw = Stopwatch()..start();
    derive('benchmark-password', salt, it);
    sw.stop();
    print('iterations=$it  elapsed=${sw.elapsedMilliseconds}ms');
  }
}
