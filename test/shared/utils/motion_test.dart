import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/utils/motion.dart';

/// 「减少动效」（A6）的判定契约。
///
/// 这个开关只影响装饰性动效，所以它必须是**纯读**：不写状态、不改数据。
/// 三个输入源都要认（disableAnimations / accessibleNavigation / 都没有），
/// 少认一个，用户在自己手机上关掉动画，App 里照样晃。
void main() {
  const MediaQueryData plain = MediaQueryData(
    size: Size(390, 844),
    devicePixelRatio: 1,
  );

  /// 读一次判定结果。
  ///
  /// 【必须 async + await】pumpWidget 是 guarded API，不 await 就 expect，
  /// 测试框架会报 Guarded function conflict —— 它挡的正是「帧还没建完就断言」。
  Future<bool> readWith(WidgetTester tester, MediaQueryData? data) async {
    var reduced = false;
    final Widget child = Builder(
      builder: (BuildContext context) {
        reduced = reduceMotion(context);
        return const SizedBox.shrink();
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: data == null ? child : MediaQuery(data: data, child: child),
      ),
    );
    return reduced;
  }

  testWidgets('两个开关都为假时不减弱', (WidgetTester tester) async {
    expect(await readWith(tester, plain), isFalse);
  });

  testWidgets('disableAnimations 为真时减弱', (WidgetTester tester) async {
    expect(await readWith(tester, plain.copyWith(disableAnimations: true)),
        isTrue);
  });

  testWidgets('accessibleNavigation 为真时也减弱', (WidgetTester tester) async {
    // 桌面端与部分 Android 机型走的是这一个字段。
    expect(await readWith(tester, plain.copyWith(accessibleNavigation: true)),
        isTrue);
  });

  testWidgets('没有 MediaQuery 时按不减弱处理，不抛', (WidgetTester tester) async {
    expect(await readWith(tester, null), isFalse);
  });

  testWidgets('motionDuration 减弱时归零，否则原样返回', (WidgetTester tester) async {
    var normal = Duration.zero;
    var reduced = Duration.zero;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Builder(
          builder: (BuildContext context) {
            normal = motionDuration(context, AppTheme.motionBase);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: MediaQuery(
          data: plain.copyWith(disableAnimations: true),
          child: Builder(
            builder: (BuildContext context) {
              reduced = motionDuration(context, AppTheme.motionBase);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    expect(normal, AppTheme.motionBase);
    expect(reduced, Duration.zero);
  });

  // 【信息型动效只认应用内开关】金额滚动、环图生长、扫光讲的是「这个数
  // 从哪来」，不是手感。系统那个动画缩放多半不是用户为这个 App 设的，
  // 一真就整片动效静默，而这没有任何界面提示 —— 用户看到的是「压根没有
  // 动效」。所以这一档只读 ReduceMotionScope。
  group('reduceInfoMotion', () {
    Future<bool> readInfo(WidgetTester tester, MediaQueryData? data,
        {bool? override}) async {
      var reduced = false;
      final Widget child = Builder(
        builder: (BuildContext context) {
          reduced = reduceInfoMotion(context);
          return const SizedBox.shrink();
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: ReduceMotionScope(
            overrideValue: override,
            child: data == null ? child : MediaQuery(data: data, child: child),
          ),
        ),
      );
      return reduced;
    }

    testWidgets('系统关掉动画时不影响信息型动效', (WidgetTester tester) async {
      expect(
        await readInfo(tester, plain.copyWith(disableAnimations: true)),
        isFalse,
        reason: '设备级关动画不该压掉金额滚动与环图生长',
      );
    });

    testWidgets('系统无障碍导航打开时也不影响', (WidgetTester tester) async {
      expect(
        await readInfo(tester, plain.copyWith(accessibleNavigation: true)),
        isFalse,
      );
    });

    testWidgets('应用内选「减少」时必须停', (WidgetTester tester) async {
      expect(await readInfo(tester, plain, override: true), isTrue);
    });

    testWidgets('应用内选「正常」时照常播', (WidgetTester tester) async {
      // override=false 要压过系统的 disableAnimations=true —— 用户在设置里
      // 明确选了「正常」，那是比设备默认更具体的意愿。
      expect(
        await readInfo(tester, plain.copyWith(disableAnimations: true),
            override: false),
        isFalse,
      );
    });

    testWidgets('infoMotionDuration 跟随同一判定归零', (WidgetTester tester) async {
      var still = Duration.zero;
      var moving = Duration.zero;
      Future<void> pump(MediaQueryData data, bool? override) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: ReduceMotionScope(
              overrideValue: override,
              child: MediaQuery(
                data: data,
                child: Builder(
                  builder: (BuildContext context) {
                    if (override == true) {
                      still = infoMotionDuration(context, AppTheme.motionGrow);
                    } else {
                      moving = infoMotionDuration(context, AppTheme.motionGrow);
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ),
          ),
        );
      }

      await pump(plain.copyWith(disableAnimations: true), null);
      await pump(plain, true);

      expect(moving, AppTheme.motionGrow, reason: '系统开关压不掉它');
      expect(still, Duration.zero);
    });
  });
}
