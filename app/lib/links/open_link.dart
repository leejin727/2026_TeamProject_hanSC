// 바깥 앱(브라우저, 카카오맵 앱)으로 주소를 연다 (url_launcher 패키지, 2026-12-02).
// 모임역 결과의 주변 시설 줄을 누르면 카카오맵 장소 페이지를 연다.
import 'package:url_launcher/url_launcher.dart';

/// 주소를 바깥 앱으로 연다. 열었으면 true. http·https 주소만 연다 (서버가 준 값이라 다른 모양은 열지 않는다).
/// 테스트에서는 이 변수를 가짜 함수로 바꾼다 (진짜 브라우저를 열지 않게).
Future<bool> Function(Uri uri) openExternalLink = _launch;

Future<bool> _launch(Uri uri) async {
  if (uri.scheme != 'https' && uri.scheme != 'http') return false;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on Exception {
    return false; // 열 수 있는 앱이 없음 등
  }
}
