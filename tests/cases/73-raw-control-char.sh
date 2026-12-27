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
rc_expect "a raw NUL in a source file is refused" 1 '^✗ nul\.py: 1 raw NUL byte\(s\): git treats the file as binary' 'Write the escape'

printf 'a\000b\000c\000\n' >"$RC/three.js"
rc_run three.js
rc_expect "the message counts the NULs" 1 '^✗ three\.js: 3 raw NUL'

# git itself only looks at the first 8000 bytes; the check reads the whole blob.
{ i=0; while [ "$i" -lt 300 ]; do echo "line $i of plain text, long enough to pass eight kilobytes"; i=$((i + 1)); done; printf 'tail\000\n'; } >"$RC/late.md"
rc_run late.md
rc_expect "a NUL past the first 8 KB is refused" 1 '^✗ late\.md: 1 raw NUL'

printf 'x = "\000"  # scaffold-allow: demo\n' >"$RC/marked.py"
rc_run marked.py
rc_expect "a scaffold-allow marker does not exempt a NUL" 1 '^✗ marked\.py: 1 raw NUL'

printf '#!/bin/sh\necho hi\000\n' >"$RC/tool"
rc_run tool
rc_expect "a file with no extension is source" 1 '^✗ tool: 1 raw NUL'

mkdir -p "$RC/my dir"
printf 'a\000\n' >"$RC/my dir/a b.txt"
rc_run "my dir/a b.txt"
rc_expect "a path with a space is read" 1 '^✗ my dir/a b\.txt: 1 raw NUL'

printf 'staged\000\n' >"$RC/idx.py"
git -C "$RC" add idx.py
printf 'cleaned\n' >"$RC/idx.py"
( cd "$RC" && printf '%s\0' idx.py | .githooks/lib/check-hygiene ) >"$HOOK_OUT" 2>&1 && RC_RC=0 || RC_RC=$?
rc_expect "the staged blob is judged, not the working file" 1 '^✗ idx\.py: 1 raw NUL'
git -C "$RC" rm -q -f --cached idx.py; rm -f "$RC/idx.py"

# --- other control bytes -----------------------------------------------------
printf 'echo "\033[1mbold\033[0m"\n' >"$RC/esc.sh"
rc_run esc.sh
rc_expect "a raw ESC is refused, and the line is shown" 1 '^✗ esc\.sh: raw control character' '^    1:echo "\.\[1mbold'
if LC_ALL=C grep -aq "$(printf '\033')" "$HOOK_OUT"; then rc_bad "the raw byte is not echoed back"; else rc_ok "the raw byte is not echoed back"; fi

for rc_b in 001 007 010 013 016 032 037 177; do
  # shellcheck disable=SC2059
  printf "a = 'x\\${rc_b}y'\n" >"$RC/b.py"
  rc_run b.py
  rc_expect "byte \\$rc_b is refused" 1 '^✗ b\.py: raw control character'
done
rm -f "$RC/b.py"

{ printf 'x = 1\n'; i=0; while [ "$i" -lt 6000 ]; do printf '0123456789'; i=$((i + 1)); done; printf '\033\n'; } >"$RC/long.js"
rc_run long.js
rc_expect "a control byte at the end of a 60,000-character line is refused" 1 '^✗ long\.js: raw control character'

printf 'tab\there\r\nform\014feed\n' >"$RC/plain.txt"
printf 'caf\303\251 \360\237\230\200 ok\n' >"$RC/utf8.md"
rc_run plain.txt utf8.md
rc_expect "tab, CR, LF, form feed and UTF-8 text pass" 0
rc_lacks "and say nothing about control characters" 'raw (NUL|control)'

printf 'e = "\033[0m"  # scaffold-allow: terminal fixture\n' >"$RC/allow.py"
rc_run allow.py
rc_expect "a scaffold-allow marker exempts its own line" 0
printf 'e = "\033[0m"  # scaffold-allow: terminal fixture\nf = "\033[1m"\n' >"$RC/allow.py"
rc_run allow.py
rc_expect "but not the next line" 1 '^✗ allow\.py: raw control character' '^    2:f = '
rc_lacks "and the exempt line is not listed" '^    1:e = '
printf 's = "scaffold-allow \033[0m"\n' >"$RC/word.py"
rc_run word.py
rc_expect "the word alone, with no comment leader, exempts nothing" 1 '^✗ word\.py: raw control character'

# --- binary assets and settings ----------------------------------------------
printf '\211PNG\r\n\032\n\000\000\000\rIHDR\000\001' >"$RC/a.png"
cp "$RC/a.png" "$RC/B.PNG"
rc_run a.png B.PNG
rc_expect "a binary asset is skipped by its extension, in either case" 0

printf 'PK\003\004\000\000' >"$RC/blob.zzz"
rc_run blob.zzz
rc_expect "a binary with an unlisted extension is refused, and the message names the way out" 1 '^✗ blob\.zzz: 2 raw NUL' '\[rules\.raw-control-char\] exclude'
printf '[rules.raw-control-char]\nexclude = ["*.zzz"]\n' >"$RC/.scaffold.toml"
rc_run blob.zzz nul.py
rc_expect "an exclude skips that path, says so, and still refuses the rest" 1 '^- blob\.zzz: raw-control-char scan skipped' '^✗ nul\.py: 1 raw NUL'
rc_lacks "the excluded file is not refused" '^✗ blob\.zzz'

printf '[rules.raw-control-char]\nseverity = "warn"\n' >"$RC/.scaffold.toml"
rc_run nul.py esc.sh
rc_expect "severity warn reports without failing" 0 '^! nul\.py: 1 raw NUL.*\(warn' '^! esc\.sh: raw control character.*\(warn'
printf '[rules.raw-control-char]\ndisabled = true\n' >"$RC/.scaffold.toml"
rc_run nul.py esc.sh
rc_expect "disabled passes" 0
rc_lacks "and prints nothing about it" 'raw (NUL|control)'
rm -f "$RC/.scaffold.toml"

rc_run --ci nul.py esc.sh
rc_expect "--ci prints an error annotation per file" 1 '^::error file=nul\.py::1 raw NUL' '^::error file=esc\.sh::raw control character'

# --- through the hook ----------------------------------------------------------
git -C "$RC" rm -r -q -f --cached . >/dev/null 2>&1 || true
rm -rf "$RC/my dir" "$RC"/*.py "$RC"/*.js "$RC"/*.md "$RC"/*.sh "$RC"/*.txt "$RC"/*.png "$RC"/*.PNG "$RC"/*.zzz "$RC/tool"
git -C "$RC" add -A
printf 'ok = 1\n' >"$RC/good.py"
git -C "$RC" add -A
if git -C "$RC" commit --quiet -m "chore: clean file" >"$HOOK_OUT" 2>&1; then rc_ok "the hook lets a clean commit through"; else rc_bad "the hook lets a clean commit through"; fi
printf 'bad = "\000"\n' >"$RC/bad.py"
git -C "$RC" add -A
if git -C "$RC" commit --quiet -m "chore: hidden change" >"$HOOK_OUT" 2>&1; then
  rc_bad "the hook refuses a commit that adds a NUL to source"
elif grep -aq 'bad\.py: 1 raw NUL' "$HOOK_OUT"; then
  rc_ok "the hook refuses a commit that adds a NUL to source"
else
  rc_bad "the hook refuses a commit that adds a NUL to source"
fi
