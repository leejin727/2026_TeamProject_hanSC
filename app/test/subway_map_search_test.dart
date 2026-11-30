import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:subway_app/api/api_client.dart';
import 'package:subway_app/data/subway_map_data.dart';
import 'package:subway_app/screens/subway_map_screen.dart';

import 'api_client_test.dart' show jsonResponse, stationsEn, stationsKo;

void main() {
  testWidgets('노선도에서 한글·영문 후보나 직접 검색으로 찾은 역을 확대한다', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = ApiClient(
      baseUrl: 'http://test',
      client: MockClient(
        (request) async => jsonResponse(
          request.url.queryParameters['lang'] == 'ko' ? stationsKo : stationsEn,
        ),
      ),
    );
    await tester.pumpWidget(MaterialApp(home: SubwayMapScreen(api: api)));
    await tester.pumpAndSettle();

    final map = find.byType(InteractiveViewer);
    final field = find.byType(TextField);

    void expectCentered(String stationId) {
      final controller = tester
          .widget<InteractiveViewer>(map)
          .transformationController!;
      final viewport = tester.getSize(map);
      final center = viewport.center(Offset.zero);
      final station = SubwayMapData.stations.firstWhere(
        (s) => s.id == stationId,
      );
      final mapSize = SubwayMapData.canvasSize;
      final scale =
          math.min(
            viewport.width / mapSize.width,
            viewport.height / mapSize.height,
          ) *
          0.94;
      final stationOffset =
          center + (station.position - mapSize.center(Offset.zero)) * scale;
      final sceneCenter = controller.toScene(center);
      expect(controller.value.getMaxScaleOnAxis(), closeTo(1.75, 0.01));
      expect((sceneCenter - stationOffset).distance, lessThan(0.5));
      expect(find.byType(BottomSheet), findsNothing);
    }

    await tester.enterText(field, '신도');
    await tester.pumpAndSettle();
    await tester.tap(find.text('신도림'));
    await tester.pumpAndSettle();
    expectCentered('101');

    await tester.enterText(field, 'Seoul Sta');
    await tester.pumpAndSettle();
    expect(find.text('서울역'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expectCentered('104');

    await tester.enterText(field, 'Sindorim');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('역 검색'));
    await tester.pumpAndSettle();
    expectCentered('101');

    // 지도에서 역을 직접 누르면 상세 정보도 열 수 있습니다.
    await tester.tapAt(tester.getCenter(map));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('신도림'), findsOneWidget);
  });
}
