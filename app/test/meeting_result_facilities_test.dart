// 모임역 결과 화면의 주변 시설과 AI 시설 안내 테스트 (2026-12-02: 카카오 실제 장소, 모임 상황별 종류).
// 진짜 서버 대신 가짜 응답(MockClient)을 쓰므로 서버 없이 돌아간다.
// 가게 이름은 모두 지어낸 것이다 (실제 카카오 응답을 복사해 넣지 않는다).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:subway_app/api/api_client.dart';
import 'package:subway_app/links/open_link.dart';
import 'package:subway_app/screens/meeting_input_screen.dart';
import 'package:subway_app/screens/meeting_result_screen.dart';
import 'package:subway_app/widgets/language_selector.dart';

http.Response jsonResponse(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

const _names = {
  'ko': {'101': '신도림', '416': '노원', '805': '장지', '701': '먹골'},
  'en': {'101': 'Sindorim', '416': 'Nowon', '805': 'Jangji', '701': 'Meokgol'},
};

/// 새 서버의 응답 모양 (docs/api-spec.md 4-1장). family_event: 꽃집, 은행, (주차장 없음), 카페 순서.
/// 서버가 준 순서 그대로 보여야 한다 (앱이 다시 줄 세우지 않는다).
const _kakaoFacilities = [
  {
    'category': 'florist',
    'name': '가나 꽃집',
    'name_romanized': 'Gana Kkotjip',
    'name_katakana': 'カナ コッチプ',
    'distance_m': 150,
    'detail': '150 m',
    'place_url': 'https://place.map.kakao.com/f1',
  },
  {
    'category': 'bank',
    'name': '가상은행 먹골지점',
    'name_romanized': 'Gasangeunhaeng Meokgoljijeom',
    'name_katakana': 'カサンウンヘン モッコルジジョム',
    'distance_m': 330,
    'detail': '330 m',
    'place_url': 'https://place.map.kakao.com/b1',
  },
  {
    'category': 'cafe',
    'name': 'Test Coffee',
    'name_romanized': null, // 한글이 없는 이름
    'name_katakana': null,
    'distance_m': 20,
    'detail': '20 m',
    'place_url': 'https://place.map.kakao.com/c1',
  },
];

/// 배포 전 예전 서버의 응답 모양: AI 예시, detail 글자만 있고 distance_m·source가 없다.
const _oldFacilities = [
  {'category': 'cafe', 'name': '모의 카페', 'detail': '1번 출구 · 도보 1분'},
  {'category': 'restroom', 'name': '역사 내 화장실', 'detail': '대합실 지하 1층'},
];

/// 가짜 서버: 역 목록, 모임역, 추천 이유, 주변 시설, AI 시설 안내에 답한다.
class FakeServer {
  /// 주변 시설 요청의 쿼리 (lang, situation)를 부른 순서대로
  final facilityCalls = <Map<String, String>>[];

  /// AI 시설 안내 요청 본문을 부른 순서대로
  final guideCalls = <Map<String, dynamic>>[];

  /// 모임역 계산(POST /meeting-station)을 부른 횟수
  int meetingCalls = 0;

  /// 주변 시설 응답 (기본은 새 서버 모양)
  List<Map<String, Object?>> facilities = _kakaoFacilities;
  String? source = 'kakao';

  /// 이 횟수만큼 주변 시설 요청에 503으로 답한다
  int failFacilities = 0;

  /// 이 횟수만큼 AI 시설 안내 요청에 503으로 답한다
  int failGuide = 0;

  /// 있으면 이것이 끝날 때까지 응답을 붙잡아 둔다 (불러오는 중 화면을 보려고)
  Completer<void>? holdFacilities;
  Completer<void>? holdGuide;

  late final client = ApiClient(
    baseUrl: 'http://test',
    client: MockClient((request) async {
      final path = request.url.path;
      final query = request.url.queryParameters;
      if (path == '/stations') {
        return jsonResponse({
          'stations': [
            for (final e in _names[query['lang']]!.entries)
              {
                'id': e.key,
                'name': e.value,
                'lines': [1],
              },
          ],
        });
      }
      if (path == '/meeting-station') {
        meetingCalls++;
        final names = _names[jsonDecode(request.body)['lang']]!;
        Map<String, Object?> ref(String id) => {'id': id, 'name': names[id]};
        return jsonResponse({
          'criteria': 'fairness',
          'station': ref('701'),
          'participants': [
            {'start': ref('101'), 'travel_sec': 2820, 'transfer_count': 2},
            {'start': ref('416'), 'travel_sec': 2580, 'transfer_count': 0},
            {'start': ref('805'), 'travel_sec': 2820, 'transfer_count': 1},
          ],
          'total_travel_sec': 8220,
          'max_travel_sec': 2820,
        });
      }
      if (path == '/explain') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        if (body['type'] != 'facilities') {
          return jsonResponse({
            'explanation': '세 사람 모두 43~47분 걸립니다.',
            'cached': true,
          });
        }
        guideCalls.add(body);
        if (holdGuide != null) await holdGuide!.future;
        if (failGuide > 0) {
          failGuide--;
          return jsonResponse({
            'error': {'code': 'AI_UNAVAILABLE', 'message': '지금은 만들 수 없습니다'},
          }, 503);
        }
        return jsonResponse({
          'explanation': '시설 안내 (${body['lang']}): 가나 꽃집은 150 m 거리입니다.',
          'cached': false,
        });
      }
      if (path == '/stations/701/facilities') {
        facilityCalls.add(query);
        if (holdFacilities != null) await holdFacilities!.future;
        if (failFacilities > 0) {
          failFacilities--;
          return jsonResponse({
            'error': {
              'code': 'PLACES_UNAVAILABLE',
              'message': '지금은 주변 시설 정보를 불러올 수 없습니다',
            },
          }, 503);
        }
        return jsonResponse({
          'station': {'id': '701', 'name': '먹골'},
          'situation': query['situation'],
          'facilities': facilities,
          'source': ?source,
          'ai_generated': source == null,
          'cached': false,
        });
      }
      return jsonResponse({
        'error': {'code': 'NOT_FOUND', 'message': path},
      }, 404);
    }),
  );
}

