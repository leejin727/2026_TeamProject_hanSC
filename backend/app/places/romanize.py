"""가게 이름의 한글을 로마자로 옮긴다 (국어의 로마자 표기법, 2026-12-02).

AI를 부르지 않고 코드 규칙으로만 옮긴다. 한국어가 아닌 화면에서 "가게 이름 (로마자)"로 보여 주려고 쓴다.
- 한글 음절을 초성·중성·종성으로 나눠 옮긴다: "먹골숯불갈비" → "Meokgolsutbulgalbi".
- 띄어쓰기는 원래 이름을 따르고, 단어 첫 글자는 대문자로 쓴다: "먹골 숯불갈비" → "Meokgol Sutbulgalbi".
- 한글이 아닌 글자(영문, 숫자, 기호)는 그대로 둔다. 한글 음절이 하나도 없으면 None.

붙어 있는 한글 사이의 소리 바뀜 중 표기법이 적는 것을 일부 반영한다:
- 연음: 설악 → Seorak, 국민은행 → Gungmineunhaeng
- 비음화: 백마 → Baengma, 종로 → Jongno, 왕십리 → Wangsimni
- 유음화: 신라 → Silla, 별내 → Byeollae, 울릉 → Ulleung
- 구개음화: 같이 → Gachi, 해돋이 → Haedoji
- ㅎ: 좋고 → Joko, 좋은 → Joeun (명사에서 ㄱ·ㄷ·ㅂ 뒤의 ㅎ은 표기법대로 h를 적는다: 집현전 → Jiphyeonjeon)
- ㄴ 첨가는 가게 이름에 자주 나오는 "○○역", "○○역점", "○○역앞", "○○약국"에만: 먹골역점 → Meokgollyeokjeom

한계 (반영하지 못함):
- 그 밖의 ㄴ 첨가 (학여울 → 표기법은 Hangnyeoul, 여기서는 Hagyeoul)
- 유음화의 예외 (신문로 → 표기법은 Sinmunno, 여기서는 Sinmullo)
- 띄어 쓴 단어 사이, 한글과 영문·숫자 사이의 소리 바뀜
- 회사가 정한 영문 이름 (스타벅스 → Starbucks가 아니라 Seutabeokseu)
- 홀로 쓴 자모(ㅋ, ㅏ 등)는 옮기지 않고 그대로 둔다
"""

_FIRST, _LAST = 0xAC00, 0xD7A3  # 한글 음절 '가' ~ '힣'

_CHOSEONG = "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ"
_JUNGSEONG = "ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ"
_JONGSEONG = ("", "ㄱ", "ㄲ", "ㄳ", "ㄴ", "ㄵ", "ㄶ", "ㄷ", "ㄹ", "ㄺ", "ㄻ", "ㄼ", "ㄽ", "ㄾ", "ㄿ", "ㅀ",
              "ㅁ", "ㅂ", "ㅄ", "ㅅ", "ㅆ", "ㅇ", "ㅈ", "ㅊ", "ㅋ", "ㅌ", "ㅍ", "ㅎ")

# 첫소리 (ㅇ은 소리가 없다)
_INITIAL = dict(zip(_CHOSEONG, ("g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "",
                                "j", "jj", "ch", "k", "t", "p", "h")))
_VOWEL = dict(zip(_JUNGSEONG, ("a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo",
                               "u", "wo", "we", "wi", "yu", "eu", "ui", "i")))
# 받침을 자음 앞이나 낱말 끝에서 읽는 소리 (대표음)
_FINAL = {
    "": "",
    "ㄱ": "k", "ㄲ": "k", "ㄳ": "k", "ㄺ": "k", "ㅋ": "k",
    "ㄴ": "n", "ㄵ": "n", "ㄶ": "n",
    "ㄷ": "t", "ㅅ": "t", "ㅆ": "t", "ㅈ": "t", "ㅊ": "t", "ㅌ": "t", "ㅎ": "t",
    "ㄹ": "l", "ㄼ": "l", "ㄽ": "l", "ㄾ": "l", "ㅀ": "l",
    "ㅁ": "m", "ㄻ": "m",
    "ㅂ": "p", "ㅄ": "p", "ㄿ": "p", "ㅍ": "p",
    "ㅇ": "ng",
}
# 연음: 받침 뒤에 ㅇ(소리 없음)으로 시작하는 음절이 오면 받침이 뒤로 넘어간다. (남는 받침, 넘어간 첫소리)
_LIAISON = {
    "ㄱ": ("", "g"), "ㄲ": ("", "kk"), "ㄳ": ("k", "s"), "ㄴ": ("", "n"), "ㄵ": ("n", "j"), "ㄶ": ("", "n"),
    "ㄷ": ("", "d"), "ㄹ": ("", "r"), "ㄺ": ("l", "g"), "ㄻ": ("l", "m"), "ㄼ": ("l", "b"), "ㄽ": ("l", "s"),
    "ㄾ": ("l", "t"), "ㄿ": ("l", "p"), "ㅀ": ("", "r"), "ㅁ": ("", "m"), "ㅂ": ("", "b"), "ㅄ": ("p", "s"),
    "ㅅ": ("", "s"), "ㅆ": ("", "ss"), "ㅇ": ("ng", ""), "ㅈ": ("", "j"), "ㅊ": ("", "ch"), "ㅋ": ("", "k"),
    "ㅌ": ("", "t"), "ㅍ": ("", "p"), "ㅎ": ("", ""),
}
# 비음화: 이 받침 뒤에 ㄴ·ㅁ이 오면 받침이 콧소리로 바뀐다
_NASAL = {
    **dict.fromkeys(("ㄱ", "ㄲ", "ㄳ", "ㄺ", "ㅋ"), "ng"),
    **dict.fromkeys(("ㄷ", "ㅅ", "ㅆ", "ㅈ", "ㅊ", "ㅌ"), "n"),
    **dict.fromkeys(("ㅂ", "ㅄ", "ㄿ", "ㅍ"), "m"),
}
_L_FINALS = ("ㄹ", "ㄼ", "ㄽ", "ㄾ", "ㅀ")  # ㄹ로 읽는 받침
_H_FINALS = {"ㅎ": "", "ㄶ": "n", "ㅀ": "l"}  # ㅎ이 든 받침 → ㅎ을 뺀 소리
_ASPIRATED = {"ㄱ": "k", "ㄷ": "t", "ㅈ": "ch"}  # ㅎ 받침 뒤에서 거센소리가 된다


