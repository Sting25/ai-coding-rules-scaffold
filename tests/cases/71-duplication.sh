# shellcheck shell=bash disable=SC2016
# cases/71-duplication.sh: lib/check-duplication fails a change whose added
# lines repeat code that stands elsewhere in the tree (#288). Sourced into the
# driver's shell; self-sufficient, so it also runs alone.
#
# Fixture commits bypass the hook on purpose: the gate under test is not part
# of it, and the fixtures are not real projects.

echo "cases/71: check-duplication fails copy-paste on added lines, and only that (#288)"

dp_ok() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
dp_bad() { echo "  ✗ $1"; sed 's/^/      /' "$HOOK_OUT" | tail -25; FAIL=$((FAIL + 1)); }
dp_commit() { git -C "$DP" add -A && git -C "$DP" commit --quiet --no-verify -m "$1" >/dev/null 2>&1; }  # scaffold-allow: test fixture
# dp_block PREFIX COUNT: COUNT meaningful lines, distinct per PREFIX.
dp_block() { local i; for i in $(seq 1 "$2"); do printf '  %s_step_%s "$input" --with value%s\n' "$1" "$i" "$i"; done; }
dp_branch() { git -C "$DP" checkout --quiet -f -B "$1" base && git -C "$DP" clean -fdq; }
dp_run() {
  DP_RC=0
  # No stdin: a check that reads it by mistake must fail here, not hang the suite.
  ( cd "$DP" && .githooks/lib/check-duplication "$@" ) >"$HOOK_OUT" 2>&1 </dev/null || DP_RC=$?
}
# dp_expect TITLE RC PATTERN...
dp_expect() {
  local title=$1 rc=$2 p good=1
  shift 2
  [ "$DP_RC" -eq "$rc" ] || good=0
  for p in "$@"; do grep -qE -- "$p" "$HOOK_OUT" || good=0; done
  if [ "$good" -eq 1 ]; then dp_ok "$title"; else echo "exit $DP_RC, wanted $rc: $*" >>"$HOOK_OUT"; dp_bad "$title"; fi
}
dp_lacks() { if grep -qE -- "$2" "$HOOK_OUT"; then dp_bad "$1"; else dp_ok "$1"; fi; }

fixture_repo DP
fixture_install "$DP" --shell --duplication-gate
{ echo 'helper() {'; dp_block helper 12; echo '}'; } >"$DP/lib.sh"
# Two files that already repeat each other on the base: legacy debt.
{ echo 'old_a() {'; dp_block legacy 12; echo '}'; } >"$DP/old-a.sh"
{ echo 'old_b() {'; dp_block legacy 12; echo '}'; } >"$DP/old-b.sh"
dp_commit "chore: base"
git -C "$DP" branch base

if [ -x "$DP/.githooks/lib/check-duplication" ] && [ -f "$DP/.github/workflows/duplication.yml" ] \
   && grep -qE ' \.githooks/lib/check-duplication$' "$DP/.githooks/.scaffold-manifest"; then
  dp_ok "--duplication-gate installs the check and its workflow, and records the check"
else
  ls "$DP/.githooks/lib" >"$HOOK_OUT"; dp_bad "--duplication-gate installs the check and its workflow, and records the check"
fi

