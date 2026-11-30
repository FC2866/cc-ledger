import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';

/// 深色色阶必须是**中性灰**，不是蓝灰。
///
/// 这一组守的是「看起来像不像 iOS」里最容易被顺手改回去的一条：
/// 以前五个深色常量蓝通道比红通道高 6~14 阶，整屏泛蓝，卡片边缘发紫。
/// 有人调色时习惯性地「加一点蓝让它冷一点」，这里会立刻红。
void main() {
  /// 三通道里最大减最小。
  int spread(Color c) {
    int ch(int shift) => (c.toARGB32() >> shift) & 0xFF;
    final int r = ch(16);
    final int g = ch(8);
    final int b = ch(0);
    final int hi = <int>[r, g, b].reduce((int a, int b) => a > b ? a : b);
    final int lo = <int>[r, g, b].reduce((int a, int b) => a < b ? a : b);
    return hi - lo;
  }

  group('深色五级是中性的', () {
    test('每一级的三通道差不超过 4', () {
      // 4 是留的余量：纯中性是 2（#1C1C1E），完全相等反而显得死板。
      for (final Brightness _ in <Brightness>[Brightness.dark]) {
        expect(spread(AppTheme.surfaceBase(Brightness.dark)),
            lessThanOrEqualTo(4));
        expect(spread(AppTheme.surfaceCard(Brightness.dark)),
            lessThanOrEqualTo(4));
        expect(spread(AppTheme.surfaceRaised(Brightness.dark)),
            lessThanOrEqualTo(4));
        expect(spread(AppTheme.keypadPressedColor(Brightness.dark)),
            lessThanOrEqualTo(4));
      }
    });

    test('卡片到「高一级」至少差 12 阶，否则层级看不出来', () {
      // 旧阶只差 9（#1E2026 → #23262F），一屏上卡片和键盘键几乎同色。
      int channel(Color c, int shift) => (c.toARGB32() >> shift) & 0xFF;
      final int card = channel(AppTheme.surfaceCard(Brightness.dark), 16);
      final int raised = channel(AppTheme.surfaceRaised(Brightness.dark), 16);
      expect(raised - card, greaterThanOrEqualTo(12));
    });
  });
}
