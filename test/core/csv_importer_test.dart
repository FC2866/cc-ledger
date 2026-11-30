import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/core/export/csv_exporter.dart';
import 'package:ledger/core/export/csv_importer.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

void main() {
  String csv(List<String> lines) => lines.join('\r\n');

  group('表头与列定位', () {
    test('按表头认列，列序打乱也读得对', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"金额(元)","日期","类型","备注"',
        '"35.00","2026-11-29","支出","午饭"',
      ]));
      expect(r.issues, isEmpty);
      expect(r.rows.single.amountCents, 3500);
      expect(r.rows.single.note, '午饭');
      expect(r.rows.single.type, TransactionType.expense);
    });

    test('缺日期或金额列时整份文件被拒，并说缺哪几列', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"备注"',
        '"午饭"',
      ]));
      expect(r.rows, isEmpty);
      expect(r.issues.single.message, contains('日期'));
      expect(r.issues.single.message, contains('金额(元)'));
    });

    test('空文件给出明确提示，不是空列表', () {
      expect(CsvImporter.parse('').issues.single.message, '文件是空的');
    });
  });

  group('RFC 4180 边界', () {
    test('引号里的逗号不切列', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"日期","金额(元)","类型","备注"',
        '"2026-11-29","15.00","支出","买了 3 个，花了 15 元"',
      ]));
      expect(r.rows.single.note, '买了 3 个，花了 15 元');
      expect(r.rows.single.amountCents, 1500);
    });

    test('引号里的换行留在同一格里', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"日期","金额(元)","类型","备注"',
        '"2026-11-29","15.00","支出","第一行\n第二行"',
      ]));
      expect(r.rows.single.note, '第一行\n第二行');
    });

    test('两个连续引号还原成一个引号', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"日期","金额(元)","类型","备注"',
        '"2026-11-29","15.00","支出","他说""贵"""',
      ]));
      expect(r.rows.single.note, '他说"贵"');
    });

    test('文件开头带 BOM 也能读', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '\uFEFF"日期","金额(元)","类型"',
        '"2026-11-29","15.00","支出"',
      ]));
      expect(r.rows, hasLength(1));
    });
  });

  group('坏行走 issues 而不是抛异常', () {
    test('日期写错的行被单独跳过，其余照读', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"日期","金额(元)","类型"',
        '"2026-13-01","15.00","支出"',
        '"2026-11-29","20.00","支出"',
      ]));
      expect(r.rows, hasLength(1));
      expect(r.rows.single.amountCents, 2000);
      expect(r.issues.single.record, 2);
      expect(r.issues.single.label, contains('第 2 条'));
    });

    test('2 月 31 日不会被 DateTime 悄悄滚到 3 月', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"日期","金额(元)","类型"',
        '"2026-02-31","15.00","支出"',
      ]));
      expect(r.rows, isEmpty);
      expect(r.issues.single.message, contains('日期读不出来'));
    });

    test('金额是 0 或负数时拒收', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"日期","金额(元)","类型"',
        '"2026-11-29","0","支出"',
        '"2026-11-29","-5","支出"',
      ]));
      expect(r.rows, isEmpty);
      expect(r.issues, hasLength(2));
    });

    test('类型只认三种中文写法', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"日期","金额(元)","类型"',
        '"2026-11-29","15.00","红包"',
      ]));
      expect(r.rows, isEmpty);
      expect(r.issues.single.message, contains('支出 / 收入 / 转账'));
    });
  });

  group('字段清洗', () {
    test('归属写「个人日常」读回来是 null（不是项目名）', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"日期","金额(元)","类型","归属"',
        '"2026-11-29","15.00","支出","个人日常"',
      ]));
      expect(r.rows.single.projectName, isNull);
    });

    test('标签按 / 或逗号拆开并去重', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"日期","金额(元)","类型","标签"',
        '"2026-11-29","15.00","支出","出差 / 报销，出差"',
      ]));
      expect(r.rows.single.tags, <String>['出差', '报销']);
    });

    test('时间是分钟级，读回来落到同一分钟', () {
      final CsvParseResult r = CsvImporter.parse(csv(<String>[
        '"日期","时间","金额(元)","类型"',
        '"2026-11-29","08:15","15.00","支出"',
      ]));
      final DateTime at =
          DateTime.fromMillisecondsSinceEpoch(r.rows.single.dateMs);
      expect(at.hour, 8);
      expect(at.minute, 15);
      expect(at.day, 29);
    });
  });

  group('与导出器互为逆运算', () {
    test('导出的文本能被读回同一批数字', () {
      final List<TransactionModel> source = <TransactionModel>[
        TransactionModel.createFromCents(
          amountCents: 3500,
          type: TransactionType.expense,
          categoryId: 'c1',
          accountId: 'a1',
          date: DateTime(2026, 11, 29, 8, 15).millisecondsSinceEpoch,
          note: '买了 3 个，花了 15 元',
          tags: const <String>['出差', '报销'],
        ),
        TransactionModel.createFromCents(
          amountCents: 800000,
          type: TransactionType.income,
          accountId: 'a1',
          date: DateTime(2026, 11, 1, 9, 0).millisecondsSinceEpoch,
        ),
      ];
      final String text = CsvExporter.build(
        transactions: source,
        accountNames: <String, String>{'a1': '招商银行'},
        categoryNames: <String, String>{'c1': '餐饮'},
        projectNames: const <String, String>{},
      );
      final CsvParseResult r = CsvImporter.parse(text);
      expect(r.issues, isEmpty);
      expect(r.rows, hasLength(2));
      expect(r.rows[0].amountCents, 3500);
      expect(r.rows[0].note, '买了 3 个，花了 15 元');
      expect(r.rows[0].tags, <String>['出差', '报销']);
      expect(r.rows[0].categoryName, '餐饮');
      expect(r.rows[0].accountName, '招商银行');
      expect(r.rows[1].type, TransactionType.income);
      expect(r.rows[1].amountCents, 800000);
    });
  });
}
