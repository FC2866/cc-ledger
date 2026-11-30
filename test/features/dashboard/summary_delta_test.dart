import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/features/dashboard/domain/summary_delta.dart';

/// 首页环比（V12 批 2）。
///
/// 环比最容易错的地方不是除法，是「上月为 0 该显示什么」。
/// 0 做分母没有意义，写成 +100% 是编出来的数字 —— 这里把它钉死。
void main() {
  test('支出涨了：正数百分比', () {
    final SummaryDelta d = summaryDelta(current: 1200, previous: 1000);
    expect(d.rate, closeTo(0.2, 1e-9));
    expect(d.text, '+20.0%');
    expect(d.direction, 1);
  });

  test('支出跌了：负数百分比，方向向下', () {
    final SummaryDelta d = summaryDelta(current: 800, previous: 1000);
    expect(d.rate, closeTo(-0.2, 1e-9));
    expect(d.text, '-20.0%');
    expect(d.direction, -1);
  });

  test('上月为 0：未知，不写 +100%', () {
    final SummaryDelta d = summaryDelta(current: 5000, previous: 0);
    expect(d.rate, isNull);
    expect(d.isUnknown, isTrue);
    expect(d.text, '上月无数据');
    expect(d.direction, 0);
  });

  test('持平时方向是 0，文案仍是 +0.0%', () {
    final SummaryDelta d = summaryDelta(current: 1000, previous: 1000);
    expect(d.direction, 0);
    expect(d.isUnknown, isFalse, reason: '持平不是未知');
    expect(d.text, '+0.0%');
  });

  test('百分比文案与复盘页同源', () {
    // 两处各写一套格式化，迟早出现 +12.3% 与 +12% 两种写法。
    expect(summaryDelta(current: 1230, previous: 1000).text, '+23.0%');
  });
}
