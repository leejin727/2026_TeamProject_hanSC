"""GET /stations/{station_id}/facilities — 역 주변 시설 (카카오 로컬 API로 찾은 실제 장소, docs/api-spec.md 4-1장).

모임 상황(situation)에 따라 보여 줄 시설 종류가 바뀐다 (2026-12-02, 교수님 피드백).
예전에는 Gemini가 만든 예시였다. 이제 이 API는 ai_facilities 표를 읽지도 쓰지도 않고 Gemini도 부르지 않는다.
"""

from fastapi import APIRouter, Request

from app.places.nearby import facilities
from app.places.situations import DEFAULT_SITUATION

router = APIRouter()


@router.get("/stations/{station_id}/facilities")
def station_facilities(station_id: str, lang: str, request: Request, situation: str = DEFAULT_SITUATION) -> dict:
    """lang: ko, en, ja, zh-Hans, zh-Hant, vi (없으면 422 INVALID_REQUEST).
    situation: 모임 상황 8개 중 하나 (없으면 default, 모르는 값이면 400 VALIDATION_ERROR)."""
    return facilities(request.app.state.network, station_id, lang, situation)
