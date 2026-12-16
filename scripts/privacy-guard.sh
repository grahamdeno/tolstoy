#!/usr/bin/env bash
# Privacy guard for Tolstoy.
# Promise: page images go only to Anthropic; books, text and listening stay on the phone.
# Enforced here:
#   1. The only network host in app code is api.anthropic.com (console.anthropic.com is allowed as a plain link),
#      except BookFinder.swift, which may also use www.gutenberg.org, librivox.org and (from 0.69.1) archive.org (free
#      editions and recordings; the Internet Archive already served LibriVox downloads) and
#      openlibrary.org, covers.openlibrary.org and itunes.apple.com (covers), all reader-initiated.
#      GoogleVoice.swift may use only texttospeech.googleapis.com (Google voices, with the reader's own key, from 0.41.0).
#   2. Only ClaudeTranscriber.swift, BookFinder.swift and GoogleVoice.swift may use a network API (URLSession, web
#      views, sockets...).
#   3. No analytics or tracking SDK names appear anywhere in app code.
# Usage: scripts/privacy-guard.sh [source-dir]   (default: Tolstoy)
#        scripts/privacy-guard.sh --self-test
set -euo pipefail

ALLOWED_HOSTS='^(api\.anthropic\.com|console\.anthropic\.com)$'
NETWORK_FILES='^(ClaudeTranscriber\.swift|BookFinder\.swift|GoogleVoice\.swift)$'
VOICE_FILE='GoogleVoice.swift'
VOICE_HOSTS='^texttospeech\.googleapis\.com$'
FINDER_FILE='BookFinder.swift'
FINDER_HOSTS='^(www\.gutenberg\.org|librivox\.org|archive\.org|openlibrary\.org|covers\.openlibrary\.org|itunes\.apple\.com|www\.googleapis\.com)$'
# Other ways to reach the network. None may appear outside the transcriber.
NETWORK_APIS='URLSession|NWConnection|CFNetwork|NSURLConnection|AsyncImage|WKWebView|SFSafariViewController|import Network|import WebKit|NSStream|CFStream'
BANNED='Firebase|Amplitude|Mixpanel|Segment|Sentry|Crashlytics|AppsFlyer|Adjust|FacebookSDK|GoogleAnalytics|TelemetryDeck'

check() {
  local dir="$1" fail=0

  # 1. Hosts
  while IFS= read -r line; do
    file="${line%%:*}"
    host=$(echo "$line" | grep -oE '(https?|wss?)://[^/"[:space:])]+' | sed -E 's#(https?|wss?)://##')
    for h in $host; do
      if [[ "$(basename "$file")" == "$FINDER_FILE" && "$h" =~ $FINDER_HOSTS ]]; then continue; fi
      if [[ "$(basename "$file")" == "$VOICE_FILE" && "$h" =~ $VOICE_HOSTS ]]; then continue; fi
      if ! [[ "$h" =~ $ALLOWED_HOSTS ]]; then
        echo "FAIL: $file uses host $h (not on the allowed list)"
        fail=1
      fi
    done
  done < <(grep -rnE '(https?|wss?)://' "$dir" --include='*.swift' || true)

  # 2. URLSession only in the transcriber
  while IFS= read -r file; do
    if ! [[ "$(basename "$file")" =~ $NETWORK_FILES ]]; then
      echo "FAIL: $file uses a network API (only ClaudeTranscriber.swift, BookFinder.swift and GoogleVoice.swift may)"
      fail=1
    fi
  done < <(grep -rlE "$NETWORK_APIS" "$dir" --include='*.swift' || true)

  # 3. No tracking SDKs
  if grep -rnE "import ($BANNED)" "$dir" --include='*.swift'; then
    echo "FAIL: analytics or tracking SDK imported"
    fail=1
  fi

  return $fail
}

