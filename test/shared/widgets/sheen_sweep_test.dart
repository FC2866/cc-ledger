import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/glass_effect_provider.dart';
import 'package:ledger/shared/utils/motion.dart';
import 'package:ledger/shared/widgets/sheen_sweep.dart';

/// 常驻动效的三条铁律（V26）：
/// 1. 开着的时候真的在动；
/// 2. 减弱动效 / 关掉透明效果时**返回原 child，不建 ticker**；
/// 3. 一次性动效跑完自己停，不留帧。
///
/// 全部用固定帧 pump，不用 pumpAndSettle —— 循环动画永远等不到静止。
///
/// 【still 用应用内开关驱动】扫光属于信息型动效，走 reduceInfoMotion，
/// 不认系统动画缩放：一台把缩放设成 0 的手机上，它该扫还是扫（那是这个
/// App 的光感，不是系统的动效偏好）。所以这里不能用 disableAnimations。
Widget host(Widget child, {bool glass = true, bool still = false}) {
  return MaterialApp(
    theme: AppTheme.dark,
    home: ReduceMotionScope(
      overrideValue: still ? true : null,
      child: GlassScope(
        enabled: glass,
        child: Scaffold(body: Center(child: child)),
      ),
    ),
  );
}

void main() {
  group('SheenSweep', () {
    testWidgets('循环开着时一直在调度帧', (WidgetTester tester) async {
      await tester.pumpWidget(host(
        const SheenSweep(
          key: ValueKey<String>('sheen'),
          repeat: true,
          child: SizedBox(width: 200, height: 80),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester.binding.hasScheduledFrame,
        isTrue,
        reason: '常驻扫光应该在跑',
      );
      // 收尾：换成静止版，否则这条 ticker 会带到下一条用例。
      await tester.pumpWidget(host(const SizedBox.shrink()));
    });

    testWidgets('应用内选「减少」时 child 原样返回，不建 ticker', (WidgetTester tester) async {
      await tester.pumpWidget(host(
        const SheenSweep(
          repeat: true,
          child: Text('内容', key: ValueKey<String>('sheen-child')),
        ),
        still: true,
      ));
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byKey(const ValueKey<String>('sheen-child')), findsOneWidget);
      expect(
        tester.binding.hasScheduledFrame,
        isFalse,
        reason: '减弱动效必须真的停，不是变慢',
      );
    });

    // 【系统动画缩放不该压掉扫光】国产 ROM 省电模式、开发者选项关动画
    // 都会让 disableAnimations 恒为真。它一真，整页光感全灭，而用户并不
    // 知道自己开过这个开关 —— 看到的就是「这软件没有动效」。
    testWidgets('系统关掉动画时扫光照样在动', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: const GlassScope(
              enabled: true,
              child: Scaffold(
                body: Center(
                  child: SheenSweep(
                    key: ValueKey<String>('sheen-sys'),
                    repeat: true,
                    child: SizedBox(width: 200, height: 80),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.binding.hasScheduledFrame, isTrue,
          reason: '系统开关只该管装饰性动效，不该熄掉这盏灯');
      await tester.pumpWidget(host(const SizedBox.shrink()));
    });

    // 【关掉透明效果不等于关掉动效】这两件事曾经绑在一起：用户一开
    // 「减弱透明效果」，整页动效全部静默，而设置里那句话只说了底栏和浮层
    // 会改成实底。现在玻璃开关只影响材质，扫光该扫还是扫。
    testWidgets('关掉透明效果时照样在动', (WidgetTester tester) async {
      await tester.pumpWidget(host(
        const SheenSweep(repeat: true, child: SizedBox(width: 100, height: 40)),
        glass: false,
      ));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester.binding.hasScheduledFrame,
        isTrue,
        reason: '透明效果与动效是两件事，关前者不该停后者',
      );
      await tester.pumpWidget(host(const SizedBox.shrink()));
    });

    testWidgets('一次性扫光自己停住', (WidgetTester tester) async {
      await tester.pumpWidget(host(
        const SheenSweep(
          duration: Duration(milliseconds: 300),
          child: SizedBox(width: 100, height: 40),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump(const Duration(milliseconds: 320));
      await tester.pump();
      expect(
        tester.binding.hasScheduledFrame,
        isFalse,
        reason: '一次性扫光跑完必须收敛，否则 pumpAndSettle 全挂死',
      );
    });
  });

  group('PulseGlow', () {
    testWidgets('呼吸时一直在调度帧', (WidgetTester tester) async {
      await tester.pumpWidget(host(
        const PulseGlow(
          color: Colors.blue,
          child: SizedBox(width: 40, height: 40),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pumpWidget(host(const SizedBox.shrink()));
    });

    testWidgets('应用内选「减少」时静止', (WidgetTester tester) async {
      await tester.pumpWidget(host(
        const PulseGlow(
          color: Colors.blue,
          child: Text('今天', key: ValueKey<String>('pulse-child')),
        ),
        still: true,
      ));
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byKey(const ValueKey<String>('pulse-child')), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });
}
