import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';

class RecentRoute {
  const RecentRoute({
    required this.departure,
    required this.arrival,
    this.departureId,
    this.arrivalId,
  });

  final String departure;
  final String arrival;
  final String? departureId;
  final String? arrivalId;
}

class RecentRoutes {
  RecentRoutes._();

  // 프로젝트 역 데이터에 등록된 이름만 사용한 테스트 기록입니다.
  // 위쪽일수록 최근 검색한 것으로 가정합니다.
  // 홈에는 앞의 5개, 전체보기에는 최대 10개가 표시됩니다.
  static const _testRoutes = [
    RecentRoute(departure: '합정역', arrival: '잠실역'),
    RecentRoute(departure: '서울역', arrival: '을지로3가역'),
    RecentRoute(departure: '강남역', arrival: '성수역'),
    RecentRoute(departure: '사당역', arrival: '서울역'),
    RecentRoute(departure: '건대입구역', arrival: '왕십리역'),
    RecentRoute(departure: '신도림역', arrival: '여의도역'),
    RecentRoute(departure: '사당역', arrival: '고속터미널역'),
    RecentRoute(departure: '노원역', arrival: '동대문역'),
    RecentRoute(departure: '종로3가역', arrival: '을지로3가역'),
    RecentRoute(departure: '합정역', arrival: '이대역'),
  ];

  static final ValueNotifier<List<RecentRoute>> items =
      ValueNotifier<List<RecentRoute>>(_testRoutes);

  static const _storageKey = 'recent_routes_v1';
  static SharedPreferencesAsync? _storage;
  static ApiClient _api = apiClient;
  static bool _loaded = false;
  static Future<void> _pending = Future<void>.value();

  static Future<bool> initialize({
    SharedPreferencesAsync? storage,
    ApiClient? api,
  }) async {
    if (api != null) _api = api;
    try {
      _storage = storage ?? _storage ?? SharedPreferencesAsync();
      final saved = await _storage!.getStringList(_storageKey);
      // 저장된 값이 없을 때만 테스트 기록을 사용합니다.
      // 전체 삭제로 저장된 빈 목록은 그대로 유지합니다.
      final routes = saved == null
          ? _testRoutes
          : saved.map((entry) {
              final json = jsonDecode(entry) as Map<String, dynamic>;
              return RecentRoute(
                departure: json['departure'] as String,
                arrival: json['arrival'] as String,
                departureId: json['departureId'] as String?,
                arrivalId: json['arrivalId'] as String?,
              );
            }).toList();
      items.value = List<RecentRoute>.unmodifiable(routes.take(10));
      _loaded = true;
      return true;
    } catch (_) {
      // 읽지 못한 저장 내용을 기본 기록으로 덮어쓰지 않습니다.
      _loaded = false;
      return false;
    }
  }

  static Future<bool> _update(
    List<RecentRoute> Function(List<RecentRoute>) change,
  ) {
    // 검색과 삭제가 연달아 실행돼도 요청 순서대로 저장합니다.
    final result = _pending.then((_) async {
      if (!_loaded && !await initialize()) return false;
      try {
        final updated = change(items.value);
        if (!listEquals(items.value, updated)) {
          await _storage!.setStringList(_storageKey, [
            for (final route in updated)
              jsonEncode({
                'departure': route.departure,
                'arrival': route.arrival,
                'departureId': ?route.departureId,
                'arrivalId': ?route.arrivalId,
              }),
          ]);
        }
        items.value = List<RecentRoute>.unmodifiable(updated);
        return true;
      } catch (_) {
        return false;
      }
    });
    _pending = result.then<void>((_) {});
    return result;
  }

  static String displayStationName(String name, String? id, String lang) {
    final stationId = id ?? _api.cachedStationId(name);
    if (stationId == null) return name;
    return _api.cachedStationName(stationId, lang) ?? name;
  }

  static Future<bool> refreshStationNames() async {
    if (items.value.isEmpty) return true;
    try {
      await _api.loadStationLookup();
    } catch (_) {
      return false;
    }
    return _update(_distinctRoutes);
  }

  static RecentRoute _withStationIds(RecentRoute route) {
    final from = route.departureId ?? _api.cachedStationId(route.departure);
    final to = route.arrivalId ?? _api.cachedStationId(route.arrival);
    if (from == route.departureId && to == route.arrivalId) return route;
    return RecentRoute(
      departure: route.departure,
      arrival: route.arrival,
      departureId: from,
      arrivalId: to,
    );
  }

  static List<RecentRoute> _distinctRoutes(List<RecentRoute> routes) {
    final seenIds = <(String, String)>{};
    final seenNames = <(String, String)>{};
    final distinct = <RecentRoute>[];
    for (final entry in routes) {
      final route = _withStationIds(entry);
      final from = route.departureId;
      final to = route.arrivalId;
      final names = (route.departure, route.arrival);
      if (from != null && to != null) {
        if (from == to || !seenIds.add((from, to))) continue;
      } else if (seenNames.contains(names)) {
        continue;
      }
      seenNames.add(names);
      distinct.add(route);
    }
    return distinct.take(10).toList();
  }

  static Future<bool> add(
    String departure,
    String arrival, {
    String? departureId,
    String? arrivalId,
  }) {
    final from = departure.trim();
    final to = arrival.trim();

    if (from.isEmpty ||
        to.isEmpty ||
        from == to ||
        (departureId != null && departureId == arrivalId)) {
      return Future.value(false);
    }

    final latest = _withStationIds(
      RecentRoute(
        departure: from,
        arrival: to,
        departureId: departureId,
        arrivalId: arrivalId,
      ),
    );
    if (latest.departureId != null && latest.departureId == latest.arrivalId) {
      return Future.value(false);
    }

    // 같은 출발역·도착역 조합은 최신 기록 한 건만 남깁니다.
    return _update((routes) => _distinctRoutes([latest, ...routes]));
  }

  // 해당 검색 기록 하나만 삭제합니다.
  static Future<bool> remove(
    String departure,
    String arrival, {
    String? departureId,
    String? arrivalId,
  }) {
    final from = departure.trim();
    final to = arrival.trim();

    return _update(
      (routes) => List<RecentRoute>.unmodifiable(
        routes.where((route) {
          if (departureId != null &&
              arrivalId != null &&
              route.departureId != null &&
              route.arrivalId != null) {
            return route.departureId != departureId ||
                route.arrivalId != arrivalId;
          }
          return route.departure != from || route.arrival != to;
        }),
      ),
    );
  }

  // 즐겨찾기는 건드리지 않고 검색 기록만 삭제합니다.
  static Future<bool> clear() => _update((_) => const <RecentRoute>[]);
}
