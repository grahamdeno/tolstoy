"""Builds a sample Tolstoy library (public-domain texts, drawn scans) for the portfolio capture. No personal books."""
import json, random, re, sys, os, textwrap, uuid
from PIL import Image, ImageDraw, ImageFont, ImageFilter
import numpy as np
TXT, OUT = sys.argv[1], sys.argv[2]
F = "/usr/share/fonts/truetype/liberation/LiberationSerif-%s.ttf"
rng = np.random.default_rng(7); random.seed(7)
W, H = 1000, 1440
def paper(tone=(236, 226, 201)):
    n = rng.normal(0, 3.2, (H, W, 1)); g = np.array(Image.fromarray(rng.integers(0, 255, (12, 9), dtype=np.uint8)).resize((W, H), Image.BICUBIC), dtype=float)[..., None] / 255 * 16 - 8
    x = np.linspace(-1, 1, W)[None, :, None]; edge = -22 * np.abs(x) ** 6
    return Image.fromarray(np.clip(np.array(tone, float) + n + g + edge, 0, 255).astype(np.uint8))
def finish(im, worn=False):
    im = im.rotate(random.uniform(-.7, .7), resample=Image.BICUBIC, fillcolor=(222, 211, 186)).filter(ImageFilter.GaussianBlur(1.5 if worn else .55))
    if worn:
        d = ImageDraw.Draw(im, "RGBA")
        d.ellipse((560, 700, 1080, 1240), fill=(120, 84, 40, 60)); im = im.filter(ImageFilter.GaussianBlur(.6))
    return im
def title_page(title, author, color):
    im = Image.new("RGB", (W, H), color); d = ImageDraw.Draw(im); cream = (240, 229, 203)
    d.rectangle((50, 50, W - 50, H - 50), outline=cream, width=4); d.rectangle((66, 66, W - 66, H - 66), outline=cream, width=1)
    y = 380
    for line in textwrap.wrap(title.upper(), 11):
        f = ImageFont.truetype(F % "Bold", 104); d.text((W / 2, y), line, font=f, fill=cream, anchor="mm"); y += 128
    d.line((W / 2 - 70, y + 10, W / 2 + 70, y + 10), fill=cream, width=3)
    d.text((W / 2, y + 90), author, font=ImageFont.truetype(F % "Italic", 52), fill=cream, anchor="mm")
    n = rng.normal(0, 5, (H, W, 1)); return Image.fromarray(np.clip(np.array(im, float) + n, 0, 255).astype(np.uint8))
def text_page(paras, n, head, worn):
    im = paper(); d = ImageDraw.Draw(im); f = ImageFont.truetype(F % "Regular", 31); y = 130; ink = (52, 44, 36)
    d.text((W / 2, 78), head.upper(), font=ImageFont.truetype(F % "Regular", 22), fill=ink, anchor="mm")
    for p in paras:
        if len(p) < 40 and re.match(r"(PART|Chapter|CHAPTER|BOOK)", p):
            y += 36; d.text((W / 2, y), p, font=ImageFont.truetype(F % "Regular", 38), fill=ink, anchor="mm"); y += 58; continue
        words, line, lines = p.split(), [], []
        first = True
        for w in words + [None]:
            width = 760 - (38 if first else 0)
            if w is None or f.getlength(" ".join(line + [w])) > width:
                lines.append((line, w is None, 38 if first else 0)); line = []; first = False
            if w: line.append(w)
        for ws, last, ind in lines:
            x = 120 + ind; tot = sum(f.getlength(w) for w in ws); gap = f.getlength(" ") if last or len(ws) < 2 else (760 - ind - tot) / (len(ws) - 1)
            for w in ws: d.text((x, y), w, font=f, fill=ink); x += f.getlength(w) + gap
            y += 39
        y += 4
    d.text((W / 2, H - 70), str(n), font=ImageFont.truetype(F % "Regular", 24), fill=ink, anchor="mm")
    return finish(im, worn)
def lines_needed(p):
    f = ImageFont.truetype(F % "Regular", 31); return 3 if len(p) < 40 else int(f.getlength(p) / 745) + 1
def pages_from(text, count):
    paras = [re.sub(r"\s+", " ", p).replace("--", "\u2014").replace("_", "").strip() for p in re.split(r"\n\s*\n", text)]; paras = [p for p in paras if p]
    out, cur, used = [], [], 0
    for p in paras:
        while p:
            need = lines_needed(p); room = 30 - used
            if need <= room: cur.append(p); used += need; p = ""
            else:
                sents = re.split(r"(?<=[.!?;,]) ", p); part = []
                while sents and lines_needed(" ".join(part + [sents[0]])) <= room: part.append(sents.pop(0))
                if part: cur.append(" ".join(part))
                p = " ".join(sents); out.append(cur); cur, used = [], 0
                if len(out) >= count: return out[:count]
    return (out + [cur])[:count]
