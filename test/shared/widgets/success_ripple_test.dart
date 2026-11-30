import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/glass_effect_provider.dart';
import 'package:ledger/shared/widgets/success_ripple.dart';

/// V26 / V-7：保存扩散圈活在一个 OverlayEntry 上，420ms 后必须把自己摘掉。
///
/// 这条断言的真正意义不是「有个圈」—— 是「摘掉了」。挂在 rootOverlay 上的
/// 东西如果忘了 remove，会一直盖在整棵树上吃掉点击，而且是逐次累积的。
Widget _host({bool glass = true, bool still = false, VoidCallback? onFire}) {
  return MaterialApp(
    theme: AppTheme.dark,
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: GlassScope(
        enabled: glass,
        child: Scaffold(
          body: Builder(
            builder: (BuildContext context) => Center(
              child: TextButton(
                onPressed: () {
                  onFire?.call();
                  showSuccessRipple(context, origin: const Offset(100, 200));
                },
                child: const Text('保存'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('点一下挂出光环，420ms 后自己摘掉', (WidgetTester tester) async {
    await tester.pumpWidget(_host());
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('success-ripple')),
      findsOneWidget,
      reason: '点下去应该立刻出现一圈',
    );
    // 整段动画 420ms（AppTheme.motionChart）；多给一点余量再断言。
    await tester.pump(const Duration(milliseconds: 460));
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('success-ripple')),
      findsNothing,
      reason: '光环走完必须从 Overlay 上摘掉，否则会一直吃点击',
    );
    // 这里不断言 hasScheduledFrame：TextButton 自己的墨水扩散还在跑，
    // 那条 ticker 与光环无关。光环唯一可观测的收尾就是「不在了」。
    expect(
      find.byType(IgnorePointer),
      findsWidgets,
      reason: '页面本身还在，摘掉的只是那一层 OverlayEntry',
    );
  });

  testWidgets('减弱动效时什么都不挂', (WidgetTester tester) async {
    await tester.pumpWidget(_host(still: true));
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('success-ripple')),
      findsNothing,
      reason: '装饰性动效在减弱动效下不该出场',
    );
  });
}
