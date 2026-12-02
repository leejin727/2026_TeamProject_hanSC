"""POST /explain의 type="facilities" 테스트 (AI 시설 안내, 2026-12-02).

진짜 카카오와 Gemini는 부르지 않는다.
- 카카오: test_facilities.py의 가짜(FakeKakao, 지어낸 장소)를 쓴다
- Gemini: 주변 시설용 클라이언트(client._get_facility_client)를 가짜로 바꾼다. 설명용 클라이언트를 부르면 실패하게 해서
  시설용 키(GEMINI_FACILITY_API_KEY)를 쓰는지도 본다.
"""

import logging
from types import SimpleNamespace

import httpx2
import pytest
from fastapi.testclient import TestClient
from test_facilities import use_kakao

from app.ai import client as ai_client
from app.ai import explain as ai_explain
from app.db import connection as db_connection
from app.main import app
from app.places.situations import SITUATIONS

FAKE_TEXT = "For a family event near Meokgol, 가나 꽃집 (Gana Kkotjip) is 150 m away, about a 3-minute walk."
REQUEST = {"station_id": "701", "situation": "family_event"}


class FakeGemini:
    """genai.Client에서 쓰는 부분(client.models.generate_content)만 흉내 낸다."""

    def __init__(self, error: Exception | None = None):
        self.models = self
        self.error = error
        self.calls = []

    def generate_content(self, model, contents, config):
        self.calls.append({"contents": contents, "system": config.system_instruction})
        if self.error:
            raise self.error
        return SimpleNamespace(text=FAKE_TEXT)


@pytest.fixture(scope="module")
def client():
    with TestClient(app) as c:
        yield c


@pytest.fixture(autouse=True)
def explain_client_is_not_used(monkeypatch):
    def not_this_key():
        raise AssertionError("AI 시설 안내는 설명용 키(GEMINI_API_KEY) 클라이언트를 쓰면 안 된다")

    monkeypatch.setattr(ai_client, "_get_client", not_this_key)


@pytest.fixture
def gemini(monkeypatch):
    fake = FakeGemini()
    monkeypatch.setattr(ai_client, "_get_facility_client", lambda: fake)
    return fake


def guide(client, request=REQUEST, lang="en"):
    return client.post("/explain", json={"type": "facilities", "request": request, "lang": lang})


def error(response):
    err = response.json()["error"]
    return response.status_code, err["code"], err.get("details")


# ----- 정상 -----

def test_guide_explains_the_list_the_server_found(client, monkeypatch, gemini):
    use_kakao(monkeypatch)
    response = guide(client)
    assert response.status_code == 200
    assert response.json() == {"explanation": FAKE_TEXT, "cached": False}
    call = gemini.calls[0]
    assert '"station": "Meokgol"' in call["contents"]  # ko가 아니면 영어 역 이름
    assert '"id": "family_event"' in call["contents"] and "결혼식·돌잔치·가족행사" in call["contents"]
    assert '"name": "가나 꽃집"' in call["contents"]  # 가게 이름은 한국어 그대로
    assert '"name_romanized": "Gana Kkotjip"' in call["contents"]  # 읽는 법도 같이
    assert "name_katakana" not in call["contents"]  # 가타카나는 일본어에만
    assert '"distance_m": 150' in call["contents"]
    assert '"walk_minutes": 3' in call["contents"]  # 150m ÷ 67m = 2.2 → 올림 3분
    assert '"kind": "florist"' in call["contents"] and '"kind_ko": "꽃집"' in call["contents"]
    system = call["system"]
    assert "English" in system and "2~4문장" in system
    assert "메뉴, 가격, 영업시간, 평점, 후기" in system  # 목록에 없는 내용은 쓰지 않는다
    assert "광고 문구" in system
    assert "스타벅스 (Starbucks)" in system  # 그 언어에서 통하는 이름을 괄호로 붙여도 된다


def test_korean_guide_uses_korean_station_name_without_romanized(client, monkeypatch, gemini):
    use_kakao(monkeypatch)
    guide(client, lang="ko")
    call = gemini.calls[0]
    assert '"station": "먹골"' in call["contents"]
    assert "name_romanized" not in call["contents"]
    assert "한국어" in call["system"] and "괄호" not in call["system"]


def test_japanese_guide_gets_katakana_reading(client, monkeypatch, gemini):
    use_kakao(monkeypatch)
    guide(client, lang="ja")
    call = gemini.calls[0]
    assert '"name_katakana": "カナ コッチプ"' in call["contents"]  # 일본어는 로마자 대신 가타카나
    assert "name_romanized" not in call["contents"]
    assert "日本語" in call["system"]


