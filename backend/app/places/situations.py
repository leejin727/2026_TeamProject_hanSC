"""모임 상황 8개와 시설 종류 20개 (data/extra/ASSUMPTIONS.md "주변 시설", 2026-12-02).

교수님 피드백: 모임 상황을 고르면 추천역 주변에 보여 줄 시설이 그 상황에 맞게 바뀌어야 한다.
상황은 시설 종류만 바꾼다. 추천역을 고르는 계산(POST /meeting-station)은 바꾸지 않는다.

이 표는 서버에서 여기 한 곳에만 둔다. 앱은 서버가 준 순서대로 보여 준다.
앱 화면에 쓰는 상황·종류 이름(6개 언어)은 앱의 번역 파일에 따로 있다.
"""

from dataclasses import dataclass

from app.errors import AppError

DEFAULT_SITUATION = "default"  # situation을 안 보내면 이것

# 상황 → 보여 줄 시설 종류 (이 순서로 보여 준다)
SITUATIONS: dict[str, tuple[str, ...]] = {
    "default": ("cafe", "restaurant", "convenience_store", "pharmacy"),
    "family_event": ("florist", "bank", "parking", "cafe"),
    "celebration": ("bakery", "florist", "mart", "restaurant"),
    "drinks": ("bar", "restaurant", "karaoke", "convenience_store"),
    "study": ("study_cafe", "cafe", "print_shop", "convenience_store"),
    "date": ("restaurant", "cafe", "cinema", "florist"),
    "travel": ("attraction", "shopping", "currency_exchange", "luggage_storage"),
    "errands": ("hospital", "pharmacy", "bank", "public_office"),
}

# 상황 이름 (한국어, 영어). AI 시설 안내 프롬프트와 확인 스크립트(scripts/check_places.py)에 쓴다.
SITUATION_NAMES: dict[str, tuple[str, str]] = {
    "default": ("기본", "general meet-up"),
    "family_event": ("결혼식·돌잔치·가족행사", "wedding, first-birthday party or family event"),
    "celebration": ("생일·집들이·축하 모임", "birthday, housewarming or celebration"),
    "drinks": ("회식·술자리·뒤풀이", "team dinner, drinks or after-party"),
    "study": ("스터디·팀플·회의", "study group, team project or meeting"),
    "date": ("데이트·소개팅·기념일", "date, blind date or anniversary"),
    "travel": ("관광·쇼핑·여행", "sightseeing, shopping or travel"),
    "errands": ("병원·관공서·은행 업무", "hospital, government office or bank errands"),
}


@dataclass(frozen=True)
class Kind:
    """시설 종류 하나와 카카오에서 찾는 방법. category와 keywords 중 하나만 쓴다.

    match·exclude는 카카오가 장소마다 주는 분류 이름(category_name, 예: "가정,생활 > 꽃집,꽃배달")으로 거르는 말이다.
    키워드 검색은 가게 이름에 그 말만 들어가도 나온다. 2026-12-02 실제로 불러 보니 "쇼핑몰"에는 인터넷쇼핑몰 사무실이,
    "백화점"에는 "○○주방백화점" 같은 가게가, 병원(HP8)에는 동물병원이 섞여 나와서 거르기로 했다.
    """

    name_ko: str
    name_en: str
    category: str | None = None  # 카카오 카테고리 그룹 코드 (예: CE7 카페)
    keywords: tuple[str, ...] = ()  # 키워드 검색. 앞의 말로 찾아서 쓸 곳이 없으면 다음 말로 찾는다
    match: tuple[str, ...] = ()  # 분류 이름에 이 중 하나가 있어야 쓴다 (비우면 거르지 않음)
    exclude: tuple[str, ...] = ()  # 분류 이름에 이 중 하나가 있으면 뺀다


KINDS: dict[str, Kind] = {
    "cafe": Kind("카페", "cafe", category="CE7"),
    "restaurant": Kind("음식점", "restaurant", category="FD6"),
    "convenience_store": Kind("편의점", "convenience store", category="CS2"),
    "pharmacy": Kind("약국", "pharmacy", category="PM9"),
    "bank": Kind("은행·ATM", "bank or ATM", category="BK9"),
    "parking": Kind("주차장", "parking lot", category="PK6"),
    "mart": Kind("대형마트", "supermarket", category="MT1"),
    "hospital": Kind("병원", "hospital or clinic", category="HP8", exclude=("동물병원",)),
    "public_office": Kind("공공기관", "public office", category="PO3"),
    "attraction": Kind("관광명소", "tourist attraction", category="AT4"),
    "florist": Kind("꽃집", "florist", keywords=("꽃집",), match=("꽃집",)),
    "bakery": Kind("베이커리", "bakery", keywords=("베이커리",), match=("베이커리",)),
    "bar": Kind("술집", "bar or pub", keywords=("술집",), match=("술집",)),
    "karaoke": Kind("노래방", "karaoke room", keywords=("노래방",), match=("노래방",)),
    "study_cafe": Kind("스터디카페", "study cafe", keywords=("스터디카페",), match=("스터디카페",)),
    "print_shop": Kind("인쇄·복사", "print and copy shop", keywords=("복사", "인쇄"), match=("인쇄", "복사")),
    "cinema": Kind("영화관", "cinema", keywords=("영화관",), match=("영화관",)),
    "shopping": Kind("쇼핑", "shopping", keywords=("백화점", "쇼핑몰", "시장"),
                     match=("백화점", "쇼핑몰", "아울렛", "시장"), exclude=("인터넷쇼핑몰", "통신판매")),
    "currency_exchange": Kind("환전소", "currency exchange", keywords=("환전",), match=("환전",)),
    "luggage_storage": Kind("물품보관함", "luggage lockers", keywords=("물품보관함",), match=("보관",)),
}


def check_situation(situation: str, field: str = "situation") -> None:
    """모르는 상황이면 400 VALIDATION_ERROR (지원 목록을 함께 준다. lang 검사와 같은 모양)."""
    if situation not in SITUATIONS:
        raise AppError(400, "VALIDATION_ERROR", f"지원하지 않는 모임 상황입니다: {situation}",
                       {"field": field, "supported": list(SITUATIONS)})
