"""GET /stations/{station_id}/facilities 테스트 (카카오 로컬 API로 찾은 실제 장소, 2026-12-02).

진짜 카카오는 부르지 않는다 (CI에는 키가 없다). 실제 HTTP 요청 함수(kakao._send)를 가짜(FakeKakao)로 바꾼다.
가짜 장소 이름·주소·좌표는 모두 지어낸 것이다. 실제 카카오 응답을 복사해 넣지 않는다 (카카오 응답은 저장하지 않기로 함).
"""

import logging
from types import SimpleNamespace

import httpx2
import pytest
from fastapi.testclient import TestClient

from app.ai import explain as ai_explain
from app.db import connection as db_connection
from app.main import app
from app.places import kakao, nearby
from app.places.situations import KINDS, SITUATIONS

KEY = "test-kakao-key"  # 가짜 키

# 역 이름 검색(카테고리 SW8) → 가짜 역. 먹골(701)은 서울, 모란(705)은 경기에 있는 것으로 지어냈다
STATIONS = {
    "먹골역": [{"id": "s701", "place_name": "먹골역 7호선", "address_name": "서울 가상구 가상동 1",
              "x": "127.0001", "y": "37.6001"}],
    "모란역": [{"id": "s705", "place_name": "모란역 8호선", "address_name": "경기 가상시 가상동 2",
              "x": "127.1002", "y": "37.4002"}],
}


def place(pid: str, name: str, distance: int | None, category_name: str = "") -> dict:
    """가짜 장소 하나. category_name은 카카오 분류 이름 모양 (키워드 종류는 이것으로 거른다)."""
    return {"id": pid, "place_name": name, "distance": "" if distance is None else str(distance),
            "place_url": f"https://place.map.kakao.com/{pid}", "x": "127.0001", "y": "37.6001",
            "address_name": "서울 가상구 가상동 3", "category_name": category_name,
            "category_group_code": "", "phone": ""}


# 카테고리 코드나 검색어 → 가까운 순서의 가짜 장소 (지어낸 이름)
PLACES = {
    "CE7": [place("c1", "가나다 커피", 120), place("c2", "라마바 커피", 250), place("c3", "사아자 커피", 400)],
    "FD6": [place("r1", "가나 국밥", 90), place("r2", "다라 분식", 300)],
    "CS2": [place("v1", "모의편의점 먹골역점", 60)],
    "PM9": [place("p1", "가상약국", 200), place("p2", "Test Pharmacy", 700)],
    "꽃집": [place("f1", "가나 꽃집", 150, "가정,생활 > 꽃집,꽃배달")],
    "BK9": [place("b1", "가상은행 먹골지점", 330)],
    "PK6": [],  # 주차장이 반경 안에 없음 → 그 종류는 건너뛴다
}


class FakeKakao:
    """kakao._send(url, params, key)를 흉내 낸다. 부른 기록(calls)과 받은 키(keys)를 남긴다."""

    def __init__(self, stations=None, places=None, error: Exception | None = None, status: int = 200,
                 body: object = None):
        self.stations = STATIONS if stations is None else stations
        self.places = PLACES if places is None else places
        self.error = error
        self.status = status
        self.body = body  # 주면 모양이 틀린 응답으로 쓴다
        self.calls: list[tuple[str, dict]] = []
        self.keys: list[str] = []

    def __call__(self, url, params, key):
        kind = "keyword" if url.endswith("/keyword.json") else "category"
        self.calls.append((kind, dict(params)))
        self.keys.append(key)
        if self.error:
            raise self.error
        if self.status != 200:
            return SimpleNamespace(status_code=self.status, json=lambda: {"message": "가짜 오류 내용"})
        if self.body is not None:
            return SimpleNamespace(status_code=200, json=lambda: self.body)
        if kind == "keyword" and params.get("category_group_code") == "SW8":
            docs = self.stations.get(params["query"], [])
        elif kind == "category":
            docs = self.places.get(params["category_group_code"], [])
        else:
            docs = self.places.get(params["query"], [])
        return SimpleNamespace(status_code=200, json=lambda: {"documents": docs[: params["size"]], "meta": {}})

    def searches(self) -> list[str]:
        """역 찾기를 뺀 시설 검색들 (카테고리 코드나 검색어)."""
        return [p.get("query") or p["category_group_code"] for kind, p in self.calls
                if p.get("category_group_code") != "SW8"]


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


def use_kakao(monkeypatch, **kwargs) -> FakeKakao:
    monkeypatch.setenv("KAKAO_REST_API_KEY", KEY)
    fake = FakeKakao(**kwargs)
    monkeypatch.setattr(kakao, "_send", fake)
    return fake


def get(client, station_id="701", lang="ko", situation=None):
    params = {"lang": lang} if lang else {}
    if situation is not None:
        params["situation"] = situation
    return client.get(f"/stations/{station_id}/facilities", params=params)


