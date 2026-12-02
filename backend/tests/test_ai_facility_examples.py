"""예전 주변 시설 AI 예시 만들기 테스트 (app/ai/facilities.py).

2026-12-02부터 GET /stations/{id}/facilities는 이 예시를 쓰지 않는다 (카카오 실제 장소, test_facilities.py).
미리 만들기 스크립트(scripts/generate_facilities.py)가 이 함수들을 계속 쓰므로, 예전 API 테스트 중
함수 자체를 검사하던 것만 API 없이 직접 부르는 모양으로 옮겼다. 캐시(ai_facilities 표)를 검사하던 테스트는
API가 더 이상 그 표를 쓰지 않아서 지웠다.
진짜 Gemini는 부르지 않는다: client._get_facility_client를 가짜(FakeGemini)로 바꾼다.
"""

import json
from types import SimpleNamespace

import httpx2
import pytest

from app.ai import client as ai_client
from app.ai import facilities as ai_facilities
from app.config import MissingSettingError

FIVE = [
    {"category": "cafe", "name": "모란 커피", "detail": "2번 출구 · 도보 3분"},
    {"category": "restaurant", "name": "모란 국밥", "detail": "4번 출구 · 도보 5분"},
    {"category": "convenience_store", "name": "GS25 모란역점", "detail": "1번 출구 · 도보 1분"},
    {"category": "pharmacy", "name": "모란 약국", "detail": "3번 출구 · 도보 2분"},
    {"category": "restroom", "name": "공중화장실", "detail": "역 안 · 대합실"},
]
FIVE_EN = [{**f, "name": "Moran Coffee", "detail": "Exit 2 · 3 min walk"} for f in FIVE]  # 한글 없는 답
FIVE_JA = [{**f, "name": "モラン コーヒー", "detail": "2番出口 · 徒歩3分"} for f in FIVE]
SWAPPED = [FIVE_EN[1], FIVE_EN[0], *FIVE_EN[2:]]  # cafe와 restaurant 순서가 바뀐 번역


class FakeGemini:
    """genai.Client에서 쓰는 부분(client.models.generate_content)만 흉내 낸다.

    answers를 주면 부를 때마다 그 목록에서 차례로 답하고, 다 쓰면 answer로 답한다.
    """

    def __init__(self, answer: object = FIVE, error: Exception | None = None, answers: list | None = None):
        self.models = self
        self.answer = answer
        self.answers = list(answers or [])
        self.error = error
        self.calls = []

    def generate_content(self, model, contents, config):
        self.calls.append({"contents": contents, "system": config.system_instruction,
                           "mime": config.response_mime_type})
        if self.error:
            raise self.error
        answer = self.answers.pop(0) if self.answers else self.answer
        text = answer if isinstance(answer, str) else json.dumps(answer, ensure_ascii=False)
        return SimpleNamespace(text=text)


def use_gemini(monkeypatch, **kwargs) -> FakeGemini:
    fake = FakeGemini(**kwargs)
    monkeypatch.setattr(ai_client, "_get_facility_client", lambda: fake)
    return fake


# ----- 한국어 만들기 -----

def test_korean_list_is_made_from_the_station_name(monkeypatch):
    gemini = use_gemini(monkeypatch)
    assert ai_facilities.generate_korean("모란") == FIVE
    assert '"station_name_ko": "모란"' in gemini.calls[0]["contents"]
    assert gemini.calls[0]["mime"] == "application/json"  # JSON 모양으로만 답하게 한다


def test_answer_is_cleaned_one_per_category_in_fixed_order(monkeypatch):
    messy = [FIVE[4], {**FIVE[0], "name": " 모란 커피  "}, {**FIVE[0], "name": "두 번째 카페"}, FIVE[2]]
    use_gemini(monkeypatch, answer=messy)
    items = ai_facilities.generate_korean("모란")
    assert [i["category"] for i in items] == ["cafe", "convenience_store", "restroom"]
    assert items[0]["name"] == "모란 커피"  # 같은 종류가 여러 개면 첫 번째만, 앞뒤 빈칸은 지운다


