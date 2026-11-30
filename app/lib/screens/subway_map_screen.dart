import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../data/subway_map_data.dart';
import '../localization/app_strings.dart';
import '../widgets/language_selector.dart';
import '../widgets/station_autocomplete.dart';
import 'favorites_screen.dart';

const _navy = Color(0xFF152952);
const _textColor = Color(0xFF293F64);
const _muted = Color(0xFF8392AA);
const _lightBackground = Color(0xFFF0F5F8);
const _border = Color(0xFFD2DAE6);

String _t(String key, [Map<String, Object> values = const {}]) {
  var text = AppStrings.text(key);

  for (final entry in values.entries) {
    text = text.replaceAll('{${entry.key}}', entry.value.toString());
  }

  return text;
}

// 공백과 대소문자를 무시합니다.
// 신도림 / 신도림역, 서울 / 서울역 모두 검색할 수 있습니다.
String _normalizeName(String value) {
  var result = value.replaceAll(RegExp(r'\s+'), '').toLowerCase();

  if (result.endsWith('역')) {
    result = result.substring(0, result.length - 1);
  }

  return result;
}

class SubwayMapScreen extends StatefulWidget {
  const SubwayMapScreen({super.key, this.api});

  final ApiClient? api;

  @override
  State<SubwayMapScreen> createState() => _SubwayMapScreenState();
}

class _SubwayMapScreenState extends State<SubwayMapScreen> {
  final _searchController = TextEditingController();
  final _transformationController = TransformationController();
  final _showMoreLabels = ValueNotifier<bool>(false);

  Map<String, String> _namesKo = const {};
  Map<String, String> _namesEn = const {};

  bool _loadingNames = true;
  bool _nameLoadFailed = false;
  int _loadVersion = 0;

  int? _selectedLine;
  String? _selectedStationId;
  Size _viewportSize = Size.zero;

  ApiClient get _api => widget.api ?? apiClient;

  bool get _useKorean => LanguageSettings.selected.value == AppLanguage.korean;

  Map<String, String> get _displayNames => _useKorean ? _namesKo : _namesEn;

  @override
  void initState() {
    super.initState();
    LanguageSettings.selected.addListener(_onLanguageChanged);
    _transformationController.addListener(_updateLabelPlacement);
    _loadStationNames();
  }

  @override
  void dispose() {
    LanguageSettings.selected.removeListener(_onLanguageChanged);
    _searchController.dispose();
    _transformationController.dispose();
    _showMoreLabels.dispose();
    super.dispose();
  }

  void _onLanguageChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _loadStationNames() async {
    final version = ++_loadVersion;

    setState(() {
      _loadingNames = true;
      _nameLoadFailed = false;
    });

    try {
      // 기존 API가 언어별 역 목록을 보관하므로
      // 성공적으로 받은 목록은 같은 앱 실행 중 재사용합니다.
      final results = await Future.wait([
        _api.stations('ko'),
        _api.stations('en'),
      ]);

      if (!mounted || version != _loadVersion) return;

      final ko = Map<String, String>.unmodifiable({
        for (final station in results[0]) station.id: station.name,
      });
      final en = Map<String, String>.unmodifiable({
        for (final station in results[1]) station.id: station.name,
      });

      setState(() {
        _namesKo = ko;
        _namesEn = en;
        _loadingNames = false;
      });
    } catch (_) {
      if (!mounted || version != _loadVersion) return;

      setState(() {
        _loadingNames = false;
        _nameLoadFailed = true;
      });
    }
  }