def error(response):
    err = response.json()["error"]
    return response.status_code, err["code"], err.get("details")


# ----- 상황·종류 표 -----

def test_eight_situations_each_have_four_kinds_with_a_search_method():
    assert list(SITUATIONS) == ["default", "family_event", "celebration", "drinks",
                                "study", "date", "travel", "errands"]
    for kinds in SITUATIONS.values():
        assert len(kinds) == 4 and len(set(kinds)) == 4
        assert all(k in KINDS for k in kinds)
    assert len(KINDS) == 20
    assert {k for kinds in SITUATIONS.values() for k in kinds} == set(KINDS)  # 20개 모두 어딘가에 쓰인다
    for kind in KINDS.values():
        assert bool(kind.category) != bool(kind.keywords)  # 카테고리와 키워드 중 하나만


# ----- 정상 -----

def test_default_situation_answers_four_kinds_in_order(client, monkeypatch):
    fake = use_kakao(monkeypatch)
    response = get(client)  # situation 생략 → default
    assert response.status_code == 200
    body = response.json()
    assert body["station"] == {"id": "701", "name": "먹골"}
    assert body["situation"] == "default"
    assert (body["source"], body["ai_generated"], body["cached"]) == ("kakao", False, False)
    assert [(f["category"], f["name"]) for f in body["facilities"]] == [
        ("cafe", "가나다 커피"), ("cafe", "라마바 커피"),  # 종류마다 가까운 순서로 2곳까지 (3번째는 빠짐)
        ("restaurant", "가나 국밥"), ("restaurant", "다라 분식"),
        ("convenience_store", "모의편의점 먹골역점"),
        ("pharmacy", "가상약국"), ("pharmacy", "Test Pharmacy"),
    ]
    assert body["facilities"][0] == {
        "category": "cafe",
        "name": "가나다 커피",
        "name_romanized": "Ganada Keopi",
        "name_katakana": "カナダ コピ",  # 일본어 화면용 읽는 법
        "distance_m": 120,
        "detail": "120 m",  # 예전 앱이 보여 주는 글자
        "place_url": "https://place.map.kakao.com/c1",
    }
    assert body["facilities"][4]["name_romanized"] == "Mouipyeonuijeom Meokgollyeokjeom"
    assert body["facilities"][6]["name_romanized"] is None  # 한글이 없으면 null
    assert body["facilities"][6]["name_katakana"] is None
    # 역 찾기 1번 + 종류 4번
    station_kind, station_params = fake.calls[0]
    assert station_kind == "keyword"
    assert station_params["query"] == "먹골역" and station_params["category_group_code"] == "SW8"
    assert sorted(fake.searches()) == sorted(["CE7", "FD6", "CS2", "PM9"])
    for kind, params in fake.calls[1:]:
        assert kind == "category"
        assert (params["x"], params["y"]) == ("127.0001", "37.6001")  # 찾은 역 좌표 주변
        assert (params["radius"], params["sort"]) == (800, "distance")


def test_situation_changes_kinds_and_search_methods(client, monkeypatch):
    fake = use_kakao(monkeypatch)
    body = get(client, situation="family_event").json()
    assert body["situation"] == "family_event"
    # florist, bank, parking(없음 → 건너뜀), cafe 순서
    assert [f["category"] for f in body["facilities"]] == ["florist", "bank", "cafe", "cafe"]
    assert sorted(fake.searches()) == sorted(["꽃집", "BK9", "PK6", "CE7"])
    florist = next(p for kind, p in fake.calls if p.get("query") == "꽃집")
    assert "category_group_code" not in florist  # 꽃집은 키워드 검색
    assert (florist["radius"], florist["sort"]) == (800, "distance")


def test_every_situation_answers(client, monkeypatch):
    use_kakao(monkeypatch)
    for situation, kinds in SITUATIONS.items():
        body = get(client, situation=situation).json()
        assert body["situation"] == situation
        order = [kinds.index(f["category"]) for f in body["facilities"]]
        assert order == sorted(order)  # 표의 종류 순서를 지킨다
        assert all(order.count(i) <= nearby.PER_KIND for i in set(order))


def test_keyword_falls_back_to_next_word(client, monkeypatch):
    places = {**PLACES, "복사": [], "인쇄": [place("x1", "가나 인쇄", 210, "서비스,산업 > 인쇄,복사")],
              "스터디카페": [], "백화점": [], "쇼핑몰": [], "시장": [place("m1", "가상시장", 500, "가정,생활 > 시장")]}
    fake = use_kakao(monkeypatch, places=places)
    study = get(client, situation="study").json()["facilities"]
    assert ("print_shop", "가나 인쇄") in [(f["category"], f["name"]) for f in study]
    assert fake.searches().count("복사") == 1 and fake.searches().count("인쇄") == 1
    travel = get(client, situation="travel").json()["facilities"]
    assert [(f["category"], f["name"]) for f in travel] == [("shopping", "가상시장")]
    shopping = [w for w in fake.searches() if w in ("백화점", "쇼핑몰", "시장")]
    assert shopping == ["백화점", "쇼핑몰", "시장"]  # 결과가 없으면 다음 말로, 이 순서


