import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/core/export/csv_exporter.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

const Map<String, String> _accountNames = <String, String>{
  'acc-1': '微信钱包',
  'acc-2': '招商银行',
};
const Map<String, String> _categoryNames = <String, String>{'cat-1': '餐饮'};
const Map<String, String> _projectNames = <String, String>{'prj-1': '市集摆摊'};

/// 固定时间：2026-11-29 14:03（本地时区）。
int _stamp({int hour = 14, int minute = 3, int day = 29}) =>
    DateTime(2026, 11, day, hour, minute).millisecondsSinceEpoch;

TransactionModel _tx({
  required String id,
  required int cents,
  required TransactionType type,
  String? categoryId,
  String? accountId = 'acc-1',
  String? targetAccountId,
  String? projectId,
  String? note,
  List<String> tags = const <String>[],
  int? dateMs,
}) {
  return TransactionModel(
    id: id,
    amountCents: cents,
    type: type,
    categoryId: categoryId,
    accountId: accountId,
    targetAccountId: targetAccountId,
    projectId: projectId,
    date: dateMs ?? _stamp(),
    note: note,
    sourceType: TransactionSource.manual,
    tags: tags,
    createdAt: 1,
    updatedAt: 1,
  );
}

String _csv(List<TransactionModel> rows) => CsvExporter.build(
      transactions: rows,
      accountNames: _accountNames,
      categoryNames: _categoryNames,
      projectNames: _projectNames,
    );

