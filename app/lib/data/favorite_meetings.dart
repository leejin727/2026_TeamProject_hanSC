import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';

String meetingCriteriaLabel(String criteria, {String? fallback}) =>
    switch (criteria) {
      'time' => '최단시간',
      'fairness' => '공평성',
      'transfers' => '최소환승',
      _ => fallback ?? criteria,
    };

class FavoriteMeeting {
  const FavoriteMeeting({
    required this.criteria,
    required this.result,
    required this.lines,
    this.explanation,
    this.facilities = const [],
  });

  factory FavoriteMeeting.fromJson(Map<String, dynamic> json) {
    return FavoriteMeeting(
      criteria: json['criteria'] as String,
      result: MeetingResult.fromJson(json['result'] as Map<String, dynamic>),
      lines: List<int>.unmodifiable(json['lines'] as List),
      explanation: json['explanation'] as String?,
      facilities: List<Facility>.unmodifiable([
        for (final entry in (json['facilities'] as List? ?? const []))
          Facility.fromJson(entry as Map<String, dynamic>),
      ]),
    );
  }

  final String criteria;
  final MeetingResult result;
  final List<int> lines;
  final String? explanation;
  final List<Facility> facilities;

  // 역 이름을 다른 언어로 표시해도 같은 추천 결과로 구분합니다.
  String get key => jsonEncode([
    criteria,
    result.station.id,
    for (final participant in result.participants) participant.start.id,
  ]);

  Map<String, Object?> toJson() {
    Map<String, String> stationJson(StationRef station) => {
      'id': station.id,
      'name': station.name,
    };

    return {
      'criteria': criteria,
      'lines': lines,
      'explanation': ?explanation,
      if (facilities.isNotEmpty)
        'facilities': [
          for (final facility in facilities)
            {
              'category': facility.category,
              'name': facility.name,
              'detail': facility.detail,
            },
        ],
      'result': {
        'station': stationJson(result.station),
        'participants': [
          for (final participant in result.participants)
            {
              'start': stationJson(participant.start),
              'travel_sec': participant.travelSec,
              'transfer_count': participant.transferCount,
            },
        ],
        'total_travel_sec': result.totalTravelSec,
        'max_travel_sec': result.maxTravelSec,
      },
    };
  }
}

class FavoriteMeetings {
  FavoriteMeetings._();

  static const _storageKey = 'favorite_meetings_v1';
  static final items = ValueNotifier<List<FavoriteMeeting>>(const []);
  static SharedPreferencesAsync? _storage;
  static bool _loaded = false;
  static Future<void> _pending = Future<void>.value();

  static Future<bool> initialize({SharedPreferencesAsync? storage}) async {
    try {
      _storage = storage ?? _storage ?? SharedPreferencesAsync();
      final saved = await _storage!.getStringList(_storageKey) ?? [];
      items.value = List<FavoriteMeeting>.unmodifiable([
        for (final entry in saved)
          FavoriteMeeting.fromJson(jsonDecode(entry) as Map<String, dynamic>),
      ]);
      _loaded = true;
      return true;
    } catch (_) {
      _loaded = false;
      return false;
    }
  }

  static bool contains(String key) =>
      items.value.any((meeting) => meeting.key == key);

  static Future<bool> setSaved(FavoriteMeeting meeting, bool saved) =>
      _queue(() async {
        final key = meeting.key;
        if (contains(key) == saved) return true;
        await _save([
          if (saved) meeting,
          ...items.value.where((entry) => entry.key != key),
        ]);
        return true;
      });

  /// 이미 저장한 모임역에, 나중에 도착한 AI 추천 이유와 주변 시설을 채워 넣는다.
  /// 별을 먼저 누르면 그 둘이 빈 채로 저장되기 때문이다 (AI 추천 이유는 5~11초 걸릴 때가 있다).
  /// 저장하지 않은 모임역이거나 이미 채워진 값은 건드리지 않는다.
  static Future<bool> fillMissing(
    String key, {
    String? explanation,
    List<Facility> facilities = const [],
  }) {
    if (!contains(key)) return Future.value(true);
    return _queue(() async {
      final index = items.value.indexWhere((entry) => entry.key == key);
      if (index < 0) return true;
      final old = items.value[index];
      final addExplanation = old.explanation == null && explanation != null;
      final addFacilities = old.facilities.isEmpty && facilities.isNotEmpty;
      if (!addExplanation && !addFacilities) return true;
      final updated = [...items.value];
      updated[index] = FavoriteMeeting(
        criteria: old.criteria,
        result: old.result,
        lines: old.lines,
        explanation: old.explanation ?? explanation,
        facilities: addFacilities ? facilities : old.facilities,
      );
      await _save(updated);
      return true;
    });
  }

  // 저장 요청이 겹쳐도 누른 순서대로 하나씩 처리한다.
  static Future<bool> _queue(Future<bool> Function() change) {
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

  static Future<void> _save(List<FavoriteMeeting> updated) async {
    await _storage!.setStringList(_storageKey, [
      for (final entry in updated) jsonEncode(entry.toJson()),
    ]);
    items.value = List<FavoriteMeeting>.unmodifiable(updated);
  }
}
