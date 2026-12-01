"""역 주변 시설 찾기: 역 위치 → 상황에 맞는 종류별 검색 → 응답 모양 (2026-12-02).

우리 노선도는 가상이고 역 이름만 실제 서울 역에서 빌렸다. 그래서 이름이 같은 실제 역의 주변을 찾는다.
요청 한 번에 카카오를 5번쯤 부른다 (역 1번 + 종류 4번). 종류 4번은 동시에 부른다.
카카오 응답은 저장하지 않는다. 같은 역을 다시 물어도 다시 부른다.
"""

import logging
import math
from concurrent.futures import ThreadPoolExecutor

from app.ai.prompts import LANGUAGES
from app.api.common import check_station, station_ref
from app.config import MissingSettingError
from app.errors import AppError
from app.places import kakao
from app.places.katakana import katakana
from app.places.romanize import romanize
from app.places.situations import KINDS, SITUATIONS, check_situation
from app.routing.graph_builder import Network

logger = logging.getLogger("subfit")

FACILITY_LANGS = tuple(LANGUAGES)  # ko, en, ja, zh-Hans, zh-Hant, vi (역 이름 표시 언어)
PER_KIND = 2  # 종류마다 역에서 가까운 순서로 최대 몇 곳 (목록은 최대 4종류 × 이 값)
RADIUS_M = 800  # 역에서 이 거리(미터) 안만 찾는다. 안에 없으면 그 종류는 건너뛴다
SEARCH_SIZE = 15  # 한 번에 받는 장소 수 (카카오 최대). 분류로 거르거나 다른 종류와 겹친 곳을 빼고도 채우려고
STATION_CATEGORY = "SW8"  # 카카오 카테고리: 지하철역
REGIONS = ("서울", "경기", "인천")  # 같은 이름의 역이 여러 곳이면 주소가 이 순서로 먼저 맞는 것
WALK_M_PER_MIN = 67  # 도보 1분에 67m (앱과 같은 값). AI 시설 안내의 도보 시간에 쓴다


def facilities(network: Network, station_id: str, lang: str, situation: str) -> dict:
    """GET /stations/{station_id}/facilities 응답 (docs/api-spec.md 4-1장)."""
    if lang not in FACILITY_LANGS:
        raise AppError(400, "VALIDATION_ERROR", f"지원하지 않는 언어입니다: {lang}",
                       {"field": "lang", "supported": list(FACILITY_LANGS)})
    check_situation(situation)
    check_station(network, station_id)  # 없는 역 → 400 STATION_NOT_FOUND

    items = nearby_facilities(network, station_id, situation)
    # 역 이름 데이터는 한국어·영어만 있다. 다른 언어로 볼 때는 영어 이름을 보여 준다.
    station = station_ref(network, station_id, "ko" if lang == "ko" else "en")
    # detail·ai_generated·cached는 이미 설치된 예전 앱이 깨지지 않도록 남긴다
    return {"station": station, "situation": situation, "facilities": items,
            "source": "kakao", "ai_generated": False, "cached": False}


def nearby_facilities(network: Network, station_id: str, situation: str) -> list[dict]:
    """[situation]에 맞는 시설 목록. 역 위치를 못 찾으면 빈 목록 (오류가 아니다).

    카카오 키가 없거나 호출이 실패하면 503 PLACES_UNAVAILABLE. 원인은 서버 로그에만 남긴다.
    """
    name_ko = network.names[station_id][0]
    try:
        return collect(name_ko, situation)
    except (MissingSettingError, kakao.PlacesUnavailableError) as e:
        logger.warning("주변 시설 불러오기 실패: %s", e)  # 키 이름이나 오류 종류만. 키 값·응답 내용은 없다
        raise AppError(503, "PLACES_UNAVAILABLE", "지금은 주변 시설 정보를 불러올 수 없습니다") from None


def collect(name_ko: str, situation: str) -> list[dict]:
    """역 이름으로 위치를 찾고, 상황의 종류마다 가까운 곳을 모은다. 표의 종류 순서, 종류 안에서는 가까운 순서."""
    where = find_station(name_ko)
    if where is None:
        return []
    x, y = where
    kinds = SITUATIONS[situation]
    with ThreadPoolExecutor(max_workers=len(kinds)) as pool:  # 종류 4번은 동시에 부른다
        found = list(pool.map(lambda kind_id: search_kind(kind_id, x, y), kinds))

    items: list[dict] = []
    seen: set[str] = set()  # 같은 곳이 두 종류에 나오면(예: 음식점이자 술집) 앞 종류에만 보여 준다
    for kind_id, docs in zip(kinds, found):
        picked = 0
        for doc in docs:
            if picked == PER_KIND:
                break
            name = str(doc.get("place_name") or "").strip()
            place = str(doc.get("id") or doc.get("place_url") or name)
            if not name or place in seen:
                continue
            seen.add(place)
            items.append(_facility(kind_id, name, doc, x, y))
            picked += 1
    return items


