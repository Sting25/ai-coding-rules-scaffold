# shellcheck shell=bash
# cases/72-coverage-ratchet.sh: lib/check-coverage-ratchet holds uncovered
# lines and measured files per directory to .coverage-baseline (#289).
# Sourced into the driver's shell; self-sufficient, so it also runs alone.
#
# Fixture commits bypass the hook on purpose: the gate under test is not part
# of it. The Cobertura reports are written by hand, so no test tool is needed.

echo "cases/72: check-coverage-ratchet lets uncovered lines fall, never rise (#289)"

cr_ok() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
cr_bad() { echo "  ✗ $1"; sed 's/^/      /' "$HOOK_OUT" | tail -25; FAIL=$((FAIL + 1)); }
cr_commit() { git -C "$CR" add -A && git -C "$CR" commit --quiet --no-verify -m "$1" >/dev/null 2>&1; }  # scaffold-allow: test fixture
cr_branch() { git -C "$CR" checkout --quiet -f -B "$1" base && git -C "$CR" clean -fdq; }
# cr_report OUT "<file>:<uncovered>:<covered>"...: a Cobertura report in the
# layout coverage.py writes, one class per file.
cr_report() {
  local out=$1 spec f u c i n; shift
  {
    echo '<?xml version="1.0" ?>'; echo '<coverage version="7" line-rate="0.5">'
    echo '  <sources><source>/work</source></sources>'; echo '  <packages><package name="p"><classes>'
    for spec in "$@"; do
      f=${spec%%:*}; u=${spec#*:}; c=${u#*:}; u=${u%%:*}; n=0
      printf '    <class name="x" filename="%s" line-rate="0">\n      <methods/>\n      <lines>\n' "$f"
      i=0; while [ "$i" -lt "$u" ]; do i=$((i + 1)); n=$((n + 1)); printf '        <line number="%s" hits="0"/>\n' "$n"; done
      i=0; while [ "$i" -lt "$c" ]; do i=$((i + 1)); n=$((n + 1)); printf '        <line number="%s" hits="3"/>\n' "$n"; done
      printf '      </lines>\n    </class>\n'
    done
    echo '  </classes></package></packages>'; echo '</coverage>'
  } >"$out"
}
cr_run() {
  CR_RC=0
  # No stdin: a check that reads it by mistake must fail here, not hang the suite.
  ( cd "$CR" && .githooks/lib/check-coverage-ratchet "$@" ) >"$HOOK_OUT" 2>&1 </dev/null || CR_RC=$?
}
# cr_expect TITLE RC PATTERN...
cr_expect() {
  local title=$1 rc=$2 p good=1
  shift 2
  [ "$CR_RC" -eq "$rc" ] || good=0
  for p in "$@"; do grep -qE -- "$p" "$HOOK_OUT" || good=0; done
  if [ "$good" -eq 1 ]; then cr_ok "$title"; else echo "exit $CR_RC, wanted $rc: $*" >>"$HOOK_OUT"; cr_bad "$title"; fi
}
cr_lacks() { if grep -qE -- "$2" "$HOOK_OUT"; then cr_bad "$1"; else cr_ok "$1"; fi; }
CR_TAB=$(printf '\t')
# The reports live outside the repository, as the test run's own output would.
CR_X=$(mktemp -d)

fixture_repo CR
fixture_install "$CR" --python --coverage-ratchet
if [ -x "$CR/.githooks/lib/check-coverage-ratchet" ] && [ -f "$CR/.github/workflows/coverage.yml" ] && [ ! -e "$CR/.github/workflows/tests.yml" ] \
   && grep -q 'check-coverage-ratchet --base' "$CR/.github/workflows/coverage.yml"; then
  cr_ok "--coverage-ratchet installs the check and the coverage workflow that runs it"
else
  ls "$CR/.githooks/lib" "$CR/.github/workflows" >"$HOOK_OUT" 2>&1; cr_bad "--coverage-ratchet installs the check and the coverage workflow that runs it"
fi
if [ ! -e "$CR/.coverage-baseline" ]; then cr_ok "and writes no baseline of its own"; else cr_bad "and writes no baseline of its own"; fi

# --- a baseline is required, and --update writes it ------------------------
cr_report "$CR_X/r.xml" "pkg/a.py:3:7" "pkg/b.py:0:5" "my dir/c &amp; d.py:2:2" "top.py:1:1"
cr_run "$CR_X/r.xml"
cr_expect "no baseline fails, and prints the command that creates one" 1 '^✗ \.coverage-baseline is missing\. Create it and commit it: \.githooks/lib/check-coverage-ratchet --update '
cr_run --update "$CR_X/r.xml"
cr_expect "--update writes it" 0 '^wrote \.coverage-baseline: commit it$'
if [ "$(grep -v '^#' "$CR/.coverage-baseline")" = "1${CR_TAB}1${CR_TAB}.
2${CR_TAB}1${CR_TAB}my dir
3${CR_TAB}2${CR_TAB}pkg" ]; then
  cr_ok "one line per directory: uncovered lines, files measured, the directory (a space and an entity in a path included)"
else
  cat "$CR/.coverage-baseline" >"$HOOK_OUT"; cr_bad "one line per directory: uncovered lines, files measured, the directory (a space and an entity in a path included)"
fi
cp "$CR/.coverage-baseline" "$CR_X/first"
cr_run --update "$CR_X/r.xml"
if [ "$CR_RC" -eq 0 ] && grep -q 'is up to date' "$HOOK_OUT" && cmp -s "$CR/.coverage-baseline" "$CR_X/first"; then cr_ok "a second --update changes nothing"; else cr_bad "a second --update changes nothing"; fi
cr_commit "chore: install and baseline"
git -C "$CR" branch base
cr_run --base base "$CR_X/r.xml"
cr_expect "a measurement equal to the baseline passes" 0 '^gate=coverage-ratchet status=ran checked=3 reason=$'
cr_run "$CR_X/r.xml"
cr_expect "with no base it holds the measurement only, and says so" 0 '^gate=coverage-ratchet status=ran checked=3 reason=no baseline on a base commit'

# One line of XML, and lines repeated inside <methods>, measure the same.
{ tr -d '\n' <"$CR_X/r.xml" | sed 's|<methods/>|<methods><method name="m"><lines><line number="1" hits="0"/><line number="99" hits="0"/></lines></method></methods>|g'; } >"$CR_X/flat.xml"
cr_run --base base "$CR_X/flat.xml"
cr_expect "the layout of the report does not matter, and method lines are not counted twice" 0 '^gate=coverage-ratchet status=ran checked=3 '

# --- the issue's first "done when": a removed test goes red ----------------
cr_branch removed-test
cr_report "$CR_X/worse.xml" "pkg/a.py:6:4" "pkg/b.py:0:5" "my dir/c &amp; d.py:2:2" "top.py:1:1"
cr_run --base base "$CR_X/worse.xml"
cr_expect "a change that raises a directory's uncovered count fails" 1 '^✗ pkg: uncovered lines rose from 3 to 6\. Add the missing tests$'
if tail -n 1 "$HOOK_OUT" | grep -q 'refusal class'; then cr_ok "and the refusal class is the last line"; else cr_bad "and the refusal class is the last line"; fi
cr_run --base base --ci "$CR_X/worse.xml"
cr_expect "--ci prints an annotation on the baseline file" 1 '^::error file=\.coverage-baseline::pkg: uncovered lines rose from 3 to 6'

# --- raising needs an explicit, visible override ---------------------------
cr_run --update "$CR_X/worse.xml"
cr_expect "--update refuses to raise without a reason" 1 '^  pkg: uncovered 3 -> 6, files measured 2 -> 2$' '--update --allow-raise "<reason>"'
if cmp -s "$CR/.coverage-baseline" "$CR_X/first"; then cr_ok "and leaves the baseline as it was"; else cr_bad "and leaves the baseline as it was"; fi
# An edited baseline on the branch only: the number raised by hand.
sed "s/^3${CR_TAB}2${CR_TAB}pkg\$/6${CR_TAB}2${CR_TAB}pkg/" "$CR_X/first" >"$CR/.coverage-baseline"
cr_commit "chore: raise the baseline by hand"
cr_run --base base "$CR_X/worse.xml"
cr_expect "a baseline raised by hand fails against the base branch's" 1 "^✗ pkg: the baseline is worse than the base branch's \\(uncovered 3 -> 6, files 2 -> 2\\) with no reason"
cr_run "$CR_X/worse.xml"
cr_expect "(with no base to compare, the same edit passes: the documented limit)" 0 'reason=no baseline on a base commit'
git -C "$CR" checkout --quiet -f -B removed-test base
cr_run --update --allow-raise "the parser tests moved to the integration suite" "$CR_X/worse.xml"
cr_expect "--update --allow-raise writes the raise" 0 '^wrote \.coverage-baseline'
cr_lacks "(and does not call the reason unneeded)" 'nothing got worse'
if grep -qx "6${CR_TAB}2${CR_TAB}pkg${CR_TAB}the parser tests moved to the integration suite" "$CR/.coverage-baseline"; then cr_ok "with the reason beside the directory, in the diff"; else cat "$CR/.coverage-baseline" >"$HOOK_OUT"; cr_bad "with the reason beside the directory, in the diff"; fi
cr_commit "test: move parser tests"
cr_run --base base "$CR_X/worse.xml"
cr_expect "a reasoned raise passes, is printed and is counted" 0 '^! pkg: worse than the base branch \(uncovered 3 -> 6, files 2 -> 2\), reason: the parser tests moved' 'reason=1 directory\(ies\) worse than the base branch'
git -C "$CR" branch -f raised
cr_run --update "$CR_X/worse.xml"
if [ "$CR_RC" -eq 0 ] && grep -q 'is up to date' "$HOOK_OUT" && grep -q 'the parser tests moved' "$CR/.coverage-baseline"; then cr_ok "a later --update keeps the reason of an unchanged line"; else cr_bad "a later --update keeps the reason of an unchanged line"; fi
cr_lacks "(and a plain --update prints no note about it)" '^note: '
# Raising again by hand while keeping the old reason.
sed "s/^6${CR_TAB}2${CR_TAB}pkg/9${CR_TAB}2${CR_TAB}pkg/" "$CR/.coverage-baseline" >"$CR/t" && mv "$CR/t" "$CR/.coverage-baseline"
cr_commit "chore: raise again by hand"
cr_report "$CR_X/worse2.xml" "pkg/a.py:9:1" "pkg/b.py:0:5" "my dir/c &amp; d.py:2:2" "top.py:1:1"
cr_run --base raised "$CR_X/worse2.xml"
cr_expect "a second raise that reuses the base's reason fails" 1 "^✗ pkg: the baseline is worse than the base branch's, and its reason is the one the base already had"

# --- a file dropped from the report is not an improvement ------------------
cr_branch dropped-file
cr_report "$CR_X/dropped.xml" "pkg/b.py:0:5" "my dir/c &amp; d.py:2:2" "top.py:1:1"
cr_run --base base "$CR_X/dropped.xml"
cr_expect "a file that leaves the report fails, though the uncovered count fell" 1 '^✗ pkg: files measured fell from 2 to 1\. A file that leaves the report hides its uncovered lines$'
cr_run --update "$CR_X/dropped.xml"
cr_expect "and --update will not write it without a reason" 1 '^  pkg: uncovered 3 -> 0, files measured 2 -> 1$'
sed "s/^3${CR_TAB}2${CR_TAB}pkg\$/0${CR_TAB}1${CR_TAB}pkg/" "$CR_X/first" >"$CR/.coverage-baseline"
cr_commit "chore: drop the file from the baseline by hand"
cr_run --base base "$CR_X/dropped.xml"
cr_expect "nor does editing the file count by hand get past the base branch's" 1 "^✗ pkg: the baseline is worse than the base branch's \\(uncovered 3 -> 0, files 2 -> 1\\) with no reason"

# --- the issue's second "done when": lowering updates the baseline ---------
cr_branch better
cr_report "$CR_X/better.xml" "pkg/a.py:1:9" "pkg/b.py:0:5" "pkg/new.py:0:4" "my dir/c &amp; d.py:2:2" "top.py:1:1"
cr_run --base base "$CR_X/better.xml"
cr_expect "a count that fell fails until the baseline is lowered, with the exact command" 1 '^✗ pkg: the baseline is out of date \(uncovered 3, now 1; files 2, now 3\)\. Lower it and commit: \.githooks/lib/check-coverage-ratchet --update --base base <'
cr_run --update "$CR_X/better.xml"
cr_expect "--update lowers it with no reason asked" 0 '^wrote \.coverage-baseline'
cr_commit "test: cover pkg/a.py"
cr_run --base base "$CR_X/better.xml"
cr_expect "and then the change passes" 0 '^gate=coverage-ratchet status=ran checked=3 reason=$'

# --- a renamed directory does not reset its count --------------------------
cr_branch renamed-dir
cr_report "$CR_X/renamed.xml" "lib2/a.py:3:7" "lib2/b.py:0:5" "my dir/c &amp; d.py:2:2" "top.py:1:1"
cr_run --base base "$CR_X/renamed.xml"
cr_expect "a renamed directory fails on both names" 1 '^✗ pkg: files measured fell from 2 to 0' '^✗ lib2: 3 uncovered line\(s\) in 2 file\(s\), and no baseline line'
cr_run --update "$CR_X/renamed.xml"
cr_expect "--update asks for a reason for both" 1 '^  pkg: uncovered 3 -> 0, files measured 2 -> 0$' '^  lib2: uncovered 0 -> 3, files measured 0 -> 2$'
grep -v "${CR_TAB}pkg\$" "$CR_X/first" >"$CR/.coverage-baseline"; printf '3\t2\tlib2\n' >>"$CR/.coverage-baseline"
cr_commit "refactor: rename by hand in the baseline"
cr_run --base base "$CR_X/renamed.xml"
cr_expect "renaming the line by hand fails against the base branch's" 1 "^✗ lib2: the baseline is worse than the base branch's .* with no reason" '^✗ pkg: its baseline line was removed'
cr_run --update --base base "$CR_X/renamed.xml"
cr_expect "and --update --base does not take the hand-written line as reasoned" 1 '^  lib2: uncovered 0 -> 3, files measured 0 -> 2$'
git -C "$CR" checkout --quiet -f -B renamed-dir base
cr_run --update --allow-raise "pkg renamed to lib2" "$CR_X/renamed.xml"
cr_commit "refactor: rename pkg to lib2"
cr_run --base base "$CR_X/renamed.xml"
cr_expect "with a reason the rename passes, both lines shown" 0 '^! lib2: worse than the base branch .*reason: pkg renamed to lib2' '^! pkg: worse than the base branch \(uncovered 3 -> 0, files 2 -> 0\)'
cr_run --update --base base "$CR_X/renamed.xml"
cr_expect "a second --update on the same branch writes nothing" 0 'is up to date'
cr_run --update "$CR_X/renamed.xml"
cr_expect "with or without the base" 0 'is up to date'
git -C "$CR" branch -f renamed
cr_run --update --base renamed "$CR_X/renamed.xml"
cr_commit "chore: tidy the baseline"
if ! grep -qE "^[0-9]+${CR_TAB}[0-9]+${CR_TAB}pkg(${CR_TAB}|\$)" "$CR/.coverage-baseline" && ! grep -q 'pkg renamed to lib2' "$CR/.coverage-baseline"; then cr_ok "once that is the base, --update --base drops the old line and the spent reason"; else cat "$CR/.coverage-baseline" >"$HOOK_OUT"; cr_bad "once that is the base, --update --base drops the old line and the spent reason"; fi
cr_run --base renamed "$CR_X/renamed.xml"
cr_expect "and that passes against the renamed base" 0 '^gate=coverage-ratchet status=ran checked=3 reason=$'

# --- --update and the check agree on "worse" -------------------------------
cr_branch raise-then-improve
cr_run --update --base base --allow-raise 'moved to C:\tests & "docs\new"' "$CR_X/worse.xml"
if grep -qF "6${CR_TAB}2${CR_TAB}pkg${CR_TAB}moved to C:\\tests & \"docs\\new\"" "$CR/.coverage-baseline"; then cr_ok "a backslash in the reason is written as typed"; else cat "$CR/.coverage-baseline" >"$HOOK_OUT"; cr_bad "a backslash in the reason is written as typed"; fi
cr_commit "test: raise"
cr_report "$CR_X/w5.xml" "pkg/a.py:5:5" "pkg/b.py:0:5" "my dir/c &amp; d.py:2:2" "top.py:1:1"
for cr_b in "--base base" ""; do
  cp "$CR/.coverage-baseline" "$CR_X/keep"
  # shellcheck disable=SC2086  # one or two words, or none
  cr_run --update $cr_b "$CR_X/w5.xml"
  cr_lacks "(a plain --update that keeps a reason prints no note)" '^note: '
  if [ "$CR_RC" -eq 0 ] && grep -q "^5${CR_TAB}2${CR_TAB}pkg${CR_TAB}moved to C:" "$CR/.coverage-baseline"; then cr_ok "a count that improves but is still above the base keeps its reason (--update ${cr_b:-with no base})"; else cat "$CR/.coverage-baseline" >>"$HOOK_OUT"; cr_bad "a count that improves but is still above the base keeps its reason (--update ${cr_b:-with no base})"; fi
  cr_run --base base "$CR_X/w5.xml"
  cr_expect "and the check passes" 0 '^! pkg: worse than the base branch \(uncovered 3 -> 5, files 2 -> 2\), reason: moved to C:'
  cp "$CR_X/keep" "$CR/.coverage-baseline"
done
cr_report "$CR_X/w8.xml" "pkg/a.py:8:2" "pkg/b.py:0:5" "my dir/c &amp; d.py:2:2" "top.py:1:1"
cr_run --update --base base "$CR_X/w8.xml"
cr_expect "a further raise does not ride on the reason already written" 1 '^  pkg: uncovered 3 -> 8, files measured 2 -> 2$'
cr_run --update --base base "$CR_X/r.xml"
if [ "$CR_RC" -eq 0 ] && grep -qx "3${CR_TAB}2${CR_TAB}pkg" "$CR/.coverage-baseline"; then cr_ok "back at the base's count, --update --base drops the reason"; else cat "$CR/.coverage-baseline" >>"$HOOK_OUT"; cr_bad "back at the base's count, --update --base drops the reason"; fi
cr_run --update --base base --allow-raise "not needed" "$CR_X/r.xml"
cr_expect "a reason nothing needs is not recorded, and --update says so" 0 '^note: nothing got worse, so the reason was not recorded$' 'is up to date'
# One reason per raise: a second directory's reason leaves the first alone.
cr_report "$CR_X/two.xml" "pkg/a.py:6:4" "pkg/b.py:0:5" "my dir/c &amp; d.py:4:0" "top.py:1:1"
cr_run --update --base base --allow-raise "parser tests moved" "$CR_X/worse.xml"
cr_run --update --base base --allow-raise "fixtures vendored" "$CR_X/two.xml"
cr_lacks "(and a reason that was recorded is not called unneeded)" 'nothing got worse'
if grep -qx "6${CR_TAB}2${CR_TAB}pkg${CR_TAB}parser tests moved" "$CR/.coverage-baseline" && grep -qx "4${CR_TAB}1${CR_TAB}my dir${CR_TAB}fixtures vendored" "$CR/.coverage-baseline"; then cr_ok "a reason given for a second directory does not replace the first one's"; else cat "$CR/.coverage-baseline" >>"$HOOK_OUT"; cr_bad "a reason given for a second directory does not replace the first one's"; fi
cr_run --update --base base --allow-raise "better words" "$CR_X/two.xml"
cr_expect "a new reason for lines that already have one says they were kept, and how to change one" 0 '^note: pkg keeps the reason already written for it\. To change it, edit the reason text' '^note: my dir keeps the reason'
cr_lacks "(and does not say nothing got worse)" 'nothing got worse'
# With the branch's baseline deleted, the base still decides what is worse.
rm -f "$CR/.coverage-baseline"
cr_run --update --base base "$CR_X/worse.xml"
cr_expect "--update --base with the branch's baseline deleted still refuses a raise" 1 '^  pkg: uncovered 3 -> 6, files measured 2 -> 2$'
git -C "$CR" checkout --quiet -f raise-then-improve
# The reason for a raise does not cover a file that later leaves the report.
cr_report "$CR_X/two-drop.xml" "pkg/a.py:6:4" "my dir/c &amp; d.py:4:0" "top.py:1:1"
cr_run --update --base base "$CR_X/two-drop.xml"
cr_expect "a reason for a raise does not cover a file that leaves later" 1 '^  pkg: uncovered 3 -> 6, files measured 2 -> 1$'
# 9 to 10 is a rise in numbers, a fall in text.
cr_report "$CR_X/n9.xml" "pkg/a.py:9:1" "pkg/b.py:0:5" "my dir/c &amp; d.py:2:2" "top.py:1:1"
cr_report "$CR_X/n10.xml" "pkg/a.py:10:0" "pkg/b.py:0:5" "my dir/c &amp; d.py:2:2" "top.py:1:1"
git -C "$CR" checkout --quiet -f -B numbers base
cr_run --update --base base --allow-raise "fixture" "$CR_X/n9.xml"
cr_run --base base "$CR_X/n10.xml"
cr_expect "counts compare as numbers" 1 '^✗ pkg: uncovered lines rose from 9 to 10\.'
cr_run --update --base base "$CR_X/n10.xml"
cr_expect "in --update too" 1 '^  pkg: uncovered 3 -> 10, files measured 2 -> 2$'
# A baseline raised by hand, then the command the check prints.
cr_branch hand-then-command
sed "s/^3${CR_TAB}2${CR_TAB}pkg\$/6${CR_TAB}2${CR_TAB}pkg/" "$CR_X/first" >"$CR/.coverage-baseline"
cr_commit "chore: raise by hand"
cr_run --base base "$CR_X/worse.xml"
cr_expect "the check prints the update command with the base in it" 1 'Record one: \.githooks/lib/check-coverage-ratchet --update --base base --allow-raise "<reason>"'
cr_run --update --base base "$CR_X/worse.xml"
cr_expect "--update --base sees the hand raise that plain --update cannot" 1 '^  pkg: uncovered 3 -> 6, files measured 2 -> 2$'
cr_run --update --base base --allow-raise "tests moved" "$CR_X/worse.xml"
cr_commit "chore: record the reason"
cr_run --base base "$CR_X/worse.xml"
cr_expect "and that command is enough to pass" 0 '^! pkg: worse than the base branch .*reason: tests moved$'
sed "s/${CR_TAB}tests moved\$/${CR_TAB}  /" "$CR/.coverage-baseline" >"$CR/t" && mv "$CR/t" "$CR/.coverage-baseline"
cr_commit "chore: blank the reason by hand"
cr_run --base base "$CR_X/worse.xml"
cr_expect "a reason of spaces is no reason" 1 "^✗ pkg: the baseline is worse than the base branch's .* with no reason"
cr_run --update --base base "$CR_X/worse.xml"
cr_expect "to --update as well" 1 '^  pkg: uncovered 3 -> 6, files measured 2 -> 2$'
cr_run --update --base base --allow-raise "  " "$CR_X/worse.xml"
cr_expect "and --allow-raise refuses one" 2 '^error: --allow-raise needs a reason, not an empty one$'
# The base's own reason does not carry a further raise.
git -C "$CR" checkout --quiet -f -B reuse raised
sed "s/^6${CR_TAB}2${CR_TAB}pkg/9${CR_TAB}2${CR_TAB}pkg/" "$CR/.coverage-baseline" >"$CR/t" && mv "$CR/t" "$CR/.coverage-baseline"
cr_run --update --base raised "$CR_X/n9.xml"
cr_expect "--update --base does not keep the base's reason for a further raise" 1 '^  pkg: uncovered 6 -> 9, files measured 2 -> 2$'
cr_run --update --base raised --allow-raise "the parser tests moved to the integration suite" "$CR_X/n9.xml"
cr_expect "nor take the same words again" 1 '^  pkg: the reason given is the one the base branch already has'
# The same, when the base's copy of the reason ends in a space.
git -C "$CR" checkout --quiet -f -B spacey raised
sed "s/integration suite\$/integration suite /" "$CR/.coverage-baseline" >"$CR/t" && mv "$CR/t" "$CR/.coverage-baseline"
cr_commit "chore: a trailing space"; git -C "$CR" branch -f spacebase
sed -e "s/^6${CR_TAB}2${CR_TAB}pkg/9${CR_TAB}2${CR_TAB}pkg/" -e "s/integration suite \$/integration suite/" "$CR/.coverage-baseline" >"$CR/t" && mv "$CR/t" "$CR/.coverage-baseline"
cr_commit "chore: raise by hand under the old reason"
cr_run --base spacebase "$CR_X/n9.xml"
cr_expect "a space at the end of the base's reason does not make it a new one (check)" 1 "its reason is the one the base already had"
cr_run --update --base spacebase --allow-raise "the parser tests moved to the integration suite" "$CR_X/n9.xml"
cr_expect "(--update)" 1 '^  pkg: the reason given is the one the base branch already has'
# A base commit with no baseline: --update falls back to the baseline here.
git -C "$CR" checkout --quiet -f -B nobase base
CR_ROOT=$(git -C "$CR" commit-tree -m "empty" "$(git -C "$CR" hash-object -t tree /dev/null)")
cr_run --update --base "$CR_ROOT" "$CR_X/worse.xml"
cr_expect "--update --base on a commit with no baseline still refuses a raise" 1 '^  pkg: uncovered 3 -> 6, files measured 2 -> 2$'
# A 0-file line with no reason is nobody's record.
printf '0\t0\tghost\n' >>"$CR/.coverage-baseline"
cr_run --update "$CR_X/r.xml"
if [ "$CR_RC" -eq 0 ] && cmp -s "$CR/.coverage-baseline" "$CR_X/first"; then cr_ok "--update drops a 0-file line that has no reason"; else cat "$CR/.coverage-baseline" >>"$HOOK_OUT"; cr_bad "--update drops a 0-file line that has no reason"; fi
sed 's/$/\r/' "$CR_X/first" >"$CR/.coverage-baseline"
cr_run --update "$CR_X/worse.xml"
cr_expect "--update reads a CRLF baseline (a raise is still a raise)" 1 '^  pkg: uncovered 3 -> 6, files measured 2 -> 2$'
git -C "$CR" checkout --quiet -f base
# A new file that is fully covered: the count of files is held upward too.
cr_branch new-file
cr_report "$CR_X/added.xml" "pkg/a.py:3:7" "pkg/b.py:0:5" "pkg/new.py:0:4" "my dir/c &amp; d.py:2:2" "top.py:1:1"
cr_run --base base "$CR_X/added.xml"
cr_expect "a new measured file fails until the baseline records it" 1 '^✗ pkg: the baseline is out of date \(uncovered 3, now 3; files 2, now 3\)'

# --- reports it cannot trust are exit 2 -------------------------------------
cr_branch reports
cr_run --base base "$CR_X/no-such.xml"
cr_expect "a missing report is exit 2" 2 '^error: coverage report .*no-such\.xml is missing$'
cr_run --base base
cr_expect "no report at all is exit 2" 2 '^error: no coverage report given'
head -n 12 "$CR_X/r.xml" >"$CR_X/cut.xml"
cr_run --base base "$CR_X/cut.xml"
cr_expect "a report cut short is exit 2, not a lower count" 2 '^error: a coverage report is damaged or is not a Cobertura report'
echo '{"totals": {"missing_lines": 0}}' >"$CR_X/not.xml"
cr_run --base base "$CR_X/not.xml"
cr_expect "a file that is not a Cobertura report is exit 2" 2 '^error: a coverage report is damaged'
sed 's/hits="0"/hits="none"/' "$CR_X/r.xml" >"$CR_X/odd.xml"
cr_run --base base "$CR_X/odd.xml"
cr_expect "a line with no readable hit count is exit 2" 2 '^error: a coverage report is damaged'
cr_run --base base "$CR_X/cut.xml" "$CR_X/r.xml"
cr_expect "a report cut short is exit 2 when a whole one follows it" 2 '^error: a coverage report is damaged'
: >"$CR_X/zero.xml"
cr_run --base base "$CR_X/r.xml" "$CR_X/zero.xml"
cr_expect "a zero-byte report beside a good one is exit 2" 2 '^error: coverage report .*zero\.xml is empty$'
sed 's|<methods/>|<methods>|' "$CR_X/r.xml" >"$CR_X/unclosed.xml"
cr_run --base base "$CR_X/unclosed.xml"
cr_expect "an unclosed <methods> is exit 2, not every line skipped" 2 '^error: a coverage report is damaged'
# Cut inside the LAST class, then closed: the tail of its lines is gone.
{ sed -n '1,/filename="top.py"/p' "$CR_X/r.xml"; echo '</classes></package></packages></coverage>'; } >"$CR_X/lastcut.xml"
cr_run --base base "$CR_X/lastcut.xml"
cr_expect "a report cut inside its last class is exit 2" 2 '^error: a coverage report is damaged'
sed 's|<class name="x" filename="pkg/b.py" line-rate="0">|<class name="x" filename="pkg/e.py"/><class name="x" filename="pkg/b.py" line-rate="0">|' "$CR_X/r.xml" >"$CR_X/selfclosed.xml"
cr_run --base base "$CR_X/selfclosed.xml"
cr_expect "a self-closing class is a measured file with no lines" 1 '^✗ pkg: the baseline is out of date \(uncovered 3, now 3; files 2, now 3\)'
awk '/<\/class>/ && !done { done = 1; next } { print }' "$CR_X/r.xml" >"$CR_X/midcut.xml"
cr_run --base base "$CR_X/midcut.xml"
cr_expect "a class that never closes before the next one opens is exit 2" 2 '^error: a coverage report is damaged'
# A raw ">" inside an attribute cuts the tag at "/": not a self-closing class.
sed 's|<class name="x" filename="pkg/a.py"|<class filename="pkg/a.py" name="op/>x"|' "$CR_X/r.xml" >"$CR_X/slash.xml"
cr_run --base base "$CR_X/slash.xml"
cr_expect "a class whose attribute holds /> keeps its lines" 0 '^gate=coverage-ratchet status=ran checked=3 reason=$'
sed 's|<class name="x" filename="pkg/a.py" line-rate="0">|<class name="x" filename="pkg/a.py"/>|' "$CR_X/r.xml" >"$CR_X/orphan.xml"
cr_run --base base "$CR_X/orphan.xml"
cr_expect "lines outside any class are exit 2, not dropped" 2 '^error: a coverage report is damaged'
sed 's|<classes>|<classes><class/>|' "$CR_X/r.xml" >"$CR_X/bare.xml"
cr_run --base base "$CR_X/bare.xml"
cr_expect "a bare <class/> is a class with no file name: exit 2" 2 '^error: a coverage report is damaged'
sed 's| filename="pkg/a.py"||' "$CR_X/r.xml" >"$CR_X/noname.xml"
cr_run --base base "$CR_X/noname.xml"
cr_expect "a class with no file name is exit 2" 2 '^error: a coverage report is damaged'
echo '<coverage/>' >"$CR_X/empty.xml"
cr_run --base base "$CR_X/empty.xml"
cr_expect "an empty report drops every file, so it fails" 1 '^✗ pkg: files measured fell from 2 to 0'
cr_run --update --allow-raise "fixture" "$CR_X/empty.xml"
cr_expect "and --update says the reports measure nothing" 0 '^note: the reports measure no files$'
git -C "$CR" checkout --quiet -f reports
cr_report "$CR_X/half1.xml" "pkg/a.py:3:7" "top.py:1:1"; cr_report "$CR_X/half2.xml" "pkg/b.py:0:5" "my dir/c &amp; d.py:2:2"
cr_run --base base "$CR_X/half1.xml" "$CR_X/half2.xml"
cr_expect "two reports are added together" 0 '^gate=coverage-ratchet status=ran checked=3 reason=$'
# The same file in two runs: a line either run covered is covered.
cr_report "$CR_X/run1.xml" "pkg/a.py:3:7" "pkg/b.py:5:0" "my dir/c &amp; d.py:2:2" "top.py:1:1"
cr_report "$CR_X/run2.xml" "pkg/a.py:10:0" "pkg/b.py:0:5"
cr_run --base base "$CR_X/run1.xml" "$CR_X/run2.xml"
cr_expect "a line that one of two runs covered is covered, and the file is counted once" 0 '^gate=coverage-ratchet status=ran checked=3 reason=$'
mkdir -p "$CR/sub"; cp "$CR_X/r.xml" "$CR/sub/r.xml"
CR_RC=0; ( cd "$CR/sub" && ../.githooks/lib/check-coverage-ratchet --base base r.xml ) >"$HOOK_OUT" 2>&1 </dev/null || CR_RC=$?
cr_expect "a report path is read from where the caller stands" 0 '^gate=coverage-ratchet status=ran checked=3 '
rm -rf "$CR/sub"
printf 'three\t2\tpkg\n' >"$CR/.coverage-baseline"
cr_run --base base "$CR_X/r.xml"
cr_expect "a damaged baseline is exit 2" 2 '^error: \.coverage-baseline is damaged'
cr_run --update "$CR_X/r.xml"
cr_expect "and --update will not build on it" 2 '^error: \.coverage-baseline is damaged'
cat "$CR_X/first" >"$CR/.coverage-baseline"; printf '3\t2\tpkg\n' >>"$CR/.coverage-baseline"
cr_run --base base "$CR_X/r.xml"
cr_expect "a directory listed twice is exit 2" 2 '^error: \.coverage-baseline is damaged'
sed 's/$/\r/' "$CR_X/first" >"$CR/.coverage-baseline"
cr_run --base base "$CR_X/r.xml"
cr_expect "a baseline checked out with CRLF line ends still reads" 0 '^gate=coverage-ratchet status=ran checked=3 reason=$'
rm -f "$CR/.coverage-baseline"; ln -s "$CR_X/first" "$CR/.coverage-baseline"
cr_run --base base "$CR_X/r.xml"
cr_expect "a baseline that is a symlink is exit 2" 2 '^error: \.coverage-baseline must be a plain file$'
rm -f "$CR/.coverage-baseline"; mkdir "$CR/.coverage-baseline"
cr_run --update "$CR_X/r.xml"
cr_expect "and so is one that is a directory" 2 '^error: \.coverage-baseline must be a plain file$'
rmdir "$CR/.coverage-baseline"
printf 'three\t2\tpkg\n' >"$CR/.coverage-baseline"; cr_commit "chore: damage the baseline"
git -C "$CR" branch -f damaged; git -C "$CR" checkout --quiet -f -B reports base
cr_run --base damaged "$CR_X/r.xml"
cr_expect "a damaged baseline on the base commit is exit 2" 2 '^error: \.coverage-baseline at damaged is damaged$'
cr_report "$CR_X/abs.xml" "/abs.py:1:1"
( cd "$CR" && git rm -q --cached .coverage-baseline && rm -f .coverage-baseline && .githooks/lib/check-coverage-ratchet --update "$CR_X/abs.xml" ) >"$HOOK_OUT" 2>&1 </dev/null
if grep -qx "1${CR_TAB}1${CR_TAB}/" "$CR/.coverage-baseline"; then cr_ok "a file at the root of an absolute path has the directory /"; else cat "$CR/.coverage-baseline" >>"$HOOK_OUT" 2>&1; cr_bad "a file at the root of an absolute path has the directory /"; fi
git -C "$CR" reset --quiet --hard base
git -C "$CR" checkout --quiet -f reports
# A base baseline that is there but cannot be read is not "no baseline".
CR_BLOB=$(git -C "$CR" rev-parse base:.coverage-baseline)
CR_OBJ="$CR/.git/objects/$(printf '%s' "$CR_BLOB" | cut -c1-2)/$(printf '%s' "$CR_BLOB" | cut -c3-)"
if [ -f "$CR_OBJ" ]; then
  mv "$CR_OBJ" "$CR_X/blob"
  cr_run --base base "$CR_X/r.xml"
  cr_expect "an unreadable baseline on the base commit is exit 2" 2 '^error: cannot read \.coverage-baseline at base$'
  cr_run --update --base base "$CR_X/r.xml"
  cr_expect "for --update too" 2 '^error: cannot read \.coverage-baseline at base$'
  mv "$CR_X/blob" "$CR_OBJ"
  # The same for the commit's tree: "could not look" is not "not there".
  CR_BLOB=$(git -C "$CR" rev-parse 'base^{tree}')
  CR_OBJ="$CR/.git/objects/$(printf '%s' "$CR_BLOB" | cut -c1-2)/$(printf '%s' "$CR_BLOB" | cut -c3-)"
  mv "$CR_OBJ" "$CR_X/tree"
  cr_run --base base "$CR_X/r.xml"
  cr_expect "a base commit whose tree cannot be listed is exit 2" 2 '^error: cannot list base$'
  mv "$CR_X/tree" "$CR_OBJ"
else
  : >"$HOOK_OUT"; cr_bad "an unreadable baseline on the base commit is exit 2 (the fixture's blob is not a loose object)"
fi
cr_run --base no-such-ref "$CR_X/r.xml"
cr_expect "an unknown base is exit 2" 2 '^error: no-such-ref is not a commit here$'
cr_run --allow-raise "x" "$CR_X/r.xml"
cr_expect "--allow-raise without --update is refused" 2 '^error: --allow-raise only goes with --update$'

# --- the workflow step, run as CI runs it -----------------------------------
cr_branch ci-step
git -C "$CR" update-ref refs/remotes/origin/base base
sed -n '/^      - name: Coverage ratchet/,$p' "$CR/.github/workflows/coverage.yml" | sed -n '/^        run: |/,$p' | sed -e 1d -e 's/^          //' >"$CR_X/step.sh"
cr_step() { CR_RC=0; ( cd "$CR" && GITHUB_BASE_REF=base bash -e "$CR_X/step.sh" ) >"$HOOK_OUT" 2>&1 </dev/null || CR_RC=$?; }
cp "$CR_X/worse.xml" "$CR/coverage.xml"
cr_step
cr_expect "the workflow step fails a raised count, against the pull request's base" 1 '^::error file=\.coverage-baseline::pkg: uncovered lines rose from 3 to 6'
cp "$CR_X/half1.xml" "$CR/coverage.xml"; mkdir -p "$CR/coverage"; cp "$CR_X/half2.xml" "$CR/coverage/cobertura-coverage.xml"
cr_step
cr_expect "it reads the Python and the vitest report together" 0 '^gate=coverage-ratchet status=ran checked=3 reason=$'
rm -rf "$CR/coverage.xml" "$CR/coverage"
cr_step
cr_expect "with no report at all it is exit 2, not a pass" 2 '^error: no coverage report given'
unset -f cr_step

# --- settings, and where it runs -------------------------------------------
cr_branch disabled
printf '\n[rules.coverage-ratchet]\ndisabled = true\nreason = "fixture"\n' >>"$CR/.scaffold.toml"
cr_commit "chore: disable"
cr_run --base base "$CR_X/worse.xml"
cr_expect "disabled in .scaffold.toml is reported as disabled, not as a pass" 0 '^gate=coverage-ratchet status=skipped checked=0 reason=disabled: '
cr_branch warned
printf '\n[rules.coverage-ratchet]\nseverity = "warn"\nreason = "fixture"\n' >>"$CR/.scaffold.toml"
cr_commit "chore: warn"
cr_run --base base "$CR_X/worse.xml"
cr_expect "severity warn reports the raise and does not fail" 0 '^! pkg: uncovered lines rose from 3 to 6\. Add the missing tests \(warn, \.scaffold\.toml override\)$'

cr_branch hooked
echo 'x = 1' >"$CR/x.py"; git -C "$CR" add x.py
CR_RC=0; ( cd "$CR" && .githooks/pre-commit ) >"$HOOK_OUT" 2>&1 </dev/null || CR_RC=$?
cr_lacks "the pre-commit hook does not run it" 'coverage-ratchet'
git -C "$CR" reset --quiet --hard base

( cd "$CR" && "$SCAFFOLD_DIR/scaffold-doctor.sh" ) >"$HOOK_OUT" 2>&1 </dev/null || true
cr_lacks "the doctor has nothing to say about an installed ratchet with a baseline" 'coverage ratchet'
git -C "$CR" rm -q .coverage-baseline; cr_commit "chore: drop the baseline"
( cd "$CR" && "$SCAFFOLD_DIR/scaffold-doctor.sh" ) >"$HOOK_OUT" 2>&1 </dev/null || true
if grep -q 'coverage ratchet: .coverage-baseline is missing' "$HOOK_OUT"; then cr_ok "and notes a missing baseline"; else cr_bad "and notes a missing baseline"; fi
git -C "$CR" checkout --quiet -f base
( cd "$CR" && "$SCAFFOLD_DIR/uninstall.sh" ) >"$HOOK_OUT" 2>&1 </dev/null
if [ ! -e "$CR/.githooks/lib/check-coverage-ratchet" ] && [ -f "$CR/.coverage-baseline" ]; then cr_ok "uninstall removes the check and keeps the project's baseline"; else cr_bad "uninstall removes the check and keeps the project's baseline"; fi
rm -rf "$CR"

fixture_repo CR
fixture_install "$CR" --python --coverage-gate
if [ ! -e "$CR/.githooks/lib/check-coverage-ratchet" ] && [ -f "$CR/.github/workflows/coverage.yml" ]; then cr_ok "--coverage-gate alone does not install the ratchet"; else : >"$HOOK_OUT"; cr_bad "--coverage-gate alone does not install the ratchet"; fi
( cd "$CR" && "$SCAFFOLD_DIR/scaffold-doctor.sh" ) >"$HOOK_OUT" 2>&1 </dev/null || true
if grep -qF 'coverage ratchet (uncovered lines per directory may fall, never rise): not installed. Enable with install.sh --coverage-ratchet' "$HOOK_OUT"; then cr_ok "the doctor names the ratchet as not installed, with the flag"; else cr_bad "the doctor names the ratchet as not installed, with the flag"; fi
rm -rf "$CR" "$CR_X"
unset -f cr_ok cr_bad cr_commit cr_branch cr_report cr_run cr_expect cr_lacks
unset CR_TAB CR_X CR_RC CR_ROOT CR_BLOB CR_OBJ cr_b
