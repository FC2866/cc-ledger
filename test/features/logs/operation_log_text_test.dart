import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/logs/data/operation_log_text.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// 日志文案的单元测试。
///
/// 这一层是纯函数，所以能把「删了一笔支出」的每个分支都穷举掉：
/// 转账 / 分类 / 账户 / 备注截断 / 金额变化 / 类型变化 / 预算取消。
/// 措辞本身不是重点，重点是**金额永远是两位小数、方向永远说清楚**——
/// 日志是给人对账用的，一个数字错位就会让人怀疑整本账。
void main() {
  TransactionModel tx({
    String id = 'tx-1',
    int amountCents = 3500,
    TransactionType type = TransactionType.expense,
    String? categoryId = 'cat-food',
    String? accountId = 'acc-a',
    String? targetAccountId,
    String? note,
    List<String> tags = const <String>[],
  }) {
    return TransactionModel(
      id: id,
      amountCents: amountCents,
      type: type,
      categoryId: categoryId,
      accountId: accountId,
      targetAccountId: targetAccountId,
      note: note,
      tags: tags,
      date: 1,
      createdAt: 1,
      updatedAt: 1,
    );
  }

  group('describeTransaction', () {
    test('支出：分类 · 账户 · 备注', () {
      final String s = OperationLogText.describeTransaction(
        tx(note: '早餐 豆浆油条'),
        categoryName: '餐饮',
        accountName: '微信钱包',
      );
      expect(s, '餐饮 · 微信钱包 · 早餐 豆浆油条');
    });

    test('转账写「转账 · 从 → 到」，不看分类', () {
      final String s = OperationLogText.describeTransaction(
        tx(
            type: TransactionType.transfer,
            categoryId: null,
            targetAccountId: 'acc-b'),
        categoryName: '餐饮',
        accountName: '微信钱包',
        targetAccountName: '支付宝',
      );
      expect(s, '转账 · 微信钱包 → 支付宝');
    });

    test('名字查不到时给「未知账户」而不是 null 字样', () {
      final String s = OperationLogText.describeTransaction(
        tx(
            type: TransactionType.transfer,
            categoryId: null,
            targetAccountId: 'acc-b'),
      );
      expect(s, '转账 · 未知账户 → 未知账户');
    });

    test('什么都没有时兜底「未分类流水」', () {
      final String s = OperationLogText.describeTransaction(
        tx(categoryId: null, accountId: null),
      );
      expect(s, '未分类流水');
    });

    test('备注超过 20 字截断并加省略号', () {
      final String long = '一二三四五六七八九十一二三四五六七八九十一二三';
      final String s = OperationLogText.describeTransaction(
        tx(note: long),
        categoryName: '餐饮',
      );
      expect(s, '餐饮 · ' + long.substring(0, 20) + '…');
      expect(s.endsWith('…'), isTrue);
    });
  });

  group('动作文案', () {
    test('新增支出：金额两位小数、方向在动词里', () {
      final TransactionModel t = tx();
      expect(
        OperationLogText.created(t, '餐饮 · 微信钱包'),
        '记了一笔支出 ￥35.00 · 餐饮 · 微信钱包',
      );
    });

    test('新增收入', () {
      final TransactionModel t =
          tx(type: TransactionType.income, amountCents: 800000);
      expect(
        OperationLogText.created(t, '工资'),
        '记了一笔收入 ￥8,000.00 · 工资'.replaceAll(',', ''),
      );
    });

    test('改金额：前后都写出来', () {
      final TransactionModel before = tx(amountCents: 3500);
      final TransactionModel after = tx(amountCents: 5000);
      expect(
        OperationLogText.updated(before, after, '餐饮 · 微信钱包'),
        '改了一笔支出：￥35.00 → ￥50.00 · 餐饮 · 微信钱包',
      );
    });

    test('只改内容：金额不变时不写前后', () {
      final TransactionModel before = tx(note: '早餐');
      final TransactionModel after = tx(note: '午饭');
      expect(
        OperationLogText.updated(before, after, '餐饮 · 微信钱包'),
        '改了一笔支出 ￥35.00 的内容 · 餐饮 · 微信钱包',
      );
    });

    test('改类型也算「变了」', () {
      final TransactionModel before = tx();
      final TransactionModel after = tx(type: TransactionType.income);
      expect(
        OperationLogText.updated(before, after, '餐饮'),
        contains('→'),
      );
    });

    test('删除', () {
      expect(
        OperationLogText.deleted(tx(), '餐饮 · 微信钱包'),
        '删了一笔支出 ￥35.00 · 餐饮 · 微信钱包',
      );
    });

    test('批量删除带笔数与合计', () {
      expect(
        OperationLogText.batchDeleted(12, 42000),
        '批量删了 12 笔，合计 ￥420.00',
      );
    });

    test('批量修改说清改的是哪个字段', () {
      expect(OperationLogText.batchUpdated(12, '归属'), '批量改了 12 笔的归属');
      expect(OperationLogText.batchUpdated(3, '账户'), '批量改了 3 笔的账户');
    });

    test('平账：账户名 + 前后余额', () {
      expect(
        OperationLogText.reconciled(
          accountName: '招商银行',
          beforeCents: 120000,
          afterCents: 115000,
        ),
        '平账 · 招商银行：￥1200.00 → ￥1150.00',
      );
    });

    test('预算：设了 / 取消了两种口吻', () {
      expect(
        OperationLogText.budgetChanged(
          month: '2026-11',
          scope: '本月总额度',
          limitCents: 300000,
        ),
        '设了 2026-11 的本月总额度 ￥3000.00',
      );
      expect(
        OperationLogText.budgetChanged(
          month: '2026-11',
          scope: '本月总额度',
          limitCents: 0,
        ),
        '取消了 2026-11 的本月总额度',
      );
    });

    test('回滚：快照名与覆盖条数', () {
      expect(
        OperationLogText.restored('11 月存档', 37),
        '回滚到快照「11 月存档」，覆盖 37 条记录',
      );
    });

    test('账户变更列出改了哪些字段', () {
      expect(
        OperationLogText.accountChanged('招商银行', <String>['名称', '类型']),
        '改了账户「招商银行」的名称、类型',
      );
      expect(OperationLogText.accountChanged('招商银行', <String>[]), '改了账户「招商银行」');
    });
  });

  group('encodeDetail', () {
    test('空 map 与 null 都返回 null（不写空字符串到库里）', () {
      expect(OperationLogText.encodeDetail(null), isNull);
      expect(OperationLogText.encodeDetail(<String, Object?>{}), isNull);
    });

    test('有内容时是合法 JSON', () {
      final String? s = OperationLogText.encodeDetail(<String, Object?>{
        'amount_cents': 3500,
        'type': 'expense',
      });
      expect(s, isNotNull);
      final Map<String, Object?> back = jsonDecode(s!) as Map<String, Object?>;
      expect(back['amount_cents'], 3500);
      expect(back['type'], 'expense');
    });
  });
}