# --- the two "done when" lines of the issue --------------------------------
dp_branch paste
{ echo 'copied() {'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
dp_commit "feat: paste"
dp_run --base base
dp_expect "an existing block pasted into a new file fails, naming both places" 1 \
  '^✗ new\.sh: lines 2-13, added by this change, repeat lib\.sh:2 \(8 or more lines\)' '^gate=duplication status=ran checked=1 '
if tail -n 1 "$HOOK_OUT" | grep -q 'refusal class'; then dp_ok "and the refusal class is the last line"; else dp_bad "and the refusal class is the last line"; fi
dp_run --base base --ci
dp_expect "--ci prints an annotation on the first repeated line" 1 '^::error file=new\.sh,line=2::lines 2-13, added by this change, repeat lib\.sh%3A2|^::error file=new\.sh,line=2::lines 2-13, added by this change, repeat lib\.sh:2'

dp_branch honest
{ echo 'fresh() {'; dp_block fresh 12; echo '}'; } >"$DP/new.sh"
echo '# a note' >>"$DP/old-a.sh"
dp_commit "feat: honest"
dp_run --base base
dp_expect "untouched legacy duplication does not fail a change beside it" 0 '^gate=duplication status=ran checked=2 '
dp_lacks "and nothing is reported" '^✗'

# --- what must not be flagged ----------------------------------------------
dp_branch moved
{ echo 'helper() {'; dp_block helper 12; echo '}'; } >"$DP/moved.sh"
printf '# helper now lives in moved.sh\n' >"$DP/lib.sh"
dp_commit "refactor: move helper"
dp_run --base base
dp_expect "a block moved to another file passes: its old home is gone" 0 '^gate=duplication status=ran '

dp_branch touch-legacy
sed -e 's/legacy_step_5 "\$input" --with value5/legacy_step_5 "$input" --with a_new_value/' "$DP/old-a.sh" >"$DP/t" && mv "$DP/t" "$DP/old-a.sh"
dp_commit "fix: one line of a legacy block"
dp_run --base base
dp_expect "one changed line inside a legacy repeat passes" 0 '^gate=duplication status=ran checked=1 '

dp_branch short
{ echo 'copied() {'; dp_block helper 7; echo '}'; } >"$DP/new.sh"
dp_commit "feat: seven lines"
dp_run --base base
dp_expect "seven repeated lines pass at the default of 8" 0 '^gate=duplication status=ran '
printf '\n[duplication]\nmin-lines = 6\n' >>"$DP/.scaffold.toml"
dp_commit "chore: tighten"
dp_run --base base
dp_expect "and fail once [duplication] min-lines is 6" 1 '^✗ new\.sh: lines 2-8, .* \(6 or more lines\)'
DP_RC=0; ( cd "$DP/.githooks" && lib/check-duplication --base base ) >"$HOOK_OUT" 2>&1 || DP_RC=$?
dp_expect "the setting is read when the check runs from a subdirectory" 1 '^✗ new\.sh: lines 2-8, .* \(6 or more lines\)'

dp_branch renamed
{ echo 'copied() {'; dp_block helper 12 | sed 's/\$input/$other/'; echo '}'; } >"$DP/new.sh"
dp_commit "feat: renamed variable"
dp_run --base base
dp_expect "a copy with a renamed variable is not caught (the documented limit)" 0 '^gate=duplication status=ran '

dp_branch stutter
{ echo 'fill() {'; for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do echo '  append_row "$table" --blank'; done; echo '}'; } >"$DP/new.sh"
dp_commit "feat: twenty identical lines"
dp_run --base base
dp_expect "a run is not a repeat of itself: twenty identical lines in a row pass" 0 '^gate=duplication status=ran '

dp_branch alternating
{ echo 'fill() {'; for _ in 1 2 3 4 5 6; do echo '  open_row "$table" --wide'; echo '  close_row "$table" --wide'; done; echo '}'; } >"$DP/new.sh"
dp_commit "feat: two lines alternating"
dp_run --base base
dp_expect "nor of a copy of itself that overlaps it: two lines alternating six times pass" 0 '^gate=duplication status=ran '

# Whitespace-only edits and moves of a legacy repeat add no duplication.
dp_branch reindent
{ echo 'old_a() {'; echo '  if ready; then'; dp_block legacy 12 | sed 's/^/    /'; echo '  fi'; echo '}'; } >"$DP/old-a.sh"
dp_commit "refactor: wrap a legacy copy in a guard"
dp_run --base base
dp_expect "reindenting one copy of a legacy repeat passes" 0 '^gate=duplication status='
dp_branch crlf
awk '{ printf "%s\r\n", $0 }' "$DP/old-a.sh" >"$DP/t" && mv "$DP/t" "$DP/old-a.sh"
dp_commit "chore: line endings"
dp_run --base base
dp_expect "changing the line endings of a legacy copy passes" 0 '^gate=duplication status='
dp_branch move-legacy
git -C "$DP" rm -q old-a.sh
{ echo 'elsewhere() {'; dp_block legacy 12; echo '}'; } >"$DP/elsewhere.sh"
echo '# the other copy, touched' >>"$DP/old-b.sh"
dp_commit "refactor: move one legacy copy"
dp_run --base base
dp_expect "moving one copy of a legacy repeat to a new file passes" 0 '^gate=duplication status=ran checked=2 '

dp_branch symlink
ln -s lib.sh "$DP/alias.sh"
{ echo 'helper() {'; dp_block rewritten 12; echo '}'; } >"$DP/lib.sh"
dp_commit "feat: new code in a file that also has a symlink to it"
dp_run --base base
dp_expect "a symlink to a file is not a second home for its lines" 0 '^gate=duplication status=ran checked=1 '

dp_branch docs
dp_block helper 12 >"$DP/notes.md"
dp_commit "docs: notes"
dp_run --base base
DP_T=$(mktemp -d); DP_RC=0
( cd "$DP" && TMPDIR="$DP_T" .githooks/lib/check-duplication --base base ) >"$HOOK_OUT" 2>&1 || DP_RC=$?
dp_expect "a change to docs only has nothing to check" 0 '^gate=duplication status=empty checked=0 '
if [ -z "$(ls -A "$DP_T")" ]; then dp_ok "and it leaves no temporary files behind"; else ls -A "$DP_T" >"$HOOK_OUT"; dp_bad "and it leaves no temporary files behind"; fi
rm -rf "$DP_T"

# --- what must still be flagged --------------------------------------------
dp_branch disguised
{ echo 'copied() {'; dp_block helper 12 | awk '{ print "\t    " $0; if (NR % 3 == 0) { print ""; print "    # a comment"; print "  }" } }'; echo '}'; } >"$DP/new.sh"
dp_commit "feat: reindented paste"
dp_run --base base
dp_expect "reindenting and adding blank, comment and bracket lines does not hide a paste" 1 '^✗ new\.sh: lines 2-[0-9]+, added by this change, repeat lib\.sh:2 '

dp_branch twice
{ echo 'one() {'; dp_block brandnew 12; echo '}'; } >"$DP/one.sh"
{ echo 'two() {'; dp_block brandnew 12; echo '}'; } >"$DP/two.sh"
dp_commit "feat: the same new block twice"
dp_run --base base
dp_expect "a new block written twice in one change fails in both files" 1 '^✗ one\.sh: lines 2-13, .* repeat two\.sh:2 ' '^✗ two\.sh: lines 2-13, .* repeat one\.sh:2 '

dp_branch samefile
{ cat "$DP/lib.sh"; echo 'again() {'; dp_block helper 12; echo '}'; } >"$DP/t" && mv "$DP/t" "$DP/lib.sh"
dp_commit "feat: paste into the same file"
dp_run --base base
dp_expect "a paste lower down in the same file fails" 1 '^✗ lib\.sh: lines 16-27, .* repeat lib\.sh:2 '

dp_branch partial
{ echo 'mixed() {'; dp_block own 5; dp_block helper 12 | sed -n '3,11p'; dp_block own2 5; echo '}'; } >"$DP/new.sh"
dp_commit "feat: nine pasted lines inside new code"
dp_run --base base
dp_expect "nine pasted lines inside new code fail, and only those lines are named" 1 '^✗ new\.sh: lines 7-15, .* repeat lib\.sh:4 '

# --- names, settings and bytes that must not blind it ----------------------
dp_paste() { mkdir -p "$(dirname "$DP/$1")"; { echo 'copied() {'; dp_block helper 12; echo '}'; } >"$DP/$1"; }
dp_branch odd-names
dp_paste 'my dir/new file.sh'; dp_paste 'a"b.sh'; dp_paste './-dash.sh'; dp_paste 'x[1].sh'; dp_paste 'a\b.sh'; dp_paste './-'; dp_paste './:x.sh'
dp_commit "feat: pastes under awkward names"
dp_run --base base
dp_expect "a paste is caught in a path with spaces, a quote, a backslash, a leading dash or brackets, a leading colon, or named with one dash" 1 \
  '^✗ my dir/new file\.sh: lines 1-13, ' '^✗ a"b\.sh: lines 1-13, ' '^✗ -dash\.sh: lines 1-13, ' '^✗ x\[1\]\.sh: lines 1-13, ' '^✗ a\\b\.sh: lines 1-13, ' '^✗ -: lines 1-13, ' '^✗ :x\.sh: lines 1-13, ' '^gate=duplication status=ran checked=7 '
DP_RC=0; ( cd "$DP/my dir" && ../.githooks/lib/check-duplication --base base ) >"$HOOK_OUT" 2>&1 </dev/null || DP_RC=$?
dp_expect "and from a subdirectory, with the same paths" 1 '^✗ my dir/new file\.sh: lines 1-13, ' '^gate=duplication status=ran checked=7 '
git -C "$DP" config diff.noprefix true; git -C "$DP" config diff.interHunkContext 20; git -C "$DP" config diff.renames copies; git -C "$DP" config color.ui always
dp_run --base base
dp_expect "and whatever the local git diff settings are" 1 '^gate=duplication status=ran checked=7 '
dp_branch settings
{ echo '# top'; cat "$DP/old-a.sh"; echo '# bottom'; } >"$DP/t" && mv "$DP/t" "$DP/old-a.sh"
{ echo 'third() {'; dp_block legacy 12; echo '}'; } >"$DP/new.sh"
dp_commit "feat: a third copy, and edits around an old one"
dp_run --base base
dp_expect "the new copy of a legacy repeat fails" 1 '^✗ new\.sh: lines 2-13, '
dp_lacks "and merged hunks do not turn the old copy's lines into added ones" '^✗ old-a\.sh'
DP_RC=0; ( cd "$DP" && GIT_DIFF_OPTS=--unified=50 .githooks/lib/check-duplication --base base ) >"$HOOK_OUT" 2>&1 </dev/null || DP_RC=$?
dp_lacks "nor does GIT_DIFF_OPTS asking for context lines" '^✗ old-a\.sh'
git -C "$DP" config --unset diff.noprefix; git -C "$DP" config --unset diff.interHunkContext; git -C "$DP" config --unset diff.renames; git -C "$DP" config --unset color.ui

dp_branch attributes
dp_paste new.sh; dp_paste filtered.sh
printf 'new.sh -diff\n' >"$DP/.gitattributes"
dp_commit "feat: a paste in a file marked -diff"
git -C "$DP" rm -q filtered.sh; dp_commit "chore: drop the second file"
dp_run --base base
dp_expect "a -diff attribute does not hide a paste" 1 '^✗ new\.sh: lines 2-13, '
dp_paste filtered.sh
printf 'filtered.sh filter=strip\n' >"$DP/.gitattributes"
dp_commit "feat: a paste in a file with a filter"
dp_run --base base
dp_expect "a changed file with a clean/smudge filter is exit 2: its work tree copy may not be the commit" 2 '^error: cannot judge filtered\.sh: it has a clean/smudge filter'
DP_RC=0; ( cd "$DP/.git" && ../.githooks/lib/check-duplication --base base ) >"$HOOK_OUT" 2>&1 </dev/null || DP_RC=$?
dp_expect "inside .git it says it is not in a work tree" 2 '^error: not inside a work tree'

dp_branch tab-name
dp_paste "$(printf 'a\tb.sh')"
dp_commit "feat: a tab in the name"
dp_run --base base
dp_expect "a changed file with a tab in its name is exit 2, not a silent pass" 2 '^error: cannot judge a changed file with a tab or newline in its name'
git -C "$DP" branch -f tab-base
git -C "$DP" mv "$(printf 'a\tb.sh')" renamed.sh
dp_commit "fix: rename it"
dp_run --base tab-base
dp_expect "and renaming it, as the message says, gets it judged" 1 '^✗ renamed\.sh: lines 2-13, '

dp_branch stray-bytes
{ printf 'banner="a\rb"\n'; echo 'copied() {'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
{ echo 'copied() {'; dp_block helper 12 | awk 'NR % 2 { printf "%s\r\n", $0; next } { print }'; echo '}'; } >"$DP/mixed.sh"
dp_commit "feat: pastes git calls -text or mixed"
dp_run --base base
dp_expect "a stray carriage return or mixed line endings do not hide a paste" 1 '^✗ new\.sh: lines 2-14, ' '^✗ mixed\.sh: lines 1-13, ' '^gate=duplication status=ran checked=2 '

dp_branch nul-byte
{ printf 'blob="a\000b"\n'; echo 'copied() {'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
dp_commit "feat: a file with a NUL byte"
dp_run --base base
dp_expect "a changed file with a NUL byte is not checked, and the status line says so" 0 '^gate=duplication status=empty checked=0 .*; 1 changed file\(s\) with a NUL byte were not checked'
echo 'fresh() { :; }' >"$DP/fresh.sh"
dp_commit "feat: and an honest file beside it"
dp_run --base base
dp_expect "and says so when other files were checked too" 0 '^gate=duplication status=ran checked=1 reason=1 changed file\(s\) with a NUL byte were not checked'

dp_branch bytes
{ printf '# caf\351 in Latin-1\n'; echo '++ not a diff header'; echo 'copied() {'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
printf 'r\351sum\351\n' >"$DP/notes.md"
dp_commit "feat: a paste after odd bytes"
dp_run --base base
dp_expect "a non-UTF-8 byte or a line starting ++ does not stop it judging" 1 '^✗ new\.sh: lines 4-15, '

dp_branch crlf-paste
{ echo 'copied() {'; dp_block helper 12; echo '}'; } | awk '{ printf "%s\r\n", $0 }' >"$DP/new.sh"
dp_commit "feat: a paste with other line endings"
dp_run --base base
dp_expect "a paste saved with CRLF line endings is caught" 1 '^✗ new\.sh: lines 2-13, '

dp_branch trailing
{ echo 'copied() {'; dp_block helper 12 | awk '{ print $0 "  # step " NR }'; echo '}'; } >"$DP/new.sh"
dp_commit "feat: a paste with a comment on every line"
dp_run --base base
dp_expect "a comment added to every pasted line is not caught (the documented limit)" 0 '^gate=duplication status=ran '

dp_branch like-comments
for dp_i in 1 2 3 4 5 6 7 8 9 10 11 12; do printf '#define REG_%s 0x%s0\n*out_%s = compute(%s);\n--flag-%s value%s\n' "$dp_i" "$dp_i" "$dp_i" "$dp_i" "$dp_i" "$dp_i"; done >"$DP/orig.c"
dp_commit "feat: code that starts like a comment"
git -C "$DP" branch -f lc-base
cp "$DP/orig.c" "$DP/copy.c"
dp_commit "feat: its copy"
dp_run --base lc-base
dp_expect "#define, *ptr and --flag lines are code, not comments" 1 '^✗ copy\.c: lines 1-36, .* repeat orig\.c:1 '

# --- the recorded ways to pass ---------------------------------------------
dp_branch allowed
{ echo 'copied() {'; echo '  # scaffold-allow: vendored on purpose, see the ticket'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
dp_commit "feat: allowed paste"
dp_run --base base
dp_expect "a scaffold-allow comment on the line above passes the run and is counted" 0 '^gate=duplication status=ran checked=1 reason=1 repeated run\(s\) passed by a scaffold-allow marker'

dp_branch allowed-no-reason
{ echo 'copied() {'; echo '  /* scaffold-allow: */'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
dp_commit "feat: a marker with no reason"
dp_run --base base
dp_expect "a marker with no reason does not pass a run" 1 '^✗ new\.sh: '

dp_branch allowed-prose
{ echo 'copied() {'; echo '  echo "not a comment: scaffold-allow"'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
dp_commit "feat: the words outside a comment"
dp_run --base base
dp_expect "the words outside a comment do not pass a run" 1 '^✗ new\.sh: '

dp_branch excluded
mkdir -p "$DP/gen"; { echo 'copied() {'; dp_block helper 12; echo '}'; } >"$DP/gen/out.sh"
printf '\n[rules.duplication]\nexclude = ["gen/*"]\n' >>"$DP/.scaffold.toml"
dp_commit "feat: generated copy"
dp_run --base base
dp_expect "a path excluded in .scaffold.toml is not checked" 0 '^gate=duplication status=empty '

dp_branch disabled
{ echo 'copied() {'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
printf '\n[rules.duplication]\ndisabled = true\nreason = "fixture"\n' >>"$DP/.scaffold.toml"
dp_commit "feat: disabled"
dp_run --base base
dp_expect "disabled in .scaffold.toml is reported as disabled, not as a pass" 0 '^gate=duplication status=skipped checked=0 reason=disabled: '

dp_branch warned
{ echo 'copied() {'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
printf '\n[rules.duplication]\nseverity = "warn"\n' >>"$DP/.scaffold.toml"
dp_commit "feat: warn"
dp_run --base base
dp_expect "severity warn reports the repeat and passes" 0 '^! new\.sh: lines 2-13, '

# --- it cannot judge --------------------------------------------------------
dp_branch paste2
{ echo 'copied() {'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
dp_commit "feat: paste"
dp_run --base no-such-ref
dp_expect "an unknown base is exit 2" 2 '^error: no-such-ref is not a commit here$'
dp_run
dp_expect "no base is exit 2" 2 '^error: usage: check-duplication --base '
printf '\n[duplication]\nmin-lines = 1\n' >>"$DP/.scaffold.toml"
dp_run --base base
dp_expect "a min-lines of 1 is refused, not obeyed" 2 'min-lines must be 2 or more'
git -C "$DP" checkout --quiet -f paste2
printf '\n[duplication]\nmin-lines = "many"\n' >>"$DP/.scaffold.toml"
dp_run --base base
dp_expect "a min-lines that is not a number is refused, not replaced by the default" 2 'min-lines must be a whole number'
git -C "$DP" checkout --quiet -f paste2

git -C "$DP" checkout --quiet -f paste2
echo '# not committed' >>"$DP/lib.sh"
dp_run --base base
dp_expect "uncommitted changes to tracked files are exit 2: it judges the committed change" 2 '^error: tracked files have uncommitted changes'
git -C "$DP" checkout --quiet -f paste2
dp_paste staged.sh; git -C "$DP" add staged.sh
dp_run --base base
dp_expect "and so is a paste that is staged but not committed" 2 '^error: tracked files have uncommitted changes'
git -C "$DP" reset --quiet --hard paste2
git -C "$DP" update-index --assume-unchanged lib.sh
dp_run --base base
dp_expect "a file marked assume-unchanged is exit 2: the tree cannot be vouched for" 2 '^error: the work tree is sparse, or has files marked'
git -C "$DP" update-index --no-assume-unchanged lib.sh
# A listing far past one pipe buffer, with the hidden file near its top: the
# refusal once sat on a pipe that reported "no match" exactly there.
git -C "$DP" checkout --quiet -B large-tree paste2
mkdir "$DP/zz"; for dp_i in $(seq 1 4000); do : >"$DP/zz/an-empty-file-with-a-long-name-number-$dp_i.sh"; done
dp_commit "chore: a large tree"
git -C "$DP" update-index --skip-worktree .scaffold.toml
dp_run --base base
dp_expect "a file marked skip-worktree is exit 2 on a 4,000-file tree" 2 '^error: the work tree is sparse, or has files marked'
git -C "$DP" update-index --no-skip-worktree .scaffold.toml
git -C "$DP" checkout --quiet -f paste2 && git -C "$DP" clean -fdq

# --- where it runs ----------------------------------------------------------
DP_RC=0; ( cd "$DP" && .githooks/lib/run-gates --base base ) >"$HOOK_OUT" 2>&1 || DP_RC=$?
dp_expect "run-gates runs it as a stage and fails on the paste" 1 '^FAIL +duplication +exit 1$'
dp_branch honest2
{ echo 'fresh() {'; dp_block fresh 12; echo '}'; } >"$DP/new.sh"
dp_commit "feat: honest"
DP_RC=0; ( cd "$DP" && .githooks/lib/run-gates --base base ) >"$HOOK_OUT" 2>&1 || DP_RC=$?
if grep -qE '^PASS +duplication +checked=1$' "$HOOK_OUT"; then dp_ok "and passes honest work"; else dp_bad "and passes honest work"; fi
DP_RC=0; ( cd "$DP" && .githooks/lib/run-gates --all ) >"$HOOK_OUT" 2>&1 || DP_RC=$?
if grep -qE '^DID-NOT-RUN +duplication +no base branch' "$HOOK_OUT"; then dp_ok "with no base it did not run, and says so"; else dp_bad "with no base it did not run, and says so"; fi

dp_branch hooked
{ echo 'copied() {'; dp_block helper 12; echo '}'; } >"$DP/new.sh"
git -C "$DP" add new.sh
DP_RC=0; ( cd "$DP" && .githooks/pre-commit ) >"$HOOK_OUT" 2>&1 || DP_RC=$?
dp_lacks "the pre-commit hook does not run it" 'duplication|check-duplication'

( cd "$DP" && "$SCAFFOLD_DIR/uninstall.sh" ) >"$HOOK_OUT" 2>&1
if [ ! -e "$DP/.githooks/lib/check-duplication" ] && [ ! -e "$DP/.github/workflows/duplication.yml" ]; then dp_ok "uninstall removes the check and its workflow"; else dp_bad "uninstall removes the check and its workflow"; fi
rm -rf "$DP"

fixture_repo DP
fixture_install "$DP" --shell
if [ ! -e "$DP/.githooks/lib/check-duplication" ] && [ ! -e "$DP/.github/workflows/duplication.yml" ]; then dp_ok "an install without the flag has neither file"; else : >"$HOOK_OUT"; dp_bad "an install without the flag has neither file"; fi
echo 'x() { :; }' >"$DP/x.sh"; dp_commit "chore: base"; git -C "$DP" branch base
DP_RC=0; ( cd "$DP" && .githooks/lib/run-gates --base base ) >"$HOOK_OUT" 2>&1 || DP_RC=$?
dp_lacks "and run-gates has no duplication stage there" 'duplication'
( cd "$DP" && "$SCAFFOLD_DIR/scaffold-doctor.sh" ) >"$HOOK_OUT" 2>&1 || true
if grep -qF 'duplication gate (fails when lines a change adds repeat code elsewhere in the tree): not installed. Enable with install.sh --duplication-gate' "$HOOK_OUT"; then dp_ok "the doctor names the gate as not installed, with the flag"; else dp_bad "the doctor names the gate as not installed, with the flag"; fi
rm -rf "$DP"
unset -f dp_ok dp_bad dp_commit dp_block dp_branch dp_run dp_expect dp_lacks dp_paste; unset dp_i
