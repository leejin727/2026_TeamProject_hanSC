// 말을 글자로 바꾸는 창구. 휴대폰에 들어 있는 음성 인식을 쓴다 (speech_to_text 패키지).
//
// 목소리는 휴대폰의 음성 인식 서비스(구글·애플)가 처리하고, 앱은 바뀐 글자만 받는다.
// 우리 서버에는 목소리가 가지 않는다 (data/extra/ASSUMPTIONS.md "챗봇").
// 챗봇 화면은 [VoiceInput]만 알고, 테스트에서는 가짜로 바꿔 끼운다.
import 'dart:async';

import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// 듣기를 시작하려 했을 때의 결과.
enum VoiceStart {
  /// 듣기 시작함
  listening,

  /// 마이크(또는 음성 인식) 권한을 받지 못함
  denied,

  /// 이 기기에서는 음성 인식을 쓸 수 없음
  unavailable,
}

/// 듣기가 끝난 까닭.
enum VoiceEnd {
  /// 끝까지 들음 (말이 없었을 수도 있다)
  done,

  /// 듣다가 실패함: 알아듣지 못함, 시간 초과, 연결 문제 등
  failed,

  /// 그 언어의 음성 인식을 쓸 수 없음
  unavailable,
}

abstract class VoiceInput {
  /// 듣기를 시작한다. [language]는 'ko'(한국어) 또는 'en'(영어).
  /// 말하는 동안 [onWords]로 지금까지 알아들은 말 전체를 여러 번 알려 주고,
  /// 듣기가 저절로 끝나면 [onEnd]를 한 번 부른다. [VoiceStart.listening]이 아니면 둘 다 부르지 않는다.
  Future<VoiceStart> start({
    required String language,
    required void Function(String words) onWords,
    required void Function(VoiceEnd end) onEnd,
  });

  /// 듣기를 멈춘다. 듣고 있지 않으면 아무 일도 하지 않는다.
  /// 멈춘 뒤에는 그 듣기의 [onWords]·[onEnd]를 더 부르지 않는다.
  Future<void> stop();
}

/// 휴대폰의 음성 인식을 쓰는 진짜 [VoiceInput].
class DeviceVoiceInput implements VoiceInput {
  final _speech = SpeechToText();
  bool _ready = false;

  // 지금 듣기의 콜백. 듣기가 끝나거나 멈추면 비운다 (뒤늦게 오는 결과를 버리려고).
  void Function(String words)? _onWords;
  void Function(VoiceEnd end)? _onEnd;

  @override
  Future<VoiceStart> start({
    required String language,
    required void Function(String words) onWords,
    required void Function(VoiceEnd end) onEnd,
  }) async {
    await stop();

    try {
      if (!_ready) {
        // 블루투스 마이크는 쓰지 않는다: 그러면 마이크 권한 하나만 물어본다.
        _ready = await _speech.initialize(
          onError: _handleError,
          onStatus: _handleStatus,
          options: [SpeechToText.androidNoBluetooth],
        );
        if (!_ready) {
          return await _speech.hasPermission
              ? VoiceStart.unavailable
              : VoiceStart.denied;
        }
      }

      _onWords = onWords;
      _onEnd = onEnd;
      await _speech.listen(
        onResult: (result) => _onWords?.call(result.recognizedWords),
        listenOptions: SpeechListenOptions(
          // 언어 이름표는 붙임표(-)로 잇는 표준 모양으로 넘긴다. 안드로이드, iOS,
          // 브라우저가 모두 받는 모양이다 (밑줄 모양 ko_KR은 브라우저 표준이 아니다).
          localeId: language == 'ko' ? 'ko-KR' : 'en-US',
          partialResults: true,
          cancelOnError: true,
        ),
      );
      return VoiceStart.listening;
    } on Exception {
      // 휴대폰에 음성 인식 서비스가 없거나(예: 구글 앱이 꺼져 있음) 듣기를 시작하지 못함
      _onWords = null;
      _onEnd = null;
      return VoiceStart.unavailable;
    }
  }

  @override
  Future<void> stop() async {
    final listening = _onEnd != null;
    _onWords = null;
    _onEnd = null;
    if (listening) await _close(cancel: false);
  }

  void _handleStatus(String status) {
    // 'done' = 결과를 모두 전달함 (말을 멈췄거나 시간이 다 됨)
    if (status == SpeechToText.doneStatus) _finish(VoiceEnd.done);
  }

  void _handleError(SpeechRecognitionError error) {
    const languageErrors = {
      'error_language_not_supported',
      'error_language_unavailable',
    };
    _finish(
      languageErrors.contains(error.errorMsg)
          ? VoiceEnd.unavailable
          : VoiceEnd.failed,
    );
  }

  void _finish(VoiceEnd end) {
    final onEnd = _onEnd;
    if (onEnd == null) return; // 이미 끝났거나 멈춘 듣기
    _onWords = null;
    _onEnd = null;
    // 듣기가 저절로 끝나도 stop이나 cancel로 마무리하라고 패키지 설명서에 적혀 있다.
    unawaited(_close(cancel: end != VoiceEnd.done));
    onEnd(end);
  }

  Future<void> _close({required bool cancel}) async {
    try {
      cancel ? await _speech.cancel() : await _speech.stop();
    } on Exception {
      // 이미 끝난 듣기를 마무리하다 난 오류는 무시한다.
    }
  }
}

/// 앱 전체가 함께 쓰는 음성 인식.
final VoiceInput voiceInput = DeviceVoiceInput();
