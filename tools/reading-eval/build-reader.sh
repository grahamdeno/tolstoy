#!/bin/bash
# Builds the app's own page reader (Apple's Vision, plus the app's rules for paragraphs, joined words and running
# heads) as a Mac command. The code is taken from the app's files, so the test can't drift from the app.
set -euo pipefail
mkdir -p "${1:?build folder}"; B=$(cd "$1" && pwd)
cd "$(dirname "$0")"
S=../../Tolstoy/Services
{ echo 'import CoreGraphics'; echo 'import Foundation'; echo 'import Vision'
  sed -n '/^\/\/\/ Reading a scanned page on the iPhone itself/,/^}/p' $S/OnDeviceReader.swift; } > "$B/OnDeviceReader.swift"
{ echo 'import CoreGraphics'; echo 'import Foundation'
  sed -n '/^struct PageAnchors/,/^}/p' $S/Anchors.swift
  echo 'enum Anchoring {'
  sed -n '/^    static func words(in text: String)/,/^    }/p' $S/Anchors.swift
  echo '}'; } > "$B/Anchors.swift"
grep -q 'static func page(from' "$B/OnDeviceReader.swift" && grep -q 'static func words' "$B/Anchors.swift"
cp $S/TextChunker.swift "$B/"
cp read.swift "$B/main.swift"
cat > "$B/Support.swift" <<'S'
import Foundation
extension Collection { subscript(safe i: Index) -> Element? { indices.contains(i) ? self[i] : nil } }
/// Scans read on the phone have no picture markers; only Claude writes them.
enum FigureMarkup { static func token(in s: String) -> String? { nil } }
S
swiftc -O -o "$B/reader" "$B"/*.swift
