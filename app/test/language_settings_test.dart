import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:subway_app/widgets/language_selector.dart';

class _MemoryStorage implements SharedPreferencesAsync {
  final values = <String, String>{};
  final failures = <String, bool>{};

  @override
  Future<String?> getString(String key) async {
    if (failures['read'] == true) throw StateError('read failed');
    return values[key];
  }

  @override
  Future<void> setString(String key, String value) async {
    if (failures['write'] == true) throw StateError('write failed');
    values[key] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _MemoryStorage storage;

  setUp(() async {
    storage = _MemoryStorage();
    await LanguageSettings.initialize(storage: storage);
  });

  tearDown(() => LanguageSettings.selected.value = AppLanguage.korean);

  test('저장된 설정이 없는 첫 실행은 한국어다', () {
    expect(LanguageSettings.selected.value, AppLanguage.korean);
  });

  test('모든 지원 언어를 저장하고 다시 불러올 수 있다', () async {
    for (final language in AppLanguage.values) {
      expect(await LanguageSettings.select(language), isTrue);
      LanguageSettings.selected.value = AppLanguage.korean;
      expect(await LanguageSettings.initialize(), isTrue);
      expect(LanguageSettings.selected.value, language);
    }
  });

  test('지원하지 않는 저장값은 한국어로 표시한다', () async {
    await LanguageSettings.select(AppLanguage.english);
    storage.values.updateAll((key, value) => 'unknown');
    expect(await LanguageSettings.initialize(), isTrue);
    expect(LanguageSettings.selected.value, AppLanguage.korean);
  });

  test('빠르게 언어를 바꿔도 마지막 선택이 저장된다', () async {
    await Future.wait([
      LanguageSettings.select(AppLanguage.english),
      LanguageSettings.select(AppLanguage.japanese),
      LanguageSettings.select(AppLanguage.vietnamese),
    ]);
    await LanguageSettings.initialize();
    expect(LanguageSettings.selected.value, AppLanguage.vietnamese);
  });

  test('읽기에 실패해도 예외가 나지 않고 저장값을 보존한다', () async {
    await LanguageSettings.select(AppLanguage.english);
    storage.failures['read'] = true;
    expect(await LanguageSettings.initialize(), isFalse);
    storage.failures['read'] = false;
    expect(await LanguageSettings.initialize(), isTrue);
    expect(LanguageSettings.selected.value, AppLanguage.english);
  });

  test('저장 실패 시 현재 언어를 유지하고 재시도할 수 있다', () async {
    storage.failures['write'] = true;
    expect(await LanguageSettings.select(AppLanguage.english), isFalse);
    expect(LanguageSettings.selected.value, AppLanguage.korean);
    storage.failures['write'] = false;
    expect(await LanguageSettings.select(AppLanguage.english), isTrue);
    await LanguageSettings.initialize();
    expect(LanguageSettings.selected.value, AppLanguage.english);
  });

  testWidgets('언어 메뉴 선택을 저장하고 실패하면 안내한다', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: LanguageSelector())),
    );
    await tester.tap(find.byType(PopupMenuButton<AppLanguage>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    // 앞선 일반 테스트에서 이어진 저장 큐의 비동기 작업도 완료시킵니다.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(LanguageSettings.selected.value, AppLanguage.english);
    expect(storage.values.values.single, 'en');

    storage.failures['write'] = true;
    await tester.tap(find.byType(PopupMenuButton<AppLanguage>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日本語'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(LanguageSettings.selected.value, AppLanguage.english);
    expect(
      find.text('Unable to save the language setting. Please try again.'),
      findsOneWidget,
    );
  });
}
