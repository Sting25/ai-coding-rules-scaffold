# shellcheck shell=bash
# cases/73-raw-control-char.sh: check-hygiene refuses a raw NUL or other
# control byte in a file that is not a binary asset by extension (#245).
# Sourced into the driver's shell; self-sufficient, so it also runs alone.
#
# Every control byte here is written with a printf escape: this file must pass
# the check it tests.

echo "cases/73: check-hygiene refuses raw control characters in source (#245)"

rc_ok() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
rc_bad() { echo "  ✗ $1"; sed 's/^/      /' "$HOOK_OUT" | LC_ALL=C tr -d '\000-\010\013\016-\037\177' | tail -15; FAIL=$((FAIL + 1)); }
# rc_run [--ci] FILE...: stage the files and hand them to the check.
rc_run() {
  local ci=""
  RC_RC=0
  if [ "${1:-}" = "--ci" ]; then ci=--ci; shift; fi
  git -C "$RC" add -A
  ( cd "$RC" && printf '%s\0' "$@" | .githooks/lib/check-hygiene $ci ) >"$HOOK_OUT" 2>&1 || RC_RC=$?
}
# rc_expect TITLE RC PATTERN...
rc_expect() {
  local title=$1 rc=$2 p good=1
  shift 2
  [ "$RC_RC" -eq "$rc" ] || good=0
  for p in "$@"; do grep -aqE -- "$p" "$HOOK_OUT" || good=0; done
  if [ "$good" -eq 1 ]; then rc_ok "$title"; else echo "exit $RC_RC, wanted $rc: $*" >>"$HOOK_OUT"; rc_bad "$title"; fi
}
rc_lacks() { if grep -aqE -- "$2" "$HOOK_OUT"; then rc_bad "$1"; else rc_ok "$1"; fi; }

fixture_repo RC
fixture_install "$RC" --shell

# --- NUL ---------------------------------------------------------------------
printf 'x = "a\000b"\n' >"$RC/nul.py"
rc_run nul.py
rc_expect "a raw NUL in a source file is refused" 1 '^✗ nul\.py: raw NUL byte 0x00 on line 1 \(1 in the file\): a NUL in the first 8000 bytes of a file makes git call it binary' 'Write the escape' 'put exclude = \["nul\.py"\] under \[rules\.raw-control-char\] in \.scaffold\.toml'

printf 'a\000b\000c\000\n' >"$RC/three.js"
rc_run three.js
rc_expect "the message counts the NULs" 1 '^✗ three\.js: raw NUL byte 0x00 on line 1 \(3 in the file\)'

# git only looks at the first 8000 bytes; the check reads the whole blob, since
# a later edit can bring a late NUL forward.
{ i=0; while [ "$i" -lt 300 ]; do echo "line $i of plain text, long enough to pass eight kilobytes"; i=$((i + 1)); done; printf 'tail\000\n'; } >"$RC/late.md"
rc_run late.md
rc_expect "a NUL past the first 8 KB is refused" 1 '^✗ late\.md: raw NUL byte 0x00 on line 301 \(1 in the file\)'

printf 'x = "\000"  # scaffold-allow: demo\n' >"$RC/marked.py"
rc_run marked.py
rc_expect "a scaffold-allow marker does not exempt a NUL" 1 '^✗ marked\.py: raw NUL byte'

printf '#!/bin/sh\necho hi\000\n' >"$RC/tool"
rc_run tool
rc_expect "a file with no extension is source" 1 '^✗ tool: raw NUL byte 0x00 on line 2 '

mkdir -p "$RC/my dir"
printf 'a\000\n' >"$RC/my dir/a b.txt"
rc_run "my dir/a b.txt"
rc_expect "a path with a space is read" 1 '^✗ my dir/a b\.txt: raw NUL byte' 'exclude = \["my dir/a b\.txt"\]'

printf 'staged\000\n' >"$RC/idx.py"
git -C "$RC" add idx.py
printf 'cleaned\n' >"$RC/idx.py"
( cd "$RC" && printf '%s\0' idx.py | .githooks/lib/check-hygiene ) >"$HOOK_OUT" 2>&1 && RC_RC=0 || RC_RC=$?
rc_expect "the staged blob is judged, not the working file" 1 '^✗ idx\.py: raw NUL byte'
git -C "$RC" rm -q -f --cached idx.py; rm -f "$RC/idx.py"

# --- other control bytes -----------------------------------------------------
printf 'echo "\033[1mbold\033[0m"\n' >"$RC/esc.sh"
rc_run esc.sh
rc_expect "a raw ESC is refused, and the line is shown" 1 '^✗ esc\.sh: raw control byte 0x1b \(ESC\) on line 1\.' 'exclude = \["esc\.sh"\]' '^    1:echo "\.\[1mbold'
if LC_ALL=C grep -aq "$(printf '\033')" "$HOOK_OUT"; then rc_bad "the raw byte is not echoed back"; else rc_ok "the raw byte is not echoed back"; fi
printf 'a\013b\n' >"$RC/vt.c"
rc_run vt.c
if [ "$RC_RC" -eq 1 ] && grep -aq '^    1:a\.b$' "$HOOK_OUT" && ! LC_ALL=C grep -aq "$(printf '\013')" "$HOOK_OUT"; then rc_ok "nor is a vertical tab"; else rc_bad "nor is a vertical tab"; fi

