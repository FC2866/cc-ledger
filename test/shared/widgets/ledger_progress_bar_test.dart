import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/widgets/ledger_progress_bar.dart';

/// 全站进度条（第二批 C4）的视觉契约。
///
/// 之前四处进度条四种长相，用户读不出「它们是一类东西」。这里钉住：
/// 两档高度、圆角永远取高度的一半、底槽默认中性、barKey 落在真正的
/// LinearProgressIndicator 上（现有测试都这么取控件）。
void main() {
  const ValueKey<String> barKey = ValueKey<String>('bar');

  Future<void> pumpBar(
    WidgetTester tester, {
    double? value = 0.4,
    Color color = const Color(0xFF3366FF),
    double height = LedgerProgressBar.thin,
    Color? trackColor,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 200,
              child: LedgerProgressBar(
                value: value,
                color: color,
                height: height,
                trackColor: trackColor,
                barKey: barKey,
              ),
            ),
          ),
        ),
      ),
    );
  }

  LinearProgressIndicator readBar(WidgetTester tester) =>
      tester.widget<LinearProgressIndicator>(find.byKey(barKey));

  testWidgets('两档高度：细 6 粗 10', (WidgetTester tester) async {
    expect(LedgerProgressBar.thin, 6);
    expect(LedgerProgressBar.thick, 10);

    await pumpBar(tester);
    expect(readBar(tester).minHeight, 6);

    await pumpBar(tester, height: LedgerProgressBar.thick);
    expect(readBar(tester).minHeight, 10);
  });

  testWidgets('圆角取高度的一半，条两端是圆头', (WidgetTester tester) async {
    await pumpBar(tester);
    final ClipRRect clip = tester.widget<ClipRRect>(
      find
          .ancestor(of: find.byKey(barKey), matching: find.byType(ClipRRect))
          .first,
    );
    expect(clip.borderRadius, BorderRadius.circular(3));

    await pumpBar(tester, height: LedgerProgressBar.thick);
    final ClipRRect thick = tester.widget<ClipRRect>(
      find
          .ancestor(of: find.byKey(barKey), matching: find.byType(ClipRRect))
          .first,
    );
    expect(thick.borderRadius, BorderRadius.circular(5));
  });

  testWidgets('底槽默认中性，给了 trackColor 就用给的', (WidgetTester tester) async {
    await pumpBar(tester);
    expect(
      readBar(tester).backgroundColor,
      AppTheme.dark.colorScheme.surfaceContainerHighest,
    );

    const Color tint = Color(0x22FF8800);
    await pumpBar(tester, trackColor: tint);
    expect(readBar(tester).backgroundColor, tint);
  });

  testWidgets('高亮色按调用方给的语义色走', (WidgetTester tester) async {
    const Color orange = Color(0xFFE8833A);
    await pumpBar(tester, color: orange);

    final LinearProgressIndicator bar = readBar(tester);
    expect(bar.value, 0.4);
    expect(bar.valueColor!.value, orange);
  });

  testWidgets('value 为 null 时不崩，走不确定进度', (WidgetTester tester) async {
    await pumpBar(tester, value: null);

    expect(readBar(tester).value, isNull);
    expect(tester.takeException(), isNull);
  });
}
