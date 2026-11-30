import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/features/auto_capture/domain/capture_draft_pool.dart';
import 'package:ledger/features/auto_capture/domain/models/capture_candidate.dart';

/// 待确认草稿池（阶段三）。
///
/// 【为什么要测这一层】池子是「解析成功但没落库」的唯一兜底。它一旦漏，
/// 用户看到的是「这笔怎么没记上」且没有任何线索；它一旦重，同一笔会在
/// 池子里排成两行，用户点两次就记成两笔真账。
CaptureDraft _draft({
  int cents = 2850,
  bool isExpense = true,
  int at = 1700000000000,
  String pkg = 'com.tencent.mm',
}) {
  return CaptureDraft(
    amountCents: cents,
    isExpense: isExpense,
    note: '楼下便利店',
    packageName: pkg,
    rawText: '支付成功 ￥28.50',
    capturedAtMs: at,
  );
}

void main() {
  group('池子纯逻辑', () {
    test('新草稿排在最前，重复的不再进池', () {
      final CaptureDraftPool pool =
          CaptureDraftPool.empty.push(_draft()).push(_draft(cents: 1200));
      expect(pool.length, 2);
      expect(pool.drafts.first.amountCents, 1200);
      // 同一笔（同键）再 push 一次不该多一行。
      expect(pool.push(_draft(cents: 1200)).length, 2);
    });
    test('满 12 条后挤掉最老的一条', () {
      CaptureDraftPool pool = CaptureDraftPool.empty;
      for (int i = 1; i <= CaptureDraftPool.maxEntries + 2; i++) {
        pool = pool.push(_draft(cents: i * 100));
      }
      expect(pool.length, CaptureDraftPool.maxEntries);
      // 最老的是第一笔（100 分），它已经被挤掉。
      expect(
          pool.drafts.any((CaptureDraft d) => d.amountCents == 100), isFalse);
    });
    test('十分钟时间桶挡住同一屏反复上报', () {
      // 同一笔在两秒内被播报两次：时间桶相同，进池只留一条。
      final CaptureDraftPool pool = CaptureDraftPool.empty
          .push(_draft(at: 1700000000000))
          .push(_draft(at: 1700000002000));
      expect(pool.length, 1);
    });
    test('超过十分钟的同一笔算两笔', () {
      final CaptureDraftPool pool = CaptureDraftPool.empty
          .push(_draft(at: 1700000000000))
          .push(_draft(at: 1700000000000 + 20 * 60 * 1000));
      expect(pool.length, 2);
    });
    test('replace 就地改一条，其余不动', () {
      final CaptureDraft first = _draft(cents: 1000);
      final CaptureDraft second = _draft(cents: 2000);
      final CaptureDraftPool pool =
          CaptureDraftPool.empty.push(first).push(second);
      final CaptureDraftPool next = pool.replace(
        first.copyWith(categoryId: 'cat-taxi', categoryName: '交通'),
      );
      expect(next.length, 2);
      final CaptureDraft changed = next.drafts.firstWhere(
        (CaptureDraft d) => d.amountCents == 1000,
      );
      expect(changed.categoryName, '交通');
      // 另一条逐字未变。
      expect(
        next.drafts
            .firstWhere((CaptureDraft d) => d.amountCents == 2000)
            .categoryName,
        isNull,
      );
    });
    test('without 按笔移走，别的留下', () {
      final CaptureDraft keep = _draft(cents: 1000);
      final CaptureDraft drop = _draft(cents: 2000);
      final CaptureDraftPool next =
          CaptureDraftPool.empty.push(keep).push(drop).without(drop);
      expect(next.length, 1);
      expect(next.drafts.single.amountCents, 1000);
    });
    test('坏数据整条丢，不抛异常', () {
      // 池子坏了最多丢几笔草稿；抛异常会让设置页与聊聊页整个起不来。
      expect(CaptureDraftPool.fromJson(null).isEmpty, isTrue);
      expect(CaptureDraftPool.fromJson('not a list').isEmpty, isTrue);
      final CaptureDraftPool pool = CaptureDraftPool.fromJson(<Object?>[
        <String, Object?>{'amountCents': 'x'},
        _draft().toJson(),
      ]);
      expect(pool.length, 1);
    });
  });

  group('池子持久化', () {
    late ProviderContainer container;
    late InMemorySecureKeyValueStore store;

    setUp(() {
      store = InMemorySecureKeyValueStore();
      container = ProviderContainer(
        overrides: <Override>[
          secureKeyValueStoreProvider.overrideWithValue(store),
        ],
      );
    });

    tearDown(() => container.dispose());

    test('park 写进钥匙串，新容器读得回来', () async {
      await container
          .read(captureDraftPoolProvider.notifier)
          .park(_draft(cents: 2850));
      final String? raw = await store.read(
        CaptureDraftPoolNotifier.storageKey,
      );
      expect(raw, isNotNull);
      expect(jsonDecode(raw!) as List<Object?>, hasLength(1));

      // 换一个容器 = 冷启动一次：读回来还是一条同样的草稿。
      final ProviderContainer rebooted = ProviderContainer(
        overrides: <Override>[
          secureKeyValueStoreProvider.overrideWithValue(store),
        ],
      );
      addTearDown(rebooted.dispose);
      final CaptureDraftPool pool =
          await rebooted.read(captureDraftPoolProvider.future);
      expect(pool.length, 1);
      expect(pool.drafts.single.amountCents, 2850);
      expect(pool.drafts.single.isExpense, isTrue);
    });

    test('remove 之后池子与存储都没了这条', () async {
      final CaptureDraft draft = _draft();
      final CaptureDraftPoolNotifier notifier =
          container.read(captureDraftPoolProvider.notifier);
      await notifier.park(draft);
      await notifier.remove(draft);
      expect(
        container.read(captureDraftPoolProvider).valueOrNull?.isEmpty,
        isTrue,
      );
      final String? raw = await store.read(
        CaptureDraftPoolNotifier.storageKey,
      );
      expect(jsonDecode(raw!) as List<Object?>, isEmpty);
    });

    test('坏 JSON 读回空池，不影响启动', () async {
      await store.write(CaptureDraftPoolNotifier.storageKey, '{oops');
      final CaptureDraftPool pool =
          await container.read(captureDraftPoolProvider.future);
      expect(pool.isEmpty, isTrue);
    });
  });
}
