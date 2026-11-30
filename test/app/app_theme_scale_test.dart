import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';

/// 主题里的两件事：浅色分层，和动效时长。
///
/// 浅色一直是「深色主题调出来的那套色反着用」—— 页面底、卡片、按下态
/// 三者只差 2~3 阶，卡片在浅色下糊在页面里，看不出是独立一块。
/// 这里把五级色阶钉死：以后再有人「顺手调一下」，这组用例会先红。
///
/// 动效时长同理：散落的魔法数没法审，只能一个个看。全部收进 AppTheme，
/// 这里守住档位之间的顺序关系（越快越短的在前）。
void main() {
  // 浅色五级的实际色值。刻意写成字面量而不是引用私有常量 ——
  // 测试要能独立说明「这一级是什么」，而不是复述实现。
  // 【V28】页面底从 #F6F7FA 压到 #EFF2F8：白卡到页底原来是 9 阶，
  // 一屏十几张白卡平铺时读不出层次；现在 16 阶，靠亮度差就能分开。
  const Color base = Color(0xFFEFF2F8);
  const Color surface = Color(0xFFFFFFFF);
  const Color raised = Color(0xFFE9EDF5);
  const Color pressed = Color(0xFFE3E8F2);
  const Color outline = Color(0xFFDBE1EE);

  group('浅色五级色阶', () {
    test('三级底色各就各位', () {
      expect(AppTheme.surfaceBase(Brightness.light), base);
      expect(AppTheme.surfaceCard(Brightness.light), surface);
      expect(AppTheme.surfaceRaised(Brightness.light), raised);
    });

    test('深色那一套不受影响，两种模式不串色', () {
      // 浅色改色阶时最容易的错是改到共用分支上，深色跟着一起变。
      expect(AppTheme.surfaceBase(Brightness.dark), isNot(base));
      expect(AppTheme.surfaceCard(Brightness.dark), isNot(surface));
      expect(AppTheme.surfaceRaised(Brightness.dark), isNot(raised));
    });

    test('越「高」越灰：卡片纯白，按下态最深', () {
      // 浅色靠亮度差分边界（深色靠描边）：层级越高，底色越往灰走。
      double lum(Color c) => c.computeLuminance();
      expect(lum(surface), greaterThan(lum(base)));
      expect(lum(base), greaterThan(lum(raised)));
      expect(lum(raised), greaterThan(lum(pressed)));
    });

    test('相邻两级只差一点点，浅色不该有硬边', () {
      // 差太多会变成「一块块拼色」，差太少又看不出分层。
      // 【V28】上限从 12 放到 16：白到 #EFF2F8 正好 16 阶，这是「白天分层
      // 要读得出」的实测值。再高（20+）就会变成两块硬拼的灰。
      int diff(Color a, Color b) {
        int channel(Color c, int shift) => (c.toARGB32() >> shift) & 0xFF;
        int worst = 0;
        for (final int shift in <int>[16, 8, 0]) {
          final int d = (channel(a, shift) - channel(b, shift)).abs();
          if (d > worst) worst = d;
        }
        return worst;
      }

      expect(diff(surface, base), inInclusiveRange(4, 16));
      expect(diff(base, raised), inInclusiveRange(4, 16));
      expect(diff(raised, pressed), inInclusiveRange(4, 16));
    });
  });

  group('浅色 ColorScheme 是手写的，不是 fromSeed 调的', () {
    final ColorScheme scheme = AppTheme.light.colorScheme;

    test('容器层级直接映射到五级色阶', () {
      expect(scheme.surface, base);
      expect(scheme.surfaceContainerLowest, surface);
      expect(scheme.surfaceContainerLow, surface);
      expect(scheme.surfaceContainer, raised);
      expect(scheme.surfaceContainerHigh, raised);
      expect(scheme.surfaceContainerHighest, pressed);
      expect(scheme.outlineVariant, outline);
    });

    test('正文与次要文字在纯白底上都够对比度', () {
      // 浅色最容易栽在「灰字太白」上：4.5:1 是正文的及格线。
      double ratio(Color fg, Color bg) {
        final double a = fg.computeLuminance() + 0.05;
        final double b = bg.computeLuminance() + 0.05;
        return a > b ? a / b : b / a;
      }

      expect(ratio(scheme.onSurface, surface), greaterThan(4.5));
      expect(ratio(scheme.onSurfaceVariant, surface), greaterThan(4.5));
    });

    test('主色在浅色下是手写的深蓝，不被 fromSeed 派生走样', () {
      // 【V26】白天改成蓝，不是橙。深色仍是亮橙 #FF9F0A。
      //
      // 选 #1D4ED8 而不是更亮的 #3B82F6：后者在 #F6F7FA 页面上只有
      // 3.68:1，正文级别的文字（按钮、链接）压不到 4.5:1；#1D4ED8 在
      // 白底 6.70:1、页面底 6.26:1，两处都过关。
      expect(scheme.primary, const Color(0xFF1D4ED8));
      expect(scheme.onPrimary, Colors.white);
      // fromSeed 会把 seed 揉成一组 tonal palette，primary 通常偏紫或偏灰。
      expect(
        scheme.primary,
        isNot(scheme.primaryContainer),
        reason: '容器色和主色是两档，混成一个就分不出按钮和按钮底',
      );
    });
  });

  group('动效时长档位', () {
    // 【两档要严格分开】手感类（按压、转场）必须短：慢下来的按压像卡顿，
    // 慢下来的转场像掉帧。信息类（金额在数、环图在长）必须长：260ms 在
    // 30fps 录屏里只有 7 帧，人眼读到的是一个闪变，不是一个数在长。
    // 这两档混用会同时坏掉两头 —— 所以它们不是一条时间轴上的五个刻度，
    // 是两条平行的时间轴各有自己的量级。
    test('手感档由短到长，顺序不能乱', () {
      expect(AppTheme.motionFast.inMilliseconds, 120);
      expect(AppTheme.motionBase.inMilliseconds, 200);
      expect(AppTheme.motionPage.inMilliseconds, 240);

      expect(AppTheme.motionFast, lessThan(AppTheme.motionBase));
      expect(AppTheme.motionBase, lessThan(AppTheme.motionPage));
    });

    test('信息档明显长于手感档', () {
      expect(AppTheme.motionChart.inMilliseconds, 420);
      expect(AppTheme.motionGrow.inMilliseconds, 900);
      expect(AppTheme.motionRoll.inMilliseconds, 900);

      // 结余在数与环图在长常常同时发生，两条时间轴同长才读成一件事。
      expect(AppTheme.motionGrow, AppTheme.motionRoll);

      // 每一档都要比页面转场（240ms）长，否则「在数」会被当成转场的一部分。
      expect(AppTheme.motionGrow, greaterThan(AppTheme.motionPage));
      expect(AppTheme.motionRoll, greaterThan(AppTheme.motionPage));
      expect(AppTheme.motionChart, greaterThan(AppTheme.motionPage));

      // 再长就进入「用户在等」的区间了。
      expect(AppTheme.motionRoll.inMilliseconds, lessThan(1200));
      expect(AppTheme.motionGrow.inMilliseconds, lessThan(1200));
    });

    test('环图生长比柱图生长慢，因为角度摊薄了同样时长', () {
      // 420ms 摊到 360° 上是 857°/秒，视觉上是一道闪光；900ms 降到
      // 400°/秒才看得出「在填」。柱图几根同时抬起，420ms 够。
      expect(AppTheme.motionChart, lessThan(AppTheme.motionGrow));
    });

    test('所有档位都在一帧之内不会被察觉的范围内起步', () {
      for (final Duration d in <Duration>[
        AppTheme.motionFast,
        AppTheme.motionBase,
        AppTheme.motionPage,
        AppTheme.motionChart,
        AppTheme.motionGrow,
        AppTheme.motionRoll,
      ]) {
        expect(d.inMilliseconds, greaterThanOrEqualTo(100));
      }
    });
  });
}
