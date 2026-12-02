// 모임역 즐겨찾기 테스트. 진짜 서버 대신 가짜 응답(MockClient)을 쓴다.
// - 별을 먼저 누르고 AI 추천 이유가 나중에 도착해도 저장한 즐겨찾기에 채워진다
// - 모임 상황은 저장하고, 주변 시설 목록은 저장하지 않는다 (카카오 장소 정보 저장 금지, 2026-12-02)
// - 예전에 저장한 항목(상황 없음, 시설 목록 있음)은 기본 상황으로 열고 시설을 새로 부른다
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:subway_app/api/api_client.dart';
import 'package:subway_app/data/favorite_meetings.dart';
import 'package:subway_app/screens/favorites_screen.dart';
import 'package:subway_app/screens/meeting_result_screen.dart';

import 'api_client_test.dart' show jsonResponse, stationsEn, stationsKo;

const _storageKey = 'favorite_meetings_v1';

const _meetingResult = {
  'station': {'id': '207', 'name': '교대'},
  'participants': [
    {
      'start': {'id': '101', 'name': '신도림'},
      'travel_sec': 1200,
      'transfer_count': 1,
    },
    {
      'start': {'id': '104', 'name': '서울역'},
      'travel_sec': 1800,
      'transfer_count': 2,
    },
  ],
  'total_travel_sec': 3000,
  'max_travel_sec': 1800,
};

/// 새 서버 모양의 주변 시설 (지어낸 이름)
Map<String, Object?> _kakaoFacilities(String situation) => {
  'station': {'id': '207', 'name': '교대'},
  'situation': situation,
  'facilities': [
    {
      'category': situation == 'study' ? 'study_cafe' : 'cafe',
      'name': '새로 부른 가게',
      'name_romanized': 'Saero Bureun Gage',
      'distance_m': 120,
      'detail': '120 m',
      'place_url': 'https://place.map.kakao.com/1',
    },
  ],
  'source': 'kakao',
  'ai_generated': false,
  'cached': false,
};

class _MemoryPreferences implements SharedPreferencesAsync {
  final values = <String, List<String>>{};

  @override
  Future<List<String>?> getStringList(String key) async =>
      values[key]?.toList();

