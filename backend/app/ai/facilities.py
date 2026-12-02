"""예전 주변 시설 AI 예시 만들기 (Gemini). 2026-12-02부터 API는 이 예시를 쓰지 않는다.

GET /stations/{station_id}/facilities는 이제 카카오 로컬 API로 찾은 실제 장소를 준다 (app/places/).
이 파일은 미리 만들기 스크립트(scripts/generate_facilities.py)와 그 테스트가 쓰므로 남겨 둔다.
예시 파일(data/extra/ai_facilities.json)·load_db.py와 함께 다음 작업에서 정리한다.

예전 방식: 한국어 목록을 먼저 만들고 다른 언어는 그 목록을 번역한다 (2026-11-25).
그래서 언어가 달라도 같은 가게였다.
"""

import logging
import re
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, TypeAdapter, ValidationError

from app.ai import client, prompts

logger = logging.getLogger("subfit")

FACILITY_LANGS = tuple(prompts.LANGUAGES)  # ko, en, ja, zh-Hans, zh-Hant, vi

# 번역 답의 항목 수·category 순서가 한국어와 다르거나 한글이 섞이면, 이 횟수까지 다시 부른다
TRANSLATE_TRIES = 2


class Facility(BaseModel):
    """시설 하나. Gemini에게 이 모양으로만 답하게 한다."""

    model_config = ConfigDict(str_strip_whitespace=True)  # 앞뒤 빈칸은 지운다 (실제로 " チョンホ薬局"이 온 적 있음)

    category: Literal["cafe", "restaurant", "convenience_store", "pharmacy", "restroom"]
    name: str = Field(min_length=1, max_length=60)
    detail: str = Field(min_length=1, max_length=80)  # 예: "2번 출구 · 도보 3분"


_FACILITY_LIST = TypeAdapter(list[Facility])


def generate_korean(name_ko: str) -> list[dict]:
    """Gemini로 역 하나의 한국어 시설 예시를 만든다. 다른 언어는 이 목록을 번역한다 (translate).

    미리 만들기 스크립트(scripts/generate_facilities.py)가 쓴다.
    키가 없으면 MissingSettingError, Gemini 실패는 client.AIUnavailableError, 답이 틀리면 ValueError.
    """
    system_prompt, user_prompt = prompts.facilities_prompt(name_ko)
    text = client.generate_json(system_prompt, user_prompt, list[Facility])
    return _clean(text)


def translate(korean: list[dict], name_en: str, lang: str) -> list[dict]:
    """한국어 목록을 [lang]으로 옮긴다. 항목 수·순서·category는 그대로 두고 name과 detail만 바꾼다.

    답이 틀리면(check_translation) TRANSLATE_TRIES번까지 다시 부르고, 그래도 틀리면 ValueError.
    Gemini 호출 자체가 실패하면 client.AIUnavailableError (다시 부르지 않는다).
    """
    system_prompt, user_prompt = prompts.facilities_translate_prompt(korean, name_en, lang)
    for attempt in range(1, TRANSLATE_TRIES + 1):
        text = client.generate_json(system_prompt, user_prompt, list[Facility])
        try:
            return check_translation(text, korean, lang)
        except ValueError as e:
            if attempt == TRANSLATE_TRIES:
                raise
            logger.warning("주변 시설 번역 답이 틀려서 다시 부름 (%s): %s", lang, e)
    raise AssertionError("여기에는 오지 않는다")


_HANGUL = re.compile(r"[가-힣ㄱ-ㆎ]")  # 한글 글자·자모


def check_translation(text: str, korean: list[dict], lang: str) -> list[dict]:
    """번역 답을 검사한다: 항목 수와 category 순서가 한국어와 같아야 하고, 한글이 섞이면 안 된다.

    틀리면 ValueError (저장하지 않는다).
    """
    try:
        parsed = _FACILITY_LIST.validate_json(text)
    except ValidationError as e:
        raise ValueError(f"번역 답의 모양이 틀립니다: {e.errors()[0]['msg']}") from e
    if len(parsed) != len(korean):
        raise ValueError(f"번역 답의 항목 수({len(parsed)})가 한국어({len(korean)})와 다릅니다")
    got = [f.category for f in parsed]
    if got != [k["category"] for k in korean]:
        raise ValueError(f"번역 답의 category 순서가 한국어와 다릅니다: {got}")
    mixed = [f.name for f in parsed if _HANGUL.search(f.name + f.detail)]
    if mixed:
        # 따로 만들던 때 ja 요청에 한국어로 답한 적이 있다 (2026-11-18). 번역에서도 같은 실수를 막는다
        raise ValueError(f"{lang}로 요청했는데 한글이 섞인 답이 왔습니다: {mixed[0]}")
    return [f.model_dump() for f in parsed]


def _clean(text: str) -> list[dict]:
    """한국어 답을 확인하고 정리한다: 종류마다 1개만, 항상 같은 순서. 하나도 없으면 ValueError."""
    try:
        parsed = _FACILITY_LIST.validate_json(text)
    except ValidationError as e:
        raise ValueError(f"Gemini 답의 모양이 틀립니다: {e.errors()[0]['msg']}") from e
    first = {}
    for facility in parsed:
        first.setdefault(facility.category, facility)
    items = [first[c].model_dump() for c in prompts.FACILITY_CATEGORIES if c in first]
    if not items:
        raise ValueError("Gemini가 시설을 하나도 주지 않았습니다")
    return items
