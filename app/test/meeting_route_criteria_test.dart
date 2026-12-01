import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:subway_app/api/api_client.dart';
import 'package:subway_app/data/favorite_meetings.dart';
import 'package:subway_app/data/favorite_routes.dart';
import 'package:subway_app/screens/favorites_screen.dart';
import 'package:subway_app/screens/meeting_result_screen.dart';
import 'package:subway_app/screens/route_result_screen.dart';

import 'api_client_test.dart'
    show jsonResponse, routeExample, stationsEn, stationsKo;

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

const _nearbyFacilities = {
  'ai_generated': true,
  'facilities': [
    {'category': 'cafe', 'name': '테스트 카페', 'detail': '1번 출구 · 도보 1분'},
  ],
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
  for (final (criteria, label, routeCriteria) in [
    ('time', '최단시간', 'time'),
    ('fairness', '공평성', 'time'),
    ('transfers', '최소환승', 'transfers'),
  ]) {
    testWidgets('$label 추천에서 개인 길찾기 기준을 적용한다', (tester) async {
      final requests = <Map<String, dynamic>>[];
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
            case '/routes':
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              requests.add(body);
              return jsonResponse({
                ...routeExample,
                'criteria': body['criteria'],
              });
            case '/stations/207/facilities':
              return jsonResponse(_nearbyFacilities);
            case '/explain':
              return jsonResponse({'explanation': '테스트 안내'});
            default:
              throw StateError('Unexpected request: ${request.url}');
          }
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: MeetingResultScreen(
            departures: const ['신도림', '서울역'],
            criteria: criteria,
            criteriaLabel: label,
            client: api,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final directions = find.widgetWithText(FilledButton, '길찾기');
      await tester.ensureVisible(directions);
      await tester.tap(directions);
      await tester.pumpAndSettle();

      final screen = tester.widget<RouteResultScreen>(
        find.byType(RouteResultScreen),
      );
      expect(screen.criteria, routeCriteria);
      expect(requests.single['criteria'], routeCriteria);
      expect(requests.single['start_station_id'], '101');
      expect(requests.single['end_station_id'], '207');
    });
  }

  testWidgets('작은 화면에서도 공유 문구를 미리 보고 복사할 수 있다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final clipboard = tester.binding.defaultBinaryMessenger;
    var allowCopy = false;
    String? copiedText;
    clipboard.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        if (!allowCopy) throw PlatformException(code: 'clipboard-denied');
        copiedText = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(() {
      clipboard.setMockMethodCallHandler(SystemChannels.platform, null);
    });

    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient((request) async {
        return switch (request.url.path) {
          '/stations' => jsonResponse(
            request.url.queryParameters['lang'] == 'ko'
                ? stationsKo
                : stationsEn,
          ),
          '/meeting-station' => jsonResponse(_meetingResult),
          '/stations/207/facilities' => jsonResponse(_nearbyFacilities),
          '/explain' => jsonResponse({'explanation': '테스트 안내'}),
          _ => throw StateError('Unexpected request: ${request.url}'),
        };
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
    await tester.pumpAndSettle();

    final share = find.text('공유하기');
    await tester.ensureVisible(share);
    await tester.tap(share);
    await tester.pumpAndSettle();
    final preview = tester.widget<SelectableText>(find.byType(SelectableText));
    // 모임 상황은 한 줄로 넣고, 가게 이름은 넣지 않는다
    const expected =
        'SubFit · 추천 만남역 · 교대\n'
        '선택한 기준: 공평성 · 참여 인원: 2명\n'
        '모임 상황: 기본\n\n'
        '나 · 신도림 · 20분 · 환승 1회\n'
        '친구 1 · 서울역 · 30분 · 환승 2회';
    expect(preview.data, expected);

    final copy = find.widgetWithText(FilledButton, '복사');
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(find.text('복사하지 못했어요. 문구를 직접 선택해 복사해 주세요.'), findsOneWidget);
    expect(copiedText, isNull);

    allowCopy = true;
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(copiedText, expected);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('모임역 결과를 복사했어요.'), findsOneWidget);
  });

  testWidgets('모임역 결과를 저장하고 일반 경로와 함께 표시한 뒤 저장한 화면을 연다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final storage = _MemoryPreferences();
    storage.values['favorite_routes_v1'] = [
      '{"departure":"서울역","arrival":"신도림","departureId":"104","arrivalId":"101"}',
    ];
    await FavoriteRoutes.initialize(storage: storage);
    await FavoriteMeetings.initialize(storage: storage);

    final paths = <String>[];
    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient((request) async {
        paths.add(request.url.path);
        return switch (request.url.path) {
          '/stations' => jsonResponse(
            request.url.queryParameters['lang'] == 'ko'
                ? stationsKo
                : stationsEn,
          ),
          '/meeting-station' => jsonResponse(_meetingResult),
          '/stations/207/facilities' => jsonResponse(_nearbyFacilities),
          '/explain' => jsonResponse({'explanation': '저장할 AI 추천 이유'}),
          _ => throw StateError('Unexpected request: ${request.url}'),
        };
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
    await tester.pumpAndSettle();
    expect(find.text('저장할 AI 추천 이유'), findsOneWidget);
    await tester.tap(find.byTooltip('즐겨찾기 선택'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('즐겨찾기 해제'), findsOneWidget);

    // 메모리를 비우고 저장소에서 다시 불러오는 앱 재시작 흐름입니다.
    FavoriteMeetings.items.value = const [];
    expect(await FavoriteMeetings.initialize(), isTrue);
    final saved = FavoriteMeetings.items.value.single;
    expect(saved.lines, [2, 3]);
    expect(saved.result.participants.last.travelSec, 1800);
    expect(saved.explanation, '저장할 AI 추천 이유');
    expect(saved.situation, 'default'); // 주변 시설은 저장하지 않고 상황만 저장한다

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('favorites'),
        home: FavoritesScreen(client: api),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('서울역 → 신도림'), findsOneWidget);
    expect(find.text('경로 결과 보기'), findsOneWidget);
    expect(find.text('신도림 → 교대'), findsOneWidget);
    expect(find.text('모임역'), findsOneWidget);
    expect(find.text('공평성 · 2명'), findsOneWidget);

    final beforeOpening = paths.toList();
    await tester.tap(find.text('신도림 → 교대'));
    await tester.pumpAndSettle();
    expect(find.text('교대'), findsOneWidget);
    expect(find.text('친구 1 · 서울역'), findsOneWidget);
    expect(find.text('저장할 AI 추천 이유'), findsOneWidget);
    expect(find.text('테스트 카페'), findsOneWidget);
    // 저장한 결과는 다시 계산하지 않고, 주변 시설만 저장한 상황으로 새로 부른다
    expect(paths.sublist(beforeOpening.length), ['/stations/207/facilities']);

    await tester.tap(find.byTooltip('즐겨찾기 해제'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('뒤로가기'));
    await tester.pumpAndSettle();
    expect(find.text('신도림 → 교대'), findsNothing);
    expect(find.text('서울역 → 신도림'), findsOneWidget);
    await FavoriteMeetings.initialize();
    expect(FavoriteMeetings.items.value, isEmpty);
  });
}
