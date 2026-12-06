"""按 captions.tsv 给每张原图生成一个 HTML 页面（标题 + 设备外框），render.sh 再用 Chrome 截成 PNG。
输出每行：html 路径、png 路径、宽、高（Tab 分隔）。
"""
import html
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
RAW = os.path.join(ROOT, "build", "screenshots", "raw")
OUT = os.path.join(ROOT, "appstore", "screenshots")
TMP = sys.argv[1] if len(sys.argv) > 1 else "/tmp"

# App 的配色（Sources/NimpoKit/Views/Theme.swift）
CSS = """
:root { --paper:#F6F3EC; --side:#EEE9DE; --line:#E2DCCF; --ink:#1E2227; --ink2:#5C6068; --red:#C8432B; }
* { margin:0; padding:0; box-sizing:border-box; }
html, body { width:%(w)dpx; height:%(h)dpx; overflow:hidden; background:var(--paper); color:var(--ink);
  font-family:"PingFang SC", sans-serif; -webkit-font-smoothing:antialiased; }
.wm { position:absolute; font-family:"Hiragino Mincho ProN", serif; color:#EFEADF; line-height:1; pointer-events:none; }
h1 { font-family:"Songti SC", serif; font-weight:900; letter-spacing:.02em; line-height:1.15; }
h1 em { font-style:normal; color:var(--red); }
p.sub { color:var(--ink2); }
"""

PHONE = """
.cap { position:absolute; left:0; right:0; top:150px; text-align:center; }
h1 { font-size:118px; }
p.sub { font-size:50px; margin-top:34px; }
.wm { font-size:900px; right:-170px; top:-40px; }
.phone { position:absolute; left:50%%; top:560px; transform:translateX(-50%%); width:%(pw)dpx;
  padding:22px; border-radius:118px; background:#1B1D21; box-shadow:0 40px 90px rgba(30,34,39,.22); }
.phone img { display:block; width:100%%; border-radius:96px; }
"""

MAC = """
.cap { position:absolute; left:0; right:0; top:96px; text-align:center; }
h1 { font-size:104px; }
p.sub { font-size:46px; margin-top:22px; }
.wm { font-size:1100px; right:-120px; top:-160px; }
.win { position:absolute; left:50%%; top:400px; transform:translateX(-50%%); width:%(ww)dpx; border-radius:30px; overflow:hidden;
  box-shadow:0 0 0 2px rgba(30,34,39,.08), 0 50px 110px rgba(30,34,39,.20); }
.win img { display:block; width:100%%; }
"""

WATERMARK = {"learn": "学", "order": "聴", "speak": "話", "listening": "耳", "stats": "続", "practice": "練"}


def title_html(t):
    return re.sub(r"\*(.+?)\*", r"<em>\1</em>", html.escape(t))


def page(kind, raw, title, sub, w, h):
    key = re.sub(r"^\d+-", "", os.path.splitext(os.path.basename(raw))[0])
    wm = WATERMARK.get(key, "日")
    img = "file://" + raw
    if kind == "iphone":
        style = (CSS + PHONE) % {"w": w, "h": h, "pw": 1000}
        body = f'<div class="phone"><img src="{img}"></div>'
    else:
        style = (CSS + MAC) % {"w": w, "h": h, "ww": 2160}
        # 原图是系统截的整个窗口（已经带红黄绿按钮和圆角）
        body = f'<div class="win"><img src="{img}"></div>'
    return f"""<!DOCTYPE html><html lang="zh-Hans"><head><meta charset="utf-8"><style>{style}</style></head>
<body><div class="wm" lang="ja">{wm}</div>
<div class="cap"><h1>{title_html(title)}</h1><p class="sub">{html.escape(sub)}</p></div>
{body}</body></html>"""


def main():
    rows = []
    with open(os.path.join(os.path.dirname(__file__), "captions.tsv"), encoding="utf-8") as f:
        for line in f:
            if not line.strip() or line.startswith("#"):
                continue
            kind, name, title, sub = line.rstrip("\n").split("\t")
            rows.append((kind, name, title, sub))
    for kind, name, title, sub in rows:
        raw = os.path.join(RAW, kind, name + ".png")
        if not os.path.exists(raw):
            print(f"跳过：没有 {raw}", file=sys.stderr)
            continue
        w, h = (1320, 2868) if kind == "iphone" else (2880, 1800)
        out_dir = os.path.join(OUT, "ios" if kind == "iphone" else "mac", "zh-Hans")
        os.makedirs(out_dir, exist_ok=True)
        page_path = os.path.join(TMP, f"{kind}-{name}.html")
        with open(page_path, "w", encoding="utf-8") as f:
            f.write(page(kind, raw, title, sub, w, h))
        print("\t".join([page_path, os.path.join(out_dir, name + ".png"), str(w), str(h)]))


main()
