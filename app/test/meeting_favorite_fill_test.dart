// 모임역 즐겨찾기: 별을 먼저 누르고 AI 추천 이유·주변 시설이 나중에 도착해도
// 저장한 즐겨찾기에 채워지는지 확인한다. 진짜 서버 대신 가짜 응답(MockClient)을 쓴다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:subway_app/api/api_client.dart';
import 'package:subway_app/data/favorite_meetings.dart';
import 'package:subway_app/screens/meeting_result_screen.dart';

import 'api_client_test.dart' show jsonResponse, stationsEn, stationsKo;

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

void main() {
  testWidgets('AI 추천 이유와 주변 시설이 오기 전에 별을 눌러도 나중에 저장한 내용에 채워진다', (tester) async {
    await FavoriteMeetings.initialize(storage: _MemoryPreferences());

    // 이 문이 열릴 때까지 AI 추천 이유와 주변 시설이 오지 않는다 (Gemini가 느린 상황).
    final slowAnswers = Completer<void>();
    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient((request) async {
        switch (request.url.path) {
          case '/stations':
            return jsonResponse(
              request.url.queryParameters['lang'] == 'ko'
                  ? stationsKo
                  : stationsEn,
            );
          case '/meeting-station':
            return jsonResponse(_meetingResult);
          case '/explain':
            await slowAnswers.future;
            return jsonResponse({'explanation': '늦게 도착한 AI 추천 이유'});
          case '/stations/207/facilities':
            await slowAnswers.future;
            return jsonResponse({
              'ai_generated': true,
              'facilities': [
                {
                  'category': 'cafe',
                  'name': '테스트 카페',
                  'detail': '1번 출구 · 도보 1분',
                },
              ],
            });
          default:
            throw StateError('Unexpected request: ${request.url}');
        }
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MeetingResultScreen(
          departures: const ['신도림', '서울역'],
          criteria: 'fairness',
          criteriaLabel: '공평성',
          client: api,
        ),
      ),
    );
    // 기다리는 표시가 계속 돌아서 pumpAndSettle 대신 조금씩 시간을 보낸다.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('추천 이유를 만드는 중입니다…'), findsOneWidget);

    await tester.tap(find.byTooltip('즐겨찾기 선택'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final early = FavoriteMeetings.items.value.single;
    expect(early.explanation, isNull);
    expect(early.facilities, isEmpty);

    slowAnswers.complete();
    await tester.pumpAndSettle();
    expect(find.text('늦게 도착한 AI 추천 이유'), findsOneWidget);

    // 메모리를 비우고 저장소에서 다시 불러온다 (앱을 다시 켠 것과 같다).
    FavoriteMeetings.items.value = const [];
    expect(await FavoriteMeetings.initialize(), isTrue);
    final saved = FavoriteMeetings.items.value.single;
    expect(saved.explanation, '늦게 도착한 AI 추천 이유');
    expect(saved.facilities.single.name, '테스트 카페');
  });
}