self_test() {
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  # A clean tree must pass.
  mkdir -p "$tmp/clean"
  cat > "$tmp/clean/ClaudeTranscriber.swift" <<'EOF'
let u = URL(string: "https://api.anthropic.com/v1/messages")!
let s = URLSession.shared
EOF
  if ! check "$tmp/clean" >/dev/null; then echo "SELF-TEST FAIL: clean tree rejected"; return 1; fi

  # A bad host must fail.
  mkdir -p "$tmp/host"
  echo 'let u = URL(string: "https://evil.example.com/collect")!' > "$tmp/host/Spy.swift"
  if check "$tmp/host" >/dev/null; then echo "SELF-TEST FAIL: bad host not caught"; return 1; fi

  # URLSession outside the transcriber must fail.
  mkdir -p "$tmp/session"
  echo 'let s = URLSession.shared' > "$tmp/session/Other.swift"
  if check "$tmp/session" >/dev/null; then echo "SELF-TEST FAIL: stray URLSession not caught"; return 1; fi

  # The voice file may reach only Google's Text-to-Speech, and Google's host is not allowed anywhere else.
  mkdir -p "$tmp/voice" "$tmp/voicehost"
  echo 'let u = URL(string: "https://texttospeech.googleapis.com/v1/text:synthesize")!' > "$tmp/voice/GoogleVoice.swift"
  if ! check "$tmp/voice" >/dev/null; then echo "SELF-TEST FAIL: Google voice host rejected in GoogleVoice.swift"; return 1; fi
  echo 'let u = URL(string: "https://www.googleapis.com/collect")!' > "$tmp/voicehost/GoogleVoice.swift"
  if check "$tmp/voicehost" >/dev/null; then echo "SELF-TEST FAIL: other Google host allowed in GoogleVoice.swift"; return 1; fi
  mkdir -p "$tmp/voiceelsewhere"
  echo 'let u = URL(string: "https://texttospeech.googleapis.com/v1")!' > "$tmp/voiceelsewhere/Other.swift"
  if check "$tmp/voiceelsewhere" >/dev/null; then echo "SELF-TEST FAIL: Google voice host allowed outside GoogleVoice.swift"; return 1; fi

  # A tracking SDK must fail.
  mkdir -p "$tmp/sdk"
  echo 'import Firebase' > "$tmp/sdk/App.swift"
  if check "$tmp/sdk" >/dev/null; then echo "SELF-TEST FAIL: tracking SDK not caught"; return 1; fi

  # A web view import must fail.
  mkdir -p "$tmp/web"
  echo 'import WebKit' > "$tmp/web/Page.swift"
  if check "$tmp/web" >/dev/null; then echo "SELF-TEST FAIL: WebKit not caught"; return 1; fi

  # A websocket host must fail.
  mkdir -p "$tmp/ws"
  echo 'let u = URL(string: "wss://evil.example.com/socket")!' > "$tmp/ws/Socket.swift"
  if check "$tmp/ws" >/dev/null; then echo "SELF-TEST FAIL: websocket host not caught"; return 1; fi

  # The finder may use its two sites, and nothing else.
  mkdir -p "$tmp/finder"
  echo 'let u = URL(string: "https://www.gutenberg.org/ebooks/search.opds/")!; let s = URLSession.shared' > "$tmp/finder/BookFinder.swift"
  if ! check "$tmp/finder" >/dev/null; then echo "SELF-TEST FAIL: finder's own sites rejected"; return 1; fi
  echo 'let u = URL(string: "https://evil.example.com/collect")!' >> "$tmp/finder/BookFinder.swift"
  if check "$tmp/finder" >/dev/null; then echo "SELF-TEST FAIL: other host in the finder not caught"; return 1; fi

  # The finder's sites must fail anywhere else.
  mkdir -p "$tmp/elsewhere"
  echo 'let u = URL(string: "https://librivox.org/api/feed/audiobooks")!' > "$tmp/elsewhere/Library.swift"
  if check "$tmp/elsewhere" >/dev/null; then echo "SELF-TEST FAIL: finder host outside the finder not caught"; return 1; fi

  echo "Privacy guard self-test passed (12 cases)."
}

if [[ "${1:-}" == "--self-test" ]]; then
  self_test
else
  dir="${1:-Tolstoy}"
  if check "$dir"; then
    echo "Privacy guard passed for $dir."
  else
    exit 1
  fi
fi