def test_situation_defaults_to_default(client, monkeypatch, gemini):
    fake = use_kakao(monkeypatch)
    guide(client, request={"station_id": "701"})
    assert '"id": "default"' in gemini.calls[0]["contents"]
    assert sorted(fake.searches()) == sorted(["CE7", "FD6", "CS2", "PM9"])


def test_list_sent_by_the_app_is_ignored(client, monkeypatch, gemini):
    # 앱이 시설 목록을 같이 보내도 믿지 않는다. 서버가 카카오를 다시 불러 만든 목록만 쓴다
    fake = use_kakao(monkeypatch)
    guide(client, request={**REQUEST, "facilities": [{"category": "florist", "name": "앱이 보낸 가게"}]})
    assert "앱이 보낸 가게" not in gemini.calls[0]["contents"]
    assert fake.calls  # 카카오를 다시 불렀다


def test_guide_is_never_cached_and_does_not_touch_the_db(client, monkeypatch, gemini):
    touched = []

    def record(*args, **kwargs):
        touched.append(args)
        raise AssertionError("AI 시설 안내는 캐시·DB를 쓰면 안 된다")

    monkeypatch.setattr(ai_explain, "load_cached", record)
    monkeypatch.setattr(ai_explain, "save_cached", record)
    monkeypatch.setattr(ai_explain, "connect", record)
    monkeypatch.setattr(db_connection, "connect", record)
    use_kakao(monkeypatch)
    first = guide(client)
    second = guide(client)
    assert first.json()["cached"] is False and second.json()["cached"] is False
    assert len(gemini.calls) == 2  # 같은 요청이라도 저장해 두지 않고 다시 부른다
    assert touched == []


def test_every_situation_can_be_explained(client, monkeypatch, gemini):
    use_kakao(monkeypatch)
    for situation in SITUATIONS:
        response = guide(client, request={"station_id": "705", "situation": situation}, lang="vi")
        assert response.status_code == 200


# ----- 목록이 비었을 때 -----

def test_empty_list_does_not_call_gemini(client, monkeypatch, gemini):
    use_kakao(monkeypatch, stations={})  # 역 위치를 못 찾음 → 빈 목록
    response = guide(client, lang="ja")
    assert response.json() == {"explanation": ai_explain.NO_FACILITIES["ja"], "cached": False}
    assert gemini.calls == []


def test_no_facilities_sentence_for_every_language():
    assert set(ai_explain.NO_FACILITIES) == set(ai_explain.EXPLAIN_LANGS)


# ----- 오류 -----

def test_kakao_failure_returns_503_without_calling_gemini(client, monkeypatch, gemini):
    use_kakao(monkeypatch, error=httpx2.ReadTimeout("timed out"))
    assert error(guide(client)) == (503, "PLACES_UNAVAILABLE", None)
    assert gemini.calls == []


def test_gemini_failure_returns_503(client, monkeypatch):
    use_kakao(monkeypatch)
    fake = FakeGemini(error=httpx2.ReadTimeout("timed out"))
    monkeypatch.setattr(ai_client, "_get_facility_client", lambda: fake)
    assert error(guide(client)) == (503, "AI_UNAVAILABLE", None)


def test_missing_facility_key_returns_503_without_using_explain_key(client, monkeypatch, caplog):
    caplog.set_level(logging.WARNING, logger="subfit")
    use_kakao(monkeypatch)
    monkeypatch.setenv("GEMINI_API_KEY", "explain-key-is-set")  # 설명용 키가 있어도
    monkeypatch.setenv("GEMINI_FACILITY_API_KEY", "")           # 시설용 키가 없으면 대신 쓰지 않는다
    monkeypatch.setattr(ai_client, "_facility_client", None)
    response = guide(client)
    assert error(response) == (503, "AI_UNAVAILABLE", None)
    assert "GEMINI_FACILITY_API_KEY" not in response.text  # 원인은 응답이 아니라
    assert "GEMINI_FACILITY_API_KEY" in caplog.text        # 서버 로그에만 남긴다


def test_bad_requests(client, monkeypatch, gemini):
    fake = use_kakao(monkeypatch)
    code, name, details = error(guide(client, request={**REQUEST, "situation": "picnic"}))
    assert (code, name, details["field"]) == (400, "VALIDATION_ERROR", "request.situation")
    assert details["supported"] == list(SITUATIONS)
    assert error(guide(client, request={**REQUEST, "station_id": "999"})) == (
        400, "STATION_NOT_FOUND", {"station_id": "999"})
    assert error(guide(client, request={"situation": "date"})) == (
        400, "VALIDATION_ERROR", {"field": "request.station_id"})
    code, name, details = error(guide(client, lang="fr"))
    assert (code, name, details["field"]) == (400, "VALIDATION_ERROR", "lang")
    assert fake.calls == [] and gemini.calls == []
