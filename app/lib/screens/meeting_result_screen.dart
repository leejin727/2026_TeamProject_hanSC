import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/api_client.dart';
import '../data/favorite_meetings.dart';
import '../data/meeting_situations.dart';
import '../data/subway_map_data.dart';
import '../links/open_link.dart';
import '../localization/app_strings.dart';
import '../widgets/language_selector.dart';
import 'favorites_screen.dart';
import 'route_result_screen.dart';
import 'subway_map_screen.dart';

const _navy = Color(0xFF152952);
const _textColor = Color(0xFF293F64);
const _muted = Color(0xFF8392AA);
const _lightBackground = Color(0xFFF0F5F8);
const _border = Color(0xFFD2DAE6);

Color _lineColor(int line) {
  try {
    return SubwayMapData.colorForLine(line);
  } on ArgumentError {
    return _muted;
  }
}

// 번역한 문장에 실제 이름, 시간, 인원 등을 넣습니다.
String _t(String key, [Map<String, Object> values = const {}]) {
  var text = AppStrings.text(key);

  for (final entry in values.entries) {
    text = text.replaceAll('{${entry.key}}', entry.value.toString());
  }

  return text;
}

String _personLabel(int index) {
  return index == 0 ? _t('나') : _t('친구 {number}', {'number': index});
}

String _participantTravelSummary(MeetingParticipant participant) {
  return _t('{minutes}분 · 환승 {count}회', {
    'minutes': minutesOf(participant.travelSec),
    'count': participant.transferCount,
  });
}

// 앱에서 역을 찾지 못한 경우 이름을 보관합니다.
// 표시할 때 번역하므로 언어가 바뀌어도 올바르게 표시됩니다.
class _UnknownMeetingStation implements Exception {
  const _UnknownMeetingStation(this.index, this.name);

  final int index;
  final String name;
}

class MeetingResultScreen extends StatefulWidget {
  const MeetingResultScreen({
    super.key,
    required this.departures,
    required this.criteria,
    required this.criteriaLabel,
    this.situation = defaultSituation,
    this.client,
  }) : savedMeeting = null;

  /// 저장한 모임역을 연다. 저장한 모임 상황으로 주변 시설을 새로 불러온다 (시설은 저장하지 않음).
  MeetingResultScreen.saved({
    super.key,
    required FavoriteMeeting meeting,
    this.client,
  }) : savedMeeting = meeting,
       criteria = meeting.criteria,
       criteriaLabel = meetingCriteriaLabel(meeting.criteria),
       situation = meeting.situation,
       departures = [
         for (final participant in meeting.result.participants)
           participant.start.name,
       ];

  final List<String> departures;
  final String criteria;
  final String criteriaLabel;

  /// 모임 상황 (data/meeting_situations.dart). 주변 시설 종류만 바꾸고 추천역은 바꾸지 않는다.
  final String situation;
  final FavoriteMeeting? savedMeeting;

  /// 서버 연결. 테스트에서 가짜 서버를 넣을 때만 준다 (없으면 앱 전체가 쓰는 apiClient).
  final ApiClient? client;

  @override
  State<MeetingResultScreen> createState() => _MeetingResultScreenState();
}

class _MeetingResultScreenState extends State<MeetingResultScreen> {
  late Future<List<String>> _startIds;
  late Future<(MeetingResult, List<int>)> _result;

  Future<String>? _explanation;
  String? _loadedExplanation;

  /// 지금 고른 모임 상황. 주변 시설과 AI 시설 안내를 이 상황으로 부른다.
  /// 결과 화면에서도 바꿀 수 있다 (추천역은 그대로, 시설 칸만 다시 부른다).
  late String _situation = widget.situation;

  /// 추천역 주변 시설 (카카오 실제 장소). 결과와 따로 불러오고, 역·상황이 바뀌면 다시 부른다.
  /// 가게 이름은 한국어라서 앱 언어가 바뀌어도 다시 부르지 않는다 (로마자 표시만 바뀐다).
  Future<NearbyFacilities>? _facilityList;
  String? _facilityKey;

  /// AI 시설 안내. 시설 목록이 보인 뒤에 따로 부르고, 역·상황·앱 언어가 바뀌면 다시 부른다.
  Future<String>? _facilityGuide;
  String? _facilityGuideKey;

  ApiClient get _client => widget.client ?? apiClient;

