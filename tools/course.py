#!/usr/bin/env python3
"""课程内容工具。

    python3 tools/course.py validate        检查格式、id、tokens 拼接
    uv run --no-project --with fugashi --with unidic-lite python tools/course.py readings
                                            用分词词典核对读音（第一道检查）
    python3 tools/course.py build           合并成 Sources/NimpoKit/Resources/Content/course.json
    uv run --no-project --with edge-tts python tools/course.py audio [--force]
                                            合成音频（缺的才合成）
"""
import asyncio
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CONTENT = ROOT / "Content"
OUT_DIR = ROOT / "Sources" / "NimpoKit" / "Resources" / "Content"
AUDIO_DIR = OUT_DIR / "audio"
PARTICLES = set("は が を に で へ と も の か ね よ から まで".split())
KANJI = re.compile(r"[一-鿿々]")
VOICE = {"f": "ja-JP-NanamiNeural", "m": "ja-JP-KeitaNeural"}


def load():
    kana = json.loads((CONTENT / "kana.json").read_text(encoding="utf-8"))
    stages = json.loads((CONTENT / "stages.json").read_text(encoding="utf-8"))
    units = {}
    for p in sorted((CONTENT / "units").glob("*.json")):
        u = json.loads(p.read_text(encoding="utf-8"))
        units[u["id"]] = u
    return kana, stages, units


def hira(s: str) -> str:
    return "".join(chr(ord(c) - 0x60) if "ァ" <= c <= "ヶ" else c for c in s)


def iter_texts(u):
    """所有带 tokens 的文本：句子、对话行。"""
    for les in u["lessons"]:
        for s in les["sentences"]:
            yield s
    for line in u.get("dialogue", {}).get("lines", []):
        yield line


def validate(verbose=True):
    kana, stages, units = load()
    errors, seen = [], {}

    def claim(i, where):
        if i in seen:
            errors.append(f"重复 id {i}：{where} 和 {seen[i]}")
        seen[i] = where

    for k in kana:
        claim(k["id"], "kana")
    staged = [uid for st in stages for uid in st["units"]]
    for uid in staged:
        if uid not in units:
            errors.append(f"stages.json 里的 {uid} 没有对应文件")
    for uid, u in units.items():
        if uid not in staged:
            errors.append(f"{uid} 不在 stages.json 里")
        claim(uid, "unit")
        word_ids = set()
        for w in u.get("words", []):
            claim(w["id"], uid)
            word_ids.add(w["id"])
            for f in ("ja", "kana", "zh"):
                if not w.get(f):
                    errors.append(f"{w['id']} 缺 {f}")
            if u["stage"] == 0 and KANJI.search(w["ja"]):
                errors.append(f"{w['id']} 阶段 0 不能有汉字")
        grammar_ids = {g["id"] for g in u.get("grammar", [])}
        for g in u.get("grammar", []):
            claim(g["id"], uid)
        for les in u["lessons"]:
            claim(les["id"], uid)
            for wid in les.get("words", []):
                if wid not in word_ids:
                    errors.append(f"{les['id']} 引用了不存在的词 {wid}")
            if not 4 <= len(les["sentences"]) <= 6:
                errors.append(f"{les['id']} 有 {len(les['sentences'])} 句，应为 4 到 6 句")
            for s in les["sentences"]:
                if s.get("speaker") not in ("staff", "me"):
                    errors.append(f"{s['id']} speaker 应为 staff 或 me")
                if s.get("grammar") and s["grammar"] not in grammar_ids:
                    errors.append(f"{s['id']} 引用了不存在的语法 {s['grammar']}")
                sw = s.get("swap")
                if sw:
                    if not (0 <= sw["token"] < len(s["tokens"])):
                        errors.append(f"{s['id']} swap.token 越界")
                    for opt in sw["options"]:
                        if len(opt) != 3:
                            errors.append(f"{s['id']} swap 选项应为 [写法, 读音, 中文]")
        d = u.get("dialogue")
        if d:
            claim(d["id"], uid)
            if not 4 <= len(d["lines"]) <= 10:
                errors.append(f"{d['id']} 有 {len(d['lines'])} 句，应为 4 到 10 句")
            if len({l['voice'] for l in d['lines']}) < 2:
                errors.append(f"{d['id']} 两个角色要用不同的 voice")
            if not any(l.get("me") for l in d["lines"]):
                errors.append(f"{d['id']} 没有标 me 的句子")
        for t in iter_texts(u):
            claim(t["id"], uid)
            for f in ("ja", "kana", "zh", "tokens"):
                if not t.get(f):
                    errors.append(f"{t['id']} 缺 {f}")
            toks = t.get("tokens", [])
            surf = "".join(x[0] for x in toks)
            read = "".join(x[1] for x in toks)
            if surf != t.get("ja"):
                errors.append(f"{t['id']} tokens 写法拼起来是「{surf}」，ja 是「{t.get('ja')}」")
            if read != t.get("kana"):
                errors.append(f"{t['id']} tokens 读音拼起来是「{read}」，kana 是「{t.get('kana')}」")
            for x in toks:
                if len(x) == 3 and (x[2] != "p" or x[0] not in PARTICLES):
                    errors.append(f"{t['id']} 助词标记不对：{x}")
                if KANJI.search(x[1]):
                    errors.append(f"{t['id']} 读音里有汉字：{x}")
            if u["stage"] == 0 and KANJI.search(t.get("ja", "")):
                errors.append(f"{t['id']} 阶段 0 不能有汉字")
    if verbose:
        n_s = sum(len(l["sentences"]) for u in units.values() for l in u["lessons"])
        n_w = sum(len(u.get("words", [])) for u in units.values())
        n_l = sum(len(u["lessons"]) for u in units.values())
        print(f"{len(units)} 个单元，{n_l} 个微课，{n_s} 句，{n_w} 个词，{len(kana)} 个假名")
        for e in errors:
            print("错误：", e)
        print("通过" if not errors else f"{len(errors)} 个错误")
    return errors


