"""카카오 로컬 API 호출: 키워드로 장소 검색, 카테고리로 장소 검색 (2026-12-02).

공식 문서: https://developers.kakao.com/docs/latest/ko/local/dev-guide
- GET https://dapi.kakao.com/v2/local/search/keyword.json  (query 필수)
- GET https://dapi.kakao.com/v2/local/search/category.json (category_group_code 필수)
- 인증 헤더: Authorization: KakaoAK <REST API 키>

- 키는 .env의 KAKAO_REST_API_KEY. 요청 헤더에만 넣고, 출력·로그·오류 메시지에 남기지 않는다.
- 응답은 저장하지 않는다 (카카오 운영정책). 부를 때마다 받은 documents를 그대로 돌려준다.
- 호출마다 제한 시간 3초. 새 패키지 없이, 서버에 이미 있는 httpx2로 부른다.
  (이 Mac의 파이썬 기본 urllib은 인증서 목록을 못 찾아 HTTPS가 실패했다. httpx2는 certifi 목록을 쓴다.)
"""

import httpx2

from app.config import get_kakao_api_key

BASE_URL = "https://dapi.kakao.com/v2/local/search"
TIMEOUT_SEC = 3.0


class PlacesUnavailableError(Exception):
    """카카오 호출 실패: 시간 초과, 연결 실패, 키 오류(401·403), 사용량 초과, 응답 모양이 다름 등.

    메시지에는 원인 종류(오류 이름, HTTP 상태 코드)만 넣는다. 키와 카카오 응답 내용은 넣지 않는다.
    """


def keyword(query: str, **params) -> list[dict]:
    """키워드로 장소 검색. params: category_group_code, x, y, radius, size, sort 등."""
    return _search("keyword", {"query": query, **params})


def category(code: str, **params) -> list[dict]:
    """카테고리로 장소 검색. params: x, y, radius, size, sort 등."""
    return _search("category", {"category_group_code": code, **params})


def _search(kind: str, params: dict) -> list[dict]:
    key = get_kakao_api_key()  # 없으면 MissingSettingError
    try:
        response = _send(f"{BASE_URL}/{kind}.json", params, key)
    except httpx2.HTTPError as e:
        raise PlacesUnavailableError(f"카카오 {kind} 검색 실패: {type(e).__name__}") from None
    if response.status_code != 200:
        raise PlacesUnavailableError(f"카카오 {kind} 검색 실패: HTTP {response.status_code}")
    try:
        documents = response.json()["documents"]
    except (ValueError, KeyError, TypeError):
        documents = None
    if not isinstance(documents, list):
        raise PlacesUnavailableError(f"카카오 {kind} 검색 응답의 모양이 다릅니다")
    return [doc for doc in documents if isinstance(doc, dict)]


def _send(url: str, params: dict, key: str):
    """실제 HTTP 요청. 테스트에서는 가짜로 바꾼다 (CI에는 키가 없고, 진짜 카카오를 부르지 않는다)."""
    return httpx2.get(url, params=params, headers={"Authorization": f"KakaoAK {key}"}, timeout=TIMEOUT_SEC)
