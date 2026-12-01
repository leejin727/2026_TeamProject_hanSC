// 챗봇의 말로 입력 테스트. 진짜 마이크 대신 가짜 음성 인식(FakeVoice)을 쓴다.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:subway_app/screens/chat_screen.dart';
import 'package:subway_app/voice/voice_input.dart';
import 'package:subway_app/widgets/language_selector.dart';

import 'chat_screen_test.dart' show FakeServer, chatReply;

/// 가짜 음성 인식. [say]와 [end]로 말하는 것과 듣기가 끝나는 것을 흉내 낸다.
/// 멈춘 뒤에도 콜백을 들고 있어서, 뒤늦게 온 결과를 화면이 버리는지 볼 수 있다.
class FakeVoice implements VoiceInput {
  VoiceStart result = VoiceStart.listening;
  final languages = <String>[];
  int stops = 0;

  void Function(String words)? _onWords;
  void Function(VoiceEnd end)? _onEnd;

  @override
  Future<VoiceStart> start({
    required String language,
    required void Function(String words) onWords,
    required void Function(VoiceEnd end) onEnd,
  }) async {
    languages.add(language);
    if (result == VoiceStart.listening) {
      _onWords = onWords;
      _onEnd = onEnd;
    }
    return result;
  }

  @override
  Future<void> stop() async => stops++;

  void say(String words) => _onWords?.call(words);

  void end(VoiceEnd end) => _onEnd?.call(end);
}

void main() {
  late FakeVoice voice;
  late FakeServer server;

  setUp(() {
    voice = FakeVoice();
    server = FakeServer((body) => chatReply(text: '답'));
    LanguageSettings.selected.value = AppLanguage.korean;
  });
  tearDown(() => LanguageSettings.selected.value = AppLanguage.korean);

  Future<void> openChat(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: ChatScreen(client: server.api, voice: voice),
    ),
  );

  String inputText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('말하면 글자가 입력창에 들어가고, 보내기를 눌러야 전송된다', (tester) async {
    await openChat(tester);

    await tester.tap(find.byTooltip('말로 입력'));
    await tester.pumpAndSettle();
    expect(voice.languages, ['ko']);
    expect(find.text('듣고 있어요…'), findsOneWidget);
    expect(find.byTooltip('듣기 멈추기'), findsOneWidget);

    // 말하는 동안 알아들은 만큼 입력창에 보인다
    voice.say('신도림에서');
    await tester.pump();
    expect(inputText(tester), '신도림에서');
    voice.say('신도림에서 강남까지 어떻게 가');
    await tester.pump();
    expect(inputText(tester), '신도림에서 강남까지 어떻게 가');

    voice.end(VoiceEnd.done);
    await tester.pumpAndSettle();
    expect(find.byTooltip('말로 입력'), findsOneWidget);
    expect(find.byIcon(Icons.mic_off_outlined), findsNothing);
    expect(server.requests, isEmpty); // 저절로 보내지 않는다

    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();
    expect(server.requests.single['message'], '신도림에서 강남까지 어떻게 가');
    expect(inputText(tester), isEmpty);
  });

  testWidgets('이미 써 둔 글이 있으면 그 뒤에 이어 붙인다', (tester) async {
    await openChat(tester);
    await tester.enterText(find.byType(TextField), '신도림에서');
    await tester.pump();

    await tester.tap(find.byTooltip('말로 입력'));
    await tester.pumpAndSettle();
    voice.say('강남까지');
    await tester.pump();
    expect(inputText(tester), '신도림에서 강남까지');
  });

  testWidgets('앱 언어가 한국어가 아니면 영어로 듣고 안내도 영어다', (tester) async {
    LanguageSettings.selected.value = AppLanguage.japanese;
    await openChat(tester);

    await tester.tap(find.byTooltip('Speak'));
    await tester.pumpAndSettle();
    expect(voice.languages, ['en']);
    expect(find.text('Listening…'), findsOneWidget);
    expect(find.byTooltip('Stop listening'), findsOneWidget);

    voice.end(VoiceEnd.failed);
    await tester.pumpAndSettle();
    expect(find.text("Couldn't hear you. Please try again."), findsOneWidget);
  });

  testWidgets('말로 입력하지 못하면 까닭을 입력창 위에 알려 준다', (tester) async {
    await openChat(tester);
    final mic = find.byTooltip('말로 입력');

    voice.result = VoiceStart.denied;
    await tester.tap(mic);
    await tester.pumpAndSettle();
    expect(find.text('마이크 권한이 필요합니다. 휴대폰 설정에서 허용해 주세요.'), findsOneWidget);
    expect(find.byTooltip('듣기 멈추기'), findsNothing);

    voice.result = VoiceStart.unavailable;
    await tester.tap(mic);
    await tester.pumpAndSettle();
    expect(find.text('이 기기에서는 음성 인식을 쓸 수 없습니다.'), findsOneWidget);
    expect(find.textContaining('마이크 권한'), findsNothing);

    // 다시 누르면 안내가 지워지고, 아무 말 없이 끝나면 못 들었다고 알려 준다
    voice.result = VoiceStart.listening;
    await tester.tap(mic);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.mic_off_outlined), findsNothing);
    voice.end(VoiceEnd.done);
    await tester.pumpAndSettle();
    expect(find.text('잘 듣지 못했어요. 다시 말해 주세요.'), findsOneWidget);

    // 그 언어를 쓸 수 없다고 끝나면 쓸 수 없다고 알려 준다
    await tester.tap(mic);
    await tester.pumpAndSettle();
    voice.end(VoiceEnd.unavailable);
    await tester.pumpAndSettle();
    expect(find.text('이 기기에서는 음성 인식을 쓸 수 없습니다.'), findsOneWidget);
    expect(server.requests, isEmpty);
  });

  testWidgets('버튼을 다시 누르거나, 보내거나, 새 대화를 누르거나, 화면을 닫으면 듣기를 멈춘다', (tester) async {
    await openChat(tester);

    // 1. 버튼을 다시 누름
    await tester.tap(find.byTooltip('말로 입력'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('듣기 멈추기'));
    await tester.pumpAndSettle();
    expect(voice.stops, 1);
    expect(find.byTooltip('말로 입력'), findsOneWidget);

    // 2. 듣는 중에 보냄: 뒤늦게 온 말은 비운 입력창에 들어오지 않는다
    await tester.tap(find.byTooltip('말로 입력'));
    await tester.pumpAndSettle();
    voice.say('교통카드 어디서 사요');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pumpAndSettle();
    expect(voice.stops, 2);
    expect(server.requests.single['message'], '교통카드 어디서 사요');
    voice.say('뒤늦게 온 말');
    voice.end(VoiceEnd.failed);
    await tester.pumpAndSettle();
    expect(inputText(tester), isEmpty);
    expect(find.byIcon(Icons.mic_off_outlined), findsNothing);

    // 3. 새 대화
    await tester.tap(find.byTooltip('말로 입력'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('새 대화'));
    await tester.pumpAndSettle();
    expect(voice.stops, 3);
    expect(find.byTooltip('말로 입력'), findsOneWidget);

    // 4. 화면을 닫음
    await tester.tap(find.byTooltip('말로 입력'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    expect(voice.stops, 4);
  });
}