  String _stationName(SubwayMapStation station) {
    final name = _displayNames[station.id];

    if (name != null && name.trim().isNotEmpty) {
      return name;
    }

    return _t('역 {number}', {'number': station.id});
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  void _resetView() {
    _transformationController.value = Matrix4.identity();
  }

  void _updateLabelPlacement() {
    final scale = _transformationController.value.getMaxScaleOnAxis();
    _showMoreLabels.value = scale >= 1.25;
  }

  void _zoom(double factor) {
    if (_viewportSize.isEmpty) return;

    final current = _transformationController.value;
    final oldScale = current.getMaxScaleOnAxis();
    final newScale = (oldScale * factor).clamp(1.0, 5.0).toDouble();
    final ratio = newScale / oldScale;
    final center = Offset(_viewportSize.width / 2, _viewportSize.height / 2);

    final matrix = Matrix4.identity();
    matrix.setEntry(0, 0, newScale);
    matrix.setEntry(1, 1, newScale);
    matrix.setEntry(
      0,
      3,
      center.dx - (center.dx - current.storage[12]) * ratio,
    );
    matrix.setEntry(
      1,
      3,
      center.dy - (center.dy - current.storage[13]) * ratio,
    );

    _transformationController.value = matrix;
  }

  void _searchStation({String? stationId}) {
    FocusScope.of(context).unfocus();

    final input = stationId ?? _searchController.text.trim();
    if (input.isEmpty) {
      _showMessage(_t('역 이름이나 번호를 입력해 주세요.'));
      return;
    }

    final normalized = _normalizeName(input);
    SubwayMapStation? match;

    // ID가 정확히 일치하면 이름을 불러오기 전에도 검색 가능합니다.
    for (final station in SubwayMapData.stations) {
      if (station.id == input) {
        match = station;
        break;
      }
    }

    // 화면 언어와 관계없이 한국어와 영어 이름을 모두 검색합니다.
    if (match == null && normalized.isNotEmpty) {
      for (final station in SubwayMapData.stations) {
        final ko = _namesKo[station.id];
        final en = _namesEn[station.id];

        if ((ko != null && _normalizeName(ko) == normalized) ||
            (en != null && _normalizeName(en) == normalized)) {
          match = station;
          break;
        }
      }
    }

    if (match == null) {
      if (_loadingNames || _nameLoadFailed) {
        _showMessage(_t('역 이름을 불러온 뒤 다시 검색하거나 역 번호로 검색해 주세요.'));
      } else {
        _showMessage(_t('일치하는 역이 없어요. 역 이름이나 번호를 확인해 주세요.'));
      }
      return;
    }

    final station = match;

    setState(() {
      _selectedLine = null;
      _selectedStationId = station.id;
    });

    // 키보드가 닫히며 지도 크기가 달라질 수 있어 다음 배치 뒤에 맞춥니다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _selectedStationId != station.id) return;
      _focusOnStation(station);
    });
  }

  void _focusOnStation(SubwayMapStation station) {
    if (_viewportSize.isEmpty) return;

    const zoom = 1.75;
    final mapScale = _mapScale(_viewportSize);
    final stationPoint =
        _mapOffset(_viewportSize, mapScale) + station.position * mapScale;
    final viewportCenter = _viewportSize.center(Offset.zero);
    final translation = viewportCenter - stationPoint * zoom;

    _transformationController.value = Matrix4.identity()
      ..setEntry(0, 0, zoom)
      ..setEntry(1, 1, zoom)
      ..setEntry(0, 3, translation.dx)
      ..setEntry(1, 3, translation.dy);
  }

  void _selectLine(int? line) {
    setState(() {
      _selectedLine = line;
      _selectedStationId = null;
    });

    _resetView();
  }

  void _onMapTap(Offset localPosition, Size size) {
    final scale = _mapScale(size);
    final offset = _mapOffset(size, scale);
    final mapPoint = Offset(
      (localPosition.dx - offset.dx) / scale,
      (localPosition.dy - offset.dy) / scale,
    );

    SubwayMapStation? nearest;
    var nearestDistance = double.infinity;

    for (final station in SubwayMapData.stations) {
      if (_selectedLine != null && !station.lines.contains(_selectedLine)) {
        continue;
      }

      final distance = (station.position - mapPoint).distance;
      if (distance < nearestDistance) {
        nearest = station;
        nearestDistance = distance;
      }
    }

    final zoom = _transformationController.value.getMaxScaleOnAxis();

    if (nearest == null || nearestDistance * scale * zoom > 18) {
      return;
    }

    final station = nearest;

    setState(() {
      _selectedStationId = station.id;
    });

    _showStationDetails(station);
  }

  void _showStationDetails(SubwayMapStation station) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      builder: (sheetContext) {
        // 名前データ読み込み後も詳細を更新します。
        return AnimatedBuilder(
          animation: Listenable.merge([
            LanguageSettings.selected,
            _detailsNotifier,
          ]),
          builder: (context, child) {
            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _stationName(station),
                      style: const TextStyle(
                        color: _textColor,
                        fontSize: 23,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${_t('역 번호 {number}', {'number': station.id})}'
                      ' · ${_t(station.isTransfer ? '환승역' : '일반역')}',
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final number in station.lines)
                          Chip(
                            avatar: CircleAvatar(
                              backgroundColor: SubwayMapData.colorForLine(
                                number,
                              ),
                              radius: 5,
                            ),
                            label: Text(_t('{line}호선', {'line': number})),
                            backgroundColor: _lightBackground,
                            side: BorderSide.none,
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _t(
                        '프로젝트용 가상 노선도입니다.\n'
                        '실제 지하철 노선과 다를 수 있습니다.',
                      ),
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 12,
                        height: 1.6,
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      style: FilledButton.styleFrom(
                        backgroundColor: _navy,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(double.infinity, 50),
                      ),
                      child: Text(_t('닫기')),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // 상세 창이 열린 상태에서 이름을 받아도 화면을 갱신합니다.
  final _detailsNotifier = ValueNotifier<int>(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _detailsNotifier.value++;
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
                // 다른 화면과 같은 머리줄: 뒤로가기 + 가운데 제목
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        tooltip: _t('뒤로가기'),
                        icon: const Icon(Icons.chevron_left, color: _navy),
                      ),
                      Expanded(
                        child: Text(
                          _t('노선도'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: _textColor,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                  child: _buildSearchField(),
                ),
                const SizedBox(height: 10),
                _buildLineFilters(),
                _buildNameStatus(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _t('가상 노선도 · 한국어·영어 이름 또는 번호로 검색'),
                      style: const TextStyle(
                        color: _muted,
                        fontSize: 10,
                        height: 1.4,
                      ),
                    ),
                  ),
                ),
                Expanded(child: _buildMap()),
                _buildLegend(),
                _buildBottomNavigation(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNameStatus() {
    if (_loadingNames) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
        child: Row(
          children: [
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _t('역 이름을 불러오는 중입니다…'),
                style: const TextStyle(color: _muted, fontSize: 11),
              ),
            ),
          ],
        ),
      );
    }

    if (!_nameLoadFailed) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _t('역 이름을 불러오지 못했어요. 현재는 역 번호로 표시합니다.'),
              style: const TextStyle(color: _muted, fontSize: 11, height: 1.4),
            ),
          ),
          TextButton(onPressed: _loadStationNames, child: Text(_t('다시 시도'))),
        ],
      ),
    );
  }

  Widget _buildSearchField() {
    return StationAutocomplete(
      controller: _searchController,
      api: _api,
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _searchStation(),
      onStationSelected: (id) => _searchStation(stationId: id),
      textInputAction: TextInputAction.search,
      cursorColor: _navy,
      style: const TextStyle(color: _textColor, fontSize: 14),
      decoration: InputDecoration(
        hintText: _t('역 이름 또는 번호 검색'),
        hintStyle: const TextStyle(color: _muted, fontSize: 12),
        prefixIcon: IconButton(
          onPressed: _searchStation,
          tooltip: _t('역 검색'),
          icon: const Icon(Icons.search, color: _navy, size: 22),
        ),
        suffixIcon: _searchController.text.isEmpty
            ? null
            : IconButton(
                onPressed: () {
                  _searchController.clear();
                  setState(() {
                    _selectedStationId = null;
                  });
                },
                tooltip: _t('검색어 지우기'),
                icon: const Icon(Icons.close, color: _muted, size: 18),
              ),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _navy),
        ),
      ),
    );
  }

  Widget _buildLineFilters() {
    return SizedBox(
      height: 42,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          _buildFilter(null),
          for (var number = 1; number <= 9; number++) _buildFilter(number),
        ],
      ),
    );
  }

  Widget _buildFilter(int? number) {
    final selected = _selectedLine == number;

    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: ChoiceChip(
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => _selectLine(number),
        selectedColor: _navy,
        backgroundColor: Colors.white,
        side: BorderSide(color: selected ? _navy : _border),
        shape: const StadiumBorder(),
        avatar: number == null
            ? null
            : CircleAvatar(
                radius: 4,
                backgroundColor: SubwayMapData.colorForLine(number),
              ),
        label: Text(
          number == null ? _t('전체') : _t('{line}호선', {'line': number}),
          style: TextStyle(
            color: selected ? Colors.white : _textColor,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _buildMap() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        _viewportSize = size;

        return Stack(
          children: [
            Positioned.fill(
              child: ClipRect(
                child: InteractiveViewer(
                  transformationController: _transformationController,
                  minScale: 1,
                  maxScale: 5,
                  boundaryMargin: const EdgeInsets.all(100),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) {
                      _onMapTap(details.localPosition, size);
                    },
                    child: CustomPaint(
                      size: size,
                      painter: _SubwayMapPainter(
                        selectedLine: _selectedLine,
                        selectedStationId: _selectedStationId,
                        stationNames: _displayNames,
                        showMoreLabels: _showMoreLabels,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 16,
              bottom: 12,
              child: Material(
                color: Colors.white,
                elevation: 1,
                borderRadius: BorderRadius.circular(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: () => _zoom(1.3),
                      tooltip: _t('확대'),
                      icon: const Icon(Icons.add, color: _navy),
                    ),
                    IconButton(
                      onPressed: () => _zoom(1 / 1.3),
                      tooltip: _t('축소'),
                      icon: const Icon(Icons.remove, color: _navy),
                    ),
                    IconButton(
                      onPressed: _resetView,
                      tooltip: _t('원래 크기'),
                      icon: const Icon(
                        Icons.center_focus_strong,
                        color: _navy,
                        size: 20,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildLegend() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 14),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 16,
          runSpacing: 8,
          children: [
            _buildLegendItem(Icons.radio_button_checked, 14, '환승역'),
            _buildLegendItem(Icons.circle_outlined, 10, '일반역'),
          ],
        ),
      ),
    );
  }

  Widget _buildLegendItem(IconData icon, double size, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: size, color: _navy),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            _t(label),
            style: const TextStyle(color: _muted, fontSize: 10, height: 1.4),
          ),
        ),
      ],
    );
  }

  Widget _buildBottomNavigation() {
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFFF2F4F7))),
      ),
      padding: const EdgeInsets.only(top: 6, bottom: 22),
      child: Row(
        children: [
          _buildNavigationItem(
            label: '홈',
            icon: Icons.home_outlined,
            selected: false,
            onPressed: () {
              Navigator.of(context).popUntil((route) => route.isFirst);
            },
          ),
          _buildNavigationItem(
            label: '즐겨찾기',
            icon: Icons.star_border_rounded,
            selected: false,
            onPressed: () {
              // 즐겨찾기 ↔ 노선도는 화면을 쌓지 않고 바꿔 끼운다 (뒤로가기 한 번이면 이전 화면).
              Navigator.of(context).pushReplacement(
                MaterialPageRoute<void>(
                  builder: (context) => const FavoritesScreen(),
                ),
              );
            },
          ),
          _buildNavigationItem(
            label: '노선도',
            icon: Icons.map_outlined,
            selected: true,
            onPressed: () {},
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

double _mapScale(Size size) {
  return math.max(
    0.01,
    math.min(
          size.width / SubwayMapData.canvasSize.width,
          size.height / SubwayMapData.canvasSize.height,
        ) *
        0.94,
  );
}

Offset _mapOffset(Size size, double scale) {
  return Offset(
    (size.width - SubwayMapData.canvasSize.width * scale) / 2,
    (size.height - SubwayMapData.canvasSize.height * scale) / 2,
  );
}

class _SubwayMapPainter extends CustomPainter {
  _SubwayMapPainter({
    required this.selectedLine,
    required this.selectedStationId,
    required this.stationNames,
    required this.showMoreLabels,
  }) : super(repaint: showMoreLabels);

  final int? selectedLine;
  final String? selectedStationId;
  final Map<String, String> stationNames;
  final ValueListenable<bool> showMoreLabels;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = _mapScale(size);
    final offset = _mapOffset(size, scale);

    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.scale(scale);

    final orderedLines = [...SubwayMapData.lines];

    if (selectedLine != null) {
      orderedLines.sort((a, b) {
        final aSelected = a.number == selectedLine ? 1 : 0;
        final bSelected = b.number == selectedLine ? 1 : 0;
        return aSelected.compareTo(bSelected);
      });
    }

    for (final line in orderedLines) {
      final active = selectedLine == null || line.number == selectedLine;

      final path = Path()..moveTo(line.points.first.dx, line.points.first.dy);

      for (final point in line.points.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }

      canvas.drawPath(
        path,
        Paint()
          ..color = active ? line.color : const Color(0xFFE8EDF2)
          ..style = PaintingStyle.stroke
          ..strokeWidth = active ? 2 : 1.2
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }

    final stations = SubwayMapData.stations
        .where(
          (station) => selectedLine == null || station.lines.contains(selectedLine),
        )
        .toList();
    final occupied = <Rect>[];
    SubwayMapStation? selected;

    for (final station in stations) {
      final radius = _markerRadius(station);
      occupied.add(
        Rect.fromCircle(center: station.position, radius: radius + 0.7),
      );
      if (station.id == selectedStationId) {
        selected = station;
        continue;
      }

      final color = SubwayMapData.colorForLine(
        selectedLine ?? station.lines.first,
      );

      canvas.drawCircle(
        station.position,
        radius,
        Paint()..color = Colors.white,
      );
      canvas.drawCircle(
        station.position,
        radius,
        Paint()
          ..color = station.isTransfer ? _navy : color
          ..style = PaintingStyle.stroke
          ..strokeWidth = station.isTransfer ? 1.1 : 0.9,
      );

      if (station.isTransfer) {
        canvas.drawCircle(station.position, 1.1, Paint()..color = _navy);
      }
    }

    // 선택한 역과 환승역 이름이 먼저 자리를 잡도록 합니다.
    if (selected != null) {
      final accent = selected.isTransfer
          ? _navy
          : SubwayMapData.colorForLine(selected.lines.first);
      _paintSelectedMarker(canvas, selected.position, accent);
      _paintStationLabel(canvas, selected, occupied, accent: accent);
    }
    for (final transfer in [true, false]) {
      for (final station in stations) {
        if (station != selected && station.isTransfer == transfer) {
          _paintStationLabel(canvas, station, occupied);
        }
      }
    }

    canvas.restore();
  }

  double _markerRadius(SubwayMapStation station) {
    if (station.id == selectedStationId) return 4.8;
    return station.isTransfer ? 3.4 : 2.1;
  }

  void _paintSelectedMarker(
    Canvas canvas,
    Offset position,
    Color accent,
  ) {
    const glowRadius = 11.0;
    final glowBounds = Rect.fromCircle(center: position, radius: glowRadius);
    canvas.drawCircle(
      position,
      glowRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accent.withValues(alpha: 0.30),
            accent.withValues(alpha: 0.16),
            accent.withValues(alpha: 0),
          ],
          stops: const [0, 0.60, 1],
        ).createShader(glowBounds),
    );
    canvas.drawCircle(position, 4.8, Paint()..color = Colors.white);
    canvas.drawCircle(position, 4.0, Paint()..color = accent);
    canvas.drawCircle(position, 1.6, Paint()..color = Colors.white);
  }

  void _paintStationLabel(
    Canvas canvas,
    SubwayMapStation station,
    List<Rect> occupied, {
    Color? accent,
  }) {
    final selected = accent != null;
    final name = stationNames[station.id];
    final label = name == null || name.trim().isEmpty ? station.id : name;
    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: selected ? _navy : _textColor,
          fontSize: selected ? 5.5 : 4,
          fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
        ),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: selected ? 72 : 42);

    final paddingX = selected ? 2.8 : 0.7;
    final paddingY = selected ? 1.3 : 0.3;
    final width = textPainter.width + paddingX * 2;
    final height = textPainter.height + paddingY * 2;
    final mapSize = SubwayMapData.canvasSize;
    final center = station.position;
    final gap = _markerRadius(station) + 1.5;
    final left = center.dx - gap - width;
    final right = center.dx + gap;
    final above = center.dy - 1 - height;
    final below = center.dy + 1;
    final centeredX = center.dx - width / 2;
    final centeredY = center.dy - height / 2;
    final underMarker = Offset(centeredX, center.dy + gap);
    final overMarker = Offset(centeredX, center.dy - gap - height);
    final candidates = [
      if (selected) ...[underMarker, overMarker],
      Offset(right, above),
      Offset(left, above),
      Offset(right, below),
      Offset(left, below),
      if (!selected) ...[underMarker, overMarker],
      Offset(right, centeredY),
      Offset(left, centeredY),
      // 확대할 때는 글자 크기를 줄이지 않고 주변 빈 자리도 확인합니다.
      if (!selected && showMoreLabels.value) ...[
        Offset(right + 3, above),
        Offset(left - 3, above),
        Offset(right + 3, below),
        Offset(left - 3, below),
        underMarker.translate(0, 3),
        overMarker.translate(0, -3),
      ],
    ];

    Rect? bounds;
    for (final offset in candidates) {
      final rect = offset & Size(width, height);
      if (rect.left < 0 ||
          rect.top < 0 ||
          rect.right > mapSize.width ||
          rect.bottom > mapSize.height ||
          occupied.any(rect.inflate(0.75).overlaps)) {
        continue;
      }
      bounds = rect;
      break;
    }

    // 자리 여유가 없어도 선택한 역의 이름은 항상 남깁니다.
    if (bounds == null && selected) {
      bounds = Offset(
        centeredX.clamp(0.0, mapSize.width - width).toDouble(),
        (center.dy + gap).clamp(0.0, mapSize.height - height).toDouble(),
      ) & Size(width, height);
    }
    if (bounds != null) {
      occupied.add(bounds);
      if (accent != null) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(bounds, const Radius.circular(3)),
          Paint()
            ..color = Color.alphaBlend(
              accent.withValues(alpha: 0.10),
              Colors.white,
            ),
        );
      } else {
        canvas.drawRect(bounds, Paint()..color = Colors.white);
      }
      textPainter.paint(canvas, bounds.topLeft + Offset(paddingX, paddingY));
    }
    textPainter.dispose();
  }

  @override
  bool shouldRepaint(covariant _SubwayMapPainter oldDelegate) {
    return oldDelegate.selectedLine != selectedLine ||
        oldDelegate.selectedStationId != selectedStationId ||
        oldDelegate.stationNames != stationNames ||
        oldDelegate.showMoreLabels != showMoreLabels;
  }
}
