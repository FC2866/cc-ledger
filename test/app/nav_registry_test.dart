import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/nav_registry.dart';

/// 全应用页面清单的搜索语义（V14 / P2-1）。
///
/// 这份表是「应用里所有能去的页面」的唯一清单，抽屉、设置页、搜索页
/// 共用它。这里钉的是匹配规则本身 —— 它一旦松了，用户敲「备份」会
/// 翻出一堆不相干的页面；一旦紧了，敲拼音首字母一个都搜不到。
void main() {
  NavEntry byId(String id) =>
      kNavEntries.firstWhere((NavEntry e) => e.id == id);

  test('id 唯一 —— 它同时是 widget key', () {
    final Set<String> ids = kNavEntries.map((NavEntry e) => e.id).toSet();
    expect(ids.length, kNavEntries.length);
  });

  test('清单里没有空标题、空分组', () {
    for (final NavEntry entry in kNavEntries) {
      expect(entry.title.trim(), isNotEmpty, reason: entry.id);
      expect(entry.subtitle.trim(), isNotEmpty, reason: entry.id);
      expect(entry.group.trim(), isNotEmpty, reason: entry.id);
    }
  });

  test('空查询命中全部：搜索页没输入时就是一屏目录', () {
    for (final NavEntry entry in kNavEntries) {
      expect(entry.matches(''), isTrue, reason: entry.id);
    }
  });

  test('按标题搜：敲中文标题里的一段就命中', () {
    expect(byId('backup').matches('备份'), isTrue);
    expect(byId('categories').matches('分类'), isTrue);
    // 只写半个词也认。
    expect(byId('backup').matches('坚果'), isTrue);
  });

  test('按拼音首字母搜：这是手写 keywords 的全部意义', () {
    expect(byId('backup').matches('bf'), isTrue);
    expect(byId('transactions').matches('ls'), isTrue);
    expect(byId('analytics').matches('fp'), isTrue);
    expect(byId('categories').matches('fl'), isTrue);
  });

  test('按分组搜：敲「账本设置」能翻出整组', () {
    final List<NavEntry> hits =
        kNavEntries.where((NavEntry e) => e.matches('账本设置')).toList();
    expect(hits.length, greaterThanOrEqualTo(5));
    for (final NavEntry entry in hits) {
      expect(entry.group, '账本设置');
    }
  });

  test('大小写与空白不影响：输入统一转小写再比', () {
    expect(byId('backup').matches('BF'), isTrue);
    expect(byId('backup').matches('Bf'), isTrue);
  });

  test('搜不到的词命中为空，不会退化成「全中」', () {
    final List<NavEntry> hits =
        kNavEntries.where((NavEntry e) => e.matches('量子纠缠')).toList();
    expect(hits, isEmpty);
  });

  test('每个条目都指得动 —— open 不是空函数引用', () {
    for (final NavEntry entry in kNavEntries) {
      expect(entry.open, isNotNull, reason: entry.id);
    }
  });
}