  String get _nameLang =>
      LanguageSettings.selected.value.code == 'ko' ? 'ko' : 'en';

  String get _explainLang => LanguageSettings.selected.value.code;

  String get _criteriaText =>
      _t(meetingCriteriaLabel(widget.criteria, fallback: widget.criteriaLabel));

  @override
  void initState() {
    super.initState();
    LanguageSettings.selected.addListener(_onLanguageChanged);
    _load();
  }

  @override
  void dispose() {
    LanguageSettings.selected.removeListener(_onLanguageChanged);
    super.dispose();
  }

  void _onLanguageChanged() {
    if (!mounted) return;

    setState(() {
      // 저장한 결과는 역 이름과 설명도 저장 당시 내용으로 보여 줍니다.
      if (widget.savedMeeting == null) _load();
    });
  }

  void _load() {
    final saved = widget.savedMeeting;
    if (saved != null) {
      _result = Future.value((saved.result, saved.lines));
      _loadedExplanation = saved.explanation;
      return;
    }

    final nameLang = _nameLang;
    _startIds = _findStartIds();
    _result = _findMeetingStation(_startIds, nameLang);
    _explanation = null;
    _loadedExplanation = null;
  }

  Future<List<String>> _findStartIds() async {
    final ids = <String>[];

    for (var i = 0; i < widget.departures.length; i++) {
      final name = widget.departures[i];
      final id = await _client.findStationId(name);

      if (id == null) {
        throw _UnknownMeetingStation(i, name);
      }

      ids.add(id);
    }

    return ids;
  }

  Future<(MeetingResult, List<int>)> _findMeetingStation(
    Future<List<String>> startIds,
    String nameLang,
  ) async {
    final ids = await startIds;

    final result = await _client.meeting(
      startIds: ids,
      criteria: widget.criteria,
      lang: nameLang,
    );

    final station = await _client.stationById(result.station.id, nameLang);

    return (result, station?.lines ?? const <int>[]);
  }

  Future<String> _explanationFuture() {
    final previous = _explanation;
    if (previous != null) return previous;

    final nameLang = _nameLang;
    final explainLang = _explainLang;

    late final Future<String> request;
    request = _startIds.then((ids) async {
      final text = await _client.explainMeeting(
        startIds: ids,
        criteria: widget.criteria,
        lang: nameLang,
        explainLang: explainLang,
      );
      if (identical(_explanation, request)) {
        _loadedExplanation = text;
        unawaited(_fillSavedFavorite());
      }
      return text;
    });
    return _explanation = request;
  }

  /// 별을 먼저 누른 뒤에 AI 추천 이유가 도착하면, 저장해 둔 즐겨찾기에도 채워 넣는다.
  /// 채워 넣지 않으면 즐겨찾기에서 열 때 "저장된 AI 추천 이유가 없어요"로 남는다.
  /// 주변 시설은 저장하지 않는다 (카카오 장소 정보는 저장하지 않기로 함, 2026-12-02).
  Future<void> _fillSavedFavorite() async {
    if (widget.savedMeeting != null) return;
    final request = _result;
    try {
      final data = await request;
      if (!identical(request, _result)) return; // 그 사이 결과를 다시 불러왔으면 건너뛴다
      await FavoriteMeetings.fillMissing(
        FavoriteMeeting(
          criteria: widget.criteria,
          result: data.$1,
          lines: data.$2,
        ).meetingKey,
        explanation: _loadedExplanation,
      );
    } catch (_) {
      // 추천 결과를 받지 못했으면 저장한 것도 없다.
    }
  }

  void _retry() {
    setState(_load);
  }

  void _retryExplanation() {
    setState(() {
      _explanation = null;
      _loadedExplanation = null;
    });
  }

