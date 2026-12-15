#!/bin/bash
# Rebuilds audiobooks from a backup folder into single .m4b files, for Tolstoy.
#
#   join-audible-backup.sh "<source folder>" "<destination folder>"
#
# Source: one subfolder per book holding either one "Title.m4b", or pieces "Title.m4b.part00", "Title.m4b.part01", ...
# split byte for byte. Optional .jpg cover.
# For each book it writes "<destination>/<same subfolder>/Title.m4b" (and the cover), after checking:
#   - the pieces run part00, part01, ... with none missing,
#   - the joined file's size equals the sum of the pieces (or the single file's size),
#   - afinfo shows a duration.
# A book that fails is reported and nothing is left for it in the destination.
# The source is only ever read: nothing in it is changed, moved or deleted.
# Safe to stop and run again: books already done (right size, plays) are skipped.
# Works with macOS's own bash 3.2; needs only cat, stat, afinfo.

set -u
SRC="${1:?Give the source folder, e.g. \"$HOME/Library/CloudStorage/GoogleDrive-you@gmail.com/My Drive/Audible Backup\"}"
DEST="${2:?Give the destination folder, e.g. \"$HOME/Library/Mobile Documents/com~apple~CloudDocs/Tolstoy Audiobooks\"}"
[ -d "$SRC" ] || { echo "Source folder not found: $SRC"; exit 1; }
SRC="${SRC%/}"
mkdir -p "$DEST" || exit 1
LOG="$DEST/_join-log.txt"
echo "=== $(date) ===" >> "$LOG"

say()  { echo "$1" | tee -a "$LOG"; }
fail() { say "FAILED: $1: $2"; }
size_of() { stat -f%z "$1" 2>/dev/null || stat -c%s "$1"; }
seconds_of() { afinfo "$1" 2>/dev/null | awk -F': ' '/estimated duration/ { print int($2) }'; }
plays() { local s; s="$(seconds_of "$1")"; [ -n "$s" ] && [ "$s" -gt 0 ]; }

# Where a book goes: the same relative subfolder under the destination.
target_dir() {
    local dir="$1" rel
    if [ "$dir" = "$SRC" ]; then rel=""; else rel="${dir#"$SRC"/}"; fi
    if [ -n "$rel" ]; then echo "$DEST/$rel"; else echo "$DEST"; fi
}

# Already done: present at the expected size and plays.
already_done() { [ -f "$1" ] && [ "$(size_of "$1")" = "$2" ] && plays "$1"; }

copy_covers() {
    local dir="$1" out="$2" f
    for f in "$dir"/*.jpg "$dir"/*.jpeg "$dir"/*.JPG "$dir"/*.png; do
        [ -f "$f" ] || continue
        [ -f "$out/$(basename "$f")" ] || cp "$f" "$out/" 2>/dev/null
    done
}

LIST="$(mktemp)"
trap 'rm -f "$LIST" "$LIST.sorted" "$LIST.bases"' EXIT

find "$SRC" -type d -name '.*' -prune -o -type d -print | while IFS= read -r dir; do
    out="$(target_dir "$dir")"

    # 1. Single .m4b files.
    for f in "$dir"/*.m4b "$dir"/*.M4B; do
        [ -f "$f" ] || continue
        name="$(basename "$f")"
        expected="$(size_of "$f")"
        if already_done "$out/$name" "$expected"; then say "SKIP: $name (already done)"; continue; fi
        mkdir -p "$out"
        tmp="$out/.$name.joining"
        if cp "$f" "$tmp" && [ "$(size_of "$tmp")" = "$expected" ] && plays "$tmp"; then
            mv "$tmp" "$out/$name"; copy_covers "$dir" "$out"; say "OK: $name"
        else
            rm -f "$tmp"; fail "$name" "copy didn't match or doesn't play"
        fi
    done

    # 2. Split books: Title.m4b.partNN, grouped by title, in numeric order.
    : > "$LIST"
    for f in "$dir"/*.part[0-9]*; do
        [ -f "$f" ] || continue
        name="$(basename "$f")"
        if [[ "$name" =~ ^(.+\.[mM]4[bB])\.part([0-9]+)$ ]]; then
            printf '%s\t%d\t%s\n' "${BASH_REMATCH[1]}" "$((10#${BASH_REMATCH[2]}))" "$f" >> "$LIST"
        fi
    done
    [ -s "$LIST" ] || continue
    sort -t "$(printf '\t')" -k1,1 -k2,2n "$LIST" > "$LIST.sorted"

    cut -f1 "$LIST.sorted" | uniq > "$LIST.bases"
    while IFS= read -r base; do
        parts=(); total=0; next=0; gap=""
        while IFS="$(printf '\t')" read -r b n p; do
            [ "$b" = "$base" ] || continue
            if [ "$n" -ne "$next" ]; then gap="part $(printf '%02d' "$next") is missing"; break; fi
            parts+=("$p"); total=$((total + $(size_of "$p"))); next=$((next + 1))
        done < "$LIST.sorted"
        if [ -n "$gap" ]; then fail "$base" "$gap"; continue; fi
        if already_done "$out/$base" "$total"; then say "SKIP: $base (already done)"; continue; fi
        mkdir -p "$out"
        tmp="$out/.$base.joining"
        if cat "${parts[@]}" > "$tmp" && [ "$(size_of "$tmp")" = "$total" ] && plays "$tmp"; then
            mv "$tmp" "$out/$base"; copy_covers "$dir" "$out"
            say "OK: $base (${#parts[@]} pieces, $total bytes, $(seconds_of "$out/$base") s)"
        else
            rm -f "$tmp"; fail "$base" "joined size isn't the sum of the pieces, or it doesn't play"
        fi
    done < "$LIST.bases"
done

RUN="$(awk '/^=== /{n=NR} END{print n}' "$LOG")"
OK="$(tail -n +"$RUN" "$LOG" | grep -c '^OK: ')"
FAILED="$(tail -n +"$RUN" "$LOG" | grep -c '^FAILED: ')"
SKIPPED="$(tail -n +"$RUN" "$LOG" | grep -c '^SKIP: ')"
say "Finished: $OK rebuilt, $SKIPPED already done, $FAILED failed. Nothing in the source was changed. Log: $LOG"