def test_places_are_filtered_by_kakao_category_name(client, monkeypatch):
    # 키워드는 가게 이름에만 들어가도 나온다. 분류 이름이 그 종류가 아니면 빼고, 쓸 곳이 없으면 다음 말로 찾는다
    places = {**PLACES, "AT4": [], "환전": [], "PO3": [],
              "HP8": [place("h1", "가상동물병원", 20, "가정,생활 > 반려동물 > 동물병원"),
                      place("h2", "가상내과의원", 80, "의료,건강 > 병원 > 내과")],
              "백화점": [place("d1", "가상주방백화점", 100, "가정,생활 > 생활용품점 > 주방용품")],
              "쇼핑몰": [place("o1", "가상몰", 120, "가정,생활 > 통신판매 > 인터넷쇼핑몰")],
              "시장": [place("k1", "가상시장 커피점", 90, "음식점 > 카페"),
                     place("k2", "가상전통시장", 300, "가정,생활 > 시장")],
              "물품보관함": [place("l1", "가상 무인보관함", 50, "서비스,산업 > 보관,저장 > 물품보관소")]}
    fake = use_kakao(monkeypatch, places=places)
    travel = get(client, situation="travel").json()["facilities"]
    assert [(f["category"], f["name"]) for f in travel] == [("shopping", "가상전통시장"),
                                                            ("luggage_storage", "가상 무인보관함")]
    assert [w for w in fake.searches() if w in ("백화점", "쇼핑몰", "시장")] == ["백화점", "쇼핑몰", "시장"]
    errands = get(client, situation="errands").json()["facilities"]
    assert ("hospital", "가상내과의원") in [(f["category"], f["name"]) for f in errands]
    assert "가상동물병원" not in [f["name"] for f in errands]  # 병원에서 동물병원은 뺀다
    florist = [p for p in places["꽃집"]]
    use_kakao(monkeypatch, places={**places, "꽃집": [{**florist[0], "category_name": "음식점 > 카페"}]})
    family = get(client, situation="family_event").json()["facilities"]
    assert "florist" not in [f["category"] for f in family]  # 이름에 "꽃집"이 있어도 분류가 카페면 쓰지 않는다


def test_same_place_in_two_kinds_is_shown_once(client, monkeypatch):
    # 술집이면서 음식점인 곳: drinks는 bar가 먼저라 bar에만 보이고, restaurant는 다음 가까운 곳으로 채운다
    places = {**PLACES, "술집": [place("r1", "가나 국밥", 90, "음식점 > 술집")], "노래방": []}
    use_kakao(monkeypatch, places=places)
    items = get(client, situation="drinks").json()["facilities"]
    assert [(f["category"], f["name"]) for f in items] == [
        ("bar", "가나 국밥"), ("restaurant", "다라 분식"), ("convenience_store", "모의편의점 먹골역점")]


def test_distance_is_computed_when_kakao_gives_none(client, monkeypatch):
    places = {**PLACES, "CE7": [{**place("c9", "가나다 커피", None), "x": "127.0001", "y": "37.6011"}]}
    use_kakao(monkeypatch, places=places)
    cafe = get(client).json()["facilities"][0]
    assert 100 <= cafe["distance_m"] <= 120  # 위도 0.001도 ≈ 111m
    assert cafe["detail"] == f"{cafe['distance_m']} m"


def test_station_name_follows_lang(client, monkeypatch):
    use_kakao(monkeypatch)
    assert get(client, lang="ko").json()["station"] == {"id": "701", "name": "먹골"}
    assert get(client, lang="ja").json()["station"] == {"id": "701", "name": "Meokgol"}  # ko가 아니면 영어 이름
    assert get(client, station_id="705", lang="en").json()["station"] == {"id": "705", "name": "Moran"}


def test_kakao_is_called_again_every_time(client, monkeypatch):
    # 카카오 응답은 서버 메모리에도 담아 두지 않는다
    fake = use_kakao(monkeypatch)
    get(client)
    get(client)
    assert [p.get("query") for _, p in fake.calls].count("먹골역") == 2


# ----- 역 찾기 -----

def test_station_not_found_returns_empty_list(client, monkeypatch):
    fake = use_kakao(monkeypatch, stations={})
    response = get(client)
    assert response.status_code == 200
    assert response.json()["facilities"] == []
    assert len(fake.calls) == 1  # 시설은 찾지 않는다


