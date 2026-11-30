import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/utils/category_tint.dart';

/// 分类色身份（C2）的契约。
///
/// 颜色不能靠肉眼「看着差不多」来验：这里钉的是三条可证伪的性质 ——
/// 同一个图标键永远同一个 hue、不同图标键要散开、未分类与转账不吃散列。
void main() {
  group('hueOf', () {
    test('同一个键每次算出同一个 hue', () {
      final int first = CategoryTint.hueOf('restaurant');
      for (int i = 0; i < 50; i++) {
        expect(CategoryTint.hueOf('restaurant'), first);
      }
      expect(first, greaterThanOrEqualTo(0));
      expect(first, lessThan(360));
    });

    test('空键与 null 返回 -1（不参与颜色身份）', () {
      expect(CategoryTint.hueOf(null), -1);
      expect(CategoryTint.hueOf(''), -1);
    });

    test('常见图标键彼此不撞 hue', () {
      const List<String> keys = <String>[
        'restaurant',
        'commute',
        'shopping',
        'coffee',
        'salary',
        'parttime',
        'wechat',
        'alipay',
      ];
      final Set<int> hues = keys.map(CategoryTint.hueOf).toSet();
      // 允许极少量碰撞（8 个键散到 360 个格子里），但不能只算出两三个色。
      expect(hues.length, greaterThanOrEqualTo(7));
    });

    test('只差一个字符的键也会散开', () {
      expect(CategoryTint.hueOf('a'), isNot(CategoryTint.hueOf('b')));
    });
  });

  group('foreground / background', () {
    // 【为什么在 builder 里当场取色再存下来，而不是存 context】
    // 两次 pumpWidget 之间 Builder 处在同一个位置，Element 会被复用，
    // 存下来的 context 第二次已经是浅色那一份 —— 深浅两个变量读到
    // 同一套值，测出来的「深色更亮」自然不成立。
    late Color darkFg;
    late Color lightFg;
    late Color darkBg;
    late Color lightBg;
    late Color darkUnclassified;
    late Color lightUnclassified;

    Future<void> pumpBoth(WidgetTester tester) async {
      await tester.pumpWidget(
        Theme(
          data: AppTheme.dark,
          child: Builder(
            builder: (BuildContext context) {
              darkFg = CategoryTint.foreground(context, 'restaurant');
              darkBg = CategoryTint.background(context, 'restaurant');
              darkUnclassified = CategoryTint.foreground(context, null);
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpWidget(
        Theme(
          data: AppTheme.light,
          child: Builder(
            builder: (BuildContext context) {
              lightFg = CategoryTint.foreground(context, 'restaurant');
              lightBg = CategoryTint.background(context, 'restaurant');
              lightUnclassified = CategoryTint.foreground(context, null);
              return const SizedBox();
            },
          ),
        ),
      );
    }

    testWidgets('未分类用中性灰，不用散列色', (WidgetTester tester) async {
      await pumpBoth(tester);
      expect(darkUnclassified, isNot(darkFg));
      expect(lightUnclassified, isNot(lightFg));
      expect(darkUnclassified, isNot(lightUnclassified), reason: '中性灰跟着主题走');
    });

    testWidgets('转账固定用副色', (WidgetTester tester) async {
      late Color darkTransfer;
      late Color lightTransfer;
      await tester.pumpWidget(
        Theme(
          data: AppTheme.dark,
          child: Builder(
            builder: (BuildContext context) {
              darkTransfer = CategoryTint.foreground(context, 'transfer');
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpWidget(
        Theme(
          data: AppTheme.light,
          child: Builder(
            builder: (BuildContext context) {
              lightTransfer = CategoryTint.foreground(context, 'transfer');
              return const SizedBox();
            },
          ),
        ),
      );
      expect(darkTransfer, AppTheme.brandSecondary);
      expect(lightTransfer, AppTheme.brandSecondary);
    });

    testWidgets('深浅主题同一个 hue，只换饱和与亮度', (WidgetTester tester) async {
      await pumpBoth(tester);
      final HSLColor dark = HSLColor.fromColor(darkFg);
      final HSLColor light = HSLColor.fromColor(lightFg);
      expect(dark.hue, closeTo(light.hue, 1));
      expect(dark.lightness, greaterThan(light.lightness),
          reason: '深色主题的底暗，色要提亮');
      expect(dark.saturation, lessThan(light.saturation), reason: '深色下高饱和会荧光');
    });

    testWidgets('不同图标键给出不同颜色', (WidgetTester tester) async {
      late Color other;
      await tester.pumpWidget(
        Theme(
          data: AppTheme.dark,
          child: Builder(
            builder: (BuildContext context) {
              other = CategoryTint.foreground(context, 'commute');
              return const SizedBox();
            },
          ),
        ),
      );
      expect(other, isNot(darkFg));
    });

    testWidgets('底色是前景色的低透明度版本', (WidgetTester tester) async {
      await pumpBoth(tester);
      expect(darkBg.a, closeTo(0.16, 0.02));
      expect(darkBg.r, closeTo(darkFg.r, 0.01));
      expect(darkBg.g, closeTo(darkFg.g, 0.01));
      expect(darkBg.b, closeTo(darkFg.b, 0.01));
      expect(lightBg.a, closeTo(0.16, 0.02));
    });
  });
}
