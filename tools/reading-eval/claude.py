"""Asks each Claude model the app offers to transcribe the pages, with the app's own instructions."""
import base64, io, json, os, re, sys, textwrap, time, urllib.error, urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from PIL import Image

SOURCE = (Path(__file__).parent / "../../Tolstoy/Services/ClaudeTranscriber.swift").read_text()
SYSTEM = textwrap.dedent(re.search(r'static let systemPrompt = """\n(.*?)\n    """', SOURCE, re.S)[1])
MODELS = re.findall(r'case (?:accurate|economical) = "([^"]+)"', SOURCE)
MAX_TOKENS = int(re.search(r"static let maxOutputTokens = (\d+)", SOURCE)[1])


def ask(model, jpeg, number):
    body = {"model": model, "max_tokens": MAX_TOKENS, "system": SYSTEM, "messages": [{"role": "user", "content": [
        {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": base64.b64encode(jpeg).decode()}},
        {"type": "text", "text": f"Transcribe page {number}."}]}]}
    req = urllib.request.Request("https://api.anthropic.com/v1/messages", json.dumps(body).encode(), {
        "x-api-key": os.environ["ANTHROPIC_API_KEY"].split()[0], "anthropic-version": "2023-06-01", "content-type": "application/json"})
    for attempt in range(6):
        try:
            with urllib.request.urlopen(req, timeout=180) as r:
                return json.loads(r.read())
        except urllib.error.HTTPError as e:
            if e.code not in (429, 500, 502, 503, 529) or attempt == 5:
                raise SystemExit(f"{model}: HTTP {e.code} {e.read()[:300]!r}")
            time.sleep(5 * 2 ** attempt)


def small(path):
    """The JPEG the app sends: 1568 pixels on the long edge, quality 80."""
    im = Image.open(path).convert("RGB")
    k = 1568 / max(im.size)
    out = io.BytesIO()
    im.resize((round(im.width * k), round(im.height * k)), Image.LANCZOS).save(out, "JPEG", quality=80)
    return out.getvalue()


def main(d):
    pages = json.loads((d / "pages.json").read_text())
    for model in MODELS:
        def one(p):
            r = ask(model, small(d / f"{p['id']}.jpg"), p["page"])
            text = "".join(b.get("text", "") for b in r["content"] if b["type"] == "text")
            (d / f"{p['id']}.{model}.txt").write_text(text)
            return r["usage"]["input_tokens"], r["usage"]["output_tokens"], r["stop_reason"]
        with ThreadPoolExecutor(4) as pool:
            got = list(pool.map(one, pages))
        odd = [g[2] for g in got if g[2] != "end_turn"]
        print(f"{model}: {sum(g[0] for g in got)} tokens in, {sum(g[1] for g in got)} out, unusual stops: {odd or 'none'}")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