BOOKS = [("Anna Karenina", "Leo Tolstoy", "1399", "PART ONE\r?\n", 17, (94, 30, 34), 9), ("Moby-Dick", "Herman Melville", "2701", "Call me Ishmael", 5, (28, 52, 74), 2),
  ("Pride and Prejudice", "Jane Austen", "1342", "It is a truth universally", 5, (62, 84, 58), 1), ("Middlemarch", "George Eliot", "145", "Miss Brooke had that kind", 5, (108, 74, 42), 0), ("Meditations", "Marcus Aurelius", "2680", "THE FIRST BOOK\r?\n", 5, (54, 48, 78), 0)]
ids, B = {}, os.path.join(OUT, "Books")
iso = lambda d: (__import__("datetime").datetime(2026, 12, 23, 14) - __import__("datetime").timedelta(days=d)).strftime("%Y-%m-%dT%H:%M:%SZ")
def dump(p, o): os.makedirs(os.path.dirname(p), exist_ok=True); json.dump(o, open(p, "w"), ensure_ascii=False)
for k, (t, a, num, start, n, color, at) in enumerate(BOOKS):
    raw = open(f"{TXT}/{num}.txt", encoding="utf-8", errors="replace").read(); ms = list(re.finditer(start, raw)); m = ms[-1] if num == "2680" else ms[0]
    pp = pages_from(raw[m.start():m.start() + 60000], n - 1); i = str(uuid.uuid5(uuid.NAMESPACE_URL, "sample/" + t)).upper(); ids[t] = i
    ims = [title_page(t, a, color)] + [text_page(p, j + 1, t, worn=(k == 0 and j in (5, 11))) for j, p in enumerate(pp)]
    os.makedirs(f"{B}/{i}", exist_ok=True); ims[0].save(f"{B}/{i}/source.pdf", save_all=True, append_images=ims[1:], resolution=150, quality=72, title=t, author=a)
    if k == 0: ims[1].save(f"{OUT}/scan-page.jpg", quality=80)
    dump(f"{B}/{i}/book.json", {"schemaVersion": 1, "id": i, "title": t, "createdAt": iso(20 - k), "position": {"page": at, "chunk": 0},
      "pages": [{"index": 0, **({} if t == "Moby-Dick" else {"text": ""}), "failedAttempts": 0}] + [{"index": j + 1, **({} if t == "Moby-Dick" else {"text": "\n\n".join(p)}), "failedAttempts": 0} for j, p in enumerate(pp)]})
A = ids["Anna Karenina"]
dump(f"{B}/{A}/onphone.json", {"read": list(range(17)), "unsure": [6, 12]})
dump(f"{B}/{A}/recap.json", {"throughPage": 9, "createdAt": iso(0), "recap": "The Oblonsky house has been upside down for three days. Dolly has found out that her husband, Stiva, was involved with the children's former governess, and she will not leave her rooms. Stiva is sorrier about being caught than about what he did, and he cannot find anything to say that would mend it.",
  "people": [{"name": "Stiva Oblonsky", "note": "Prince Stepan Arkadyevitch, Dolly's husband, easygoing and well liked."}, {"name": "Dolly", "note": "Darya Alexandrovna, Stiva's wife, who has shut herself in her rooms."}, {"name": "Matvey", "note": "Stiva's valet and old friend."}]})
dump(f"{B}/{A}/chat.json", {"authorName": "Leo Tolstoy", "messages": [
  {"id": str(uuid.uuid4()).upper(), "speaker": "reader", "text": "Why open with the servants and the children before we meet Dolly?", "date": iso(.2)},
  {"id": str(uuid.uuid4()).upper(), "speaker": "persona", "persona": "author", "text": "Because a quarrel does not stay in one room. The cook leaves, the children run wild, the clock is wound by habit. I wanted you to feel the whole house lose its footing before you heard one word from the wife. You have read as far as Stiva's study, so I will stop there and say only this: watch who in the house still keeps the routine.", "date": iso(.19)}]})
dump(f"{B}/{A}/notes.json", [{"id": str(uuid.uuid4()).upper(), "kind": "highlight", "position": {"page": 1, "chunk": 1}, "text": "Happy families are all alike; every unhappy family is unhappy in its own way.", "note": "The whole book in one line.", "createdAt": iso(3)}])
dump(f"{B}/authors.json", {ids[t]: a for t, a, *_ in BOOKS}); dump(f"{B}/kinds.json", {i: "book" for i in ids.values()})
dump(f"{B}/recents.json", {ids[t]: iso(j * 1.5) for j, t in enumerate(["Anna Karenina", "Moby-Dick", "Pride and Prejudice"])})
dump(f"{B}/want-order.json", [ids["Middlemarch"], ids["Meditations"]])
dump(f"{B}/shelves.json", [{"id": str(uuid.uuid4()).upper(), "name": "Novels", "bookIDs": [ids[t] for t in ids if t != "Meditations"]}, {"id": str(uuid.uuid4()).upper(), "name": "Philosophy", "bookIDs": [ids["Meditations"]]}])
print(ids)
