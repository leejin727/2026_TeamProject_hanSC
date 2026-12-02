// 모임 상황과 주변 시설 종류의 화면 이름·아이콘 (2026-12-02, 교수님 피드백 반영).
//
// 상황마다 어떤 시설 종류를 보여 줄지(상황 → 종류 표)는 서버에만 있다 (backend/app/places/situations.py).
// 앱은 고를 수 있는 상황 값과 화면 이름만 알고, 시설은 서버가 준 순서대로 보여 준다.
// 화면 이름은 한국어로 적고, 다른 언어는 AppStrings가 번역한다.
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 처음 고른 상황이자, 상황 없이 저장된 예전 즐겨찾기를 열 때 쓰는 값.
const defaultSituation = 'default';

/// 모임 상황 8개: 서버에 보내는 값 → 화면 이름(한국어). 이 순서로 보여 준다.
const meetingSituations = <String, String>{
  'default': '기본',
  'family_event': '결혼식·돌잔치·가족행사',
  'celebration': '생일·집들이·축하 모임',
  'drinks': '회식·술자리·뒤풀이',
  'study': '스터디·팀플·회의',
  'date': '데이트·소개팅·기념일',
  'travel': '관광·쇼핑·여행',
  'errands': '병원·관공서·은행 업무',
};

/// 상황의 화면 이름(한국어). 모르는 값이면 '기본'.
String meetingSituationLabel(String situation) =>
    meetingSituations[situation] ?? meetingSituations[defaultSituation]!;

/// 시설 종류(서버의 category 값) → 화면 이름(한국어).
/// restroom은 예전 서버(배포 전)가 보내는 종류라서 남겨 둔다.
const facilityKindNames = <String, String>{
  'cafe': '카페',
  'restaurant': '음식점',
  'convenience_store': '편의점',
  'pharmacy': '약국',
  'bank': '은행·ATM',
  'parking': '주차장',
  'mart': '대형마트',
  'hospital': '병원',
  'public_office': '공공기관',
  'attraction': '관광명소',
  'florist': '꽃집',
  'bakery': '베이커리',
  'bar': '술집',
  'karaoke': '노래방',
  'study_cafe': '스터디카페',
  'print_shop': '인쇄·복사',
  'cinema': '영화관',
  'shopping': '쇼핑',
  'currency_exchange': '환전소',
  'luggage_storage': '물품보관함',
  'restroom': '화장실',
};

/// 시설 종류의 화면 이름(한국어). 모르는 종류면 '주변 시설'.
String facilityKindLabel(String category) =>
    facilityKindNames[category] ?? '주변 시설';

/// 시설 종류의 아이콘. 모르는 종류면 위치 표시.
IconData facilityIcon(String category) => switch (category) {
  'cafe' => Icons.local_cafe_outlined,
  'restaurant' => Icons.restaurant_outlined,
  'convenience_store' => Icons.local_convenience_store_outlined,
  'pharmacy' => Icons.local_pharmacy_outlined,
  'bank' => Icons.account_balance_outlined,
  'parking' => Icons.local_parking_outlined,
  'mart' => Icons.shopping_cart_outlined,
  'hospital' => Icons.local_hospital_outlined,
  'public_office' => Icons.location_city_outlined,
  'attraction' => Icons.attractions_outlined,
  'florist' => Icons.local_florist_outlined,
  'bakery' => Icons.bakery_dining_outlined,
  'bar' => Icons.sports_bar_outlined,
  'karaoke' => Icons.mic_outlined,
  'study_cafe' => Icons.menu_book_outlined,
  'print_shop' => Icons.print_outlined,
  'cinema' => Icons.movie_outlined,
  'shopping' => Icons.shopping_bag_outlined,
  'currency_exchange' => Icons.currency_exchange_outlined,
  'luggage_storage' => Icons.luggage_outlined,
  'restroom' => Icons.wc_outlined,
  _ => Icons.place_outlined,
};

/// 걸어서 몇 분인지. 1분에 67m로 올림하고, 아주 가까워도 1분으로 보여 준다 (서버 AI 시설 안내와 같은 계산).
int walkMinutes(int meters) => math.max(1, (meters / 67).ceil());
