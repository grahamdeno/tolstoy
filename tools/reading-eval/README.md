# Page reading accuracy test

Scores how well Tolstoy reads scanned pages: the iPhone's own reading and both Claude models the app offers.

- **Pages:** 60 real scans, 10 in a row from each of six public-domain books (`books.json`), chosen by a fixed rule.
- **Answers:** the text Wikisource volunteers proofread against the same scans.
- **iPhone reading:** the app's own code, taken from `OnDeviceReader.swift` when the test runs, on a Mac. Apple's text
  recognition is the same framework there, but an iPhone could differ slightly.
- **Claude:** the app's own instructions and models, read from `ClaudeTranscriber.swift`. Needs the repository secret
  `ANTHROPIC_API_KEY`; without it, that half fails and says so.
- **Score:** word error rate, in `score.py`.

It runs on GitHub when the `eval-reading` branch is pushed. Results are in the run's log. The Claude half runs only when the commit
message contains `[claude]`, because each run costs a little.
