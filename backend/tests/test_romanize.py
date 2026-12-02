"""가게 이름 로마자 표기 테스트 (app/places/romanize.py, 국어의 로마자 표기법).

예시는 지시문(2026-12-02)과 표기법 고시의 보기에서 골랐다.
"""

import pytest

from app.places.romanize import romanize


@pytest.mark.parametrize("name, expected", [
    # 지시문의 예
    ("먹골숯불갈비", "Meokgolsutbulgalbi"),
    ("먹골 숯불갈비", "Meokgol Sutbulgalbi"),  # 띄어쓰기는 원래 이름을 따르고 단어마다 첫 글자를 대문자로
    # 영문·숫자·기호는 그대로
    ("GS25 먹골역점", "GS25 Meokgollyeokjeom"),
    ("스타벅스 먹골DT점", "Seutabeokseu MeokgolDTjeom"),  # 영문 바로 뒤의 한글은 단어 첫 글자가 아니다
    ("종로3가", "Jongno3ga"),
    ("(주)먹골", "(Ju)Meokgol"),
])
def test_names_from_the_work_order(name, expected):
    assert romanize(name) == expected


@pytest.mark.parametrize("name", ["Starbucks", "7-ELEVEN", "CU", "", "  "])
def test_name_without_hangul_is_none(name):
    assert romanize(name) is None


@pytest.mark.parametrize("name, expected", [
    ("설악", "Seorak"),                 # 연음
    ("국민은행", "Gungmineunhaeng"),     # 비음화 + 연음
    ("백마", "Baengma"),                # 비음화
    ("종로", "Jongno"),
    ("왕십리", "Wangsimni"),
    ("독립문", "Dongnimmun"),
    ("청량리", "Cheongnyangni"),
    ("신라", "Silla"),                  # 유음화
    ("별내", "Byeollae"),
    ("울릉", "Ulleung"),
    ("대관령", "Daegwallyeong"),
    ("같이", "Gachi"),                  # 구개음화
    ("해돋이", "Haedoji"),
    ("좋고", "Joko"),                   # ㅎ + ㄱ → 거센소리
    ("좋은", "Joeun"),                  # ㅎ 탈락
    ("집현전", "Jiphyeonjeon"),          # 명사에서 ㅂ 뒤의 ㅎ은 적는다
    ("압구정", "Apgujeong"),             # 된소리는 적지 않는다
    ("닭갈비", "Dakgalbi"),              # 겹받침
    ("없어", "Eopseo"),
])
def test_sound_changes_that_the_rules_write(name, expected):
    assert romanize(name) == expected


@pytest.mark.parametrize("name, expected", [
    ("모란역", "Morannyeok"),               # [모란녁]
    ("먹골역점", "Meokgollyeokjeom"),        # [먹꼴력쩜]
    ("서울역앞", "Seoullyeogap"),
    ("교대역점", "Gyodaeyeokjeom"),          # 앞 음절에 받침이 없으면 덧나지 않는다
    ("튼튼약국", "Teunteunnyakguk"),
    ("온누리약국", "Onnuriyakguk"),
])
def test_n_insertion_only_for_station_and_pharmacy_names(name, expected):
    assert romanize(name) == expected


@pytest.mark.parametrize("name, expected", [
    ("학여울", "Hagyeoul"),   # 표기법은 Hangnyeoul (ㄴ 첨가) — "역"·"약국" 말고는 반영하지 못함
    ("신문로", "Sinmullo"),   # 표기법은 Sinmunno (유음화의 예외) — 반영하지 못함
])
def test_known_limits_stay_as_documented(name, expected):
    # 한계는 romanize.py 위쪽 설명과 ASSUMPTIONS.md에 적어 두었다. 고치면 이 테스트와 문서를 같이 바꾼다.
    assert romanize(name) == expected
