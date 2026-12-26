#!/usr/bin/env bash
# check-rules-sheet.sh: rules-sheet.md is hand-written, so this keeps it tied
# to coding-rules.md, AGENTS.md.template and operational-rules.md (#287).
#
#   scripts/check-rules-sheet.sh            exit 0 in step, 1 with each reason
#   scripts/check-rules-sheet.sh --list     print "<fingerprint> <rule id>"
#   scripts/check-rules-sheet.sh --update   record today's fingerprints
#
# It fails when the sheet is over a cap, has a line with no rule tag or a tag
# it cannot read, cites a rule that is gone or retitled, when a rule's class
# disagrees with the sheet, and when any text of the three documents differs
# from the fingerprint recorded at the last review.
#
# scripts/rules-sheet.lock holds one line per full rule, and one per document
# for the text outside its rules: "<class> <fingerprint> <rule id>", class
# being sheet (the sheet has a line for it), gate (a script checks it) or omit
# (left out on purpose). --update is the statement "I read the changed rule
# and the sheet still says the same": it never picks a class.
#
# A fingerprint forces that re-read. It cannot prove the short wording means
# what the long one does.
set -uo pipefail

MAX_WORDS=350
# The fleet gives a worker's rules sheet 4 KB; this leaves room for a preamble.
MAX_BYTES=4000

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
ROOT=${RULES_SHEET_ROOT:-$ROOT}
SHEET="$ROOT/rules-sheet.md"
LOCK="$ROOT/scripts/rules-sheet.lock"
MODE=${1:-check}

for f in "$SHEET" "$ROOT/coding-rules.md" "$ROOT/AGENTS.md.template" "$ROOT/operational-rules.md"; do
  [ -f "$f" ] || { echo "check-rules-sheet: $f is missing" >&2; exit 2; }
  [ -r "$f" ] || { echo "check-rules-sheet: $f cannot be read" >&2; exit 2; }
done

sha() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64; else shasum -a 256 | cut -c1-64; fi
}

# Prints each rule as one record: the id, a TAB, then the rule's text with
# newlines as \001, so one rule is one line whatever it contains. Text that
# belongs to no rule (an intro, a paragraph under a section heading, a rule
# written without its number or bold) goes to one "outside the rules" record
# per document: unfingerprinted text is where a rule could be added unseen.
units() {
  awk '
    function flush() { if (id != "") printf "%s\t%s\n", id, body; id = ""; body = "" }
    /^[0-9]+\. \*\*/ { flush(); n = $1; sub(/\..*/, "", n); id = "c" n }
    /^## / { flush() }
    id != "" { body = body $0 "\001" }
    id == "" { out = out $0 "\001" }
    END { flush(); printf "c: outside the rules\t%s\n", out }
  ' "$ROOT/coding-rules.md"
  awk -v p="a: " -v h="## " '
    function flush() { if (id != "") printf "%s\t%s\n", id, body; id = ""; body = "" }
    index($0, h) == 1 { flush(); id = p substr($0, length(h) + 1) }
    id != "" { body = body $0 "\001" }
    id == "" { out = out $0 "\001" }
    END { flush(); printf "a: outside the rules\t%s\n", out }
  ' "$ROOT/AGENTS.md.template"
  awk -v p="o: " -v h="### " '
    function flush() { if (id != "") printf "%s\t%s\n", id, body; id = ""; body = "" }
    index($0, h) == 1 { flush(); id = p substr($0, length(h) + 1) }
    /^## / { flush() }
    id != "" { body = body $0 "\001" }
    id == "" { out = out $0 "\001" }
    END { flush(); printf "o: outside the rules\t%s\n", out }
  ' "$ROOT/operational-rules.md"
}

NOW=$(units | while IFS=$'\t' read -r id body; do
  printf '%s %s\n' "$(printf '%s' "$body" | sha)" "$id"
done)
[ -n "$NOW" ] || { echo "check-rules-sheet: no rules found in the full documents" >&2; exit 2; }

if [ "$MODE" = --list ]; then printf '%s\n' "$NOW"; exit 0; fi
[ -f "$LOCK" ] || { echo "check-rules-sheet: $LOCK is missing" >&2; exit 2; }
[ -r "$LOCK" ] || { echo "check-rules-sheet: $LOCK cannot be read" >&2; exit 2; }

