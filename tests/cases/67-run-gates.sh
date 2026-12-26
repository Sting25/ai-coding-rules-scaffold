# shellcheck shell=bash
# cases/67-run-gates.sh: lib/run-gates, the one command that runs every
# installed gate and prints PASS / FAIL / DID-NOT-RUN per stage (#284). Sourced
# into the driver's shell (PASS/FAIL/SKIP/HOOK_OUT/SCAFFOLD_DIR and fixture_* in
# scope); self-sufficient, so it also runs alone.
#
# Every tool is a STUB on an isolated PATH, so the verdicts do not depend on
# what this machine has installed: a stage is forced to DID-NOT-RUN by leaving
# its tool off that PATH, and to PASS or FAIL by the stub's exit code.

echo "cases/67: run-gates gives one verdict, and a stage that did not run fails it (#284)"

rg_ok() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
rg_bad() { echo "  ✗ $1"; sed 's/^/      /' "$HOOK_OUT" | tail -30; FAIL=$((FAIL + 1)); }

# The plumbing run-gates and the check-* scripts need, and nothing under test.
RG_B=$(mktemp -d)
for t in bash env git awk tr wc cat mktemp rm sed grep head tail sort uniq cut basename dirname ls mkdir cp mv date printf sh tee xargs find stat id uname readlink ln touch chmod cmp diff; do
  p=$(command -v "$t" 2>/dev/null) && ln -sf "$p" "$RG_B/$t"
done
RG_UNREACHABLE=1
for t in ruff pytest python3 py php phpcs npx node gitleaks zizmor diff-cover; do
  if ( hash -r; PATH="$RG_B" command -v "$t" ) >/dev/null 2>&1; then RG_UNREACHABLE=0; fi
done

# rg_stub <bin-dir> <tool> <exit-code> [body]: a stub tool. The optional body
# runs before the exit, with the tool's arguments in "$@".
rg_stub() {
  mkdir -p "$1"
  # Every stub answers a version query first, so lib/tool-preflight (the
  # `tools` stage) reads a version it accepts: 999.0.0 from --version, 10.1.1
  # (the Stryker pin) from node -p, 3.7.0 (the mutmut pin) from python3.
  # shellcheck disable=SC2016  # the stub expands $1 and $* when it runs, not here
  printf '#!/bin/sh\ncase "$1" in --version|version) echo "stub 999.0.0"; exit 0 ;; -p) echo 10.1.1; exit 0 ;; esac\ncase "$*" in *mutmut*) echo 3.7.0; exit 0 ;; esac\n%s\nexit %s\n' "${4:-:}" "$3" >"$1/$2"
  chmod +x "$1/$2"
}
# rg_run <dir> <extra-path-dir or -> [args...]: run the installed command.
rg_run() {
  local dir=$1 extra=$2 rc=0 path=$RG_B
  shift 2
  [ "$extra" = - ] || path="$extra:$RG_B"
  ( cd "$dir" && env -u VIRTUAL_ENV -u SCAFFOLD_GATE_LOG -u SCAFFOLD_GATE_STRICT PATH="$path" .githooks/lib/run-gates "$@" ) >"$HOOK_OUT" 2>&1 || rc=$?
  RG_RC=$rc
}
# rg_expect <description> <want-rc> <regex>...: exit code and every line match.
rg_expect() {
  local desc=$1 want=$2 s
  shift 2
  for s in "$@"; do
    grep -qE -- "$s" "$HOOK_OUT" || { rg_bad "$desc (output lacks: $s)"; return; }
  done
  if [ "$RG_RC" -eq "$want" ]; then rg_ok "$desc"; else rg_bad "$desc (want exit $want, got $RG_RC)"; fi
}
# rg_commit <dir> <message>: commit everything; the fixture's own hook runs.
rg_commit() { git -C "$1" add -A && git -C "$1" commit --quiet -m "$2" >/dev/null 2>&1; }

if [ "$RG_UNREACHABLE" -eq 0 ]; then
  echo "  - SKIP: a tool under test is reachable on the isolated PATH, so no stage can be forced to DID-NOT-RUN"
  SKIP=$((SKIP + 63))
