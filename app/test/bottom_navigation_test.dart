// 하단 메뉴 테스트: 즐겨찾기 ↔ 노선도를 오가도 화면이 쌓이지 않아야 한다.
// (쌓이면 오간 횟수만큼 뒤로가기를 눌러야 처음 화면으로 돌아온다.)
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:subway_app/screens/favorites_screen.dart';
import 'package:subway_app/screens/subway_map_screen.dart';

void main() {
  testWidgets('즐겨찾기와 노선도를 번갈아 눌러도 뒤로가기 한 번이면 처음 화면이다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => const FavoritesScreen(),
                  ),
                ),
                child: const Text('처음 화면'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('처음 화면'));
    await tester.pumpAndSettle();
    expect(find.byType(FavoritesScreen), findsOneWidget);

    // 가려진 화면까지 센다: 아래에 남아 있으면 쌓인 것이다.
    final favorites = find.byType(FavoritesScreen, skipOffstage: false);
    final map = find.byType(SubwayMapScreen, skipOffstage: false);

    // 즐겨찾기 화면에서 '노선도'는 하단 메뉴에만 있고, 노선도 화면에서 '즐겨찾기'도 하단 메뉴에만 있다.
    await tester.tap(find.text('노선도'));
    await tester.pumpAndSettle();
    expect(map, findsOneWidget);
    expect(favorites, findsNothing);

    await tester.tap(find.text('즐겨찾기'));
    await tester.pumpAndSettle();
    expect(favorites, findsOneWidget);
    expect(map, findsNothing);

    await tester.tap(find.text('노선도'));
    await tester.pumpAndSettle();
    expect(map, findsOneWidget);
    expect(favorites, findsNothing);

    await tester.tap(find.byTooltip('뒤로가기'));
    await tester.pumpAndSettle();
    expect(find.text('처음 화면'), findsOneWidget);
    expect(map, findsNothing);
    expect(favorites, findsNothing);
  });
}