if [ "$MODE" = --update ]; then
  tmp=$(mktemp) || exit 2
  # "|| [ -n ... ]": a last line with no newline is still a line.
  while read -r class _ id || [ -n "$class" ]; do
    [ -n "$class" ] || continue
    fp=$(printf '%s\n' "$NOW" | awk -v id="$id" '{ f = $1; sub(/^[^ ]+ /, ""); if ($0 == id) print f }')
    if [ -n "$fp" ]; then printf '%s %s %s\n' "$class" "$fp" "$id"
    else echo "check-rules-sheet: dropped \"$id\" from the lock: it is no longer a rule" >&2; fi
  done <"$LOCK" >"$tmp"
  if ! mv "$tmp" "$LOCK"; then
    rm -f "$tmp"
    echo "check-rules-sheet: could not write $LOCK" >&2
    exit 2
  fi
  exec "$0"
fi
[ "$MODE" = check ] || { echo "usage: check-rules-sheet.sh [--list|--update]" >&2; exit 2; }

BAD=0
bad() { echo "check-rules-sheet: $1"; BAD=1; }

words=$(wc -w <"$SHEET" | tr -d ' ')
bytes=$(wc -c <"$SHEET" | tr -d ' ')
[ "$words" -le "$MAX_WORDS" ] || bad "rules-sheet.md is $words words; the cap is $MAX_WORDS"
[ "$bytes" -le "$MAX_BYTES" ] || bad "rules-sheet.md is $bytes bytes; the cap is $MAX_BYTES"

REFS=$(grep -oE '\[(c[0-9]+|[ao]: [^]]+)\]' "$SHEET" | sed -e 's/^\[//' -e 's/\]$//' | LC_ALL=C sort -u)

while read -r ref; do
  [ -n "$ref" ] || continue
  printf '%s\n' "$NOW" | cut -d' ' -f2- | grep -qxF -- "$ref" \
    || bad "the sheet cites [$ref], which is not a rule in the full documents (removed or retitled)"
done <<<"$REFS"

# A line with no tag is a rule the full documents may not hold. Only headings
# and the opening paragraph (which explains the tags) go without one.
TAG='\[(c[0-9]+|[ao]: [^]]+)\]'
while read -r line; do
  [ -n "$line" ] || continue
  bad "this sheet line has no rule tag: $line"
done < <(awk 'NF && !/^#+ / { if (seen++) print }' "$SHEET" | grep -vE "$TAG" || true)
# With every readable tag taken out, a bracket left over is a tag that would
# otherwise count as no tag at all.
while read -r line; do
  [ -n "$line" ] || continue
  bad "the sheet has a tag the check cannot read, in: $line"
done < <(grep -E "$(printf '%s' "$TAG" | sed 's/^/(/; s/$/)|[][]/')" "$SHEET" | sed -E "s/$TAG//g" | grep -E '[][]' || true)

while read -r fp id; do
  line=$(awk -v id="$id" '{ c = $1; f = $2; sub(/^[^ ]+ [^ ]+ /, ""); if ($0 == id) print c " " f }' "$LOCK")
  if [ -z "$line" ]; then
    bad "\"$id\" is a full rule with no class in scripts/rules-sheet.lock (add a line: sheet, gate or omit)"
    continue
  fi
  class=${line%% *}
  case "$class" in
    sheet) printf '%s\n' "$REFS" | grep -qxF -- "$id" || bad "\"$id\" is classed sheet but no sheet line cites it" ;;
    gate | omit) if printf '%s\n' "$REFS" | grep -qxF -- "$id"; then bad "\"$id\" is cited by the sheet but classed $class"; fi ;;
    *) bad "\"$id\" has the unknown class \"$class\" in scripts/rules-sheet.lock" ;;
  esac
  [ "${line#* }" = "$fp" ] \
    || bad "\"$id\" changed since the sheet was last reviewed: re-read it, fix the sheet if needed, then run scripts/check-rules-sheet.sh --update"
done <<<"$NOW"

while read -r _ _ id || [ -n "$id" ]; do
  [ -n "$id" ] || continue
  printf '%s\n' "$NOW" | cut -d' ' -f2- | grep -qxF -- "$id" \
    || bad "scripts/rules-sheet.lock lists \"$id\", which is no longer a rule in the full documents"
done <"$LOCK"

if [ "$BAD" -eq 0 ]; then
  echo "check-rules-sheet: in step ($words of $MAX_WORDS words, $bytes of $MAX_BYTES bytes, $(printf '%s\n' "$NOW" | wc -l | tr -d ' ') rules classed)"
fi
exit "$BAD"