  String _errorText(Object? error) {
    if (error is _UnknownMeetingStation) {
      return _t('{person}의 "{station}" 역을 찾을 수 없습니다.', {
        'person': _personLabel(error.index),
        'station': error.name,
      });
    }

    if (error is ApiException) {
      switch (error.code) {
        case 'NETWORK':
          return _t('서버에 연결할 수 없습니다.\n서버가 켜져 있는지 확인해 주세요.');
        case 'INVALID_PARTICIPANT_COUNT':
          return _t('참여 인원은 2~4명이어야 합니다.');
        case 'NO_MEETING_STATION':
          return _t('모두가 갈 수 있는 모임역이 없습니다.');
        case 'STATION_NOT_FOUND':
          return _t('입력한 역을 찾을 수 없습니다.');
        default:
          return _t('추천 결과를 불러올 수 없습니다. 잠시 후 다시 시도해 주세요.');
      }
    }

    return _t('알 수 없는 오류가 발생했습니다.');
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  void _goHome() {
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _setFavorite(
    (MeetingResult, List<int>) data,
    bool shouldSave,
  ) async {
    final meeting = FavoriteMeeting(
      criteria: widget.criteria,
      result: data.$1,
      lines: data.$2,
      explanation: _loadedExplanation,
      situation: _situation,
    );
    final saved = await FavoriteMeetings.setSaved(meeting, shouldSave);
    // 저장하는 사이에 도착한 AI 추천 이유가 있으면 마저 채운다.
    if (saved && shouldSave) unawaited(_fillSavedFavorite());
    if (!mounted) return;
    if (!saved) {
      _showMessage(_t('즐겨찾기를 저장하지 못했습니다. 다시 시도해 주세요.'));
    } else {
      _showMessage(_t(shouldSave ? '즐겨찾기에 추가했습니다.' : '즐겨찾기에서 해제했습니다.'));
    }
  }

  Future<void> _shareMeeting(MeetingResult result) async {
    // 가게 이름은 넣지 않는다 (카카오 장소 정보를 다른 곳에 옮기지 않으려고).
    final summary = [
      'SubFit · ${_t('추천 만남역')} · ${result.station.name}',
      _t('선택한 기준: {criteria} · 참여 인원: {count}명', {
        'criteria': _criteriaText,
        'count': result.participants.length,
      }),
      _t('모임 상황: {situation}', {
        'situation': _t(meetingSituationLabel(_situation)),
      }),
      '',
      for (final (index, participant) in result.participants.indexed)
        '${_personLabel(index)} · ${participant.start.name} · '
            '${_participantTravelSummary(participant)}',
    ].join('\n');
    var copying = false;
    var copyFailed = false;

    final copied = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          // 앱의 다른 창과 같은 색: 흰 바탕, 남색 글자와 버튼 (기본값은 보라색)
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          title: Text(
            _t('공유하기'),
            style: const TextStyle(
              color: _textColor,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          scrollable: true,
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                summary,
                style: const TextStyle(color: _textColor, height: 1.5),
              ),
              if (copyFailed)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(_t('복사하지 못했어요. 문구를 직접 선택해 복사해 주세요.')),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              style: TextButton.styleFrom(foregroundColor: _navy),
              child: Text(_t('닫기')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _navy,
                foregroundColor: Colors.white,
              ),
              onPressed: copying
                  ? null
                  : () async {
                      setDialogState(() {
                        copying = true;
                        copyFailed = false;
                      });
                      try {
                        await Clipboard.setData(ClipboardData(text: summary));
                      } catch (_) {
                        if (!dialogContext.mounted) return;
                        setDialogState(() {
                          copying = false;
                          copyFailed = true;
                        });
                        return;
                      }
                      if (!dialogContext.mounted) return;
                      Navigator.of(dialogContext).pop(true);
                    },
              child: Text(_t('복사')),
            ),
          ],
        ),
      ),
    );
    if (mounted && copied == true) {
      _showMessage(_t('모임역 결과를 복사했어요.'));
    }
  }

  void _openRoute(MeetingResult result) {
    if (result.participants.isEmpty) return;

    if (result.participants.first.start.id == result.station.id) {
      _showMessage(_t('나의 출발역이 추천 만남역입니다.'));
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => RouteResultScreen(
          departure: widget.departures.first,
          arrival: result.station.name,
          // 공평성도 참여자별 이동 경로는 최단시간으로 계산합니다.
          criteria: widget.criteria == 'transfers' ? 'transfers' : 'time',
          client: _client,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              children: [
                FutureBuilder<(MeetingResult, List<int>)>(
                  future: _result,
                  builder: (context, snapshot) => _buildHeader(
                    snapshot.connectionState == ConnectionState.done
                        ? snapshot.data
                        : null,
                  ),
                ),
                Expanded(
                  child: FutureBuilder<(MeetingResult, List<int>)>(
                    future: _result,
                    builder: (context, snapshot) {
                      final done =
                          snapshot.connectionState == ConnectionState.done;
                      final data = done && !snapshot.hasError
                          ? snapshot.data
                          : null;

                      return LayoutBuilder(
                        builder: (context, constraints) {
                          return SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: constraints.maxHeight > 40
                                    ? constraints.maxHeight - 40
                                    : 0,
                              ),
                              child: Column(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  if (!done)
                                    _buildLoading()
                                  else if (snapshot.hasError)
                                    _buildError(snapshot.error)
                                  else if (data != null)
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _buildRecommendationCard(
                                          data.$1,
                                          data.$2,
                                        ),
                                        const SizedBox(height: 24),
                                        _buildReason(data.$1),
                                        const SizedBox(height: 26),
                                        _buildFacilities(data.$1.station.id),
                                      ],
                                    )
                                  else
                                    _buildError(null),
                                  Padding(
                                    padding: const EdgeInsets.only(top: 32),
                                    child: _buildActionButtons(data?.$1),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                _buildBottomNavigation(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLoading() {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 48),
      child: Center(child: CircularProgressIndicator()),
    );
  }

  Widget _buildError(Object? error) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _lightBackground,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          const Icon(Icons.error_outline, color: _muted, size: 32),
          const SizedBox(height: 10),
          Text(
            _errorText(error),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: _textColor,
              fontSize: 14,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: _retry,
            style: OutlinedButton.styleFrom(
              foregroundColor: _navy,
              side: const BorderSide(color: _border),
            ),
            child: Text(_t('다시 시도')),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader((MeetingResult, List<int>)? data) {
    final meeting = data == null || data.$1.participants.isEmpty
        ? null
        : FavoriteMeeting(
            criteria: widget.criteria,
            result: data.$1,
            lines: data.$2,
            situation: _situation,
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            tooltip: _t('뒤로가기'),
            icon: const Icon(Icons.chevron_left, color: _navy),
          ),
          Expanded(
            child: Text(
              _t('추천 결과'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _textColor,
                fontSize: 17,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          if (meeting == null || data == null)
            const SizedBox(width: 48)
          else
            ValueListenableBuilder<List<FavoriteMeeting>>(
              valueListenable: FavoriteMeetings.items,
              builder: (context, meetings, child) {
                final isFavorite = FavoriteMeetings.contains(meeting.key);
                return IconButton(
                  onPressed: () => _setFavorite(data, !isFavorite),
                  tooltip: _t(isFavorite ? '즐겨찾기 해제' : '즐겨찾기 선택'),
                  icon: Icon(
                    isFavorite ? Icons.star_rounded : Icons.star_border_rounded,
                    color: _navy,
                    size: 27,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildRecommendationCard(MeetingResult result, List<int> lines) {
    final people = result.participants.length;
    final averageMinutes = people == 0
        ? 0
        : (result.totalTravelSec / people / 60).round();

    final maxTransfers = result.participants.fold<int>(
      0,
      (current, person) =>
          person.transferCount > current ? person.transferCount : current,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 25),
      decoration: BoxDecoration(
        color: _navy,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          Text(
            _t('추천 만남역'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
          const SizedBox(height: 12),
          Text(
            result.station.name,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 29,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 7,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: [
              for (final line in lines)
                _buildLineBadge(
                  label: _t('{line}호선', {'line': line}),
                  color: _lineColor(line),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            _t('평균 이동시간 {minutes}분 · 최대 환승 {count}회', {
              'minutes': averageMinutes,
              'count': maxTransfers,
            }),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLineBadge({required String label, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _buildReason(MeetingResult result) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _t('추천 이유'),
          style: const TextStyle(
            color: _textColor,
            fontSize: 18,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _t('선택한 기준: {criteria} · 참여 인원: {count}명', {
            'criteria': _criteriaText,
            'count': result.participants.length,
          }),
          style: const TextStyle(
            color: _textColor,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            height: 1.5,
          ),
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < result.participants.length; i++)
          _buildParticipantRow(i, result.participants[i]),
        const SizedBox(height: 12),
        _buildExplanation(),
      ],
    );
  }

  Widget _buildParticipantRow(int index, MeetingParticipant participant) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              '${_personLabel(index)} · ${participant.start.name}',
              style: const TextStyle(
                color: _textColor,
                fontSize: 12,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _participantTravelSummary(participant),
              textAlign: TextAlign.right,
              style: const TextStyle(color: _muted, fontSize: 12, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExplanation() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _lightBackground,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, color: _navy, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _t('AI 추천 이유'),
                  style: const TextStyle(
                    color: _textColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (widget.savedMeeting case final saved?)
            Text(
              saved.explanation ?? _t('저장된 AI 추천 이유가 없어요.'),
              style: const TextStyle(
                color: _textColor,
                fontSize: 12,
                height: 1.7,
              ),
            )
          else
            FutureBuilder<String>(
              future: _explanationFuture(),
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return Row(
                    children: [
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          _t('추천 이유를 만드는 중입니다…'),
                          style: const TextStyle(color: _muted, fontSize: 12),
                        ),
                      ),
                    ],
                  );
                }

                if (snapshot.hasError) {
                  final error = snapshot.error;
                  final message =
                      error is ApiException && error.code == 'NETWORK'
                      ? '서버에 연결할 수 없습니다.'
                      : '지금은 AI 설명을 만들 수 없습니다. 잠시 후 다시 시도해 주세요.';

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _t(message),
                        style: const TextStyle(
                          color: _muted,
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _retryExplanation,
                        icon: const Icon(Icons.refresh, size: 16),
                        label: Text(_t('다시 시도')),
                        style: TextButton.styleFrom(
                          foregroundColor: _navy,
                          padding: EdgeInsets.zero,
                        ),
                      ),
                    ],
                  );
                }

                return Text(
                  snapshot.data ?? '',
                  style: const TextStyle(
                    color: _textColor,
                    fontSize: 12,
                    height: 1.7,
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  /// 추천역 주변 시설 (GET /stations/{id}/facilities): 카카오 로컬 API로 찾은 실제 장소.
  /// 고른 모임 상황에 맞는 종류만 오고, 서버가 준 순서 그대로 보여 준다.
  /// 받은 목록은 이 화면에서만 쓰고 저장하지 않는다 (즐겨찾기에도 넣지 않음, 2026-12-02).
  Future<NearbyFacilities> _facilitiesFor(String stationId) {
    final key = '$stationId/$_situation';
    if (_facilityList == null || _facilityKey != key) {
      _facilityKey = key;
      _facilityList = _client.facilities(
        stationId,
        _explainLang,
        situation: _situation,
      );
    }
    return _facilityList!;
  }

  void _retryFacilities() {
    setState(() {
      _facilityList = null;
      _facilityGuide = null;
    });
  }

  /// AI 시설 안내 (POST /explain의 type=facilities). 서버가 시설을 다시 찾아 앱 언어로 설명한다.
  /// 서버도 저장하지 않아서, 즐겨찾기에서 열 때도 새로 부른다.
  Future<String> _facilityGuideFor(String stationId) {
    final key = '$stationId/$_situation/$_explainLang';
    if (_facilityGuide == null || _facilityGuideKey != key) {
      _facilityGuideKey = key;
      _facilityGuide = _client.explainFacilities(
        stationId: stationId,
        situation: _situation,
        explainLang: _explainLang,
      );
    }
    return _facilityGuide!;
  }

  void _retryFacilityGuide() {
    setState(() {
      _facilityGuide = null;
    });
  }

  /// 가게 이름. 한국어가 아닌 화면에서는 읽는 법을 괄호로 붙인다:
  /// 일본어는 가타카나 "먹골숯불갈비 (モッコルスップルガルビ)", 그 밖은 로마자 "먹골숯불갈비 (Meokgolsutbulgalbi)".
  /// 한글이 없는 이름(읽는 법 없음)은 그대로. 가타카나가 없는 예전 서버면 일본어도 로마자.
  String _facilityName(Facility item) {
    if (_explainLang == 'ko') return item.name;
    final katakana = _explainLang == 'ja' ? item.nameKatakana : null;
    final reading = (katakana != null && katakana.isNotEmpty)
        ? katakana
        : item.nameRomanized;
    if (reading == null || reading.isEmpty) return item.name;
    return '${item.name} ($reading)';
  }

  /// 거리 한 줄: "120 m · 도보 2분". 예전 서버(거리 값 없음)는 받은 detail 글자 그대로.
  String _facilityDistance(Facility item) {
    final meters = item.distanceM;
    if (meters == null) return item.detail;
    return _t('{meters} m · 도보 {minutes}분', {
      'meters': meters,
      'minutes': walkMinutes(meters),
    });
  }

  Widget _buildFacilities(String stationId) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 제목 옆에 고른 모임 상황. 이름이 길면 다음 줄로 넘어간다.
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              _t('주변 인프라'),
              style: const TextStyle(
                color: _textColor,
                fontSize: 18,
                fontWeight: FontWeight.w900,
              ),
            ),
            _buildSituationTag(),
          ],
        ),
        const SizedBox(height: 12),
        FutureBuilder<NearbyFacilities>(
          future: _facilitiesFor(stationId),
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return Row(
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _t('주변 시설을 불러오는 중입니다…'),
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                  ),
                ],
              );
            }

            if (snapshot.hasError) {
              final error = snapshot.error;
              final message = error is ApiException && error.code == 'NETWORK'
                  ? '서버에 연결할 수 없습니다.'
                  : '주변 시설을 불러오지 못했습니다.';

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _t(message),
                    style: const TextStyle(
                      color: _muted,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('facilities-retry'),
                    onPressed: _retryFacilities,
                    icon: const Icon(Icons.refresh, size: 16),
                    label: Text(_t('다시 시도')),
                    style: TextButton.styleFrom(
                      foregroundColor: _navy,
                      padding: EdgeInsets.zero,
                    ),
                  ),
                ],
              );
            }

            final data = snapshot.data!;
            if (data.items.isEmpty) {
              return Text(
                _t('주변 시설 정보가 없습니다.'),
                style: const TextStyle(
                  color: _muted,
                  fontSize: 12,
                  height: 1.6,
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final item in data.items) _buildFacilityRow(item),
                // 카카오에서 찾은 실제 장소일 때만 출처를 적고 AI 시설 안내를 붙인다.
                // 예전 서버(배포 전)는 source가 없고 AI 시설 안내도 모른다.
                if (data.fromKakao) ...[
                  Text(
                    _t('장소 정보: 카카오맵'),
                    textAlign: TextAlign.right,
                    style: const TextStyle(color: _muted, fontSize: 10),
                  ),
                  const SizedBox(height: 12),
                  _buildFacilityGuide(stationId),
                ],
              ],
            );
          },
        ),
      ],
    );
  }

  /// 제목 옆의 모임 상황. 누르면 다른 상황을 고를 수 있다.
  Widget _buildSituationTag() {
    return Tooltip(
      message: _t('모임 상황 바꾸기'),
      child: TextButton(
        key: const Key('facility-situation'),
        onPressed: _chooseSituation,
        style: TextButton.styleFrom(
          backgroundColor: _lightBackground,
          foregroundColor: _navy,
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
          shape: const StadiumBorder(),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                _t(meetingSituationLabel(_situation)),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.expand_more, size: 16),
          ],
        ),
      ),
    );
  }

  /// 아래에서 올라오는 목록으로 모임 상황을 고른다. 추천역은 그대로 두고,
  /// 시설 목록과 AI 시설 안내만 새 상황으로 다시 부른다 (키에 상황이 들어 있어서 저절로 다시 부름).
  Future<void> _chooseSituation() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                child: Text(
                  _t('모임 상황'),
                  style: const TextStyle(
                    color: _textColor,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  _t('추천역은 그대로 두고 주변 시설만 바꿔요'),
                  style: const TextStyle(color: _muted, fontSize: 12),
                ),
              ),
              for (final entry in meetingSituations.entries)
                ListTile(
                  key: Key('choose-situation-${entry.key}'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  selected: entry.key == _situation,
                  selectedColor: _navy,
                  textColor: _textColor,
                  title: Text(
                    _t(entry.value),
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  trailing: entry.key == _situation
                      ? const Icon(Icons.check, color: _navy)
                      : null,
                  onTap: () => Navigator.of(sheetContext).pop(entry.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || chosen == null || chosen == _situation) return;
    setState(() {
      _situation = chosen;
    });
  }

  /// 시설 줄을 누르면 카카오맵 장소 페이지를 바깥 앱(브라우저·카카오맵)으로 연다.
  Future<void> _openPlace(String url) async {
    final uri = Uri.tryParse(url);
    final opened = uri != null && await openExternalLink(uri);
    if (!opened && mounted) _showMessage(_t('카카오맵을 열 수 없습니다.'));
  }

  /// 시설 한 줄: 종류 아이콘, 종류 이름(앱 언어), 가게 이름, 거리·도보 시간.
  /// 카카오맵 주소가 있으면(새 서버) 줄을 눌러 장소 페이지를 열 수 있다.
  Widget _buildFacilityRow(Facility item) {
    final url = item.placeUrl;
    final row = _buildFacilityRowContent(item, linked: url != null);
    if (url == null) return row;

    return Semantics(
      button: true,
      hint: _t('카카오맵에서 보기'),
      child: InkWell(
        onTap: () => _openPlace(url),
        borderRadius: BorderRadius.circular(10),
        child: row,
      ),
    );
  }

  Widget _buildFacilityRowContent(Facility item, {required bool linked}) {
    final distance = _facilityDistance(item);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: _lightBackground,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(facilityIcon(item.category), color: _navy, size: 19),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _t(facilityKindLabel(item.category)),
                  style: const TextStyle(
                    color: _muted,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _facilityName(item),
                  style: const TextStyle(
                    color: _textColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    height: 1.4,
                  ),
                ),
                if (distance.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    distance,
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          if (linked)
            const Padding(
              padding: EdgeInsets.only(left: 8, top: 10),
              child: Icon(Icons.open_in_new, color: _muted, size: 16),
            ),
        ],
      ),
    );
  }

  /// AI 시설 안내 칸. 시설 목록을 먼저 보여 주고 안내는 따로 기다린다 (AI 추천 이유와 같은 방식).
  Widget _buildFacilityGuide(String stationId) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _lightBackground,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, color: _navy, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _t('AI 시설 안내'),
                  style: const TextStyle(
                    color: _textColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FutureBuilder<String>(
            future: _facilityGuideFor(stationId),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return Row(
                  children: [
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _t('시설 안내를 만드는 중입니다…'),
                        style: const TextStyle(color: _muted, fontSize: 12),
                      ),
                    ),
                  ],
                );
              }

              if (snapshot.hasError) {
                final error = snapshot.error;
                final message = error is ApiException && error.code == 'NETWORK'
                    ? '서버에 연결할 수 없습니다.'
                    : '지금은 AI 시설 안내를 만들 수 없습니다. 잠시 후 다시 시도해 주세요.';

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _t(message),
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 12,
                        height: 1.5,
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('facility-guide-retry'),
                      onPressed: _retryFacilityGuide,
                      icon: const Icon(Icons.refresh, size: 16),
                      label: Text(_t('다시 시도')),
                      style: TextButton.styleFrom(
                        foregroundColor: _navy,
                        padding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                );
              }

              return Text(
                snapshot.data ?? '',
                style: const TextStyle(
                  color: _textColor,
                  fontSize: 12,
                  height: 1.7,
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons(MeetingResult? result) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: result == null ? null : () => _shareMeeting(result),
            style: OutlinedButton.styleFrom(
              foregroundColor: _textColor,
              side: const BorderSide(color: _border),
              minimumSize: const Size(0, 54),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.share_outlined, size: 18),
            label: Text(
              _t('공유하기'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton(
            onPressed: result == null || result.participants.isEmpty
                ? null
                : () => _openRoute(result),
            style: FilledButton.styleFrom(
              backgroundColor: _navy,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 54),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              _t('길찾기'),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBottomNavigation() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFF2F4F7))),
      ),
      padding: const EdgeInsets.only(top: 6, bottom: 22),
      child: Row(
        children: [
          _buildNavigationItem(
            label: '홈',
            icon: Icons.home_outlined,
            selected: true,
            onPressed: _goHome,
          ),
          _buildNavigationItem(
            label: '즐겨찾기',
            icon: Icons.star_border_rounded,
            selected: false,
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) => const FavoritesScreen(),
                ),
              );
            },
          ),
          _buildNavigationItem(
            label: '노선도',
            icon: Icons.map_outlined,
            selected: false,
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) => const SubwayMapScreen(),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildNavigationItem({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onPressed,
  }) {
    return Expanded(
      child: Semantics(
        selected: selected,
        child: TextButton(
          onPressed: onPressed,
          style: TextButton.styleFrom(
            foregroundColor: _navy,
            padding: const EdgeInsets.symmetric(vertical: 4),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: selected ? _lightBackground : Colors.transparent,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(icon, size: 23),
              ),
              const SizedBox(height: 3),
              Text(
                _t(label),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 10, height: 1.3),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
