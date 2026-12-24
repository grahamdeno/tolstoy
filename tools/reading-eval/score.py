"""Scores each reader word by word against the proofread text.

Word error rate = (wrong + missing + added words) / words in the proofread text. Capitals, punctuation and accents'
code points are ignored the way the app ignores them when it matches words (letters and digits only)."""
import json, re, statistics, sys, unicodedata
from pathlib import Path


def words(text):
    text = re.sub(r"\[\[FIGURE[^\]]*\]\]", " ", text)
    text = unicodedata.normalize("NFC", text).replace("\u00ad", "")
    parts = re.split(r"[\s\u2010-\u2015\-]+", text.lower())   # a dash or hyphen separates words on both sides
    return [w for w in ("".join(c for c in p if c.isalnum()) for p in parts) if w]


def edits(ref, got):
    """(wrong, missing, added) on the cheapest alignment."""
    row = [(j, 0, 0, j) for j in range(len(got) + 1)]
    for i, r in enumerate(ref, 1):
        new = [(i, 0, i, 0)]
        for j, g in enumerate(got, 1):
            d, u, l = row[j - 1], row[j], new[j - 1]
            same = r == g
            new.append(min((d[0] + (not same), d[1] + (not same), d[2], d[3]),
                           (u[0] + 1, u[1], u[2] + 1, u[3]), (l[0] + 1, l[1], l[2], l[3] + 1)))
        row = new
    return row[-1][1:]


def selftest():
    assert words("“Stop,” said Fanny—quite\u2019 well-known") == ["stop", "said", "fanny", "quite", "well", "known"]
    assert edits("a b c d".split(), "a x c d e".split()) == (1, 0, 1)
    assert edits("a b c".split(), []) == (0, 3, 0)
    assert sum(edits("a b c".split(), "a b c".split())) == 0


def main(d):
    pages = json.loads((d / "pages.json").read_text())
    conf = json.loads((d / "confidence.json").read_text()) if (d / "confidence.json").exists() else {}
    readers = ["iphone"] * bool(conf) + sorted({f.name.split(".", 1)[1][:-4] for f in d.glob("*.claude-*.txt")})
    out = {}
    for r in readers:
        rows = []
        for p in pages:
            ref, got = words((d / f"{p['id']}.truth.txt").read_text()), words((d / f"{p['id']}.{r}.txt").read_text())
            w, m, a = edits(ref, got)
            rows.append({**p, "words": len(ref), "wrong": w, "missing": m, "added": a,
                         "rate": (w + m + a) / max(len(ref), 1), "unsure": conf.get(p["id"], 1) < 0.6})
        out[r] = rows
        n = sum(x["words"] for x in rows)
        print(f"\n## {r}: {n} words on {len(rows)} pages")
        for k in ("wrong", "missing", "added"):
            print(f"{k}: {sum(x[k] for x in rows)} ({100 * sum(x[k] for x in rows) / n:.2f}%)")
        print(f"word error rate: {100 * sum(x['wrong'] + x['missing'] + x['added'] for x in rows) / n:.2f}%"
              f"   middle page: {100 * statistics.median(x['rate'] for x in rows):.2f}%   worst page: {100 * max(x['rate'] for x in rows):.2f}%")
        for b in dict.fromkeys(p["book"] for p in pages):
            s = [x for x in rows if x["book"] == b]
            print(f"  {b}: {100 * sum(x['wrong'] + x['missing'] + x['added'] for x in s) / sum(x['words'] for x in s):.2f}%"
                  f" of {sum(x['words'] for x in s)} words, pages " + " ".join(f"{100 * x['rate']:.1f}" for x in s))
        if r == "iphone":
            print("flagged as hard to read:", [f"{x['id']} {100 * x['rate']:.1f}%" for x in rows if x["unsure"]] or "none")
        for x in sorted(rows, key=lambda x: -x["rate"])[:3]:
            ref, got = (d / f"{x['id']}.truth.txt").read_text(), (d / f"{x['id']}.{r}.txt").read_text()
            print(f"  hardest {x['id']} {100 * x['rate']:.1f}%\n    proofread: {ref[:160]!r} … {ref[-100:]!r}\n    read:      {got[:160]!r} … {got[-100:]!r}")
    (d / "scores.json").write_text(json.dumps(out))


if __name__ == "__main__":
    selftest()
    if len(sys.argv) > 1:
        main(Path(sys.argv[1]))
    else:
        print("self-test passed")
