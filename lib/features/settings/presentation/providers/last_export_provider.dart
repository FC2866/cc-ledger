import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/network/secure_key_value_store.dart';
import '../../../../core/network/webdav_providers.dart';

/// 上次手动导出 JSON 的时刻（V14 / V3 方案 P0-1）。
///
/// 【为什么值得记】设置页那一行写着「导出全部账本 JSON」，可用户永远不知道
/// 自己上次导出是三天前还是三个月前 —— 而「我有没有备份过」正是这一页存在的
/// 唯一理由。记一个时间戳，比多写一句「建议定期导出」有用得多。
///
/// 【为什么不写进数据库】它不是账本数据，不该进备份、不该进 CSV 导出、
/// 不该参与「清空账本」的删除集合。钥匙串里一行字符串足够，而且清空账本之后
/// 这个时间戳应当继续存在（导出过的文件还在磁盘上）。
class LastExportNotifier extends AsyncNotifier<DateTime?> {
  static const String storageKey = 'settings.last_export_at';

  @override
  Future<DateTime?> build() async {
    final SecureKeyValueStore store = ref.watch(secureKeyValueStoreProvider);
    final String? raw = await store.read(storageKey);
    if (raw == null || raw.isEmpty) return null;
    final int? ms = int.tryParse(raw);
    if (ms == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// 导出成功后调用。落盘失败不影响导出本身 —— 账已经写出去了，
  /// 少记一个时间戳不该让用户看到一条错误提示。
  Future<void> markNow() async {
    final DateTime now = DateTime.now();
    state = AsyncValue<DateTime?>.data(now);
    try {
      final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
      await store.write(storageKey, now.millisecondsSinceEpoch.toString());
    } catch (_) {
      // 忽略：时间戳是锦上添花，不是功能。
    }
  }
}

final AsyncNotifierProvider<LastExportNotifier, DateTime?>
    lastExportAtProvider = AsyncNotifierProvider<LastExportNotifier, DateTime?>(
  LastExportNotifier.new,
);
