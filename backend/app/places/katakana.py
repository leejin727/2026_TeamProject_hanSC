"""가게 이름의 한글을 가타카나 읽는 법으로 옮긴다 (일본어 화면용, 2026-12-02).

일본어 화면에서는 로마자 대신 가타카나를 괄호로 붙인다: "먹골숯불갈비 (モッコルスップルガルビ)".
AI를 부르지 않고 코드 규칙으로만 옮긴다. 로마자와 같은 소리 바뀜(연음, 비음화 등, romanize.py)을 먼저 적용하고,
일본 매체에서 흔히 쓰는 한국어 가타카나 표기 관례를 따른다. 공식 표기법은 없다.
- 낱말 첫머리의 ㄱ·ㄷ·ㅂ·ㅈ은 맑은소리(カ·タ·パ·チャ), 모음이나 ㄴ·ㄹ·ㅁ·ㅇ 받침 뒤에서는 흐린소리(ガ·ダ·バ·ジャ)
  예: 대구 → テグ, 광주 → クァンジュ, 부산 → プサン
- 받침: ㄴ·ㅇ → ン, ㅁ → ム, ㄹ → ル, ㄱ → ク, ㅂ → プ, ㄷ(ㅅ·ㅈ 등) → ッ. ㄱ·ㄷ·ㅂ 받침 뒤에 자음이 오면 ッ
  예: 먹골 → モッコル, 압구정 → アックジョン, 명동 → ミョンドン, 종로 → チョンノ
- 한글이 아닌 글자는 그대로 두고, 한글 음절이 없으면 None.

한계: 회사가 정한 일본어 이름(스타벅스 → スターバックス가 아니라 スタボッス), 장음(ー), 띄어 쓴 단어 사이의 소리 바뀜,
낱말 안의 된소리되기(먹골점 → モッコルジョム, 실제 소리는 モッコルチョム에 가깝다)는 반영하지 못한다.
"""

from app.places.romanize import _is_syllable, pronounce

# 자음 줄 → (a, i, u, e, o)
_ROWS = {
    "": ("ア", "イ", "ウ", "エ", "オ"),
    "k": ("カ", "キ", "ク", "ケ", "コ"),
    "g": ("ガ", "ギ", "グ", "ゲ", "ゴ"),
    "s": ("サ", "シ", "ス", "セ", "ソ"),
    "t": ("タ", "ティ", "トゥ", "テ", "ト"),
    "d": ("ダ", "ディ", "ドゥ", "デ", "ド"),
    "n": ("ナ", "ニ", "ヌ", "ネ", "ノ"),
    "h": ("ハ", "ヒ", "フ", "ヘ", "ホ"),
    "p": ("パ", "ピ", "プ", "ペ", "ポ"),
    "b": ("バ", "ビ", "ブ", "ベ", "ボ"),
    "m": ("マ", "ミ", "ム", "メ", "モ"),
    "r": ("ラ", "リ", "ル", "レ", "ロ"),
    "ch": ("チャ", "チ", "チュ", "チェ", "チョ"),
    "j": ("ジャ", "ジ", "ジュ", "ジェ", "ジョ"),
}
_A, _I, _U, _E, _O = range(5)
_PLAIN = {"a": _A, "i": _I, "u": _U, "eu": _U, "e": _E, "ae": _E, "eo": _O, "o": _O}
_Y_SMALL = {"ya": "ャ", "yu": "ュ", "yeo": "ョ", "yo": "ョ"}
_W_SMALL = {"wa": "ァ", "wo": "ォ", "we": "ェ", "wae": "ェ", "oe": "ェ", "wi": "ィ"}
_VOICED = {"k": "g", "t": "d", "p": "b", "ch": "j"}  # 맑은소리 줄 → 흐린소리 줄
_OBSTRUENT_FINALS = ("k", "t", "p")  # 이 받침 뒤의 자음은 된소리(맑은소리)가 되고, 받침은 ッ로 적는다
_FINAL_KANA = {"": "", "n": "ン", "ng": "ン", "m": "ム", "l": "ル", "k": "ク", "t": "ッ", "p": "プ"}


def _row(initial: str, previous_final: str | None) -> str:
    """로마자 첫소리 → 가타카나 자음 줄. previous_final이 None이면 낱말 첫 음절."""
    plain = {"g": "k", "d": "t", "b": "p", "j": "ch"}  # 예사소리 (첫머리에서 맑게, 울림소리 뒤에서 흐리게)
    if initial in plain:
        voiceless = plain[initial]
        if previous_final is None or previous_final in _OBSTRUENT_FINALS:
            return voiceless
        return _VOICED[voiceless]
    return {"kk": "k", "tt": "t", "pp": "p", "ss": "s", "jj": "ch", "l": "r"}.get(initial, initial)


def _syllable(row: str, vowel: str) -> str:
    kana = _ROWS[row]
    if vowel in _PLAIN:
        return kana[_PLAIN[vowel]]
    if vowel in _Y_SMALL:
        if row == "":
            return {"ya": "ヤ", "yu": "ユ", "yeo": "ヨ", "yo": "ヨ"}[vowel]
        if row in ("ch", "j"):  # チャ·ジャ는 이미 y 소리가 들어 있다
            return kana[{"ya": _A, "yu": _U, "yeo": _O, "yo": _O}[vowel]]
        if row in ("t", "d"):
            return kana[_E] + _Y_SMALL[vowel]  # テュ 등 (드묾)
        return kana[_I] + _Y_SMALL[vowel]  # キャ, シュ, ミョ …
    if vowel in ("ye", "yae"):
        return "イェ" if row == "" else kana[_E]  # 계 → ケ, 례 → レ (자음 뒤의 ㅖ는 ㅔ로 소리 난다)
    if vowel in _W_SMALL:
        if row == "":
            return {"wa": "ワ", "wo": "ウォ", "we": "ウェ", "wae": "ウェ", "oe": "ウェ", "wi": "ウィ"}[vowel]
        return kana[_U] + _W_SMALL[vowel]  # クァ, ファ, グォ …
    if vowel == "ui":
        return "ウィ" if row == "" else kana[_I]  # 의 → ウィ, 희 → ヒ
    raise ValueError(f"모르는 모음: {vowel}")


def _katakana_run(run: str) -> str:
    parts = pronounce(run)
    out: list[str] = []
    for i, (initial, vowel, final) in enumerate(parts):
        previous_final = parts[i - 1][2] if i else None
        # ㄱ·ㄷ·ㅂ 받침 + ㅎ → 거센소리 (백화점 → ペクァジョム): 받침을 빼고 첫소리를 맑게
        if initial == "h" and previous_final in _OBSTRUENT_FINALS:
            initial = previous_final
            out[-1] = out[-1][: -1]  # 앞 음절에 붙인 받침 글자를 뗀다
        row = _row(initial, previous_final)
        text = _syllable(row, vowel)
        if initial in ("kk", "tt", "pp", "ss", "jj") and previous_final == "":
            text = "ッ" + text  # 모음 뒤 된소리: 아빠 → アッパ
        next_initial = parts[i + 1][0] if i + 1 < len(parts) else ""
        if final in _OBSTRUENT_FINALS and next_initial not in ("", "n", "m", "r", "l", "h"):
            text += "ッ"  # 받침 뒤 자음: 먹골 → モッコル
        else:
            text += _FINAL_KANA[final]
        out.append(text)
    return "".join(out)


def katakana(name: str) -> str | None:
    """가게 이름을 가타카나 읽는 법으로. 한글 음절이 없으면 None."""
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
        out.append(_katakana_run(name[i:end]))
        i = end
    return "".join(out)
