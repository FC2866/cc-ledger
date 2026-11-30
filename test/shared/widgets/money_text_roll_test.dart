import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/widgets/money_text.dart';

/// 金额数字滚动（第二批 A2）的契约。
///
/// 这里守三件事：
/// 1. 初挂载不许「从 0 数上来」—— 一进首页三个数字就乱跳是最廉价的那种动效；
/// 2. 数字真的变了才有过渡，中间帧必须是两端之间的值（不是闪一下）；
/// 3. 有限帧 —— 260ms 后必须停，否则 pumpAndSettle 与截图脚本全部挂死。
void main() {
  const ValueKey<String> m = ValueKey<String>('m');

  Future<void> pumpText(
    WidgetTester tester,
    int cents, {
    bool roll = false,
    MoneySign sign = MoneySign.none,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Center(
            child: MoneyText(cents, roll: roll, sign: sign, textKey: m),
          ),
        ),
      ),
    );
  }

  String read(WidgetTester tester) => tester.widget<Text>(find.byKey(m)).data!;

  testWidgets('roll 开时首帧直接落终值，不从 0 数上来', (WidgetTester tester) async {
    await pumpText(tester, 12345, roll: true);
    await tester.pump();

    expect(read(tester), '￥123.45');
  });

  testWidgets('金额变了才滚：中间帧是两端之间的值，最后落在新值', (WidgetTester tester) async {
    await pumpText(tester, 10000, roll: true);
    await tester.pump();
    expect(read(tester), '￥100.00');

    await pumpText(tester, 20000, roll: true);
    await tester.pump();
    // 换值的第一帧还停在旧值上 —— 动画刚起步，不该跳变。
    expect(read(tester), '￥100.00');

    await tester.pump(const Duration(milliseconds: 130));
    final String mid = read(tester);
    expect(mid, isNot('￥100.00'));
    expect(mid, isNot('￥200.00'));

    await tester.pumpAndSettle();
    expect(read(tester), '￥200.00');
  });

  testWidgets('roll 关时换值直接跳，没有中间态', (WidgetTester tester) async {
    await pumpText(tester, 10000);
    await tester.pump();

    await pumpText(tester, 20000);
    await tester.pump();

    expect(read(tester), '￥200.00');
  });

  testWidgets('滚动过程中符号规则不变：负号始终是 U+2212', (WidgetTester tester) async {
    await pumpText(tester, 10000, roll: true, sign: MoneySign.always);
    await tester.pump();

    await pumpText(tester, -20000, roll: true, sign: MoneySign.always);
    await tester.pump(const Duration(milliseconds: 130));

    final String mid = read(tester);
    expect(mid.startsWith('−￥'), isTrue, reason: '由正转负时中间帧就该带减号');
    expect(mid.codeUnitAt(0), 0x2212);
  });

  // 【被静音的那一段】记账页盖上来、切到别的 tab 时框架会把子树 Ticker
  // 静音。静音的 Ticker 不推帧，但时间轴照走 —— 不解的话，揭开的第一帧
  // 直接落在终点，用户看到的就是「金额一点没动」。
  testWidgets('静音期间变值，恢复可见后从旧值补滚到新值', (WidgetTester tester) async {
    Widget host(int cents, {required bool visible}) => MaterialApp(
          theme: AppTheme.dark,
          home: TickerMode(
            enabled: visible,
            child: Scaffold(
              body: Center(
                child: MoneyText(cents, roll: true, textKey: m),
              ),
            ),
          ),
        );

    await tester.pumpWidget(host(10000, visible: true));
    await tester.pump();
    expect(read(tester), '￥100.00');

    await tester.pumpWidget(host(10000, visible: false));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpWidget(host(20000, visible: false));
    await tester.pump(const Duration(milliseconds: 400));
    expect(read(tester), '￥100.00', reason: '静音期间不该有任何一帧变化');

    await tester.pumpWidget(host(20000, visible: true));
    await tester.pump(const Duration(milliseconds: 130));
    final String mid = read(tester);
    expect(mid, isNot('￥100.00'), reason: '恢复可见后要真的开始滚');
    expect(mid, isNot('￥200.00'), reason: '不能一帧直接跳到终点');

    await tester.pumpAndSettle();
    expect(read(tester), '￥200.00');
  });

  testWidgets('有限帧：滚完不再调度新帧', (WidgetTester tester) async {
    await pumpText(tester, 10000, roll: true);
    await tester.pump();
    await pumpText(tester, 30000, roll: true);
    await tester.pumpAndSettle();

    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(read(tester), '￥300.00');
  });
}
