import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:subway_app/api/api_client.dart';
import 'package:subway_app/data/recent_routes.dart';
import 'package:subway_app/screens/route_result_screen.dart';

import 'api_client_test.dart'
    show jsonResponse, routeExample, stationsEn, stationsKo;

class _RecentStorage implements SharedPreferencesAsync {
  final writes = <List<String>>[];
  final failures = <String>{};

  @override
  Future<List<String>?> getStringList(String key) async => null;

  @override
  Future<void> setStringList(String key, List<String> value) async {
    if (failures.contains(key)) throw StateError('write failed');
    writes.add(value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('경로 요청이 성공했을 때만 한 번 최근 검색을 저장한다', (tester) async {
    final storage = _RecentStorage();
    await RecentRoutes.initialize(storage: storage);
    var routeRequests = 0;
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
          case '/routes':
            routeRequests++;
            if (routeRequests == 1) {
              return jsonResponse({
                'error': {'code': 'NO_ROUTE', 'message': 'no route'},
              }, 404);
            }
            return jsonResponse(routeExample);
          case '/explain':
            return jsonResponse({'explanation': '테스트 경로 안내'});
          default:
            throw StateError('Unexpected request: ${request.url}');
        }
      }),
    );

    Future<void> openRoute(String departure, {required bool record}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: RouteResultScreen(
            key: ValueKey(departure),
            departure: departure,
            arrival: '교대',
            recordRecentSearch: record,
            client: api,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await openRoute('없는 역', record: true);
    expect(routeRequests, 0);
    expect(storage.writes, isEmpty);

    await openRoute('신도림', record: true);
    expect(find.text('두 역을 잇는 경로가 없습니다.'), findsOneWidget);
    expect(storage.writes, isEmpty);

    storage.failures.add('recent_routes_v1');
    await tester.tap(find.text('다시 시도'));
    await tester.pumpAndSettle();
    expect(routeRequests, 2);
    expect(storage.writes, isEmpty);
    expect(find.text('최근 검색을 저장하지 못했습니다. 다시 시도해 주세요.'), findsOneWidget);

    storage.failures.clear();
    await tester.tap(find.byType(SnackBarAction));
    await tester.pumpAndSettle();
    expect(routeRequests, 2);
    expect(storage.writes, hasLength(1));
    expect(jsonDecode(storage.writes.single.first), {
      'departure': '신도림',
      'arrival': '교대',
      'departureId': '101',
      'arrivalId': '207',
    });
    expect(RecentRoutes.items.value.first.departure, '신도림');

    await tester.tap(find.text('최소환승'));
    await tester.pumpAndSettle();
    expect(routeRequests, 3);
    expect(storage.writes, hasLength(1));

    await openRoute('서울역', record: false);
    expect(routeRequests, 4);
    expect(storage.writes, hasLength(1));
  });
}
