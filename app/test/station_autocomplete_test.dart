import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:subway_app/api/api_client.dart';
import 'package:subway_app/widgets/language_selector.dart';
import 'package:subway_app/widgets/station_autocomplete.dart';

import 'api_client_test.dart' show jsonResponse, stationsEn, stationsKo;

void main() {
  testWidgets('역 후보를 누르면 이름을 입력하고 직접 검색도 할 수 있다', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    addTearDown(() => LanguageSettings.selected.value = AppLanguage.korean);
    final submitted = <String>[];
    var offline = false;
    ApiClient makeApi() => ApiClient(
      baseUrl: 'http://test',
      client: MockClient((request) async {
        if (offline) {
          return jsonResponse({
            'error': {'code': 'INTERNAL_ERROR', 'message': 'unavailable'},
          }, 503);
        }
        return jsonResponse(
          request.url.queryParameters['lang'] == 'ko' ? stationsKo : stationsEn,
        );
      }),
    );
    final api = makeApi();

    Future<void> openField(ApiClient api) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StationAutocomplete(
              key: ObjectKey(api),
              api: api,
              controller: controller,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(hintText: '역 입력'),
              onSubmitted: submitted.add,
            ),
          ),
        ),
      );
    }

    await openField(api);
    await tester.enterText(find.byType(TextField), '신도');
    await tester.pumpAndSettle();
    expect(find.text('신도림'), findsOneWidget);
    await tester.tap(find.text('신도림'));
    await tester.pumpAndSettle();
    expect(controller.text, '신도림');
    expect(submitted, isEmpty);
    expect(find.byType(InkWell), findsNothing);

    LanguageSettings.selected.value = AppLanguage.english;
    await tester.enterText(find.byType(TextField), '신도');
    await tester.pumpAndSettle();
    expect(find.text('Sindorim'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(controller.text, 'Sindorim');
    expect(submitted, isEmpty);

    await tester.enterText(find.byType(TextField), '101');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(submitted, ['Sindorim']);

    offline = true;
    await openField(makeApi());
    await tester.enterText(find.byType(TextField), '직접 입력');
    await tester.pumpAndSettle();
    expect(find.byType(InkWell), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(submitted, ['Sindorim', '직접 입력']);
    await tester.pumpWidget(const SizedBox());
  });
}
