"""Downloads the test pages: each scan, and the text volunteers proofread for it. Nothing here is kept in the repo."""
import html, json, re, sys, time, urllib.parse, urllib.request
from html.parser import HTMLParser
from pathlib import Path

HERE = Path(__file__).parent
API = "https://en.wikisource.org/w/api.php"
AGENT = {"User-Agent": "reading-accuracy-test/1.0 (automated test of page reading)"}


def get(url, data=None):
    for attempt in range(8):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, data=data, headers=AGENT), timeout=60) as r:
                return r.read()
        except Exception as e:
            if attempt == 7:
                raise
            print("  retry:", e, file=sys.stderr)
            wait = getattr(e, "headers", None) and e.headers.get("Retry-After")
            time.sleep(int(wait) + 1 if wait and wait.isdigit() else 3 * 2 ** attempt)


def api(**p):
    p.update(format="json", formatversion="2")
    time.sleep(0.3)
    return json.loads(get(API, urllib.parse.urlencode(p).encode()))


class Text(HTMLParser):
    """The words a reader sees: no styles, note numbers, back links or page furniture."""
    VOID = {"br", "img", "hr", "wbr", "link", "meta", "input"}
    BLOCK = {"p", "div", "br", "li", "h1", "h2", "h3", "h4", "tr", "td", "hr", "dd", "dt"}

    def __init__(self):
        super().__init__()
        self.out, self.skip, self.stack = [], 0, []

    def handle_starttag(self, tag, attrs):
        if tag in self.BLOCK:
            self.out.append("\n")
        if tag in self.VOID:
            return
        a = dict(attrs)
        classes = (a.get("class") or "").split()
        hide = tag in ("style", "script") or "display:none" in (a.get("style") or "").replace(" ", "") \
            or bool({"reference", "mw-cite-backlink", "ws-noexport", "noprint", "pagenum", "error"} & set(classes))
        self.stack.append((tag, hide))
        self.skip += hide

    def handle_endtag(self, tag):
        while self.stack:
            t, hide = self.stack.pop()
            self.skip -= hide
            if t == tag:
                break

    def handle_data(self, d):
        if not self.skip:
            self.out.append(d)


def rendered(title, wikitext):
    body = re.sub(r"<noinclude>.*?</noinclude>", "", wikitext, flags=re.S)   # the running head and page number
    page = api(action="parse", title=title, text=body, contentmodel="wikitext", prop="text",
               disablelimitreport="1", disableeditsection="1")["parse"]["text"]
    t = Text()
    t.feed(page)
    return html.unescape("".join(t.out)).strip()


def main(out):
    spec = json.loads((HERE / "books.json").read_text())
    n, pages = spec["pages_per_book"], []
    for b, book in enumerate(spec["books"]):
        file = book["file"]
        info = api(action="query", titles="File:" + file, prop="imageinfo", iiprop="size")["query"]["pages"][0]
        count = info["imageinfo"][0]["pagecount"]
        run, i = [], int(count * spec["start_at"])
        while len(run) < n and i <= count:
            titles = [f"Page:{file}/{k}" for k in range(i, min(i + 20, count + 1))]
            found = {p["title"].rsplit("/", 1)[1]: p for p in api(
                action="query", titles="|".join(titles), prop="proofread|revisions", rvprop="content", rvslots="main")["query"]["pages"]}
            for t in titles:
                k = t.rsplit("/", 1)[1]
                p = found.get(k, {})
                if (p.get("proofread") or {}).get("quality", 0) >= 3:
                    run.append((int(k), p["title"], p["revisions"][0]["slots"]["main"]["content"]))
                    if len(run) == n:
                        break
                else:
                    run = []
            i += 20
        if len(run) < n:
            sys.exit(f"{file}: no {n} proofread pages in a row")
        print(f"{book['name']}: scan pages {run[0][0]} to {run[-1][0]} of {count}")
        for k, title, wikitext in run:
            ii = api(action="query", titles="File:" + file, prop="imageinfo", iiprop="url",
                     iiurlwidth="1280", iiurlparam=f"page{k}-1280px")["query"]["pages"][0]["imageinfo"][0]
            name = f"{b}-{k:04d}"
            (out / f"{name}.jpg").write_bytes(get(ii["thumburl"]))
            (out / f"{name}.truth.txt").write_text(rendered(title, wikitext))
            pages.append({"id": name, "book": book["name"], "page": k})
    (out / "pages.json").write_text(json.dumps(pages, indent=1))


if __name__ == "__main__":
    d = Path(sys.argv[1])
    d.mkdir(parents=True, exist_ok=True)
    main(d)
