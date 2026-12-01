import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import 'meeting_situations.dart';

String meetingCriteriaLabel(String criteria, {String? fallback}) =>
    switch (criteria) {
      'time' => '최단시간',
      'fairness' => '공평성',
      'transfers' => '최소환승',
      _ => fallback ?? criteria,
    };

/// 저장한 모임역 추천. 주변 시설 목록은 저장하지 않는다: 카카오 장소 정보는 저장하지 않기로 했다
/// (2026-12-02). 대신 고른 모임 상황을 저장해 두고, 열 때 그 상황으로 시설을 새로 불러온다.
class FavoriteMeeting {
  const FavoriteMeeting({
    required this.criteria,
    required this.result,
    required this.lines,
    this.explanation,
    this.situation = defaultSituation,
  });

  factory FavoriteMeeting.fromJson(Map<String, dynamic> json) {
    final situation = json['situation'];
    return FavoriteMeeting(
      criteria: json['criteria'] as String,
      result: MeetingResult.fromJson(json['result'] as Map<String, dynamic>),
      lines: List<int>.unmodifiable(json['lines'] as List),
      explanation: json['explanation'] as String?,
      // 예전에 저장한 항목은 상황이 없다 → 기본 상황으로 연다.
      // 그때 함께 저장한 시설 목록('facilities')은 읽지 않고, 다음에 저장할 때 지워진다.
      situation: situation is String && meetingSituations.containsKey(situation)
          ? situation
          : defaultSituation,
    );
  }

  final String criteria;
  final MeetingResult result;
  final List<int> lines;
  final String? explanation;

  /// 모임 상황 (data/meeting_situations.dart). 추천역은 바꾸지 않고, 주변 시설 종류만 바꾼다
  final String situation;

  /// 같은 추천 결과(기준, 추천역, 출발역)를 가리키는 이름표. 모임 상황은 넣지 않는다.
  /// 역 이름을 다른 언어로 표시해도 같은 추천 결과로 구분합니다.
  String get meetingKey => jsonEncode([
    criteria,
    result.station.id,
    for (final participant in result.participants) participant.start.id,
  ]);

  /// 즐겨찾기 하나를 가리키는 이름표. 같은 추천 결과라도 모임 상황이 다르면 따로 저장한다.
  /// 기본 상황은 예전(상황이 없던 때)과 같은 이름표라서, 예전에 저장한 항목도 그대로 찾는다.
  String get key => situation == defaultSituation
      ? meetingKey
      : jsonEncode([
          criteria,
          result.station.id,
          for (final participant in result.participants) participant.start.id,
          situation,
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
      'situation': situation,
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

  /// 테스트에서만 쓴다: 저장 순서를 지키는 대기열(_pending)을 새로 만든다.
  /// testWidgets는 테스트마다 새 가짜 시간 영역을 쓰는데, 앞 테스트에서 만든 대기열에 이어 붙인
  /// 일은 끝난 영역에 들어가 영영 돌지 않는다 (한 파일에서 여러 테스트가 저장할 때 멈춤).
  @visibleForTesting
  static void resetQueueForTest() => _pending = Future<void>.value();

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

  /// 이미 저장한 모임역에, 나중에 도착한 AI 추천 이유를 채워 넣는다.
  /// 별을 먼저 누르면 빈 채로 저장되기 때문이다 (AI 추천 이유는 5~11초 걸릴 때가 있다).
  /// [meetingKey]는 [FavoriteMeeting.meetingKey]: 추천 이유는 모임 상황과 관계없으므로,
  /// 같은 추천 결과를 다른 상황으로 저장한 것에도 모두 채운다.
  /// 저장하지 않은 모임역이거나 이미 채워진 값은 건드리지 않는다.
  /// 주변 시설은 저장하지 않는다 (카카오 장소 정보는 저장하지 않기로 함, 2026-12-02).
  static Future<bool> fillMissing(String meetingKey, {String? explanation}) {
    bool needsFill(FavoriteMeeting entry) =>
        entry.meetingKey == meetingKey && entry.explanation == null;
    if (explanation == null || !items.value.any(needsFill)) {
      return Future.value(true);
    }
    return _queue(() async {
      if (!items.value.any(needsFill)) return true;
      await _save([
        for (final entry in items.value)
          needsFill(entry)
              ? FavoriteMeeting(
                  criteria: entry.criteria,
                  result: entry.result,
                  lines: entry.lines,
                  explanation: explanation,
                  situation: entry.situation,
                )
              : entry,
      ]);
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