def _is_syllable(ch: str) -> bool:
    return _FIRST <= ord(ch) <= _LAST


def _split(ch: str) -> tuple[str, str, str]:
    """음절 하나 → (초성, 중성, 종성). 종성이 없으면 빈 글자."""
    code = ord(ch) - _FIRST
    return _CHOSEONG[code // 588], _JUNGSEONG[code % 588 // 28], _JONGSEONG[code % 28]


def _meet(final: str, initial: str, vowel: str) -> tuple[str, str]:
    """앞 음절 받침과 뒤 음절 첫소리가 만날 때 (앞 받침 로마자, 뒤 첫소리 로마자). vowel은 뒤 음절의 중성."""
    if not final:
        return "", _INITIAL[initial]
    if final in ("ㄷ", "ㅌ", "ㄾ") and vowel == "ㅣ" and initial in ("ㅇ", "ㅎ"):
        # 구개음화: 같이 → gachi, 해돋이 → haedoji, 굳히다 → guchida
        return ("l" if final == "ㄾ" else ""), ("j" if final == "ㄷ" and initial == "ㅇ" else "ch")
    if initial == "ㅇ":
        return _LIAISON[final]
    if final in _H_FINALS:
        rest = _H_FINALS[final]
        if initial in _ASPIRATED:  # 좋고 → joko, 많다 → manta
            return rest, _ASPIRATED[initial]
        if initial == "ㅅ":
            return rest, "s"
        if initial == "ㄴ":  # 놓는 → nonneun, 싫네 → sille
            return ("l", "l") if final == "ㅀ" else ("n", "n")
    if initial == "ㄴ" and final in _L_FINALS:  # 설날 → seollal
        return "l", "l"
    if initial in ("ㄴ", "ㅁ") and final in _NASAL:  # 백마 → baengma, 국민 → gungmin
        return _NASAL[final], _INITIAL[initial]
    if initial == "ㄹ":
        if final == "ㄴ" or final in _L_FINALS:  # 신라 → silla, 울릉 → ulleung
            return "l", "l"
        if final in _NASAL:  # 왕십리 → wangsimni, 독립 → dongnip
            return _NASAL[final], "n"
        return _FINAL[final], "n"  # 종로 → jongno, 침략 → chimnyak
    return _FINAL[final], _INITIAL[initial]


def _inserts_n(run: str, i: int) -> bool:
    """run[i]와 run[i+1] 사이에 ㄴ이 덧나는가. 가게 이름에 자주 나오는 "역", "약국"만 본다.

    먹골역점 → [먹꼴력쩜] Meokgollyeokjeom, 튼튼약국 → [튼튼냑꾹] Teunteunnyakguk.
    """
    if not _split(run[i])[2]:  # 앞 음절에 받침이 있어야 덧난다 (교대역 → gyodaeyeok)
        return False
    after = run[i + 2] if i + 2 < len(run) else ""
    if run[i + 1] == "역":
        return after in ("", "점", "앞")
    return run[i + 1] == "약" and after == "국"


def pronounce(run: str) -> list[tuple[str, str, str]]:
    """붙어 있는 한글 음절들 → 음절마다 (첫소리, 모음, 받침)의 로마자. 위의 소리 바뀜을 적용한 뒤의 값이다.

    예: "종로" → [("j", "o", "ng"), ("n", "o", "")]. 가타카나 읽는 법(katakana.py)도 이 값을 쓴다.
    """
    parts = [_split(ch) for ch in run]
    initials = [_INITIAL[cho] for cho, _, _ in parts]
    finals = [_FINAL[jong] for _, _, jong in parts]
    for i in range(len(parts) - 1):
        cho, jung, _ = parts[i + 1]
        if _inserts_n(run, i):
            cho = "ㄴ"
        finals[i], initials[i + 1] = _meet(parts[i][2], cho, jung)
    return [(initials[i], _VOWEL[parts[i][1]], finals[i]) for i in range(len(parts))]


def _romanize_run(run: str) -> str:
    """띄어쓰기 없이 붙어 있는 한글 음절들을 옮긴다."""
    return "".join(initial + vowel + final for initial, vowel, final in pronounce(run))


def romanize(name: str) -> str | None:
    """가게 이름을 로마자로. 한글 음절이 없으면 None."""
    if not any(_is_syllable(ch) for ch in name):
        return None
    out: list[str] = []
    i = 0
    while i < len(name):
        if not _is_syllable(name[i]):
            out.append(name[i])  # 영문, 숫자, 기호, 빈칸은 그대로
            i += 1
            continue
        end = i
        while end < len(name) and _is_syllable(name[end]):
            end += 1
        text = _romanize_run(name[i:end])
        if i == 0 or not name[i - 1].isalnum():  # 단어 첫 글자는 대문자 (먹골DT점 → MeokgolDTjeom)
            text = text[0].upper() + text[1:]
        out.append(text)
        i = end
    return "".join(out)