def readings():
    import fugashi
    tagger = fugashi.Tagger()

    def dict_reading(text):
        out = []
        for m in tagger(text):
            k = getattr(m.feature, "kana", None)
            out.append(hira(k) if k and k != "*" else m.surface)
        return "".join(out)

    _, _, units = load()
    flagged = 0
    for u in units.values():
        texts = list(iter_texts(u)) + [dict(id=w["id"], ja=w["ja"], kana=w["kana"]) for w in u.get("words", [])]
        for t in texts:
            if not KANJI.search(t["ja"]):
                continue
            ours = hira(t["kana"])
            theirs = dict_reading(t["ja"])
            norm = lambda s: re.sub(r"[。、？！?!「」 　…〜ー]", "", s)
            if norm(ours) != norm(theirs):
                flagged += 1
                print(f"{t['id']}  {t['ja']}\n   我们：{t['kana']}\n   词典：{theirs}")
    print(f"{flagged} 处读音和词典不一致（词典也会读错，逐条人工判断）")


def build():
    errors = validate(verbose=False)
    if errors:
        validate()
        sys.exit(1)
    kana, stages, units = load()
    course = {
        "version": 1,
        "kana": kana,
        "stages": [dict(st, units=[units[uid] for uid in st["units"]]) for st in stages],
    }
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    (OUT_DIR / "course.json").write_text(json.dumps(course, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print("wrote", OUT_DIR / "course.json")


def audio_jobs():
    kana, _, units = load()
    jobs = []  # (filename, text, voice, rate)
    for k in kana:
        jobs.append((f"{k['id']}.mp3", k["char"], VOICE["f"], "-35%"))
    for u in units.values():
        for w in u.get("words", []):
            jobs.append((f"{w['id']}.mp3", w["ja"], VOICE["f"], "-15%"))
        for les in u["lessons"]:
            for s in les["sentences"]:
                v = VOICE["f"] if s["speaker"] == "staff" else VOICE["m"]
                jobs.append((f"{s['id']}.mp3", s["ja"], v, "+0%"))
                jobs.append((f"{s['id']}_slow.mp3", s["ja"], v, "-30%"))
                for i, opt in enumerate((s.get("swap") or {}).get("options", [])):
                    jobs.append((f"{s['id']}_swap{i}.mp3", opt[0], VOICE["f"], "-15%"))
        for line in u.get("dialogue", {}).get("lines", []):
            v = VOICE[line["voice"]]
            jobs.append((f"{line['id']}.mp3", line["ja"], v, "+0%"))
            jobs.append((f"{line['id']}_slow.mp3", line["ja"], v, "-30%"))
    return jobs


async def synth_all(force=False):
    import edge_tts
    AUDIO_DIR.mkdir(parents=True, exist_ok=True)
    jobs = [j for j in audio_jobs() if force or not (AUDIO_DIR / j[0]).exists()]
    print(f"需要合成 {len(jobs)} 个文件")
    sem = asyncio.Semaphore(6)
    failed = []

    async def one(job):
        name, text, voice, rate = job
        async with sem:
            for attempt in range(3):
                try:
                    await edge_tts.Communicate(text, voice, rate=rate).save(str(AUDIO_DIR / name))
                    return
                except Exception as e:  # noqa: BLE001
                    err = e
                    await asyncio.sleep(1 + attempt * 2)
            failed.append((name, text, str(err)))

    await asyncio.gather(*(one(j) for j in jobs))
    for name, text, _ in failed:
        # 退路：系统自带的 Kyoko 合成，存成 m4a
        aiff = AUDIO_DIR / (name + ".aiff")
        subprocess.run(["say", "-v", "Kyoko", "-o", str(aiff), text], check=False)
        subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", str(aiff), str(AUDIO_DIR / name.replace(".mp3", ".m4a"))], check=False)
        aiff.unlink(missing_ok=True)
    print(f"完成；{len(failed)} 个改用系统语音")


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "validate"
    if cmd == "validate":
        sys.exit(1 if validate() else 0)
    elif cmd == "readings":
        readings()
    elif cmd == "build":
        build()
    elif cmd == "audio":
        asyncio.run(synth_all(force="--force" in sys.argv))
    else:
        print(__doc__)


if __name__ == "__main__":
    main()
