#!/usr/bin/env python3
"""生成 Content/kana.json：平假名、片假名的清音、浊音、半浊音和拗音。"""
import json
import pathlib

ROWS = [
    ("a", "あいうえお", ["a", "i", "u", "e", "o"]),
    ("k", "かきくけこ", ["ka", "ki", "ku", "ke", "ko"]),
    ("s", "さしすせそ", ["sa", "shi", "su", "se", "so"]),
    ("t", "たちつてと", ["ta", "chi", "tsu", "te", "to"]),
    ("n", "なにぬねの", ["na", "ni", "nu", "ne", "no"]),
    ("h", "はひふへほ", ["ha", "hi", "fu", "he", "ho"]),
    ("m", "まみむめも", ["ma", "mi", "mu", "me", "mo"]),
    ("y", "やゆよ", ["ya", "yu", "yo"]),
    ("r", "らりるれろ", ["ra", "ri", "ru", "re", "ro"]),
    ("w", "わを", ["wa", "wo"]),
    ("nn", "ん", ["n"]),
    ("g", "がぎぐげご", ["ga", "gi", "gu", "ge", "go"]),
    ("z", "ざじずぜぞ", ["za", "ji", "zu", "ze", "zo"]),
    ("d", "だぢづでど", ["da", "ji", "zu", "de", "do"]),
    ("b", "ばびぶべぼ", ["ba", "bi", "bu", "be", "bo"]),
    ("p", "ぱぴぷぺぽ", ["pa", "pi", "pu", "pe", "po"]),
]
GROUP = {r: "basic" for r in "a k s t n h m y r w nn".split()}
GROUP.update({r: "voiced" for r in "g z d b p".split()})

YOON_BASE = [("き", "k"), ("し", "sh"), ("ち", "ch"), ("に", "n"), ("ひ", "h"), ("み", "m"),
             ("り", "r"), ("ぎ", "g"), ("じ", "j"), ("び", "b"), ("ぴ", "p")]
YOON_SMALL = [("ゃ", "a"), ("ゅ", "u"), ("ょ", "o")]


def to_kata(s: str) -> str:
    return "".join(chr(ord(c) + 0x60) if "ぁ" <= c <= "ゖ" else c for c in s)


def roma_yoon(cons: str, vowel: str) -> str:
    if cons in ("sh", "ch", "j"):
        return cons + vowel
    return cons + "y" + vowel


def main():
    items = []
    for script in ("hiragana", "katakana"):
        prefix = "h" if script == "hiragana" else "k"
        conv = (lambda s: s) if script == "hiragana" else to_kata
        for row, chars, romas in ROWS:
            for ch, ro in zip(chars, romas):
                items.append({
                    "id": f"kana-{prefix}-{ro}" + ("-d" if row == "d" and ro in ("ji", "zu") else ""),
                    "char": conv(ch), "romaji": ro, "script": script,
                    "row": row, "group": GROUP[row],
                })
        for base, cons in YOON_BASE:
            for small, vowel in YOON_SMALL:
                ro = roma_yoon(cons, vowel)
                items.append({
                    "id": f"kana-{prefix}-{ro}" + ("-y" if ro in ("ja", "ju", "jo") and base == "ぢ" else ""),
                    "char": conv(base + small), "romaji": ro, "script": script,
                    "row": "yoon-" + cons, "group": "yoon",
                })
    ids = [i["id"] for i in items]
    assert len(ids) == len(set(ids)), "duplicate kana ids"
    out = pathlib.Path(__file__).resolve().parent.parent / "Content" / "kana.json"
    out.write_text(json.dumps(items, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"wrote {len(items)} kana to {out}")


if __name__ == "__main__":
    main()