@pytest.mark.parametrize("bad_answer", ["not json", "[]", json.dumps([{"category": "bar", "name": "x", "detail": "y"}])])
def test_bad_korean_answer_raises_value_error(monkeypatch, bad_answer):
    use_gemini(monkeypatch, answer=bad_answer)
    with pytest.raises(ValueError):
        ai_facilities.generate_korean("모란")


def test_timeout_raises_ai_unavailable(monkeypatch):
    use_gemini(monkeypatch, error=httpx2.ReadTimeout("timed out"))
    with pytest.raises(ai_client.AIUnavailableError):
        ai_facilities.generate_korean("모란")


def test_missing_facility_key_is_not_replaced_by_explain_key(monkeypatch):
    monkeypatch.setenv("GEMINI_API_KEY", "explain-key-is-set")  # 설명용 키가 있어도
    monkeypatch.setenv("GEMINI_FACILITY_API_KEY", "")           # 시설용 키가 없으면 대신 쓰지 않는다
    monkeypatch.setattr(ai_client, "_facility_client", None)
    with pytest.raises(MissingSettingError, match="GEMINI_FACILITY_API_KEY"):
        ai_facilities.generate_korean("모란")


# ----- 번역 -----

def test_translation_uses_the_korean_list_and_english_station_name(monkeypatch):
    gemini = use_gemini(monkeypatch, answer=FIVE_JA)
    assert ai_facilities.translate(FIVE, "Moran", "ja") == FIVE_JA
    call = gemini.calls[0]
    assert "모란 커피" in call["contents"]  # 한국어 목록을 번역한다
    assert '"station_name_en": "Moran"' in call["contents"]  # 역·지명은 영어 이름을 기준으로
    assert "日本語" in call["system"]
    assert "katakana" in call["system"]  # 일본어는 한국 지명을 가타카나로


def test_katakana_rule_is_only_for_japanese(monkeypatch):
    gemini = use_gemini(monkeypatch, answer=FIVE_EN)
    ai_facilities.translate(FIVE, "Moran", "vi")
    assert "katakana" not in gemini.calls[0]["system"]


def test_check_translation_accepts_same_count_and_order():
    text = json.dumps(FIVE_EN, ensure_ascii=False)
    assert ai_facilities.check_translation(text, FIVE, "en") == FIVE_EN


@pytest.mark.parametrize("answer, reason", [
    (FIVE_EN[:4], "항목 수"),          # 하나가 빠짐
    (FIVE_EN + FIVE_EN[:1], "항목 수"),  # 하나가 더 있음
    (SWAPPED, "category 순서"),         # 순서가 바뀜
    (FIVE, "한글"),                     # 번역하지 않고 한국어 그대로
    ("not json", "모양"),
])
def test_check_translation_rejects_a_list_that_differs_from_korean(answer, reason):
    text = answer if isinstance(answer, str) else json.dumps(answer, ensure_ascii=False)
    with pytest.raises(ValueError, match=reason):
        ai_facilities.check_translation(text, FIVE, "en")


def test_wrong_translation_is_asked_again(monkeypatch):
    gemini = use_gemini(monkeypatch, answers=[SWAPPED, FIVE_EN])  # 처음엔 순서가 틀리고 다시 부르면 맞다
    assert ai_facilities.translate(FIVE, "Moran", "en") == FIVE_EN
    assert len(gemini.calls) == 2


def test_translation_still_wrong_raises_after_tries(monkeypatch):
    gemini = use_gemini(monkeypatch, answer=FIVE_EN[:4])  # 몇 번을 불러도 하나가 빠진 답
    with pytest.raises(ValueError):
        ai_facilities.translate(FIVE, "Moran", "en")
    assert len(gemini.calls) == ai_facilities.TRANSLATE_TRIES


def test_korean_answer_for_other_language_is_rejected(monkeypatch):
    # 실제로 ja 요청에 한국어로 답한 적이 있다. 번역이 한국어 그대로 오면 ValueError
    use_gemini(monkeypatch, answer=FIVE)
    with pytest.raises(ValueError, match="한글"):
        ai_facilities.translate(FIVE, "Moran", "ja")
    use_gemini(monkeypatch, answer=FIVE_EN)
    assert ai_facilities.translate(FIVE, "Moran", "ja") == FIVE_EN  # 한글만 없으면 통과 (영어 고유명사는 허용)