else

# --- a Python project: guardrails, ruff, pytest, clean-tree -----------------
fixture_repo RG
fixture_install "$RG" --python --no-verify
rg_commit "$RG" "chore: install scaffold"
git -C "$RG" branch base
printf 'def f() -> int:\n    return 1\n' >"$RG/a.py"
rg_commit "$RG" "feat: add a"

RG_OKBIN=$(mktemp -d)
rg_stub "$RG_OKBIN" ruff 0
rg_stub "$RG_OKBIN" pytest 0
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "every stage passing exits 0 with one line per stage" 0 \
  '^PASS +secrets ' '^PASS +filenames ' '^PASS +size ' '^PASS +hygiene ' '^PASS +patterns ' \
  '^PASS +ruff ' '^PASS +pytest ' '^PASS +clean-tree ' '^run-gates: PASS \('
rg_expect "stages that do not apply are N/A and do not fail" 0 '^N/A +eslint ' '^N/A +tsc ' '^N/A +vitest '
rg_expect "the scope line names the base" 0 '^run-gates: scope is files changed against base '
rg_run "$RG" "$RG_OKBIN" --base base --all
rg_expect "--all widens the scope to every tracked file" 0 'scope is every tracked file \(--all\)'

RG_BADBIN=$(mktemp -d)
rg_stub "$RG_BADBIN" ruff 1 'echo "E999 stub finding"'
rg_stub "$RG_BADBIN" pytest 1
rg_run "$RG" "$RG_BADBIN" --base base
rg_expect "a failing linter is FAIL, its output is shown, exit 1" 1 '^FAIL +ruff +exit 1' 'E999 stub finding' '^run-gates: FAIL \('
rg_expect "a failing test suite is FAIL" 1 '^FAIL +pytest +exit 1'

rg_run "$RG" - --base base
rg_expect "ruff off PATH is DID-NOT-RUN and the command exits 1" 1 '^DID-NOT-RUN +ruff +ruff is not installed' '^run-gates: FAIL \('
rg_expect "pytest off PATH is DID-NOT-RUN" 1 '^DID-NOT-RUN +pytest +pytest is not installed'

RG_RUFFONLY=$(mktemp -d)
rg_stub "$RG_RUFFONLY" ruff 0
rg_run "$RG" "$RG_RUFFONLY" --base base
rg_expect "one stage that did not run fails an otherwise green run" 1 '^PASS +ruff ' '^DID-NOT-RUN +pytest ' '1 did not run'

rg_stub "$RG_BADBIN" pytest 5
rg_run "$RG" "$RG_BADBIN" --base base
rg_expect "pytest collecting nothing with no test files passes as empty" 1 '^PASS +pytest +no test files in the tree'
mkdir -p "$RG/tests"; printf 'def test_x() -> None:\n    assert True\n' >"$RG/tests/test_x.py"
rg_commit "$RG" "test: add a test file"
rg_run "$RG" "$RG_BADBIN" --base base
rg_expect "pytest collecting nothing with test files present is FAIL" 1 '^FAIL +pytest +1 test file\(s\) present but pytest collected 0 tests'

