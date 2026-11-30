import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/secure_key_value_store.dart';
import '../../../core/network/webdav_providers.dart';
import 'models/capture_candidate.dart';

/// 待确认草稿池（V36 阶段三）。
///
/// 【为什么要有池子】悬浮框 12 秒后自己收掉，用户可能正在开车、在开会、
/// 在别的 App 里继续操作；App 内那张卡也只显示「最新的一笔」，第二笔
/// 上报时第一笔就被顶掉了。两种丢法都很安静 —— 用户事后翻账只发现
/// 「这笔怎么没记上」，没有任何线索。池子就是那道兜底：凡是解析成功但
/// 没落库的草稿，先进池子排队，等人来处理。
///
/// 【为什么存 JSON 不建表】草稿生命周期以小时计，条数上限 12 条，
/// 字段还会随解析规则变化。建表要跟着改 DDL 版本、备份九表、导出格式、
/// 迁移守卫四件事；存一段 JSON 只要一个键。选后者。
@immutable
class CaptureDraftPool {
  const CaptureDraftPool(this.drafts);

  /// 空池。
  static const CaptureDraftPool empty = CaptureDraftPool(<CaptureDraft>[]);

  /// 池子上限。超了丢最老的 —— 那笔已经等了最久，用户多半也不要了。
  static const int maxEntries = 12;

  final List<CaptureDraft> drafts;

  bool get isEmpty => drafts.isEmpty;
  bool get isNotEmpty => drafts.isNotEmpty;
  int get length => drafts.length;

  bool contains(CaptureDraft draft) =>
      drafts.any((CaptureDraft d) => d.poolKey == draft.poolKey);

  /// 放进池子。同一笔（同键）不重复放；最老的被挤掉。
  CaptureDraftPool push(CaptureDraft draft) {
    if (contains(draft)) return this;
    final List<CaptureDraft> next = <CaptureDraft>[draft, ...drafts];
    if (next.length > maxEntries) {
      next.removeRange(maxEntries, next.length);
    }
    return CaptureDraftPool(next);
  }

  CaptureDraftPool without(CaptureDraft draft) {
    return CaptureDraftPool(
      drafts
          .where((CaptureDraft d) => d.poolKey != draft.poolKey)
          .toList(growable: false),
    );
  }

  /// 就地微调：替换同一键的那一条，其余不动。
  CaptureDraftPool replace(CaptureDraft draft) {
    if (!contains(draft)) return push(draft);
    return CaptureDraftPool(<CaptureDraft>[
      for (final CaptureDraft d in drafts)
        d.poolKey == draft.poolKey ? draft : d,
    ]);
  }

  List<Map<String, Object?>> toJson() =>
      drafts.map((CaptureDraft d) => d.toJson()).toList(growable: false);

  /// 读回。坏数据整条丢，不抛 —— 池子坏了最多丢几笔草稿，
  /// 抛异常会让整个设置页与聊聊页起不来。
  static CaptureDraftPool fromJson(Object? raw) {
    if (raw is! List) return empty;
    final List<CaptureDraft> out = <CaptureDraft>[];
    for (final Object? item in raw) {
      final CaptureDraft? draft = CaptureDraft.fromJson(item);
      if (draft == null) continue;
      if (out.any((CaptureDraft d) => d.poolKey == draft.poolKey)) continue;
      out.add(draft);
      if (out.length >= maxEntries) break;
    }
    return CaptureDraftPool(out);
  }
}

/// 池子的读写。
///
/// 【为什么是 AsyncNotifier】内容在钥匙串里，读是异步的。界面拿到的是
/// AsyncValue：加载中不显示卡片（避免闪一下「0 笔」）。
class CaptureDraftPoolNotifier extends AsyncNotifier<CaptureDraftPool> {
  /// 与 settings.* 分开命名空间：这不是用户设置，是待办数据。
  static const String storageKey = 'auto_capture.draft_pool';

  @override
  Future<CaptureDraftPool> build() async {
    return _read();
  }

  Future<CaptureDraftPool> _read() async {
    final SecureKeyValueStore store = ref.watch(secureKeyValueStoreProvider);
    final String? raw = await store.read(storageKey);
    if (raw == null || raw.isEmpty) return CaptureDraftPool.empty;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return CaptureDraftPool.empty;
    }
    return CaptureDraftPool.fromJson(decoded);
  }

  Future<void> _write(CaptureDraftPool pool) async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    await store.write(storageKey, jsonEncode(pool.toJson()));
    state = AsyncValue<CaptureDraftPool>.data(pool);
  }

  /// 当前值，不触发重新读盘。
  CaptureDraftPool get current => state.valueOrNull ?? CaptureDraftPool.empty;

  Future<void> park(CaptureDraft draft) async {
    final CaptureDraftPool base = await _ensureLoaded();
    await _write(base.push(draft));
  }

  Future<void> remove(CaptureDraft draft) async {
    final CaptureDraftPool base = await _ensureLoaded();
    await _write(base.without(draft));
  }

  Future<void> replace(CaptureDraft draft) async {
    final CaptureDraftPool base = await _ensureLoaded();
    await _write(base.replace(draft));
  }

  Future<void> clear() async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    await store.delete(storageKey);
    state = const AsyncValue<CaptureDraftPool>.data(CaptureDraftPool.empty);
  }

  Future<CaptureDraftPool> _ensureLoaded() async {
    final CaptureDraftPool? value = state.valueOrNull;
    if (value != null) return value;
    return future;
  }
}

final captureDraftPoolProvider =
    AsyncNotifierProvider<CaptureDraftPoolNotifier, CaptureDraftPool>(
  CaptureDraftPoolNotifier.new,
);

/// 批量落库的结果。
@immutable
class CaptureBatchResult {
  const CaptureBatchResult({this.committed = 0, this.failed = 0});

  final int committed;
  final int failed;

  int get total => committed + failed;
}
