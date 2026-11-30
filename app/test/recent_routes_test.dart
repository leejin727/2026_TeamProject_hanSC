import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:subway_app/api/api_client.dart';
import 'package:subway_app/data/favorite_routes.dart';
import 'package:subway_app/data/recent_routes.dart';

import 'api_client_test.dart' show jsonResponse, stationsEn, stationsKo;

class _MemoryStorage implements SharedPreferencesAsync {
  final values = <String, List<String>>{};
  final failures = <String, bool>{};

  @override
  Future<List<String>?> getStringList(String key) async {
    if (failures['read'] == true) throw StateError('read failed');
    return values[key]?.toList();
  }

  @override
  Future<void> setStringList(String key, List<String> value) async {
    if (failures['write'] == true) throw StateError('write failed');
    values[key] = value.toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _MemoryStorage storage;

  setUp(() async {
    storage = _MemoryStorage();
    await RecentRoutes.initialize(storage: storage);
  });

  test('처음에는 테스트 기록 10개를 표시한다', () {
    expect(RecentRoutes.items.value, hasLength(10));
    expect(RecentRoutes.items.value.first.departure, '합정역');
    expect(RecentRoutes.items.value.last.departure, '합정역');
  });

  test('새 검색을 저장하고 다시 불러와도 최신순과 10개 제한을 유지한다', () async {
    expect(await RecentRoutes.add(' 서울역 ', ' 강남 '), isTrue);
    RecentRoutes.items.value = const [];
    expect(await RecentRoutes.initialize(), isTrue);
    expect(RecentRoutes.items.value, hasLength(10));
    expect(RecentRoutes.items.value.first.departure, '서울역');
    expect(RecentRoutes.items.value.first.arrival, '강남');
    expect(RecentRoutes.items.value.last.departure, '종로3가역');
  });

  test('같은 검색은 중복 없이 맨 앞으로 옮긴다', () async {
    await RecentRoutes.add('강남역', '성수역');
    await RecentRoutes.initialize();
    expect(RecentRoutes.items.value.first.departure, '강남역');
    expect(
      RecentRoutes.items.value.where((r) => r.departure == '강남역'),
      hasLength(1),
    );
    expect(RecentRoutes.items.value, hasLength(10));
  });

  test('개별 삭제한 테스트 기록은 다시 실행해도 돌아오지 않는다', () async {
    expect(await RecentRoutes.remove('합정역', '잠실역'), isTrue);
    await RecentRoutes.initialize();
    expect(RecentRoutes.items.value, hasLength(9));
    expect(RecentRoutes.items.value.first.departure, '서울역');
  });

  test('전체 삭제 후에도 빈 목록을 유지하며 즐겨찾기는 보존한다', () async {
    storage.values['favorite_routes_v1'] = [
      '{"departure":"서울역","arrival":"잠실","departureId":"104","arrivalId":"202"}',
    ];
    await FavoriteRoutes.initialize(storage: storage);
    expect(await RecentRoutes.clear(), isTrue);
    await RecentRoutes.initialize();
    await FavoriteRoutes.initialize();
    expect(RecentRoutes.items.value, isEmpty);
    expect(FavoriteRoutes.contains('서울역', '잠실'), isTrue);
  });

  test('빠르게 검색하고 삭제해도 호출 순서대로 저장한다', () async {
    await Future.wait([
      RecentRoutes.add('서울역', '강남'),
      RecentRoutes.clear(),
      RecentRoutes.add('강남', '성수'),
    ]);
    await RecentRoutes.initialize();
    expect(RecentRoutes.items.value, hasLength(1));
    expect(RecentRoutes.items.value.single.departure, '강남');
  });

  test('저장 실패 시 기존 목록을 보존하고 재시도할 수 있다', () async {
    storage.failures['write'] = true;
    expect(await RecentRoutes.clear(), isFalse);
    expect(RecentRoutes.items.value, hasLength(10));
    storage.failures['write'] = false;
    expect(await RecentRoutes.clear(), isTrue);
    await RecentRoutes.initialize();
    expect(RecentRoutes.items.value, isEmpty);
  });

  test('읽기 실패 시 기존 저장 내용을 덮어쓰지 않는다', () async {
    await RecentRoutes.clear();
    await RecentRoutes.add('서울역', '강남');
    storage.failures['read'] = true;
    expect(await RecentRoutes.initialize(), isFalse);
    expect(await RecentRoutes.clear(), isFalse);
    storage.failures['read'] = false;
    await RecentRoutes.initialize();
    expect(RecentRoutes.items.value, hasLength(1));
    expect(RecentRoutes.items.value.single.arrival, '강남');
  });

  test('빈 역이나 동일한 출발·도착은 저장하지 않는다', () async {
    expect(await RecentRoutes.add('', '강남'), isFalse);
    expect(await RecentRoutes.add('강남', '강남'), isFalse);
    expect(storage.values, isEmpty);
  });

  test('역 표기가 바뀌어도 같은 방향은 최신 기록 하나만 남긴다', () async {
    await RecentRoutes.clear();
    await RecentRoutes.add('신도림', '교대', departureId: '101', arrivalId: '207');
    await RecentRoutes.add('교대', '신도림', departureId: '207', arrivalId: '101');
    await RecentRoutes.add(
      'Sindorim',
      '207',
      departureId: '101',
      arrivalId: '207',
    );
    expect(
      await RecentRoutes.add(
        '신도림',
        'Sindorim',
        departureId: '101',
        arrivalId: '101',
      ),
      isFalse,
    );
    await RecentRoutes.initialize();
    expect(RecentRoutes.items.value.map((route) => route.departure), [
      'Sindorim',
      '교대',
    ]);
  });

  test('이전 기록의 중복을 정리하고 같은 역을 한국어와 영어로 표시한다', () async {
    storage.values['recent_routes_v1'] = [
      jsonEncode({'departure': '신도림역', 'arrival': '교대'}),
      jsonEncode({'departure': 'Sindorim', 'arrival': '207'}),
      jsonEncode({'departure': '서울역', 'arrival': 'Seoul Station'}),
      jsonEncode({'departure': '이전 역 이름', 'arrival': '교대'}),
    ];
    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient(
        (request) async => jsonResponse(
          request.url.queryParameters['lang'] == 'ko' ? stationsKo : stationsEn,
        ),
      ),
    );
    try {
      await RecentRoutes.initialize(api: api);
      expect(await RecentRoutes.refreshStationNames(), isTrue);
      await RecentRoutes.initialize();
      final routes = RecentRoutes.items.value;
      expect(routes, hasLength(2));
      final recent = routes.first;
      expect(recent.departure, '신도림역');
      expect(recent.departureId, '101');
      expect(recent.arrivalId, '207');
      expect(
        RecentRoutes.displayStationName(
          recent.departure,
          recent.departureId,
          'en',
        ),
        'Sindorim',
      );
      expect(
        RecentRoutes.displayStationName(
          recent.departure,
          recent.departureId,
          'ko',
        ),
        '신도림',
      );
      expect(
        RecentRoutes.displayStationName(
          routes.last.departure,
          routes.last.departureId,
          'en',
        ),
        '이전 역 이름',
      );
      expect(
        await RecentRoutes.remove(
          'Sindorim',
          '교대',
          departureId: '101',
          arrivalId: '207',
        ),
        isTrue,
      );
      expect(RecentRoutes.items.value.single.departure, '이전 역 이름');
    } finally {
      await RecentRoutes.initialize(api: apiClient);
    }
  });

  test('최근 검색 예시의 역은 모두 station_names.csv에 있다', () {
    // flutter test는 app 폴더에서 돈다
    final names = File('../data/extra/station_names.csv')
        .readAsLinesSync()
        .skip(1)
        .map((line) => line.split(',')[1])
        .toSet();
    expect(names, hasLength(111));

    for (final route in RecentRoutes.items.value) {
      for (final station in [route.departure, route.arrival]) {
        final name = names.contains(station)
            ? station
            : station.replaceFirst(RegExp(r'역$'), '');
        expect(names, contains(name), reason: station);
      }
    }
  });
}