printf 'leak\n' >"$RG/leak.txt"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "an untracked file makes the committed stage DID-NOT-RUN and names it" 1 '^DID-NOT-RUN +committed +uncommitted paths' 'leak.txt'
rg_expect "clean-tree cannot be judged on an uncommitted tree" 1 '^DID-NOT-RUN +clean-tree +needs a committed tree'
rm -f "$RG/leak.txt"
printf '\n' >>"$RG/a.py"; git -C "$RG" add a.py
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a staged but uncommitted change is DID-NOT-RUN at committed" 1 '^DID-NOT-RUN +committed '
git -C "$RG" reset --quiet --hard HEAD
# [rules.clean-tree] is about test leftovers; it must not switch `committed` off.
printf '[rules.clean-tree]\ndisabled = true\nreason = "case 67"\nby = "test"\n' >>"$RG/.scaffold.toml"
rg_commit "$RG" "chore: disable clean-tree"
printf 'leak\n' >"$RG/leak.txt"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "clean-tree disabled in .scaffold.toml does not switch the committed stage off" 1 '^DID-NOT-RUN +committed +uncommitted paths' 'leak.txt'
rm -f "$RG/leak.txt"; git -C "$RG" revert --quiet --no-edit HEAD >/dev/null 2>&1
# A `git status` that fails must not read as a clean tree.
git -C "$RG" config status.showUntrackedFiles bogus
printf 'leak\n' >"$RG/leak.txt"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a failing git status is DID-NOT-RUN at committed, never a clean tree" 1 '^DID-NOT-RUN +committed +git status failed'
git -C "$RG" config --unset status.showUntrackedFiles; rm -f "$RG/leak.txt"
mkdir -p "$RG/__pycache__"; : >"$RG/__pycache__/a.cpython-312.pyc"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "an untracked tool cache does not count as uncommitted work" 0 '^PASS +committed ' '^run-gates: PASS \('
rm -rf "$RG/__pycache__"
rg_run "$RG" "$RG_OKBIN" --base HEAD
rg_expect "a base equal to HEAD passes on the whole-tree stages and says nothing changed" 0 '^note: no files differ from HEAD' '^PASS +secrets +checked='

rg_stub "$RG_OKBIN" pytest 0 'echo leaked >left-behind.txt'
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a test run that leaves a file behind is FAIL at clean-tree" 1 '^FAIL +clean-tree ' 'left-behind.txt'
rm -f "$RG/left-behind.txt"
rg_stub "$RG_OKBIN" pytest 0

# --- weakened guardrails: the evasions an agent can reach --------------------
for rg_c in secrets filenames patterns large-files size hygiene; do
  chmod -x "$RG/.githooks/lib/check-$rg_c"
  rg_run "$RG" "$RG_OKBIN" --base base
  rg_expect "check-$rg_c with its executable bit removed is DID-NOT-RUN" 1 "^DID-NOT-RUN +$rg_c +\\.githooks/lib/check-$rg_c is not executable"
  chmod +x "$RG/.githooks/lib/check-$rg_c"
done
git -C "$RG" rm --quiet .githooks/lib/check-secrets
rg_commit "$RG" "chore: drop a scanner"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a committed deletion of a recorded check is DID-NOT-RUN, not a quieter table" 1 '^DID-NOT-RUN +secrets +\.githooks/lib/check-secrets is recorded in \.githooks/\.scaffold-manifest and is now missing'
# A manifest with CRLF line endings must not hide the missing check.
awk '{ printf "%s\r\n", $0 }' "$RG/.githooks/.scaffold-manifest" >"$RG_B/manifest.crlf" && cp "$RG_B/manifest.crlf" "$RG/.githooks/.scaffold-manifest"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a CRLF manifest still reports the missing check" 1 '^DID-NOT-RUN +secrets +\.githooks/lib/check-secrets is recorded'
git -C "$RG" checkout --quiet -- .githooks/.scaffold-manifest; rm -f "$RG_B/manifest.crlf"
git -C "$RG" revert --quiet --no-edit HEAD >/dev/null 2>&1