def test_station_is_picked_by_name_and_region_order(monkeypatch):
    stations = {"먹골역": [
        {"place_name": "먹골시장역 9호선", "address_name": "서울 가상구", "x": "1", "y": "1"},  # 이름이 다름
        {"place_name": "먹골역 1호선", "address_name": "부산 가상구", "x": "2", "y": "2"},
        {"place_name": "먹골역 2호선", "address_name": "인천 가상구", "x": "3", "y": "3"},
        {"place_name": "먹골역 3호선", "address_name": "경기 가상시", "x": "4", "y": "4"},
    ]}
    use_kakao(monkeypatch, stations=stations)
    assert nearby.find_station("먹골") == ("4", "4")  # 서울 > 경기 > 인천
    stations["먹골역"].append({"place_name": "먹골역 4호선", "address_name": "서울 가상구", "x": "5", "y": "5"})
    assert nearby.find_station("먹골") == ("5", "5")
    use_kakao(monkeypatch, stations={"먹골역": [stations["먹골역"][1]]})
    assert nearby.find_station("먹골") is None  # 부산에만 있으면 쓰지 않는다


def test_station_query_adds_yeok_once():
    assert nearby.station_query("먹골") == "먹골역"
    assert nearby.station_query("서울역") == "서울역"


# ----- 오류 -----

@pytest.mark.parametrize("fake_kwargs", [
    {"error": httpx2.ReadTimeout("timed out")},
    {"error": httpx2.ConnectError("no network")},
    {"status": 401},
    {"status": 429},
    {"body": {"no_documents": True}},
])
def test_kakao_failure_returns_503(client, monkeypatch, caplog, fake_kwargs):
    caplog.set_level(logging.WARNING, logger="subfit")
    use_kakao(monkeypatch, **fake_kwargs)
    response = get(client)
    assert error(response) == (503, "PLACES_UNAVAILABLE", None)
    assert "주변 시설 불러오기 실패" in caplog.text  # 원인은 서버 로그에만
    assert KEY not in caplog.text and KEY not in response.text  # 키는 어디에도 남기지 않는다
    assert "가짜 오류 내용" not in caplog.text  # 카카오 응답 내용도 로그에 남기지 않는다


def test_failure_while_searching_kinds_returns_503(client, monkeypatch):
    fake = use_kakao(monkeypatch)
    real = fake.__call__

    def fail_on_cafe(url, params, key):
        if params.get("category_group_code") == "CE7":
            raise httpx2.ReadTimeout("timed out")
        return real(url, params, key)

    monkeypatch.setattr(kakao, "_send", fail_on_cafe)
    assert error(get(client)) == (503, "PLACES_UNAVAILABLE", None)


def test_missing_kakao_key_returns_503(client, monkeypatch, caplog):
    caplog.set_level(logging.WARNING, logger="subfit")
    fake = use_kakao(monkeypatch)
    monkeypatch.setenv("KAKAO_REST_API_KEY", "")
    response = get(client)
    assert error(response) == (503, "PLACES_UNAVAILABLE", None)
    assert "KAKAO_REST_API_KEY" not in response.text  # 원인은 응답이 아니라
    assert "KAKAO_REST_API_KEY" in caplog.text        # 서버 로그에만 남긴다
    assert fake.calls == []


def test_key_goes_only_into_the_header(client, monkeypatch):
    fake = use_kakao(monkeypatch)
    response = get(client)
    assert set(fake.keys) == {KEY}  # 헤더에 넣을 키
    assert all(KEY not in str(params) for _, params in fake.calls)  # 검색 인자에는 없다
    assert KEY not in response.text


def test_unknown_situation_station_and_lang(client, monkeypatch):
    fake = use_kakao(monkeypatch)
    code, name, details = error(get(client, situation="picnic"))
    assert (code, name, details["field"]) == (400, "VALIDATION_ERROR", "situation")
    assert details["supported"] == list(SITUATIONS)
    assert error(get(client, station_id="999")) == (400, "STATION_NOT_FOUND", {"station_id": "999"})
    code, name, details = error(get(client, lang="fr"))
    assert (code, name, details["field"]) == (400, "VALIDATION_ERROR", "lang")
    code, name, details = error(get(client, lang=None))
    assert (code, name, details) == (422, "INVALID_REQUEST", {"field": "lang"})
    assert fake.calls == []


# ----- DB에 쓰지 않음 -----

def test_facilities_api_does_not_touch_the_db(client, monkeypatch):
    touched = []

    def no_db(*args, **kwargs):
        touched.append(args)
        raise AssertionError("DB에 접속하면 안 된다")

    monkeypatch.setattr(db_connection, "connect", no_db)
    monkeypatch.setattr(ai_explain, "connect", no_db)
    use_kakao(monkeypatch)
    for situation in SITUATIONS:
        assert get(client, situation=situation).status_code == 200
    assert touched == []
