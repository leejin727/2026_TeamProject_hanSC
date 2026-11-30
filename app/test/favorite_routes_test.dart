import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:subway_app/api/api_client.dart';
import 'package:subway_app/data/favorite_routes.dart';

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
  late bool offline;
  Future<void>? stationResponseGate;

  void seedLegacyRoutes() {
    storage.values['favorite_routes_v1'] = [
      jsonEncode({'departure': '서울역', 'arrival': '잠실'}),
      jsonEncode({'departure': 'Seoul Station', 'arrival': 'Jamsil'}),
      jsonEncode({'departure': '잠실', 'arrival': '서울역'}),
      jsonEncode({'departure': '이름을 확인할 수 없는 역', 'arrival': '잠실'}),
    ];
  }

  setUp(() async {
    offline = false;
    stationResponseGate = null;
    storage = _MemoryStorage();
    await FavoriteRoutes.initialize(
      storage: storage,
      api: ApiClient(
        baseUrl: 'http://test',
        client: MockClient((request) async {
          await stationResponseGate;
          if (offline) throw http.ClientException('offline');
          final korean = request.url.queryParameters['lang'] == 'ko';
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'stations': [
                  {
                    'id': '1',
                    'name': korean ? '서울역' : 'Seoul Station',
                    'lines': [1],
                  },
                  {
                    'id': '2',
                    'name': korean ? '잠실' : 'Jamsil',
                    'lines': [1],
                  },
                  {
                    'id': '3',
                    'name': korean ? '강남' : 'Gangnam',
                    'lines': [1],
                  },
                  {
                    'id': '4',
                    'name': korean ? '성수' : 'Seongsu',
                    'lines': [1],
                  },
                ],
              }),
            ),
            200,
          );
        }),
      ),
    );
  });

  test('등록과 해제 결과를 저장하고 다시 불러온다', () async {
    expect(await FavoriteRoutes.toggle('서울역', '잠실'), isTrue);
    FavoriteRoutes.items.value = const [];
    expect(await FavoriteRoutes.initialize(), isTrue);
    expect(FavoriteRoutes.contains('서울역', '잠실'), isTrue);

    expect(await FavoriteRoutes.toggle('서울역', '잠실'), isTrue);
    await FavoriteRoutes.initialize();
    expect(FavoriteRoutes.items.value, isEmpty);
  });

  test('여러 경로를 빠르게 등록해도 저장이 누락되지 않는다', () async {
    await Future.wait([
      FavoriteRoutes.toggle('서울역', '잠실'),
      FavoriteRoutes.toggle('강남', '성수'),
    ]);
    await FavoriteRoutes.initialize();
    expect(FavoriteRoutes.items.value, hasLength(2));
  });

  test('저장 실패 시 기존 즐겨찾기를 유지하고 다시 시도할 수 있다', () async {
    await FavoriteRoutes.toggle('서울역', '잠실');
    storage.failures['write'] = true;
    expect(await FavoriteRoutes.toggle('서울역', '잠실'), isFalse);
    expect(FavoriteRoutes.contains('서울역', '잠실'), isTrue);
    storage.failures['write'] = false;
    expect(await FavoriteRoutes.toggle('서울역', '잠실'), isTrue);
    expect(FavoriteRoutes.items.value, isEmpty);
  });

  test('불러오기 실패 시 기존 저장 내용을 덮어쓰지 않는다', () async {
    await FavoriteRoutes.toggle('서울역', '잠실');
    storage.failures['read'] = true;
    expect(await FavoriteRoutes.initialize(), isFalse);
    expect(await FavoriteRoutes.toggle('강남', '성수'), isFalse);
    storage.failures['read'] = false;
    await FavoriteRoutes.initialize();
    expect(FavoriteRoutes.items.value, hasLength(1));
    expect(FavoriteRoutes.contains('서울역', '잠실'), isTrue);
  });

  test('저장소가 비워지면 즐겨찾기도 초기화된다', () async {
    await FavoriteRoutes.toggle('서울역', '잠실');
    storage.values.clear();
    await FavoriteRoutes.initialize();
    expect(FavoriteRoutes.items.value, isEmpty);
  });

  test('같은 역 ID는 한글·영문·번호에서 같은 별로 표시되고 해제된다', () async {
    await FavoriteRoutes.toggle('서울역', '잠실');
    expect(FavoriteRoutes.contains(' seoul station ', 'JAMSIL'), isTrue);
    expect(FavoriteRoutes.contains('1', '2'), isTrue);
    expect(FavoriteRoutes.contains('Jamsil', 'Seoul Station'), isFalse);
    expect(FavoriteRoutes.items.value, hasLength(1));
    expect(await FavoriteRoutes.toggle('1', 'Jamsil'), isTrue);
    expect(await FavoriteRoutes.toggle('없는 역', '잠실'), isFalse);
    await FavoriteRoutes.initialize();
    expect(FavoriteRoutes.items.value, isEmpty);
  });

  test('서버 접속 후 기존 중복만 정리하고 반대 방향과 미확인 경로를 보존한다', () async {
    seedLegacyRoutes();
    await FavoriteRoutes.initialize();
    offline = true;
    final original = storage.values['favorite_routes_v1']!.toList();
    expect(await FavoriteRoutes.reconcile(), isFalse);
    expect(storage.values['favorite_routes_v1'], original);
    expect(FavoriteRoutes.items.value, hasLength(4));

    offline = false;
    expect(await FavoriteRoutes.reconcile(), isTrue);
    await FavoriteRoutes.initialize();
    final routes = FavoriteRoutes.items.value;
    expect(routes, hasLength(3));
    expect(routes.map((r) => (r.departureId, r.arrivalId)), [
      ('1', '2'),
      ('2', '1'),
      (null, '2'),
    ]);
    expect(routes.first.departure, '서울역');
    expect(routes.last.departure, '이름을 확인할 수 없는 역');
  });

  test('역 목록 연결이 안 돼도 즐겨찾기 목록에서 기존 기록을 해제할 수 있다', () async {
    seedLegacyRoutes();
    await FavoriteRoutes.initialize();
    offline = true;
    expect(await FavoriteRoutes.reconcile(), isFalse);
    expect(
      await FavoriteRoutes.remove(FavoriteRoutes.items.value.last),
      isTrue,
    );
    await FavoriteRoutes.initialize();
    expect(FavoriteRoutes.items.value, hasLength(3));
  });

  test('역 목록 응답을 기다리는 중에도 별 버튼으로 기존 경로를 해제한다', () async {
    storage.values['favorite_routes_v1'] = [
      '{"departure":"서울역","arrival":"잠실","departureId":"1","arrivalId":"2"}',
      '{"departure":"잠실","arrival":"서울역","departureId":"2","arrivalId":"1"}',
    ];
    await FavoriteRoutes.initialize();
    final gate = Completer<void>();
    stationResponseGate = gate.future;
    offline = true;
    final reconciliation = FavoriteRoutes.reconcile();
    try {
      expect(FavoriteRoutes.contains('서울역', '잠실'), isTrue);
      expect(
        await FavoriteRoutes.toggle(
          '서울역',
          '잠실',
        ).timeout(const Duration(seconds: 2)),
        isTrue,
      );
      expect(FavoriteRoutes.contains('서울역', '잠실'), isFalse);
      expect(FavoriteRoutes.contains('2', '1'), isTrue);
    } finally {
      gate.complete();
      expect(await reconciliation, isFalse);
    }
    await FavoriteRoutes.initialize();
    expect(FavoriteRoutes.items.value.single.departure, '잠실');
  });
}
