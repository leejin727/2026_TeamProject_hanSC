"""카카오 로컬 API로 역 주변 시설을 실제로 불러 확인한다. 결과는 화면에만 출력하고 파일로 저장하지 않는다.

실행 (저장소 최상위에서, .env에 KAKAO_REST_API_KEY가 있어야 함):
    .venv/bin/python scripts/check_places.py                     # 701 먹골, 705 모란 × 모임 상황 8개
    .venv/bin/python scripts/check_places.py --stations 101 207  # 다른 역으로
    .venv/bin/python scripts/check_places.py --all-stations      # 111개 역의 위치를 찾을 수 있는지 (못 찾은 역 번호만)

- 서버의 GET /stations/{id}/facilities와 같은 코드(backend/app/places/)로 부른다.
- 카카오 응답은 저장하지 않기로 했다 (카카오 운영정책, data/extra/ASSUMPTIONS.md "주변 시설" 2026-12-02).
  출력을 파일로 옮기거나 커밋하지 말 것.
- 역·상황 하나에 카카오를 5번쯤 부른다: 기본 실행은 약 80번, --all-stations는 111번.
"""

import argparse
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "backend"))  # 서버의 장소 찾기 코드를 그대로 쓰기 위해

from app.config import DATA_DIR, MissingSettingError, get_kakao_api_key  # noqa: E402
from app.places.kakao import PlacesUnavailableError  # noqa: E402
from app.places.nearby import collect, find_station  # noqa: E402
from app.places.situations import KINDS, SITUATION_NAMES, SITUATIONS  # noqa: E402
from app.routing.graph_builder import load_network  # noqa: E402

DEFAULT_STATIONS = ("701", "705")  # 시연에 나오는 먹골, 모란


def check_stations(names: dict, station_ids: list[str]) -> None:
    """역 × 모임 상황 8개: 종류별로 몇 곳 찾았는지와 이름, 걸린 시간."""
    counts: dict[tuple[str, str], list[int]] = {}
    seconds: list[float] = []
    for sid in station_ids:
        name_ko = names[sid][0]
        for situation, kinds in SITUATIONS.items():
            start = time.perf_counter()
            items = collect(name_ko, situation)
            seconds.append(time.perf_counter() - start)
            print(f"\n{sid} {name_ko} · {situation} ({SITUATION_NAMES[situation][0]}) · {seconds[-1]:.1f}초")
            counts[(sid, situation)] = []
            for kind_id in kinds:
                found = [f for f in items if f["category"] == kind_id]
                counts[(sid, situation)].append(len(found))
                listed = ", ".join(f"{f['name']} ({f['distance_m']} m)" for f in found) or "-"
                print(f"  {KINDS[kind_id].name_ko}: {len(found)}곳  {listed}")

    print("\n=== 개수 요약 (종류 순서는 상황 표의 순서)")
    for (sid, situation), numbers in counts.items():
        kinds = SITUATIONS[situation]
        row = " · ".join(f"{kind} {n}" for kind, n in zip(kinds, numbers))
        print(f"{sid} {situation:<13} {row}")
    empty = [f"{sid} {situation} {kind}" for (sid, situation), numbers in counts.items()
             for kind, n in zip(SITUATIONS[situation], numbers) if n == 0]
    print("결과가 없던 상황·종류:", ", ".join(empty) if empty else "없음")
    print(f"걸린 시간: 평균 {sum(seconds) / len(seconds):.1f}초, 가장 길게 {max(seconds):.1f}초 (역·상황 하나)")


def check_all_stations(names: dict) -> None:
    """모든 역의 위치를 카카오에서 찾을 수 있는지. 못 찾은 역 번호만 출력한다."""
    missing = [sid for sid in sorted(names) if find_station(names[sid][0]) is None]
    print(f"역 {len(names)}개 중 위치를 찾은 역: {len(names) - len(missing)}개")
    print("못 찾은 역 번호:", " ".join(missing) if missing else "없음")


def main() -> int:
    parser = argparse.ArgumentParser(description="카카오 로컬 API로 역 주변 시설을 실제로 불러 확인 (화면에만 출력)")
    parser.add_argument("--stations", nargs="+", default=list(DEFAULT_STATIONS), help="확인할 역 번호 (기본 701 705)")
    parser.add_argument("--all-stations", action="store_true", help="111개 역의 위치를 찾을 수 있는지만 확인")
    args = parser.parse_args()

    names = load_network(DATA_DIR).names
    unknown = [sid for sid in args.stations if sid not in names]
    if unknown:
        print("없는 역 번호:", " ".join(unknown))
        return 1
    try:
        get_kakao_api_key()
        if args.all_stations:
            check_all_stations(names)
        else:
            check_stations(names, args.stations)
    except MissingSettingError:
        print("KAKAO_REST_API_KEY가 .env에 없습니다. 저장소 최상위 .env에 넣고 다시 실행하세요.")
        return 1
    except PlacesUnavailableError as e:
        print(f"카카오 호출 실패: {e}")  # 오류 종류·상태 코드만 (키와 응답 내용은 없음)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
