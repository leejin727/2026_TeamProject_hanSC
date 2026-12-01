"""가게 이름 가타카나 읽는 법 테스트 (app/places/katakana.py, 일본어 화면용).

공식 표기법이 없어서, 일본 매체에서 흔히 쓰는 한국 지명의 가타카나 표기와 같게 나오는지 본다.
"""

import pytest

from app.places.katakana import katakana


@pytest.mark.parametrize("name, expected", [
    # 서울의 잘 알려진 지명 (낱말 첫머리는 맑게, 울림소리 뒤는 흐리게, 받침 ㄴ·ㅇ은 ン)
    ("명동", "ミョンドン"),
    ("동대문", "トンデムン"),
    ("인사동", "インサドン"),
    ("강남", "カンナム"),
    ("신촌", "シンチョン"),
    ("이태원", "イテウォン"),
    ("서울", "ソウル"),
    ("부산", "プサン"),
    ("광주", "クァンジュ"),
    ("대구", "テグ"),
    ("홍대", "ホンデ"),
    # 소리 바뀜 (로마자와 같은 규칙을 먼저 적용)
    ("종로", "チョンノ"),          # 비음화
    ("왕십리", "ワンシムニ"),
    ("설날", "ソルラル"),          # 유음화
    ("백화점", "ペクァジョム"),     # ㄱ + ㅎ → 거센소리
    # ㄱ·ㄷ·ㅂ 받침 뒤의 자음 → ッ
    ("먹골", "モッコル"),
    ("압구정", "アックジョン"),
    ("건대입구", "コンデイック"),
    ("아빠", "アッパ"),            # 모음 뒤 된소리
    # 모음
    ("의정부", "ウィジョンブ"),
    ("희망", "ヒマン"),
    ("계란", "ケラン"),
])
def test_well_known_place_names(name, expected):
    assert katakana(name) == expected


@pytest.mark.parametrize("name, expected", [
    ("먹골숯불갈비", "モッコルスップルガルビ"),
    ("먹골 숯불갈비", "モッコル スップルガルビ"),  # 띄어쓰기는 원래 이름을 따른다
    ("GS25 먹골역점", "GS25 モッコルリョッチョム"),  # 영문·숫자는 그대로
])
def test_shop_names(name, expected):
    assert katakana(name) == expected


@pytest.mark.parametrize("name", ["Starbucks", "CU", "", "  "])
def test_name_without_hangul_is_none(name):
    assert katakana(name) is None