MeetingResultScreen resultScreen(FakeServer server, {String? situation}) =>
    situation == null
    ? MeetingResultScreen(
        departures: const ['신도림', '노원', '장지'],
        criteria: 'fairness',
        criteriaLabel: '공평성',
        client: server.client,
      )
    : MeetingResultScreen(
        departures: const ['신도림', '노원', '장지'],
        criteria: 'fairness',
        criteriaLabel: '공평성',
        situation: situation,
        client: server.client,
      );

Future<FakeServer> openResult(
  WidgetTester tester, {
  FakeServer? server,
  String? situation = 'family_event',
}) async {
  final fake = server ?? FakeServer();
  await tester.pumpWidget(
    MaterialApp(home: resultScreen(fake, situation: situation)),
  );
  await tester.pumpAndSettle();
  return fake;
}

double top(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy;

void main() {
  setUp(() => LanguageSettings.selected.value = AppLanguage.korean);
  tearDown(() => LanguageSettings.selected.value = AppLanguage.korean);

  testWidgets('고른 상황의 시설을 서버가 준 순서로, 종류·거리·도보 시간과 함께 보여 준다', (tester) async {
    final server = await openResult(tester);

    expect(server.facilityCalls, [
      {'lang': 'ko', 'situation': 'family_event'},
    ]);
    expect(find.text('결혼식·돌잔치·가족행사'), findsOneWidget); // 제목 옆 상황 이름
    for (final text in [
      '꽃집',
      '가나 꽃집',
      '150 m · 도보 3분', // 150 ÷ 67 = 2.2 → 올림 3분
      '은행·ATM',
      '가상은행 먹골지점',
      '330 m · 도보 5분',
      '카페',
      'Test Coffee',
      '20 m · 도보 1분',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    // 한국어 화면에서는 로마자를 붙이지 않는다
    expect(find.textContaining('Gana Kkotjip'), findsNothing);
    // 서버가 준 순서 그대로: 꽃집 → 은행 → 카페
    expect(top(tester, '가나 꽃집') < top(tester, '가상은행 먹골지점'), isTrue);
    expect(top(tester, '가상은행 먹골지점') < top(tester, 'Test Coffee'), isTrue);
    expect(find.byIcon(Icons.local_florist_outlined), findsOneWidget);
    expect(find.byIcon(Icons.account_balance_outlined), findsOneWidget);
    expect(find.byIcon(Icons.local_cafe_outlined), findsOneWidget);
    // 카카오에서 온 목록이면 출처를 적는다
    expect(find.text('장소 정보: 카카오맵'), findsOneWidget);
    // AI 시설 안내: 목록 아래, 시설 목록은 보내지 않고 역·상황만 보낸다
    expect(find.text('AI 시설 안내'), findsOneWidget);
    expect(find.text('시설 안내 (ko): 가나 꽃집은 150 m 거리입니다.'), findsOneWidget);
    expect(server.guideCalls, [
      {
        'type': 'facilities',
        'request': {'station_id': '701', 'situation': 'family_event'},
        'lang': 'ko',
      },
    ]);
    expect(top(tester, '장소 정보: 카카오맵') < top(tester, 'AI 시설 안내'), isTrue);
  });

  testWidgets('상황을 고르지 않고 열면 기본 상황으로 부른다', (tester) async {
    final server = await openResult(tester, situation: null);
    expect(server.facilityCalls.single['situation'], 'default');
    expect(find.text('기본'), findsOneWidget);
    expect(server.guideCalls.single['request']['situation'], 'default');
  });

  testWidgets('한국어가 아닌 화면은 가게 이름에 로마자를 괄호로 붙이고, 언어를 바꿔도 시설은 다시 부르지 않는다', (
    tester,
  ) async {
    final server = await openResult(tester);

    LanguageSettings.selected.value = AppLanguage.english;
    await tester.pumpAndSettle();
    for (final text in [
      'Wedding · First birthday · Family event',
      'Florist',
      '가나 꽃집 (Gana Kkotjip)',
      '150 m · 3 min walk',
      'Bank · ATM',
      '가상은행 먹골지점 (Gasangeunhaeng Meokgoljijeom)',
      'Test Coffee', // 한글이 없는 이름은 그대로
      'Place data: Kakao Map',
      'AI guide to nearby places',
      '시설 안내 (en): 가나 꽃집은 150 m 거리입니다.',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('Test Coffee ()'), findsNothing);

    LanguageSettings.selected.value = AppLanguage.korean;
    await tester.pumpAndSettle();
    expect(find.text('가나 꽃집'), findsOneWidget);
    expect(find.textContaining('(Gana Kkotjip)'), findsNothing);

    expect(server.facilityCalls, hasLength(1)); // 가게 이름은 한국어라 다시 부르지 않는다
    // AI 시설 안내는 설명 언어가 바뀌면 다시 부른다 (ko → en → ko)
    expect(
      [for (final call in server.guideCalls) call['lang']],
      ['ko', 'en', 'ko'],
    );
  });

  testWidgets('일본어 화면에서는 로마자 대신 가타카나 읽는 법을 괄호로 붙인다', (tester) async {
    await openResult(tester);
    LanguageSettings.selected.value = AppLanguage.japanese;
    await tester.pumpAndSettle();
    expect(find.text('가나 꽃집 (カナ コッチプ)'), findsOneWidget);
    expect(find.text('가상은행 먹골지점 (カサンウンヘン モッコルジジョム)'), findsOneWidget);
    expect(find.text('Test Coffee'), findsOneWidget); // 한글이 없는 이름은 그대로
    expect(find.textContaining('Gana Kkotjip'), findsNothing);
    expect(find.text('花屋'), findsOneWidget); // 종류 이름은 일본어
  });

  testWidgets('예전 서버 모양(detail만)도 깨지지 않고, 출처와 AI 시설 안내는 보이지 않는다', (
    tester,
  ) async {
    final server = FakeServer()
      ..facilities = _oldFacilities
      ..source = null;
    await openResult(tester, server: server);

    expect(find.text('모의 카페'), findsOneWidget);
    expect(find.text('1번 출구 · 도보 1분'), findsOneWidget); // detail 그대로
    expect(find.text('역사 내 화장실'), findsOneWidget);
    expect(find.text('화장실'), findsOneWidget); // 예전 종류도 이름과 아이콘이 있다
    expect(find.byIcon(Icons.wc_outlined), findsOneWidget);
    expect(find.text('장소 정보: 카카오맵'), findsNothing);
    expect(find.text('AI 시설 안내'), findsNothing);
    expect(server.guideCalls, isEmpty); // 예전 서버는 AI 시설 안내를 모른다
    expect(find.byIcon(Icons.open_in_new), findsNothing); // 장소 주소가 없으니 누를 수 없다
  });

  testWidgets('시설 줄을 누르면 카카오맵 장소 페이지를 열고, 못 열면 안내한다', (tester) async {
    final opened = <Uri>[];
    var canOpen = true;
    final original = openExternalLink;
    openExternalLink = (uri) async {
      opened.add(uri);
      return canOpen;
    };
    addTearDown(() => openExternalLink = original);

    await openResult(tester);
    expect(find.byIcon(Icons.open_in_new), findsNWidgets(3)); // 줄마다 바깥 열기 표시
    final row = find.text('가나 꽃집');
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://place.map.kakao.com/f1')]);
    expect(find.text('카카오맵을 열 수 없습니다.'), findsNothing);

    canOpen = false;
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('카카오맵을 열 수 없습니다.'), findsOneWidget);
  });

  testWidgets('시설이 하나도 없으면 정보 없음 문구를 보여 주고 AI 시설 안내는 부르지 않는다', (tester) async {
    final server = FakeServer()..facilities = const [];
    await openResult(tester, server: server);
    expect(find.text('주변 시설 정보가 없습니다.'), findsOneWidget);
    expect(find.text('AI 시설 안내'), findsNothing);
    expect(server.guideCalls, isEmpty);
  });

  testWidgets('불러오지 못하면 짧은 안내와 다시 시도 버튼을 보여 준다', (tester) async {
    final server = await openResult(
      tester,
      server: FakeServer()..failFacilities = 1,
    );

    expect(find.text('주변 시설을 불러오지 못했습니다.'), findsOneWidget);
    expect(
      find.textContaining('주변 시설 정보를 불러올 수 없습니다'),
      findsNothing,
    ); // 서버 문장은 그대로 보이지 않는다
    expect(server.guideCalls, isEmpty);

    final retry = find.byKey(const Key('facilities-retry'));
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('가나 꽃집'), findsOneWidget);
    expect(server.facilityCalls, hasLength(2));
  });

  testWidgets('시설을 불러오는 동안은 불러오는 중이라고 보여 준다', (tester) async {
    final server = FakeServer()..holdFacilities = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(home: resultScreen(server, situation: 'family_event')),
    );
    // 돌고 있는 표시가 있어서 pumpAndSettle은 끝나지 않는다. 조금씩 시간을 보낸다
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('주변 인프라'), findsOneWidget); // 결과는 이미 보이고
    expect(find.text('주변 시설을 불러오는 중입니다…'), findsOneWidget); // 시설만 기다린다

    server.holdFacilities!.complete();
    await tester.pumpAndSettle();
    expect(find.text('주변 시설을 불러오는 중입니다…'), findsNothing);
    expect(find.text('가나 꽃집'), findsOneWidget);
  });

  testWidgets('AI 시설 안내는 목록을 먼저 보여 준 뒤 따로 기다리고, 실패하면 다시 시도할 수 있다', (
    tester,
  ) async {
    final server = FakeServer()
      ..holdGuide = Completer<void>()
      ..failGuide = 1;
    await tester.pumpWidget(
      MaterialApp(home: resultScreen(server, situation: 'family_event')),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.text('가나 꽃집'), findsOneWidget); // 목록은 먼저 보이고
    expect(find.text('시설 안내를 만드는 중입니다…'), findsOneWidget); // 안내만 기다린다

    server.holdGuide!.complete();
    await tester.pumpAndSettle();
    expect(
      find.text('지금은 AI 시설 안내를 만들 수 없습니다. 잠시 후 다시 시도해 주세요.'),
      findsOneWidget,
    );
    expect(find.text('가나 꽃집'), findsOneWidget); // 안내가 실패해도 목록은 그대로

    final retry = find.byKey(const Key('facility-guide-retry'));
    await tester.ensureVisible(retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('시설 안내 (ko): 가나 꽃집은 150 m 거리입니다.'), findsOneWidget);
    expect(server.guideCalls, hasLength(2));
    expect(server.facilityCalls, hasLength(1)); // 안내만 다시 부른다
  });

  testWidgets('결과 화면에서 모임 상황을 바꾸면 추천역은 그대로 두고 시설과 안내만 다시 부른다', (tester) async {
    final server = await openResult(tester);
    final meetingCalls = server.meetingCalls;

    final tag = find.byKey(const Key('facility-situation'));
    await tester.ensureVisible(tag);
    await tester.tap(tag);
    await tester.pumpAndSettle();
    expect(find.text('추천역은 그대로 두고 주변 시설만 바꿔요'), findsOneWidget);
    expect(find.byKey(const Key('choose-situation-errands')), findsOneWidget);

    final drinks = find.byKey(const Key('choose-situation-drinks'));
    await tester.ensureVisible(drinks);
    await tester.tap(drinks);
    await tester.pumpAndSettle();

    expect(find.text('추천역은 그대로 두고 주변 시설만 바꿔요'), findsNothing); // 목록이 닫힌다
    expect(find.text('회식·술자리·뒤풀이'), findsOneWidget); // 제목 옆 상황 이름이 바뀐다
    expect(find.text('결혼식·돌잔치·가족행사'), findsNothing);
    expect(
      [for (final call in server.facilityCalls) call['situation']],
      ['family_event', 'drinks'],
    );
    expect(
      [for (final call in server.guideCalls) call['request']['situation']],
      ['family_event', 'drinks'],
    );
    expect(server.meetingCalls, meetingCalls); // 추천역은 다시 계산하지 않는다
    expect(find.text('먹골'), findsWidgets);

    // 같은 상황을 다시 고르면 아무것도 다시 부르지 않는다
    await tester.ensureVisible(tag);
    await tester.tap(tag);
    await tester.pumpAndSettle();
    final same = find.byKey(const Key('choose-situation-drinks'));
    await tester.ensureVisible(same);
    await tester.tap(same);
    await tester.pumpAndSettle();
    expect(server.facilityCalls, hasLength(2));
  });

  // 입력 화면 → 결과 화면. 고른 상황(없으면 기본)이 결과 화면과 시설 요청에 실려야 한다.
  for (final (choose, expected) in [(null, 'default'), ('date', 'date')]) {
    testWidgets('입력 화면에서 고른 모임 상황(${choose ?? '고르지 않음'})이 시설 요청에 실린다', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 1400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final server = FakeServer();
      await tester.pumpWidget(
        MaterialApp(home: MeetingInputScreen(client: server.client)),
      );
      await tester.pumpAndSettle();

      // 모임 상황 8개가 모두 보인다
      for (final label in [
        '기본',
        '결혼식·돌잔치·가족행사',
        '생일·집들이·축하 모임',
        '회식·술자리·뒤풀이',
        '스터디·팀플·회의',
        '데이트·소개팅·기념일',
        '관광·쇼핑·여행',
        '병원·관공서·은행 업무',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), '신도림');
      await tester.enterText(fields.at(1), '노원');
      FocusManager.instance.primaryFocus?.unfocus(); // 자동완성 목록을 닫는다
      await tester.pumpAndSettle();

      if (choose != null) {
        final button = find.byKey(Key('situation-$choose'));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      final search = find.text('추천역 찾기');
      await tester.ensureVisible(search);
      await tester.tap(search);
      await tester.pumpAndSettle();

      final screen = tester.widget<MeetingResultScreen>(
        find.byType(MeetingResultScreen),
      );
      expect(screen.situation, expected);
      expect(server.facilityCalls.single['situation'], expected);
      expect(server.guideCalls.single['request']['situation'], expected);
    });
  }
}