def station_query(name_ko: str) -> str:
    """카카오에서 찾을 역 이름. 끝에 "역"이 없으면 붙인다 (먹골 → 먹골역, 서울역 → 서울역)."""
    return name_ko if name_ko.endswith("역") else f"{name_ko}역"


def find_station(name_ko: str) -> tuple[str, str] | None:
    """이름이 같은 실제 지하철역의 좌표 (x=경도, y=위도). 못 찾으면 None.

    장소 이름이 "○○역"으로 시작하는 결과만 보고(예: "먹골역 7호선"), 여러 개면 주소가 서울 > 경기 > 인천
    순서로 먼저 맞는 것을 고른다. 세 곳 밖의 같은 이름 역(예: 부산)은 쓰지 않는다.
    """
    query = station_query(name_ko)
    docs = kakao.keyword(query, category_group_code=STATION_CATEGORY, size=15)
    candidates = [d for d in docs if str(d.get("place_name") or "").startswith(query) and d.get("x") and d.get("y")]
    for region in REGIONS:
        for doc in candidates:
            if str(doc.get("address_name") or "").startswith(region):
                return str(doc["x"]), str(doc["y"])
    return None


def search_kind(kind_id: str, x: str, y: str) -> list[dict]:
    """시설 종류 하나를 역 좌표 주변 RADIUS_M 안에서 가까운 순서로 찾는다. 그 종류로 쓸 수 있는 곳만 돌려준다.

    카테고리 종류는 카테고리 검색, 나머지는 키워드 검색. 키워드가 여러 개면 쓸 곳이 나올 때까지 차례로.
    """
    kind = KINDS[kind_id]
    near = {"x": x, "y": y, "radius": RADIUS_M, "sort": "distance", "size": SEARCH_SIZE}
    if kind.category:
        return [doc for doc in kakao.category(kind.category, **near) if _fits(kind_id, doc)]
    for word in kind.keywords:
        docs = [doc for doc in kakao.keyword(word, **near) if _fits(kind_id, doc)]
        if docs:
            return docs
    return []


def _fits(kind_id: str, doc: dict) -> bool:
    """카카오 분류 이름(category_name)으로 그 종류에 맞는 곳인지 본다 (situations.Kind의 match·exclude)."""
    kind = KINDS[kind_id]
    category_name = str(doc.get("category_name") or "")
    if kind.match and not any(word in category_name for word in kind.match):
        return False
    return not any(word in category_name for word in kind.exclude)


def walk_minutes(distance_m: int) -> int:
    """도보 시간(분). 1분에 67m로 올림 (앱과 같은 계산)."""
    return max(1, math.ceil(distance_m / WALK_M_PER_MIN))


def _facility(kind_id: str, name: str, doc: dict, x: str, y: str) -> dict:
    distance = _distance_m(doc, x, y)
    return {
        "category": kind_id,
        "name": name,  # 한국어 그대로
        "name_romanized": romanize(name),  # 한글이 없으면 None
        "name_katakana": katakana(name),  # 일본어 화면용 읽는 법. 한글이 없으면 None
        "distance_m": distance,
        "detail": f"{distance} m",  # 예전 앱은 이 글자를 보여 준다
        "place_url": doc.get("place_url") or None,
    }


def _distance_m(doc: dict, x: str, y: str) -> int:
    """카카오가 준 거리(미터, 글자). 없으면 두 좌표로 계산한다."""
    distance = str(doc.get("distance") or "").strip()
    if distance.isdigit():
        return int(distance)
    try:
        lon1, lat1, lon2, lat2 = map(math.radians, (float(x), float(y), float(doc["x"]), float(doc["y"])))
    except (KeyError, TypeError, ValueError):
        return 0
    # 하버사인 공식 (지구 반지름 6,371km)
    a = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lon2 - lon1) / 2) ** 2
    return round(2 * 6_371_000 * math.asin(math.sqrt(a)))