  @override
  Future<void> setStringList(String key, List<String> value) async {
    values[key] = value.toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 가짜 서버. [slowExplanation]이 끝날 때까지 AI 추천 이유(type=meeting)를 붙잡아 둔다.
ApiClient _fakeServer({
  Completer<void>? slowExplanation,
  List<String>? facilityQueries,
}) => ApiClient(
  baseUrl: 'http://test',
  client: MockClient((request) async {
    switch (request.url.path) {
      case '/stations':
        return jsonResponse(
          request.url.queryParameters['lang'] == 'ko' ? stationsKo : stationsEn,
        );
      case '/meeting-station':
        return jsonResponse(_meetingResult);
      case '/explain':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (body['type'] == 'facilities') {
          return jsonResponse({'explanation': 'AI 시설 안내 문장', 'cached': false});
        }
        await slowExplanation?.future;
        return jsonResponse({'explanation': '늦게 도착한 AI 추천 이유'});
      case '/stations/207/facilities':
        final situation = request.url.queryParameters['situation']!;
        facilityQueries?.add(situation);
        return jsonResponse(_kakaoFacilities(situation));
      default:
        throw StateError('Unexpected request: ${request.url}');
    }
  }),
);

/// 저장소에 실제로 들어간 글자 (앱을 다시 켜면 읽는 것)
String _stored(_MemoryPreferences storage) =>
    (storage.values[_storageKey] ?? const []).join('\n');

void main() {
  testWidgets('AI 추천 이유가 오기 전에 별을 눌러도 나중에 채워지고, 상황은 저장하고 시설은 저장하지 않는다', (
    tester,
  ) async {
    FavoriteMeetings.resetQueueForTest();
    final storage = _MemoryPreferences();
    await FavoriteMeetings.initialize(storage: storage);

    // 이 문이 열릴 때까지 AI 추천 이유가 오지 않는다 (Gemini가 느린 상황).
    final slowAnswers = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        home: MeetingResultScreen(
          departures: const ['신도림', '서울역'],
          criteria: 'fairness',
          criteriaLabel: '공평성',
          situation: 'study',
          client: _fakeServer(slowExplanation: slowAnswers),
        ),
      ),
    );
    // 기다리는 표시가 계속 돌아서 pumpAndSettle 대신 조금씩 시간을 보낸다.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('추천 이유를 만드는 중입니다…'), findsOneWidget);
    expect(find.text('새로 부른 가게'), findsOneWidget); // 시설은 이미 보인다

    await tester.tap(find.byTooltip('즐겨찾기 선택'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final early = FavoriteMeetings.items.value.single;
    expect(early.explanation, isNull);
    expect(early.situation, 'study');

    slowAnswers.complete();
    await tester.pumpAndSettle();
    expect(find.text('늦게 도착한 AI 추천 이유'), findsOneWidget);

    // 메모리를 비우고 저장소에서 다시 불러온다 (앱을 다시 켠 것과 같다).
    FavoriteMeetings.items.value = const [];
    expect(await FavoriteMeetings.initialize(), isTrue);
    final saved = FavoriteMeetings.items.value.single;
    expect(saved.explanation, '늦게 도착한 AI 추천 이유');
    expect(saved.situation, 'study');
    // 시설 목록도, 가게 이름도, AI 시설 안내도 저장소에 없다
    expect(_stored(storage), isNot(contains('facilities')));
    expect(_stored(storage), isNot(contains('새로 부른 가게')));
    expect(_stored(storage), isNot(contains('AI 시설 안내 문장')));
    expect(_stored(storage), contains('"situation":"study"'));
  });

  testWidgets('예전에 저장한 항목(상황 없음, 시설 목록 있음)은 기본 상황으로 열고 시설을 새로 부른다', (
    tester,
  ) async {
    FavoriteMeetings.resetQueueForTest();
    final storage = _MemoryPreferences();
    storage.values[_storageKey] = [
      jsonEncode({
        'criteria': 'fairness',
        'lines': [2, 3],
        'explanation': '예전에 저장한 AI 추천 이유',
        'facilities': [
          {
            'category': 'cafe',
            'name': '예전 AI 예시 카페',
            'detail': '1번 출구 · 도보 1분',
          },
        ],
        'result': _meetingResult,
      }),
    ];
    await FavoriteMeetings.initialize(storage: storage);
    final old = FavoriteMeetings.items.value.single;
    expect(old.situation, 'default');

    final queries = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: MeetingResultScreen.saved(
          meeting: old,
          client: _fakeServer(facilityQueries: queries),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(queries, ['default']);
    expect(find.text('새로 부른 가게'), findsOneWidget);
    expect(find.text('예전 AI 예시 카페'), findsNothing); // 저장돼 있던 목록은 쓰지 않는다
    expect(find.text('예전에 저장한 AI 추천 이유'), findsOneWidget); // 추천 이유는 그대로
    expect(find.byTooltip('즐겨찾기 해제'), findsOneWidget); // 예전 항목도 저장된 것으로 보인다

    // 다음에 저장할 때 예전 시설 목록은 저장소에서 지워진다
    await FavoriteMeetings.setSaved(
      FavoriteMeeting(
        criteria: 'time',
        result: old.result,
        lines: old.lines,
        situation: 'travel',
      ),
      true,
    );
    expect(FavoriteMeetings.items.value, hasLength(2));
    expect(_stored(storage), isNot(contains('예전 AI 예시 카페')));
    expect(_stored(storage), isNot(contains('facilities')));
  });

  testWidgets('같은 추천도 모임 상황이 다르면 따로 저장하고, 목록에 상황 이름이 보인다', (tester) async {
    FavoriteMeetings.resetQueueForTest();
    final storage = _MemoryPreferences();
    await FavoriteMeetings.initialize(storage: storage);
    final result = MeetingResult.fromJson(_meetingResult);
    FavoriteMeeting meeting(String situation) => FavoriteMeeting(
      criteria: 'fairness',
      result: result,
      lines: const [2, 3],
      situation: situation,
    );

    await FavoriteMeetings.setSaved(meeting('default'), true);
    await FavoriteMeetings.setSaved(meeting('date'), true);
    expect(FavoriteMeetings.items.value, hasLength(2));
    expect(FavoriteMeetings.contains(meeting('date').key), isTrue);
    expect(FavoriteMeetings.contains(meeting('drinks').key), isFalse);

    // 추천 이유는 상황과 관계없어서, 같은 추천의 두 항목에 모두 채운다
    await FavoriteMeetings.fillMissing(
      meeting('date').meetingKey,
      explanation: '두 곳에 채울 추천 이유',
    );
    expect(
      [for (final m in FavoriteMeetings.items.value) m.explanation],
      ['두 곳에 채울 추천 이유', '두 곳에 채울 추천 이유'],
    );

    await tester.pumpWidget(
      MaterialApp(home: FavoritesScreen(client: _fakeServer())),
    );
    await tester.pumpAndSettle();
    expect(find.text('공평성 · 2명'), findsNWidgets(2));
    expect(find.text('데이트·소개팅·기념일'), findsOneWidget); // 기본 상황은 적지 않는다
    expect(find.text('기본'), findsNothing);
  });
}
