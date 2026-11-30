import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../localization/app_strings.dart';

enum AppLanguage {
  korean('ko', '한국어'),
  english('en', 'English'),
  japanese('ja', '日本語'),
  chineseSimplified('zh-Hans', '中文(简体)'),
  chineseTraditional('zh-Hant', '中文(繁體)'),
  vietnamese('vi', 'Tiếng Việt');

  const AppLanguage(this.code, this.label);

  final String code;
  final String label;
}

// 모든 화면이 같은 언어를 사용하고, 다음 실행에도 선택을 유지합니다.
class LanguageSettings {
  LanguageSettings._();

  static final ValueNotifier<AppLanguage> selected = ValueNotifier<AppLanguage>(
    AppLanguage.korean,
  );

  static const _storageKey = 'app_language_v1';
  static SharedPreferencesAsync? _storage;
  static Future<void> _pending = Future<void>.value();

  static Future<bool> initialize({SharedPreferencesAsync? storage}) async {
    try {
      _storage = storage ?? _storage ?? SharedPreferencesAsync();
      final code = await _storage!.getString(_storageKey);
      selected.value = AppLanguage.values.firstWhere(
        (language) => language.code == code,
        orElse: () => AppLanguage.korean,
      );
      return true;
    } catch (_) {
      // 읽기 실패가 앱 시작을 막거나 기존 저장값을 지우지 않게 합니다.
      return false;
    }
  }

  static Future<bool> select(AppLanguage language) {
    // 연속으로 선택해도 마지막으로 고른 언어가 저장됩니다.
    final result = _pending.then((_) async {
      try {
        _storage ??= SharedPreferencesAsync();
        await _storage!.setString(_storageKey, language.code);
        selected.value = language;
        return true;
      } catch (_) {
        // 저장에 실패하면 현재 언어를 유지합니다.
        return false;
      }
    });
    _pending = result.then<void>((_) {});
    return result;
  }
}

class LanguageSelector extends StatelessWidget {
  const LanguageSelector({super.key});

  static const _navy = Color(0xFF152952);
  static const _border = Color(0xFFD2DAE6);
  static const _lightBackground = Color(0xFFF0F5F8);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppLanguage>(
      valueListenable: LanguageSettings.selected,
      builder: (context, selectedLanguage, child) {
        return PopupMenuButton<AppLanguage>(
          tooltip: AppStrings.text('언어 선택', language: selectedLanguage),
          position: PopupMenuPosition.under,
          offset: const Offset(0, 4),
          color: Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 2,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 132, maxWidth: 160),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: _border),
          ),
          onSelected: (language) async {
            final saved = await LanguageSettings.select(language);
            if (!context.mounted || saved) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  AppStrings.text('언어 설정을 저장하지 못했습니다. 다시 시도해 주세요.'),
                ),
              ),
            );
          },
          itemBuilder: (context) {
            // 선택한 언어는 상단 버튼에 표시하고,
            // 메뉴에는 나머지 언어를 표시합니다.
            return AppLanguage.values
                .where((language) => language != selectedLanguage)
                .map(
                  (language) => PopupMenuItem<AppLanguage>(
                    value: language,
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: _LanguageMenuLabel(label: language.label),
                  ),
                )
                .toList();
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.language, color: _navy, size: 16),
                const SizedBox(width: 6),
                Text(
                  selectedLanguage.label,
                  style: const TextStyle(
                    color: _navy,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(Icons.keyboard_arrow_down, color: _navy, size: 16),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _LanguageMenuLabel extends StatefulWidget {
  const _LanguageMenuLabel({required this.label});

  final String label;

  @override
  State<_LanguageMenuLabel> createState() => _LanguageMenuLabelState();
}

class _LanguageMenuLabelState extends State<_LanguageMenuLabel> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        setState(() {
          _hovered = true;
        });
      },
      onExit: (_) {
        setState(() {
          _hovered = false;
        });
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: _hovered
              ? LanguageSelector._lightBackground
              : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          widget.label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: LanguageSelector._navy,
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
