import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';

/// 圆角四档的**顺序关系**，不是具体数值。
///
/// 具体值会调（14 觉得太方就 16），但「小件 < 控件 < 卡片 < 弹层」这条
/// 关系不能破 —— 破了就会出现「角标比卡片还圆」「弹窗比卡片还方」这种
/// 一眼别扭、却说不出哪里错的界面。
void main() {
  group('圆角尺度', () {
    test('四档从小到大', () {
      expect(AppTheme.radiusSmall, lessThan(AppTheme.radiusField));
      expect(AppTheme.radiusField, lessThan(AppTheme.radiusCard));
      expect(AppTheme.radiusCard, lessThan(AppTheme.radiusDialog));
    });

    test('都落在 6~24 之间', () {
      // 小于 6 看不出圆角，大于 24 又回到「大气泡」那一版。
      for (final double r in <double>[
        AppTheme.radiusSmall,
        AppTheme.radiusField,
        AppTheme.radiusCard,
        AppTheme.radiusDialog,
      ]) {
        expect(r, inInclusiveRange(6, 24));
      }
    });

    test('胶囊是独立的完全圆头，不参与四档', () {
      expect(AppTheme.radiusPill, greaterThan(AppTheme.radiusDialog));
    });
  });
}