for rc_b in 001 007 010 013 016 032 037 177; do
  # shellcheck disable=SC2059
  printf "a = 'x\\${rc_b}y'\n" >"$RC/b.py"
  rc_run b.py
  rc_expect "byte \\$rc_b is refused, and named in hex" 1 "^✗ b\\.py: raw control byte 0x$(printf '%02x' "$((8#$rc_b))")[ (]"
done
rm -f "$RC/b.py"

{ printf 'x = 1\n'; i=0; while [ "$i" -lt 6000 ]; do printf '0123456789'; i=$((i + 1)); done; printf '\033\n'; } >"$RC/long.js"
rc_run long.js
rc_expect "a control byte at the end of a 60,000-character line is refused" 1 '^✗ long\.js: raw control byte 0x1b \(ESC\) on line 2\.'

printf 'tab\there\r\nform\014feed\n' >"$RC/plain.txt"
printf 'caf\303\251 \360\237\230\200 ok\n' >"$RC/utf8.md"
rc_run plain.txt utf8.md
rc_expect "tab, CR, LF, form feed and UTF-8 text pass" 0
rc_lacks "and say nothing about control characters" 'raw (NUL|control)|checked after decoding'

printf 'e = "\033[0m"  # scaffold-allow: terminal fixture\n' >"$RC/allow.py"
rc_run allow.py
rc_expect "a scaffold-allow marker exempts its own line" 0
printf 'e = "\033[0m"  # scaffold-allow: terminal fixture\nf = "\033[1m"\n' >"$RC/allow.py"
rc_run allow.py
rc_expect "but not the next line" 1 '^✗ allow\.py: raw control byte 0x1b \(ESC\) on line 2\.' '^    2:f = '
rc_lacks "and the exempt line is not listed" '^    1:e = '
{ printf 's = "\033[0m'; i=0; while [ "$i" -lt 30 ]; do printf '0123456789'; i=$((i + 1)); done; printf '"  # scaffold-allow: fixture\n'; } >"$RC/far.py"
rc_run far.py
rc_expect "a marker past column 200 still counts" 0
printf 's = "scaffold-allow \033[0m"\n' >"$RC/word.py"
rc_run word.py
rc_expect "the word alone, with no comment leader, exempts nothing" 1 '^✗ word\.py: raw control byte 0x1b'

# --- UTF-16 and UTF-32 text ----------------------------------------------------
# The NULs of the encoding are not control characters; one in the text is.
printf '\377\376"\000k\000"\000 \000=\000 \000"\000v\000"\000;\000\n\000' >"$RC/le.strings"
printf '\376\377\000h\000i\000\n' >"$RC/be.txt"
printf '\377\376\000\000h\000\000\000\n\000\000\000' >"$RC/le32.txt"
printf '\000\000\376\377\000\000\000h\000\000\000\n' >"$RC/be32.txt"
rc_run le.strings be.txt le32.txt be32.txt
rc_expect "UTF-16 and UTF-32 text with a byte-order mark passes, and each file is named" 0 \
  '^- le\.strings: UTF-16LE text, checked after decoding \(git shows no diff for it\)' '^- be\.txt: UTF-16BE text' '^- le32\.txt: UTF-32LE text' '^- be32\.txt: UTF-32BE text'
rc_lacks "with no refusal" '^✗'

printf '\377\376a\000\n\000b\000\033\000c\000\n\000' >"$RC/esc16.txt"
rc_run esc16.txt
rc_expect "a real ESC inside UTF-16 text is refused, with its line" 1 '^✗ esc16\.txt: raw control byte 0x1b \(ESC\) on line 2 \(in the decoded UTF-16LE text\)'
printf '\000\000\376\377\000\000\000a\000\000\000\007\000\000\000\n' >"$RC/bel32.txt"
rc_run bel32.txt
rc_expect "a real BEL inside UTF-32 text is refused" 1 '^✗ bel32\.txt: raw control byte 0x07 \(BEL\) on line 1 \(in the decoded UTF-32BE text\)'
printf '\376\377\000a\000\000\000b\000\n' >"$RC/nul16.txt"
rc_run nul16.txt
rc_expect "a real U+0000 inside UTF-16 text is refused" 1 '^✗ nul16\.txt: raw NUL byte 0x00 on line 1 \(1 in the file\) \(in the decoded UTF-16BE text\)'
printf '\377\376a\000\000\330\n\000' >"$RC/broken16.txt"
rc_run broken16.txt
rc_expect "a mark on bytes that do not decode buys nothing" 1 '^✗ broken16\.txt: raw NUL byte 0x00 .* It opens with a UTF-16LE mark but does not decode as UTF-16LE'
printf 'h\000i\000\n\000' >"$RC/nobom.txt"
rc_run nobom.txt
rc_expect "UTF-16 with no byte-order mark is refused for its NULs" 1 '^✗ nobom\.txt: raw NUL byte'

# --- binary assets and settings ----------------------------------------------
printf '\211PNG\r\n\032\n\000\000\000\rIHDR\000\001' >"$RC/a.png"
cp "$RC/a.png" "$RC/B.PNG"
rc_run a.png B.PNG
rc_expect "a binary asset is skipped by its extension, in either case" 0

printf 'PK\003\004\000\000' >"$RC/sheet.xlsx"
rc_run sheet.xlsx
rc_expect "an office document is skipped by its extension" 0
# The longer extension list is this rule's alone: hidden Unicode still reads a .doc.
printf '\000 hi \342\200\256 evil\n' >"$RC/n.doc"
rc_run n.doc
rc_expect "and that skip does not reach the hidden-Unicode rule" 1 '^✗ n\.doc: hidden Unicode control char'
rm -f "$RC/n.doc" "$RC/sheet.xlsx"

printf 'PK\003\004\000\000' >"$RC/blob.zzz"
rc_run blob.zzz
rc_expect "a binary with an unlisted extension is refused, and the message names the way out" 1 '^✗ blob\.zzz: raw NUL byte 0x00 on line 1 \(2 in the file\)' 'exclude = \["blob\.zzz"\] under \[rules\.raw-control-char\]'
printf '[rules.raw-control-char]\nexclude = ["*.zzz"]\n' >"$RC/.scaffold.toml"
rc_run blob.zzz nul.py
rc_expect "an exclude skips that path, says so, and still refuses the rest" 1 '^- blob\.zzz: raw-control-char scan skipped' '^✗ nul\.py: raw NUL byte'
rc_lacks "the excluded file is not refused" '^✗ blob\.zzz'

printf '[rules.raw-control-char]\nseverity = "warn"\n' >"$RC/.scaffold.toml"
rc_run nul.py esc.sh
rc_expect "severity warn reports without failing" 0 '^! nul\.py: raw NUL byte.*\(warn' '^! esc\.sh: raw control byte.*\(warn'
printf '[rules.raw-control-char]\ndisabled = true\n' >"$RC/.scaffold.toml"
rc_run nul.py esc.sh
rc_expect "disabled passes" 0
rc_lacks "and prints nothing about it" 'raw (NUL|control)|checked after decoding'
rm -f "$RC/.scaffold.toml"

rc_run --ci nul.py esc.sh
rc_expect "--ci prints an error annotation per file" 1 '^::error file=nul\.py::raw NUL byte 0x00 on line 1 ' '^::error file=esc\.sh::raw control byte 0x1b'

# --- a blob that cannot be read ------------------------------------------------
printf 'x\000\n' >"$RC/gone.py"
git -C "$RC" add gone.py
rc_sha=$(git -C "$RC" rev-parse :0:gone.py)
rc_obj="$RC/.git/objects/$(printf '%s' "$rc_sha" | cut -c1-2)/$(printf '%s' "$rc_sha" | cut -c3-)"
mv "$rc_obj" "$rc_obj.away"
RC_RC=0; ( cd "$RC" && printf '%s\0' gone.py | .githooks/lib/check-hygiene ) >"$HOOK_OUT" 2>&1 || RC_RC=$?
rc_expect "a staged file whose blob cannot be read does not pass as clean" 1 '^✗ gone\.py: the staged file cannot be read'
mv "$rc_obj.away" "$rc_obj"
RC_RC=0; ( cd "$RC" && printf '%s\0' never-staged.py | .githooks/lib/check-hygiene ) >"$HOOK_OUT" 2>&1 || RC_RC=$?
rc_expect "a path that is not in the index is passed over" 0
rc_lacks "without a word" 'cannot be read'

# --- through the hook ----------------------------------------------------------
git -C "$RC" rm -r -q -f --cached . >/dev/null 2>&1 || true
rm -rf "$RC/my dir" "$RC"/*.py "$RC"/*.js "$RC"/*.md "$RC"/*.sh "$RC"/*.txt "$RC"/*.png "$RC"/*.PNG "$RC"/*.zzz "$RC"/*.strings "$RC"/*.c "$RC/tool"
git -C "$RC" add -A
printf 'ok = 1\n' >"$RC/good.py"
git -C "$RC" add -A
if git -C "$RC" commit --quiet -m "chore: clean file" >"$HOOK_OUT" 2>&1; then rc_ok "the hook lets a clean commit through"; else rc_bad "the hook lets a clean commit through"; fi
printf 'bad = "\000"\n' >"$RC/bad.py"
git -C "$RC" add -A
if git -C "$RC" commit --quiet -m "chore: hidden change" >"$HOOK_OUT" 2>&1; then
  rc_bad "the hook refuses a commit that adds a NUL to source"
elif grep -aq 'bad\.py: raw NUL byte' "$HOOK_OUT"; then
  rc_ok "the hook refuses a commit that adds a NUL to source"
else
  rc_bad "the hook refuses a commit that adds a NUL to source"
fi
