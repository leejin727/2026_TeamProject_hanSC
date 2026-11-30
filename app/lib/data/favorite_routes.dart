import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';

class FavoriteRoute {
  const FavoriteRoute({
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

class FavoriteRoutes {
  FavoriteRoutes._();

  static final ValueNotifier<List<FavoriteRoute>> items =
      ValueNotifier<List<FavoriteRoute>>(const <FavoriteRoute>[]);

  static const _storageKey = 'favorite_routes_v1';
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
      final saved = await _storage!.getStringList(_storageKey) ?? [];
      final routes = <FavoriteRoute>[];
      for (final entry in saved) {
        final json = jsonDecode(entry) as Map<String, dynamic>;
        routes.add(
          FavoriteRoute(
            departure: json['departure'] as String,
            arrival: json['arrival'] as String,
            departureId: json['departureId'] as String?,
            arrivalId: json['arrivalId'] as String?,
          ),
        );
      }
      items.value = List<FavoriteRoute>.unmodifiable(routes);
      _loaded = true;
      return true;
    } catch (_) {
      // 읽기에 실패한 기존 기록을 빈 목록으로 덮어쓰지 않습니다.
      _loaded = false;
      return false;
    }
  }

  static bool contains(String departure, String arrival) {
    final candidate = _withStationIds(
      FavoriteRoute(departure: departure.trim(), arrival: arrival.trim()),
    );
    return items.value.any(
      (route) => _sameRoute(_withStationIds(route), candidate),
    );
  }

  static bool _sameRoute(FavoriteRoute a, FavoriteRoute b) {
    return _sameStation(
          a.departureId,
          b.departureId,
          a.departure,
          b.departure,
        ) &&
        _sameStation(a.arrivalId, b.arrivalId, a.arrival, b.arrival);
  }

  static bool _sameStation(String? aId, String? bId, String a, String b) =>
      aId != null && bId != null ? aId == bId : a == b || aId == b || bId == a;

  static FavoriteRoute _withStationIds(FavoriteRoute route) {
    final departureId =
        route.departureId ?? _api.cachedStationId(route.departure);
    final arrivalId = route.arrivalId ?? _api.cachedStationId(route.arrival);
    if (departureId == route.departureId && arrivalId == route.arrivalId) {
      return route;
    }
    return FavoriteRoute(
      departure: route.departure,
      arrival: route.arrival,
      departureId: departureId,
      arrivalId: arrivalId,
    );
  }

  static List<FavoriteRoute> _identifiedRoutes() {
    final seen = <(String, String)>{};
    final routes = <FavoriteRoute>[];
    for (final entry in items.value) {
      final route = _withStationIds(entry);
      final from = route.departureId;
      final to = route.arrivalId;
      if (from == null || to == null || seen.add((from, to))) {
        routes.add(route);
      }
    }
    return routes;
  }

  static Future<bool> _queue(Future<bool> Function() change) {
    // 이전 기록 정리와 별 버튼의 저장을 요청 순서대로 처리합니다.
    final result = _pending.then((_) async {
      try {
        if (!_loaded && !await initialize()) return false;
        return await change();
      } catch (_) {
        return false;
      }
    });
    _pending = result.then<void>((_) {});
    return result;
  }

  static Future<bool> reconcile() async {
    if (!_loaded && !await _queue(() async => true)) return false;
    if (items.value.isEmpty) return true;
    // 서버 응답을 기다리는 동안에도 이미 저장한 경로는 해제할 수 있습니다.
    try {
      await _api.loadStationLookup();
    } catch (_) {
      return false;
    }
    return _queue(() async {
      final updated = _identifiedRoutes();
      if (!listEquals(items.value, updated)) {
        await _save(updated);
      } else {
        // 역 목록을 불러온 뒤 다른 언어로 쓰인 경로의 별 표시도 갱신합니다.
        items.value = List<FavoriteRoute>.unmodifiable(updated);
      }
      return true;
    });
  }

  static Future<bool> toggle(String departure, String arrival) =>
      _queue(() async {
        final from = departure.trim();
        final to = arrival.trim();
        if (from.isEmpty || to.isEmpty) return false;
        // 이미 확인할 수 있는 기록을 해제할 때는 저장소에 바로 반영합니다.
        if (!contains(from, to)) {
          await _api.loadStationLookup();
        }
        final candidate = _withStationIds(
          FavoriteRoute(departure: from, arrival: to),
        );
        final updated = _identifiedRoutes();
        if (updated.any((route) => _sameRoute(route, candidate))) {
          updated.removeWhere((route) => _sameRoute(route, candidate));
        } else {
          if (candidate.departureId == null || candidate.arrivalId == null) {
            return false;
          }
          updated.add(candidate);
        }
        await _save(updated);
        return true;
      });

  static Future<bool> remove(FavoriteRoute route) => _queue(() async {
    final candidate = _withStationIds(route);
    final updated = _identifiedRoutes()
      ..removeWhere((entry) => _sameRoute(entry, candidate));
    await _save(updated);
    return true;
  });

  static Future<void> _save(List<FavoriteRoute> updated) async {
    await _storage!.setStringList(_storageKey, [
      for (final route in updated)
        jsonEncode({
          'departure': route.departure,
          'arrival': route.arrival,
          'departureId': ?route.departureId,
          'arrivalId': ?route.arrivalId,
        }),
    ]);
    items.value = List<FavoriteRoute>.unmodifiable(updated);
  }
}