cp "$RG/.githooks/lib/check-hygiene" "$RG_B/hygiene.keep"
printf '#!/bin/sh\nexit 0\n' >"$RG/.githooks/lib/check-hygiene"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a check gutted to 'exit 0' is DID-NOT-RUN, not a pass" 1 '^DID-NOT-RUN +hygiene +exit 0 but no gate-status line'
# rg_skip_stub <reason>: a check-hygiene that only reports `skipped`.
rg_skip_stub() {
  cat >"$RG/.githooks/lib/check-hygiene" <<'STUB'
#!/bin/sh
exec "${0%/*}/gate-status" hygiene skipped 0 "$(cat "${0%/*}/.stub-reason")"
STUB
  printf '%s\n' "$1" >"$RG/.githooks/lib/.stub-reason"
}
rg_skip_stub "stub: could not run"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a check that reports skipped is DID-NOT-RUN with its reason" 1 '^DID-NOT-RUN +hygiene +stub: could not run'
rg_skip_stub "disabled: stub reason"
rg_run "$RG" "$RG_OKBIN" --base base
# Exit 1 here is committed and clean-tree alone: editing the tracked check dirtied the tree.
rg_expect "a recorded disabled: skip is DISABLED and is not counted as a failure" 1 '^DISABLED +hygiene +disabled: stub reason' '0 failed, 2 did not run'
cp "$RG_B/hygiene.keep" "$RG/.githooks/lib/check-hygiene"; rm -f "$RG_B/hygiene.keep" "$RG/.githooks/lib/.stub-reason"

printf '<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> other\n' >"$RG/conflict.py"
git -C "$RG" add conflict.py
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a staged conflict marker is FAIL at the real hygiene check" 1 '^FAIL +hygiene +exit 1'
git -C "$RG" rm --quiet --cached conflict.py; rm -f "$RG/conflict.py"

mkdir -p "$RG/.githooks/local.d"
printf '#!/bin/sh\necho "local refusal"\nexit 1\n' >"$RG/.githooks/local.d/no"
chmod +x "$RG/.githooks/local.d/no"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a failing project-local check is its own FAIL stage" 1 '^FAIL +local\.d/no ' 'local refusal'
rm -f "$RG/.githooks/local.d/no"

# --- opt-in gates, detected by the files their flags install ----------------
mkdir -p "$RG/.github/workflows"
: >"$RG/.github/workflows/gitleaks.yml"; : >"$RG/.github/workflows/zizmor.yml"
: >"$RG/.github/workflows/dependency-review.yml"; : >"$RG/.github/workflows/socket-security.yml"
rg_commit "$RG" "ci: opt-in workflows"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "gitleaks installed but off PATH is DID-NOT-RUN" 1 '^DID-NOT-RUN +gitleaks +gitleaks is not installed'
rg_expect "zizmor installed but off PATH is DID-NOT-RUN" 1 '^DID-NOT-RUN +zizmor +zizmor is not installed'
rg_expect "GitHub-only gates are listed as CI-ONLY" 1 '^CI-ONLY +dependency-review ' '^CI-ONLY +socket-security '
rg_stub "$RG_OKBIN" gitleaks 0; rg_stub "$RG_OKBIN" zizmor 0
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "with the tools present they pass, and CI-ONLY does not fail the run" 0 '^PASS +gitleaks ' '^PASS +zizmor ' '^CI-ONLY +dependency-review ' '^run-gates: PASS \('
rg_stub "$RG_OKBIN" gitleaks 1
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a gitleaks finding is FAIL" 1 '^FAIL +gitleaks '
rg_stub "$RG_OKBIN" gitleaks 0
# An opt-in workflow the manifest recorded and that was deleted keeps its row.
printf '0 0.0.0 .github/workflows/zizmor.yml\n' >>"$RG/.githooks/.scaffold-manifest"
git -C "$RG" rm --quiet .github/workflows/zizmor.yml
rg_commit "$RG" "ci: drop zizmor"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a recorded opt-in workflow that was deleted is DID-NOT-RUN" 1 '^DID-NOT-RUN +zizmor +\.github/workflows/zizmor\.yml is recorded'
git -C "$RG" revert --quiet --no-edit HEAD >/dev/null 2>&1

printf 'env:\n  DIFF_COVER_FAIL_UNDER: "100"\n' >"$RG/.github/workflows/coverage.yml"
rg_commit "$RG" "ci: coverage gate"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "coverage gate without pytest-cov is DID-NOT-RUN" 1 '^DID-NOT-RUN +patch-coverage +pytest-cov is not installed'
# A pytest stub that knows --cov-report and writes the report it was asked for.
# read, not $(cat <<...): bash 3.2 cannot parse a `case` inside $( ).
IFS= read -r -d '' RG_COV <<'STUB' || true
case "$*" in *--help*) echo "--cov-report"; exit 0 ;; esac
for a in "$@"; do case "$a" in --cov-report=xml:*) echo "<coverage/>" >"${a#--cov-report=xml:}" ;; esac; done
STUB
rg_stub "$RG_OKBIN" pytest 0 "$RG_COV"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "coverage gate without diff-cover is DID-NOT-RUN" 1 '^DID-NOT-RUN +patch-coverage +diff-cover is not installed'
rg_stub "$RG_OKBIN" diff-cover 1
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "patch coverage below the workflow's threshold is FAIL" 1 '^FAIL +patch-coverage +diff-cover exit 1 \(threshold 100%\)'
rg_stub "$RG_OKBIN" diff-cover 0
rg_run "$RG" "$RG_OKBIN" --base base
# diff-cover is half of coverage.yml; its other half (unmeasured changed files)
# has no local form yet, so a green diff-cover must not read as a pass.
rg_expect "a passing diff-cover alone is DID-NOT-RUN, never PASS" 1 '^DID-NOT-RUN +patch-coverage +diff-cover passed at 100%, but' '0 failed, 1 did not run'
# The opt-in ratchet (#289) is a stage only where its script is installed.
if grep -q 'coverage-ratchet' "$HOOK_OUT"; then echo "  ✗ no coverage-ratchet stage without the script"; FAIL=$((FAIL + 1)); else echo "  ✓ no coverage-ratchet stage without the script"; PASS=$((PASS + 1)); fi
cp "$SCAFFOLD_DIR/githooks/lib/check-coverage-ratchet.template" "$RG/.githooks/lib/check-coverage-ratchet"; chmod +x "$RG/.githooks/lib/check-coverage-ratchet"
rg_commit "$RG" "ci: coverage ratchet"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "the ratchet stage fails while there is no baseline" 1 '^FAIL +coverage-ratchet +exit 1'
echo '<coverage/>' >"$RG/empty.xml"; ( cd "$RG" && .githooks/lib/check-coverage-ratchet --update empty.xml >/dev/null ); rm -f "$RG/empty.xml"
rg_commit "$RG" "ci: coverage baseline"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "and with one it ran on the reports of the test stage" 1 '^PASS0? +coverage-ratchet '
git -C "$RG" rm --quiet .githooks/lib/check-coverage-ratchet .coverage-baseline; rg_commit "$RG" "ci: drop the ratchet"
rm -f "$RG/.github/workflows/coverage.yml"; rg_stub "$RG_OKBIN" pytest 0
rg_commit "$RG" "ci: drop coverage gate"

: >"$RG/.githooks/lib/check-red-green"; : >"$RG/.githooks/lib/check-mutation-diff"
rg_commit "$RG" "ci: test-guard files"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "test-guard without python3 is DID-NOT-RUN" 1 '^DID-NOT-RUN +red-green +python3 is not installed' '^DID-NOT-RUN +mutation-diff +python3 is not installed'
rg_stub "$RG_OKBIN" python3 2
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a test-guard check exiting 2 (could not evaluate) is DID-NOT-RUN" 1 '^DID-NOT-RUN +red-green +exit 2' '^DID-NOT-RUN +mutation-diff +exit 2'
rg_stub "$RG_OKBIN" python3 1
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "red-green exit 1 is FAIL; a mutation run declined for size is DID-NOT-RUN" 1 '^FAIL +red-green +exit 1' '^DID-NOT-RUN +mutation-diff +declined'
rg_stub "$RG_OKBIN" python3 0
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "a test-guard check gutted to exit 0 is DID-NOT-RUN, not a pass" 1 '^DID-NOT-RUN +red-green +exit 0 but no gate-status line' '^DID-NOT-RUN +mutation-diff +exit 0 but no gate-status line'
# shellcheck disable=SC2016  # the stub expands $PWD when it runs, not here
rg_stub "$RG_OKBIN" python3 0 '"$PWD/.githooks/lib/gate-status" guard ran 1 ""'
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "test-guard checks that report through gate-status pass" 0 '^PASS +red-green +checked=1' '^PASS +mutation-diff +checked=1'
rm -f "$RG_OKBIN/python3" "$RG/.githooks/lib/check-red-green" "$RG/.githooks/lib/check-mutation-diff"
rg_commit "$RG" "ci: drop test-guard files"

# --- a JS/TS/PHP project ----------------------------------------------------
printf '{ "name": "x", "devDependencies": { "vitest": "1.0.0" } }\n' >"$RG/package.json"
printf 'export const y = 1;\n' >"$RG/y.ts"; printf '<?php echo 1;\n' >"$RG/x.php"; printf '{}\n' >"$RG/composer.json"
rg_commit "$RG" "feat: package.json without eslint, composer.json without phpcs"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "eslint and phpcs neither declared nor installed are N/A" 1 '^N/A +eslint +no eslint config, and eslint is neither declared nor installed' '^N/A +phpcs '
# An eslintConfig key is an eslint config: without eslint installed, DID-NOT-RUN.
printf '{ "name": "x", "eslintConfig": { "root": true }, "devDependencies": { "vitest": "1.0.0" } }\n' >"$RG/package.json"
rg_commit "$RG" "chore: eslintConfig key"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "package.json's eslintConfig key makes eslint apply" 1 '^DID-NOT-RUN +eslint '
git -C "$RG" revert --quiet --no-edit HEAD >/dev/null 2>&1
# Installed but not declared by name (a transitive install): both still run.
RG_ESBIN=$(mktemp -d); cp "$RG_OKBIN"/* "$RG_ESBIN/"
rg_stub "$RG_ESBIN" node 0; rg_stub "$RG_ESBIN" php 0; rg_stub "$RG_ESBIN" npx 1
rg_stub "$RG/vendor/bin" phpcs 1
rg_run "$RG" "$RG_ESBIN" --base base
rg_expect "an installed eslint that is not declared still runs and can fail" 1 '^FAIL +eslint +exit 1'
rg_expect "an installed vendor/bin/phpcs that is not declared still runs and can fail" 1 '^FAIL +phpcs +exit 1'
rm -rf "$RG/vendor" "$RG_ESBIN"
printf '{ "name": "x", "devDependencies": { "vitest": "1.0.0", "eslint": "9.0.0" } }\n' >"$RG/package.json"
printf '{}\n' >"$RG/.prettierrc"; printf '{}\n' >"$RG/tsconfig.json"
printf '{ "require-dev": { "squizlabs/php_codesniffer": "*" } }\n' >"$RG/composer.json"
: >"$RG/.githooks/lib/check-red-green-ts"; : >"$RG/.githooks/lib/check-mutation-diff-ts"
printf 'export const x = 1;\n' >"$RG/x.ts"; printf '<?php echo 1;\n' >"$RG/x.php"
rg_commit "$RG" "feat: js and php"
rg_run "$RG" "$RG_OKBIN" --base base
rg_expect "eslint, prettier, tsc and vitest without node are each DID-NOT-RUN" 1 \
  '^DID-NOT-RUN +eslint ' '^DID-NOT-RUN +prettier ' '^DID-NOT-RUN +tsc ' '^DID-NOT-RUN +vitest '
rg_expect "php and phpcs off PATH are each DID-NOT-RUN" 1 '^DID-NOT-RUN +php +php is not installed' '^DID-NOT-RUN +phpcs '
rg_expect "the TypeScript test-guard checks without node are each DID-NOT-RUN" 1 '^DID-NOT-RUN +red-green-ts +node is not installed' '^DID-NOT-RUN +mutation-diff-ts +node is not installed'
RG_JSBIN=$(mktemp -d)
cp "$RG_OKBIN"/* "$RG_JSBIN/"
for t in npx php phpcs; do rg_stub "$RG_JSBIN" "$t" 0; done
# node answers "resolvable" for the tool probes and reports through
# gate-status when it is handed one of the test-guard checks.
# shellcheck disable=SC2016  # the stub expands $1 and $PWD when it runs
rg_stub "$RG_JSBIN" node 0 'case "$1" in *check-*) "$PWD/.githooks/lib/gate-status" guard ran 1 "" ;; esac'
rg_run "$RG" "$RG_JSBIN" --base base
rg_expect "with the JS and PHP tools present every stage passes" 0 \
  '^PASS +eslint ' '^PASS +prettier ' '^PASS +tsc ' '^PASS +vitest ' '^PASS +php ' '^PASS +phpcs ' \
  '^PASS +red-green-ts ' '^PASS +mutation-diff-ts ' '^run-gates: PASS \('
printf '[rules.tsc]\ndisabled = true\nreason = "case 67"\nby = "test"\n' >>"$RG/.scaffold.toml"
rg_commit "$RG" "chore: disable tsc"
rg_run "$RG" "$RG_JSBIN" --base base
rg_expect "tsc disabled in .scaffold.toml is DISABLED, not a failure" 0 '^DISABLED +tsc +disabled: \.scaffold\.toml \[rules\.tsc\]'
# npx fails only for tsc: a type error fails here as it does in lint.yml.
rg_stub "$RG_JSBIN" npx 0 'case "$*" in *tsc*) exit 1 ;; esac'
git -C "$RG" revert --quiet --no-edit HEAD >/dev/null 2>&1
rg_run "$RG" "$RG_JSBIN" --base base
rg_expect "a tsc error is FAIL (the hook only warns; this command gates)" 1 '^FAIL +tsc +exit 1'

# --- usage, and a run where nothing ran -------------------------------------
rg_run "$RG" "$RG_OKBIN" --bogus
rg_expect "an unknown argument is a usage error, exit 2" 2 'unknown argument: --bogus'
rg_run "$RG" "$RG_OKBIN" --base no-such-ref-67
rg_expect "a --base that is not a commit is exit 2" 2 'is not a commit here'
RG_NOGIT=$(mktemp -d); mkdir -p "$RG_NOGIT/.githooks/lib"
cp "$RG/.githooks/lib/run-gates" "$RG_NOGIT/.githooks/lib/run-gates"
rg_run "$RG_NOGIT" "$RG_OKBIN"
rg_expect "outside a git repository is exit 2" 2 'not inside a git repository'
fixture_repo RG_EMPTY; mkdir -p "$RG_EMPTY/.githooks/lib"
cp "$RG/.githooks/lib/run-gates" "$RG/.githooks/lib/tool-detect" "$RG_EMPTY/.githooks/lib/"
git -C "$RG_EMPTY" add -A; git -C "$RG_EMPTY" commit --quiet -m "init"
rg_run "$RG_EMPTY" -
rg_expect "a run in which no stage checked anything fails and says so" 1 'no stage checked anything'

# --- the doctor notices when the command itself is removed ------------------
( cd "$RG" && "$SCAFFOLD_DIR/scaffold-doctor.sh" ) >"$HOOK_OUT" 2>&1 || true
if grep -qF 'lib/run-gates installed' "$HOOK_OUT"; then rg_ok "the doctor reports run-gates as installed"; else rg_bad "the doctor reports run-gates as installed"; fi
rm -f "$RG/.githooks/lib/run-gates"
( cd "$RG" && "$SCAFFOLD_DIR/scaffold-doctor.sh" ) >"$HOOK_OUT" 2>&1 || true
if grep -qF 'lib/run-gates was installed (recorded in .githooks/.scaffold-manifest) and is now missing' "$HOOK_OUT"; then rg_ok "the doctor reports a deleted run-gates as a gap"
else rg_bad "the doctor reports a deleted run-gates as a gap"; fi

rm -rf "$RG_OKBIN" "$RG_BADBIN" "$RG_RUFFONLY" "$RG_JSBIN" "$RG_NOGIT"
fi

# --- the shared predicates live in ONE file, lib/tool-detect ----------------
for rg_f in pre-commit.template lib/run-gates.template; do
  # shellcheck disable=SC2016  # a literal line of the template, not an expansion
  if grep -qF '. "$LIB/tool-detect"' "$SCAFFOLD_DIR/githooks/$rg_f" \
     && ! grep -qE '^(js_tool_installed|prettier_config_present|eslint_declared|phpcs_declared)\(\)' "$SCAFFOLD_DIR/githooks/$rg_f"; then
    rg_ok "$rg_f sources lib/tool-detect and keeps no copy of its predicates"
  else echo "$rg_f does not source tool-detect, or defines its own copy" >"$HOOK_OUT"; rg_bad "$rg_f sources lib/tool-detect and keeps no copy of its predicates"; fi
done
rm -rf "$RG_B"
