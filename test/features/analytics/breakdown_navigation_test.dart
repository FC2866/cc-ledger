import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/features/analytics/domain/category_breakdown.dart';
import 'package:ledger/features/analytics/presentation/breakdown_navigation.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/domain/transaction_filter.dart';

BreakdownSlice slice({
  String? key = 'c-food',
  String label = '餐饮',
  bool isOther = false,
  int cents = 6000,
}) {
  return BreakdownSlice(
    key: key,
    label: label,
    iconKey: 'restaurant',
    amountCents: cents,
    count: 2,
    share: 0.6,
    isOther: isOther,
  );
}

BreakdownResult result({
  DateTime? start,
  DateTime? end,
  TransactionType type = TransactionType.expense,
}) {
  return BreakdownResult(
    slices: <BreakdownSlice>[slice()],
    totalCents: 10000,
    count: 2,
    start: start ?? DateTime(2026, 12, 1),
    end: end ?? DateTime(2027, 1, 1),
    scale: BreakdownScale.month,
    type: type,
  );
}

void main() {
  group('构成图下钻条件', () {
    test('普通一瓣带上分类、类型与窗口', () {
      final TransactionFilter? f = breakdownFilterOf(result(), slice());
      expect(f, isNotNull);
      expect(f!.categoryIds, <String>{'c-food'});
      expect(f.type, TransactionType.expense);
      expect(f.startDate, DateTime(2026, 12, 1).millisecondsSinceEpoch);
    });

    test('结束时间是窗口最后一毫秒，不是下一段的起点', () {
      final TransactionFilter? f = breakdownFilterOf(
        result(start: DateTime(2026, 12, 1), end: DateTime(2027, 1, 1)),
        slice(),
      );
      expect(
        f!.endDate,
        DateTime(2027, 1, 1).millisecondsSinceEpoch - 1,
      );
    });

    test('收入口径跟着结果走', () {
      final TransactionFilter? f = breakdownFilterOf(
        result(type: TransactionType.income),
        slice(),
      );
      expect(f!.type, TransactionType.income);
    });

    test('未分类没有 id，给不出条件', () {
      expect(
          breakdownFilterOf(result(), slice(key: null, label: '未分类')), isNull);
      expect(breakdownFilterOf(result(), slice(key: '', label: '未分类')), isNull);
    });

    test('「其他 N 类」是并集，给不出条件', () {
      expect(
        breakdownFilterOf(
            result(), slice(key: 'other', label: '其他 5 类', isOther: true)),
        isNull,
      );
    });

    test('没有窗口的构成（空结果）给不出条件', () {
      const BreakdownResult empty = BreakdownResult(
        slices: <BreakdownSlice>[],
        totalCents: 0,
        count: 0,
        start: null,
        end: null,
        scale: BreakdownScale.month,
        type: TransactionType.expense,
      );
      expect(breakdownFilterOf(empty, slice()), isNull);
    });
  });
}