/// CSV 导出（指令 22 四④）的契约。
///
/// 三条硬规矩都值得钉死，因为它们出错时「文件能生成、只是打不开 / 错列」：
/// 缺 BOM → Excel 按 GBK 解成乱码；换行不是 CRLF → 某些版本只认一行；
/// 字段不加引号 → 备注里的逗号把整行切错列。
void main() {
  group('CSV 格式', () {
    test('以 UTF-8 BOM 开头', () {
      final String csv = _csv(<TransactionModel>[
        _tx(id: 't1', cents: 100, type: TransactionType.expense)
      ]);
      expect(csv.startsWith(CsvExporter.bom), isTrue,
          reason: '没有 BOM，Excel 会把中文按 GBK 解码成乱码');
    });

    test('表头是约定的 11 列，且每格都带引号', () {
      final String csv = _csv(const <TransactionModel>[]);
      final List<String> lines = csv.split(CsvExporter.lineEnding);
      expect(
          lines.first,
          CsvExporter.bom +
              CsvExporter.headers.map((String h) => '"' + h + '"').join(','));
      expect(CsvExporter.headers.length, 11);
    });

    test('每条记录以 CRLF 结尾，空列表只有表头一行', () {
      final String csv = _csv(const <TransactionModel>[]);
      expect(csv.endsWith(CsvExporter.lineEnding), isTrue);
      expect(
          csv
              .split(CsvExporter.lineEnding)
              .where((String l) => l.isNotEmpty)
              .length,
          1);
    });
  });

  group('字段转义', () {
    test('备注里的逗号不会把整行切错列', () {
      final String csv = _csv(<TransactionModel>[
        _tx(
            id: 't1',
            cents: 1500,
            type: TransactionType.expense,
            note: '买了 3 个，花了 15 元'),
      ]);
      final String body = csv.split(CsvExporter.lineEnding)[1];
      expect(body, contains('"买了 3 个，花了 15 元"'));
      // 11 列 = 10 个逗号分隔，但逗号在引号里，按引号外的逗号切才有 11 段。
      expect(_splitCsv(body).length, 11, reason: '备注里的逗号不该被当成分隔符');
    });

    test('备注里的双引号按 RFC 4180 变成两个', () {
      final String csv = _csv(<TransactionModel>[
        _tx(
            id: 't1',
            cents: 100,
            type: TransactionType.expense,
            note: '他说"太贵了"'),
      ]);
      expect(csv, contains('"他说""太贵了"""'));
    });

    test('标签用 / 连接，空标签导出空串', () {
      final String csv = _csv(<TransactionModel>[
        _tx(
            id: 't1',
            cents: 100,
            type: TransactionType.expense,
            tags: <String>['进货', '摆摊']),
        _tx(id: 't2', cents: 100, type: TransactionType.expense),
      ]);
      final List<String> lines = csv.split(CsvExporter.lineEnding);
      expect(_splitCsv(lines[1])[9], '"进货 / 摆摊"');
      expect(_splitCsv(lines[2])[9], '""');
    });
  });

  group('字段内容', () {
    test('转账把两个账户都写出来', () {
      final String csv = _csv(<TransactionModel>[
        _tx(
          id: 't1',
          cents: 20000,
          type: TransactionType.transfer,
          accountId: 'acc-1',
          targetAccountId: 'acc-2',
        ),
      ]);
      final List<String> cells =
          _splitCsv(csv.split(CsvExporter.lineEnding)[1]);
      expect(cells[2], '"转账"');
      expect(cells[5], '"微信钱包"');
      expect(cells[6], '"招商银行"');
    });

    test('没有归属写「个人日常」，项目已删写「已删除项目」', () {
      final String csv = _csv(<TransactionModel>[
        _tx(id: 't1', cents: 100, type: TransactionType.expense),
        _tx(
            id: 't2',
            cents: 100,
            type: TransactionType.expense,
            projectId: 'prj-1'),
        _tx(
            id: 't3',
            cents: 100,
            type: TransactionType.expense,
            projectId: 'prj-gone'),
      ]);
      final List<String> lines = csv.split(CsvExporter.lineEnding);
      expect(_splitCsv(lines[1])[7], '"个人日常"');
      expect(_splitCsv(lines[2])[7], '"市集摆摊"');
      expect(_splitCsv(lines[3])[7], '"已删除项目"');
    });

    test('金额按两位小数输出，日期时间分列', () {
      final String csv = _csv(<TransactionModel>[
        _tx(
            id: 't1',
            cents: 12345,
            type: TransactionType.expense,
            dateMs: _stamp(hour: 9, minute: 5)),
      ]);
      final List<String> cells =
          _splitCsv(csv.split(CsvExporter.lineEnding)[1]);
      expect(cells[0], '"2026-11-29"');
      expect(cells[1], '"09:05"');
      expect(cells[3], '"123.45"');
    });

    test('来源列按中文标签输出', () {
      final String csv = _csv(<TransactionModel>[
        _tx(id: 't1', cents: 100, type: TransactionType.expense),
      ]);
      expect(_splitCsv(csv.split(CsvExporter.lineEnding)[1])[10], '"手动"');
    });
  });

  group('文件名与名字表', () {
    test('带区间时用起止日期，不带区间时用当天', () {
      final int start = DateTime(2026, 11, 1).millisecondsSinceEpoch;
      final int end = DateTime(2026, 11, 30).millisecondsSinceEpoch;
      expect(
        CsvExporter.suggestFileName(startMs: start, endMs: end),
        'ledger-20261101_20261130.csv',
      );
      expect(
        CsvExporter.suggestFileName(
            nowMs: DateTime(2026, 11, 29).millisecondsSinceEpoch),
        'ledger-20261129.csv',
      );
      expect(
        CsvExporter.suggestFileName(startMs: start),
        'ledger-20261101_latest.csv',
      );
    });
  });
}

/// 按「引号外」的逗号切分，用来验证字段没有被内部逗号切错列。
List<String> _splitCsv(String line) {
  final List<String> out = <String>[];
  final StringBuffer cell = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < line.length; i++) {
    final String ch = line[i];
    if (ch == '"') {
      cell.write(ch);
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        inQuotes = !inQuotes;
      }
      continue;
    }
    if (ch == ',' && !inQuotes) {
      out.add(cell.toString());
      cell.clear();
      continue;
    }
    cell.write(ch);
  }
  out.add(cell.toString());
  return out;
}
