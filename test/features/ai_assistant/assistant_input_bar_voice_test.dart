import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/ai_assistant/data/voice_input_channel.dart';
import 'package:ledger/features/ai_assistant/presentation/widgets/assistant_input_bar.dart';

/// 「聊聊」输入栏的语音模式（V49）。
///
/// 这一批守的是四件事：
/// 1. 左边那颗不再是「常用语」，而是「语音」—— 换位置等于换语义；
/// 2. 点它之后整条输入框变成横条，输入框本体不在树上了；
/// 3. 最左边那颗同时变成键盘，点它回到打字；
/// 4. 识别回来的句子填进输入框而不是直接发出去。
void main() {
  const MethodChannel channel = MethodChannel('com.jisuzhang.ledger/voice');

  late List<String> calls;

  setUp(() {
    calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'isAvailable':
          return true;
        case 'start':
        case 'stop':
        case 'cancel':
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Widget wrap(AssistantInputBar bar) => MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[bar],
          ),
        ),
      );

  testWidgets('左边那颗是语音，不再是常用语', (WidgetTester tester) async {
    final TextEditingController controller = TextEditingController();
    await tester.pumpWidget(wrap(AssistantInputBar(
      controller: controller,
      onSend: (String _) {},
      voice: VoiceInputChannel(channel: channel),
    )));
    await tester.pumpAndSettle();

    expect(
        find.byKey(const ValueKey<String>('assistant-voice')), findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('assistant-template')), findsNothing);
    expect(
        find.byKey(const ValueKey<String>('assistant-input')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('assistant-voice-strip')),
        findsNothing);
  });

  testWidgets('点麦克风之后输入框变成横条，左边变成键盘', (WidgetTester tester) async {
    final TextEditingController controller = TextEditingController();
    await tester.pumpWidget(wrap(AssistantInputBar(
      controller: controller,
      onSend: (String _) {},
      voice: VoiceInputChannel(channel: channel),
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('assistant-voice')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey<String>('assistant-voice-strip')),
        findsOneWidget);
    expect(find.byKey(const ValueKey<String>('assistant-input')), findsNothing);
    // 语音模式下没有「要发出去的东西」，发送按钮也该收起来。
    expect(find.byKey(const ValueKey<String>('assistant-send')), findsNothing);
    expect(find.byKey(const ValueKey<String>('assistant-keyboard')),
        findsOneWidget);
    // V52：长按在部分 ROM 上会被系统语音助手抢走，所以横条也支持单击，
    // 提示语改成把两种操作都写出来。
    expect(find.text('按住说话，或者点一下'), findsOneWidget);
    expect(calls, contains('isAvailable'));
  });

  testWidgets('点键盘回到打字模式', (WidgetTester tester) async {
    final TextEditingController controller = TextEditingController();
    await tester.pumpWidget(wrap(AssistantInputBar(
      controller: controller,
      onSend: (String _) {},
      voice: VoiceInputChannel(channel: channel),
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('assistant-voice')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('assistant-keyboard')));
    await tester.pumpAndSettle();

    expect(
        find.byKey(const ValueKey<String>('assistant-input')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('assistant-voice-strip')),
        findsNothing);
  });

  testWidgets('长按横条开始录音，松手后说出的句子填进输入框', (WidgetTester tester) async {
    final TextEditingController controller = TextEditingController();
    final VoiceInputChannel voice = VoiceInputChannel(channel: channel);
    String? sent;
    await tester.pumpWidget(wrap(AssistantInputBar(
      controller: controller,
      onSend: (String text) => sent = text,
      voice: voice,
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('assistant-voice')));
    await tester.pumpAndSettle();

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(
          find.byKey(const ValueKey<String>('assistant-voice-strip'))),
    );
    await tester.pump(const Duration(milliseconds: 600));
    expect(calls, contains('start'));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(calls, contains('stop'));

    // 原生侧把识别结果推回来。
    voice.onResult!('昨天午饭 28');
    await tester.pumpAndSettle();

    expect(controller.text, '昨天午饭 28');
    // 填回输入框，等人看一眼再发 —— 不替他把错字发出去。
    expect(sent, isNull);
    expect(
        find.byKey(const ValueKey<String>('assistant-input')), findsOneWidget);
  });

  testWidgets('没听清时横条上给一句话，不吞掉', (WidgetTester tester) async {
    final TextEditingController controller = TextEditingController();
    final VoiceInputChannel voice = VoiceInputChannel(channel: channel);
    await tester.pumpWidget(wrap(AssistantInputBar(
      controller: controller,
      onSend: (String _) {},
      voice: voice,
    )));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('assistant-voice')));
    await tester.pumpAndSettle();
    voice.onResult!('');
    await tester.pumpAndSettle();

    expect(find.text('没听清，再说一次'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('assistant-voice-strip')),
        findsOneWidget);
  });
}
