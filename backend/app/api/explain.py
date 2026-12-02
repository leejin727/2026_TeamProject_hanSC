"""POST /explain — 경로·모임역 결과와 추천역 주변 시설을 AI가 문장으로 설명한다."""

from fastapi import APIRouter, Request
from pydantic import BaseModel

from app.ai.explain import explain

router = APIRouter()


class ExplainRequest(BaseModel):
    # type·lang은 잘못된 값을 422가 아니라 400 VALIDATION_ERROR로 답하려고 일반 문자열로 받는다
    type: str      # "route" | "meeting" | "facilities" (AI 시설 안내, 2026-12-02)
    # route·meeting: 그 API(/routes, /meeting-station)에 보낸 요청 본문 그대로
    # facilities: {"station_id": "701", "situation": "family_event"} (situation 생략하면 default)
    request: dict
    lang: str      # 설명 언어: ko, en, ja, zh-Hans, zh-Hant, vi


@router.post("/explain")
def explain_result(body: ExplainRequest, request: Request) -> dict:
    return explain(request.app.state.network, body.type, body.request, body.lang)
