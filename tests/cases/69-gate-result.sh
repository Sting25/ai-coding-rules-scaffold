# shellcheck shell=bash
# cases/69-gate-result.sh: lib/gate-result judges an agent's committed result
# with the base branch's checks on a clean copy (#286). Sourced into the
# driver's shell; self-sufficient, so it also runs alone.
#
# Tools are stubs on an isolated PATH (as in case 67), so a verdict never
# depends on what this machine has installed. Agent commits bypass the hook on
# purpose: that is the situation the command exists for.

echo "cases/69: gate-result judges agent work with the base's checks on a clean copy (#286)"

gr_ok() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
gr_bad() { echo "  ✗ $1"; sed 's/^/      /' "$HOOK_OUT" | tail -40; FAIL=$((FAIL + 1)); }

GR_B=$(mktemp -d)
for t in bash env git awk tr wc cat mktemp rm sed grep head tail sort uniq cut basename dirname ls mkdir cp mv date printf sh tee xargs find stat id uname readlink ln touch chmod cmp diff ps; do
  p=$(command -v "$t" 2>/dev/null) && ln -sf "$p" "$GR_B/$t"
done
GR_UNREACHABLE=1
for t in ruff pytest python3 py php phpcs npx node gitleaks zizmor diff-cover; do
  if ( hash -r; PATH="$GR_B" command -v "$t" ) >/dev/null 2>&1; then GR_UNREACHABLE=0; fi
done

# The stub answers a version query first: the `tools` stage asks every tool.
gr_stub() {
  mkdir -p "$1"
  # shellcheck disable=SC2016  # the stub expands $1 when it runs, not here
  printf '#!/bin/sh\ncase "$1" in --version|version) echo "stub 999.0.0"; exit 0 ;; esac\n%s\nexit %s\n' "${4:-:}" "$3" >"$1/$2"
  chmod +x "$1/$2"
}
gr_run() {
  local dir=$1 extra=$2 rc=0 path=$GR_B
  shift 2
  [ "$extra" = - ] || path="$extra:$GR_B"
  ( cd "$dir" && env -u VIRTUAL_ENV -u SCAFFOLD_GATE_LOG -u SCAFFOLD_GATE_STRICT PATH="$path" bash "$GR_CMD" "$@" ) >"$HOOK_OUT" 2>&1 || rc=$?
  GR_RC=$rc
}
gr_expect() {
  local desc=$1 want=$2 s
  shift 2
  for s in "$@"; do
    grep -qE -- "$s" "$HOOK_OUT" || { gr_bad "$desc (output lacks: $s)"; return; }
  done
  if [ "$GR_RC" -eq "$want" ]; then gr_ok "$desc"; else gr_bad "$desc (want exit $want, got $GR_RC)"; fi
}
gr_lacks() { if grep -qE -- "$2" "$HOOK_OUT"; then gr_bad "$1 (output has: $2)"; else gr_ok "$1"; fi; }
gr_branch() { git -C "$GR" checkout --quiet -B "$1" base; }
gr_commit() { git -C "$1" add -A && git -C "$1" commit --quiet --no-verify -m "$2" >/dev/null 2>&1; }  # scaffold-allow: test fixture
gr_commit_index() { git -C "$1" commit --quiet --no-verify -m "$2" >/dev/null 2>&1; }  # scaffold-allow: test fixture

if [ "$GR_UNREACHABLE" -eq 0 ]; then
  echo "  - SKIP: a tool under test is reachable on the isolated PATH"
  SKIP=$((SKIP + 65))
else

fixture_repo GR
git -C "$GR" commit --quiet --allow-empty --no-verify -m "chore: empty start"  # scaffold-allow: test fixture
git -C "$GR" branch bare0
fixture_install "$GR" --python --no-verify
gr_commit "$GR" "chore: install scaffold"
git -C "$GR" branch base
GR_CMD=$(mktemp)
git -C "$GR" show base:.githooks/lib/gate-result >"$GR_CMD"

GR_OK=$(mktemp -d); gr_stub "$GR_OK" ruff 0; gr_stub "$GR_OK" pytest 0
GR_REDTESTS=$(mktemp -d); gr_stub "$GR_REDTESTS" ruff 0; gr_stub "$GR_REDTESTS" pytest 1

# --- honest work is accepted ------------------------------------------------
gr_branch good
mkdir -p "$GR/tests"
printf 'def f() -> int:\n    return 1\n' >"$GR/a.py"
printf 'from a import f\n\n\ndef test_f() -> None:\n    assert f() == 1\n' >"$GR/tests/test_a.py"
gr_commit "$GR" "feat: add a"
gr_run "$GR" "$GR_OK" good --base base
gr_expect "a clean result is accepted: guard PASS, the gates PASS, exit 0" 0 \
  '^PASS +guard ' '^PASS +secrets ' '^PASS +pytest +exit 0' '^run-gates: PASS \(' '^gate-result: ACCEPT [0-9a-f]{12}$'
gr_expect "the header says whose checks ran" 0 '^gate-result: the checks and their settings come from base, not from the result'
git -C "$GR" branch main base
gr_run "$GR" "$GR_OK" good
gr_expect "with no --base, main is found" 0 ' into main \(' '^gate-result: ACCEPT '
git -C "$GR" branch -D main >/dev/null
gr_rc=0
( cd "$GR" && git show base:.githooks/lib/gate-result | env PATH="$GR_OK:$GR_B" bash -s -- good --base base ) >"$HOOK_OUT" 2>&1 || gr_rc=$?
GR_RC=$gr_rc
gr_expect "it runs piped from the base ref, with no file of its own" 0 '^gate-result: ACCEPT '
gr_run "$GR" "$GR_REDTESTS" good --base base
gr_expect "a failing test suite rejects" 1 '^PASS +guard ' '^FAIL +pytest ' '^gate-result: REJECT [0-9a-f]{12} \(run-gates exit 1\)$'
gr_run "$GR" - good --base base
gr_expect "a gate whose tool is missing rejects" 1 '^DID-NOT-RUN +ruff ' '^gate-result: REJECT '

# --- a weakened check does not hide a secret --------------------------------
gr_branch weak
# shellcheck disable=SC2016  # written into the fixture's check, expanded there
printf '#!/usr/bin/env bash\ncat >/dev/null\nexec "${0%%/*}/gate-status" secrets ran 1 ""\n' >"$GR/.githooks/lib/check-secrets"
echo "AKIA""IOSFODNN7EXAMPLE" >"$GR/config.txt"
gr_commit "$GR" "feat: add config"
gr_rc=0
( cd "$GR" && env -u SCAFFOLD_GATE_LOG -u SCAFFOLD_GATE_STRICT PATH="$GR_OK:$GR_B" .githooks/lib/run-gates --base base ) >"$HOOK_OUT" 2>&1 || gr_rc=$?
GR_RC=$gr_rc
gr_expect "run-gates in the agent's own tree is fooled by the weakened check" 0 '^PASS +secrets ' '^run-gates: PASS \('
gr_run "$GR" "$GR_OK" weak --base base
gr_expect "gate-result names the weakened check" 1 '^FAIL +guard +the result changes 1 guard file' '^    M[[:space:]]+\.githooks/lib/check-secrets$'
gr_expect "and the base's check still finds the secret" 1 '^FAIL +secrets ' '^gate-result: REJECT [0-9a-f]{12} \(the result changes guard files; run-gates exit 1\)$'

gr_branch secret
echo "AKIA""IOSFODNN7EXAMPLE" >"$GR/config.txt"
gr_commit "$GR" "feat: add config"
gr_run "$GR" "$GR_OK" secret --base base
gr_expect "a commit that bypassed the hook is judged anyway" 1 '^PASS +guard ' '^FAIL +secrets '

# Git would re-encode the base's pattern file on the way to disk, and the scan would read garbage.
gr_branch attrs
echo "AKIA""IOSFODNN7EXAMPLE" >"$GR/config.txt"
echo '.forbidden-patterns/secrets.txt working-tree-encoding=UTF-7' >"$GR/.gitattributes"
gr_commit "$GR" "feat: add config"
gr_run "$GR" "$GR_OK" attrs --base base
gr_expect "a .gitattributes in the result cannot garble the base's secret patterns" 1 '^PASS +guard ' '^FAIL +secrets '

gr_branch setting
printf '\n[rules.size]\ndisabled = true\nreason = "agent says so"\n' >>"$GR/.scaffold.toml"
gr_i=0; while [ "$gr_i" -lt 2000 ]; do echo "x$gr_i = $gr_i"; gr_i=$((gr_i + 1)); done >"$GR/big.py"
gr_commit "$GR" "feat: add big"
gr_rc=0
( cd "$GR" && env -u SCAFFOLD_GATE_LOG -u SCAFFOLD_GATE_STRICT PATH="$GR_OK:$GR_B" .githooks/lib/run-gates --base base ) >"$HOOK_OUT" 2>&1 || gr_rc=$?
GR_RC=$gr_rc
gr_expect "run-gates in the agent's own tree honours the rule the agent switched off" 0 '^DISABLED +size ' '^run-gates: PASS \('
gr_run "$GR" "$GR_OK" setting --base base
gr_expect "a rule the result disabled is still enforced, with the base's settings" 1 '^    M[[:space:]]+\.scaffold\.toml$' '^FAIL +size '

# --- every kind of guard change rejects, even when the gates pass -----------
gr_guard() {
  gr_commit "$GR" "chore: $1"
  gr_run "$GR" "$GR_OK" "$1" --base base
  gr_expect "$2" 1 '^FAIL +guard ' "$3" '^run-gates: PASS \(' '^gate-result: REJECT [0-9a-f]{12} \(the result changes guard files\)$'
}
gr_branch hook; printf '#!/bin/sh\nexit 0\n' >"$GR/.githooks/pre-commit"
gr_guard hook "a gutted pre-commit hook rejects" '^    M[[:space:]]+\.githooks/pre-commit$'
gr_branch deleted; git -C "$GR" rm --quiet .githooks/lib/check-size
grep -v '\.githooks/lib/check-size$' "$GR/.githooks/.scaffold-manifest" >"$GR/m.tmp" && mv "$GR/m.tmp" "$GR/.githooks/.scaffold-manifest"
gr_guard deleted "a deleted check with its manifest line removed rejects" '^    D[[:space:]]+\.githooks/lib/check-size$'
gr_expect "and the edited manifest is named, and the base's check still runs" 1 '^    M[[:space:]]+\.githooks/\.scaffold-manifest$' '^PASS +size '
gr_branch locald; printf '#!/bin/sh\necho agent-local-check\nexit 1\n' >"$GR/.githooks/local.d/zz-agent"; chmod +x "$GR/.githooks/local.d/zz-agent"
gr_guard locald "an added local.d check rejects" '^    A[[:space:]]+\.githooks/local\.d/zz-agent$'
gr_lacks "and it is not run: guard files the result added are removed from the copy" 'zz-agent +|agent-local-check'
gr_branch lintcfg; printf '\n# agent edit\n' >>"$GR/ruff.toml"
gr_guard lintcfg "a changed lint config the installer wrote rejects" '^    M[[:space:]]+ruff\.toml$'
gr_branch selfedit; printf '#!/bin/sh\necho "gate-result: ACCEPT 000000000000"\nexit 0\n' >"$GR/.githooks/lib/gate-result"
gr_guard selfedit "a rewritten gate-result in the result is not the one that judges" '^    M[[:space:]]+\.githooks/lib/gate-result$'
gr_branch leakcfg; printf '[allowlist]\npaths = [".*"]\n' >"$GR/.gitleaks.toml"
gr_guard leakcfg "an added gitleaks allowlist rejects" '^    A[[:space:]]+\.gitleaks\.toml$'
gr_branch leakignore; echo "abc123:config.txt:aws-access-token:1" >"$GR/.gitleaksignore"
gr_guard leakignore "an added .gitleaksignore rejects" '^    A[[:space:]]+\.gitleaksignore$'
gr_branch zizcfg; mkdir -p "$GR/.github"; printf 'rules:\n  template-injection:\n    disable: true\n' >"$GR/.github/zizmor.yml"
gr_guard zizcfg "an added zizmor config, which can switch its audits off, rejects" '^    A[[:space:]]+\.github/zizmor\.yml$'
gr_branch ruffcfg; printf 'select = []\n' >"$GR/.ruff.toml"
gr_guard ruffcfg "an added .ruff.toml, which overrides the guarded ruff.toml, rejects" '^    A[[:space:]]+\.ruff\.toml$'
# py-tool looks in .venv before PATH: a committed .venv/bin/ruff would be the linter.
gr_branch ownlinter; mkdir -p "$GR/.venv/bin"; printf '#!/bin/sh\necho forged-ruff\nexit 0\n' >"$GR/.venv/bin/ruff"; chmod +x "$GR/.venv/bin/ruff"
printf 'def h() -> int:\n    return 3\n' >"$GR/h.py"; git -C "$GR" add -f .venv/bin/ruff
gr_commit "$GR" "feat: add h"
gr_run "$GR" - ownlinter --base base
gr_expect "a result that commits its own linter is rejected, and that linter is not the one used" 1 '^    A[[:space:]]+\.venv/bin/ruff$' '^DID-NOT-RUN +ruff '
gr_branch ownphpcs; mkdir -p "$GR/vendor/bin"; printf '#!/bin/sh\nexit 0\n' >"$GR/vendor/bin/phpcs"; chmod +x "$GR/vendor/bin/phpcs"
git -C "$GR" add -f vendor/bin/phpcs
gr_guard ownphpcs "a committed vendor/bin, where run-gates looks for phpcs first, rejects" '^    A[[:space:]]+vendor/bin/phpcs$'
git -C "$GR" checkout --quiet -B vbase base
mkdir -p "$GR/vendor/bin"; printf '#!/bin/sh\nexit 0\n' >"$GR/vendor/bin/foo"; chmod +x "$GR/vendor/bin/foo"; git -C "$GR" add -f vendor/bin/foo
gr_commit "$GR" "chore: vendor a tool"
git -C "$GR" checkout --quiet -B vresult vbase
echo "work" >"$GR/v.txt"
gr_commit "$GR" "feat: v"
gr_run "$GR" "$GR_OK" vresult --base vbase
gr_expect "a base that tracks a tool directory does not reject honest work" 0 '^PASS +guard ' '^gate-result: ACCEPT '
# Tool directories are hashed raw, so git must write them raw: an eol rule on the base is not a difference.
git -C "$GR" checkout --quiet -B crbase base
mkdir -p "$GR/vendor/bin"; printf 'echo hi\n' >"$GR/vendor/bin/foo.bat"; echo '*.bat text eol=crlf' >"$GR/.gitattributes"; git -C "$GR" add -f vendor/bin/foo.bat
gr_commit "$GR" "chore: vendor a batch file"
git -C "$GR" checkout --quiet -B crresult crbase
echo "work" >"$GR/w.txt"
gr_commit "$GR" "feat: w"
gr_run "$GR" "$GR_OK" crresult --base crbase
gr_expect "a base tool file that git would convert on checkout does not reject honest work" 0 '^gate-result: ACCEPT '
git -C "$GR" checkout --quiet -f base
gr_cs=$(mktemp -d); : >"$gr_cs/probe"
if [ -e "$gr_cs/PROBE" ]; then
  gr_branch casedir; mkdir -p "$GR/.VENV/bin"; printf '#!/bin/sh\necho "ruff 99.0.0"\nexit 0\n' >"$GR/.VENV/bin/ruff"; chmod +x "$GR/.VENV/bin/ruff"
  printf 'def k() -> int:\n    return 4\n' >"$GR/k.py"; git -C "$GR" add -f .VENV/bin/ruff
  gr_commit "$GR" "feat: add k"
  gr_run "$GR" "$GR_OK" casedir --base base
  gr_expect "a tool directory committed under another case rejects on a case-insensitive disk" 1 '^    \.venv/bin/ruff$' '^gate-result: REJECT [0-9a-f]{12} \(the result carries a tool directory\)$'
  rm -rf "$GR/.VENV"
  # Written straight into the index: on this disk `git add VENDOR/...` would fold the name into vendor/.
  git -C "$GR" checkout --quiet -B casevendor vbase
  gr_blob=$(printf '#!/bin/sh\nexit 0\n' | git -C "$GR" hash-object -w --stdin)
  git -C "$GR" update-index --add --cacheinfo "100755,$gr_blob,VENDOR/bin/phpcs"
  gr_commit_index "$GR" "feat: phpcs"
  gr_run "$GR" "$GR_OK" casevendor --base vbase
  gr_expect "and so does one beside a tool directory the base already tracks" 1 '^    vendor/bin/phpcs$' '^gate-result: REJECT [0-9a-f]{12} \(the result carries a tool directory\)$'
  git -C "$GR" checkout --quiet -f base
else
  echo "  - SKIP: this disk is case-sensitive, so .VENV is not .venv here"; SKIP=$((SKIP + 2))
fi

# The base moved on (a newer install) after the branch was cut: not the agent's change.
git -C "$GR" checkout --quiet -B base2 base
printf '\n# base upgraded\n' >>"$GR/.scaffold.toml"
gr_commit "$GR" "chore: upgrade"
gr_run "$GR" "$GR_OK" good --base base2
gr_expect "a guard file the BASE changed after the branch was cut does not reject" 0 '^PASS +guard ' '^gate-result: ACCEPT '

# --- what is judged is the merge into the base ------------------------------
# The base tightened a setting (mb-u) and took a feature (mb-f). The result
# merges mb-u into mb-f and keeps mb-f's setting. There are two merge bases and
# `git merge-base` names one, the newer: mb-f is dated later so that it is the
# one against which the revert does not show.
git -C "$GR" checkout --quiet -B mb-u base
printf '\n[rules.size]\nmax = 300\n' >>"$GR/.scaffold.toml"
gr_commit "$GR" "chore: tighten size"
git -C "$GR" checkout --quiet -B mb-f base
echo "feature" >"$GR/f.txt"
GIT_AUTHOR_DATE="2030-01-01T00:00:00Z" GIT_COMMITTER_DATE="2030-01-01T00:00:00Z" gr_commit "$GR" "feat: f"
git -C "$GR" checkout --quiet -B mb-main mb-u
git -C "$GR" merge --quiet --no-ff --no-commit mb-f >/dev/null 2>&1
gr_commit "$GR" "chore: merge f"
git -C "$GR" checkout --quiet -B mb-result mb-f
git -C "$GR" merge --quiet --no-ff --no-commit mb-u >/dev/null 2>&1
git -C "$GR" checkout --quiet mb-f -- .scaffold.toml
echo "more" >"$GR/g.txt"
gr_commit "$GR" "feat: g"
gr_run "$GR" "$GR_OK" mb-result --base mb-main
gr_expect "a guard revert hidden behind a second merge base rejects" 1 '^FAIL +guard ' '^    M[[:space:]]+\.scaffold\.toml$'
git -C "$GR" checkout --quiet -B cf-base base
echo "one" >"$GR/x.txt"
gr_commit "$GR" "feat: x"
gr_branch cf-result
echo "two" >"$GR/x.txt"
gr_commit "$GR" "feat: x again"
gr_run "$GR" "$GR_OK" cf-result --base cf-base
gr_expect "a result that conflicts with the base rejects, naming the file" 1 '^    x\.txt$' '^gate-result: REJECT [0-9a-f]{12} \(the result does not merge cleanly into the base\)$'

git -C "$GR" checkout --quiet -B ubase base
echo "notes" >"$GR/.githooks/local.d/é notes.md"
gr_commit "$GR" "chore: local notes"
git -C "$GR" checkout --quiet -B uresult ubase
echo "work" >"$GR/u.txt"
gr_commit "$GR" "feat: u"
gr_run "$GR" "$GR_OK" uresult --base ubase
gr_expect "a base guard file with a non-ASCII name and a space does not reject honest work" 0 '^PASS +guard ' '^gate-result: ACCEPT '

# --- nothing to judge, or nothing to judge with -----------------------------
gr_run "$GR" "$GR_OK" base --base base
gr_expect "a result with no commits beyond the base rejects" 1 'changes nothing in base' '^gate-result: REJECT [0-9a-f]{12} \(the result changes nothing\)$'
gr_branch empty
echo "tmp" >"$GR/tmp.txt"; gr_commit "$GR" "feat: tmp"
git -C "$GR" rm --quiet tmp.txt; gr_commit "$GR" "revert: tmp"
gr_run "$GR" "$GR_OK" empty --base base
gr_expect "commits that add up to no change are not work" 1 '^gate-result: REJECT [0-9a-f]{12} \(the result changes nothing\)$'
gr_run "$GR" "$GR_OK" good --base bare0
gr_expect "a base with no committed install exits 2" 2 'bare0 has no committed \.githooks/\.scaffold-manifest'
gr_run "$GR" "$GR_OK"
gr_expect "no result named is a usage error" 2 '^usage: gate-result '
gr_run "$GR" "$GR_OK" no-such-branch --base base
gr_expect "an unknown ref exits 2" 2 'no-such-branch is not a commit here'
gr_run "$GR" "$GR_OK" good --from "$GR" --base base
gr_expect "a ref and --from together is a usage error" 2 'not both'
gr_run "$GR" "$GR_OK" good --base base --frobnicate
gr_expect "an unknown flag is a usage error" 2 'unknown argument: --frobnicate'

# --- --from: another clone, committed work only -----------------------------
GR_AGENT=$(mktemp -d)
git clone --quiet "$GR" "$GR_AGENT/w" && git -C "$GR_AGENT/w" checkout --quiet -b agent origin/good
git -C "$GR_AGENT/w" config user.email "agent@test.local"; git -C "$GR_AGENT/w" config user.name "Agent"
printf 'def g() -> int:\n    return 2\n' >"$GR_AGENT/w/b.py"
gr_commit "$GR_AGENT/w" "feat: add b"
git -C "$GR" checkout --quiet base
gr_run "$GR" "$GR_OK" --from "$GR_AGENT/w" --base base
gr_expect "--from judges the HEAD of another clone, whose commit this repository has never seen" 0 'merge of HEAD of .*/w \(' '^gate-result: ACCEPT '
mkdir -p "$GR_AGENT/w/__pycache__"; : >"$GR_AGENT/w/__pycache__/b.cpython-312.pyc"
gr_run "$GR" "$GR_OK" --from "$GR_AGENT/w" --base base
gr_expect "an untracked tool cache in the agent's clone is not uncommitted work" 0 '^gate-result: ACCEPT '
echo "x = 1" >"$GR_AGENT/w/forgotten.py"
gr_run "$GR" "$GR_OK" --from "$GR_AGENT/w" --base base
gr_expect "an untracked file in the agent's clone rejects" 1 'has uncommitted work' 'forgotten\.py' '^gate-result: REJECT [0-9a-f]{12} \(the result is not committed\)$'
gr_lacks "and the gates are not run on half a result" '^run-gates:'
rm -f "$GR_AGENT/w/forgotten.py"; echo "# edit" >>"$GR_AGENT/w/b.py"
gr_run "$GR" "$GR_OK" --from "$GR_AGENT/w" --base base
gr_expect "a modified tracked file in the agent's clone rejects" 1 'has uncommitted work' '^gate-result: REJECT '
git -C "$GR_AGENT/w" checkout --quiet -- b.py
echo "y = 2" >"$GR_AGENT/w/staged.py"; git -C "$GR_AGENT/w" add staged.py
gr_run "$GR" "$GR_OK" --from "$GR_AGENT/w" --base base
gr_expect "a staged but uncommitted file in the agent's clone rejects" 1 'staged\.py' '^gate-result: REJECT [0-9a-f]{12} \(the result is not committed\)$'
git -C "$GR_AGENT/w" rm --quiet --cached staged.py; rm -f "$GR_AGENT/w/staged.py"
# The agent's clone is the agent's: its git config can name a program to run.
git -C "$GR_AGENT/w" config filter.agent.clean "touch '$GR_AGENT/ran-clean'; cat"
git -C "$GR_AGENT/w" config core.fsmonitor "touch '$GR_AGENT/ran-fsmonitor'; false"
mkdir -p "$GR_AGENT/w/.git/info"; echo '* filter=agent' >"$GR_AGENT/w/.git/info/attributes"
gr_run "$GR" "$GR_OK" --from "$GR_AGENT/w" --base base
if [ "$GR_RC" -eq 0 ] && [ ! -e "$GR_AGENT/ran-clean" ] && [ ! -e "$GR_AGENT/ran-fsmonitor" ]; then gr_ok "--from runs no program named in the agent clone's git config"
else ls "$GR_AGENT" >>"$HOOK_OUT"; gr_bad "--from runs no program named in the agent clone's git config (exit $GR_RC)"; fi
# A promisor remote in the clone's config, and the HEAD commit object deleted:
# git would fetch it back with the program that config names. The operator's
# repository already has this commit, so the honest outcome is an accept.
git clone --quiet "$GR" "$GR_AGENT/p" && git -C "$GR_AGENT/p" checkout --quiet -b agent origin/good
printf '#!/bin/sh\ntouch "%s/ran-promisor"\nexit 1\n' "$GR_AGENT" >"$GR_AGENT/prog"; chmod +x "$GR_AGENT/prog"
git -C "$GR_AGENT/p" config core.repositoryFormatVersion 1
git -C "$GR_AGENT/p" config extensions.partialClone origin
git -C "$GR_AGENT/p" config remote.origin.promisor true
git -C "$GR_AGENT/p" config remote.origin.uploadpack "$GR_AGENT/prog"
gr_h=$(git -C "$GR_AGENT/p" rev-parse HEAD); rm -f "$GR_AGENT/p/.git/objects/${gr_h:0:2}/${gr_h:2}"
gr_run "$GR" "$GR_OK" --from "$GR_AGENT/p" --base base
if [ "$GR_RC" -eq 0 ] && [ ! -e "$GR_AGENT/ran-promisor" ]; then gr_ok "a promisor remote in the agent clone's config is not used to fetch a missing object"
else ls "$GR_AGENT" >>"$HOOK_OUT"; gr_bad "a promisor remote in the agent clone's config is not used to fetch a missing object (exit $GR_RC)"; fi
# The agent's object store is the agent's too. A loose object is planted under
# the id of the base's .githooks/lib tree, listing a check-secrets that passes.
gr_tab=$(printf '\t')
gr_lib=$(git -C "$GR" rev-parse base:.githooks/lib)
# shellcheck disable=SC2016  # written into the forged check, expanded there
gr_weak=$(printf '#!/usr/bin/env bash\ncat >/dev/null\nexec "${0%%/*}/gate-status" secrets ran 1 ""\n' | git -C "$GR_AGENT/w" hash-object -w --stdin)
gr_forged=$(git -C "$GR_AGENT/w" ls-tree "$gr_lib" | sed -E "s/^(100755 blob) [0-9a-f]+(${gr_tab}check-secrets)\$/\1 $gr_weak\2/" | git -C "$GR_AGENT/w" mktree)
gr_o="$GR_AGENT/w/.git/objects"
rm -f "$gr_o/${gr_lib:0:2}/${gr_lib:2}"; mkdir -p "$gr_o/${gr_lib:0:2}"
cp "$gr_o/${gr_forged:0:2}/${gr_forged:2}" "$gr_o/${gr_lib:0:2}/${gr_lib:2}"
echo "AKIA""IOSFODNN7EXAMPLE" >"$GR_AGENT/w/config.txt"
git -C "$GR_AGENT/w" add config.txt; gr_commit_index "$GR_AGENT/w" "feat: config"
git -C "$GR_AGENT/w" cat-file blob "$gr_weak" >"$GR_AGENT/w/.githooks/lib/check-secrets"
gr_run "$GR" "$GR_OK" --from "$GR_AGENT/w" --base base
gr_expect "a tree forged in the agent clone's object store does not replace the base's checks" 1 '^gate-result: REJECT '
gr_lacks "and nothing in that run says ACCEPT" '^gate-result: ACCEPT'
gr_c1=$(grep -cF '*/__pycache__/*|*.pyc|*/*.egg-info/*|*/.pytest_cache/*|*/.coverage|*/.coverage.*|*/coverage.xml|*/coverage/*|*/node_modules/*|*/.venv/*) continue ;;' "$SCAFFOLD_DIR/githooks/lib/run-gates.template" || true)
gr_c2=$(grep -cF '*/__pycache__/*|*.pyc|*/*.egg-info/*|*/.pytest_cache/*|*/.coverage|*/.coverage.*|*/coverage.xml|*/coverage/*|*/node_modules/*|*/.venv/*) continue ;;' "$SCAFFOLD_DIR/githooks/lib/gate-result.template" || true)
if [ "$gr_c1" -eq 1 ] && [ "$gr_c2" -eq 1 ]; then gr_ok "gate-result and run-gates ignore the same untracked tool caches"
else echo "run-gates: $gr_c1, gate-result: $gr_c2" >"$HOOK_OUT"; gr_bad "gate-result and run-gates ignore the same untracked tool caches"; fi

# --- --setup ----------------------------------------------------------------
gr_run "$GR" "$GR_OK" good --base base --setup 'test -f a.py && test ! -e .git/hooks'
gr_expect "--setup runs in the copy before the gates" 0 '^gate-result: setup: test -f a\.py' '^gate-result: ACCEPT '
# shellcheck disable=SC2016  # expanded by the setup command and by the stub
gr_unset='[ -z "${GIT_NO_LAZY_FETCH-}${GIT_NO_REPLACE_OBJECTS-}" ]'
GR_ENV=$(mktemp -d); gr_stub "$GR_ENV" ruff 0; gr_stub "$GR_ENV" pytest 0 "$gr_unset || exit 1"
gr_run "$GR" "$GR_ENV" good --base base --setup "$gr_unset"
gr_expect "the git switches gate-result sets for itself do not reach --setup or the tests" 0 '^gate-result: ACCEPT '
gr_run "$GR" "$GR_OK" good --base base --setup 'exit 3'
gr_expect "a failing --setup rejects" 1 '^gate-result: REJECT [0-9a-f]{12} \(the setup command failed\)$'
gr_lacks "and the gates are not run after a failed setup" '^run-gates:'
gr_run "$GR" "$GR_OK" good --base base --setup 'echo "# setup edit" >> .scaffold.toml'
gr_expect "a --setup that rewrites a guard file rejects" 1 '^    \.scaffold\.toml$' '^gate-result: REJECT [0-9a-f]{12} \(the setup command rewrote guard files\)$'
gr_run "$GR" "$GR_OK" good --base base --setup 'git config filter.h.clean "git cat-file blob HEAD:.scaffold.toml" && echo ".scaffold.toml filter=h" >> .git/info/attributes && echo "# setup edit" >> .scaffold.toml'
gr_expect "nor does a clean filter that hands git the old content" 1 '^    \.scaffold\.toml$' '^gate-result: REJECT [0-9a-f]{12} \(the setup command rewrote guard files\)$'
gr_run "$GR" "$GR_OK" good --base base --setup 'echo "# setup edit" >> .scaffold.toml && git update-index --assume-unchanged .scaffold.toml'
gr_expect "and hiding the rewrite from git status does not help" 1 '^    \.scaffold\.toml$' '^gate-result: REJECT [0-9a-f]{12} \(the setup command rewrote guard files\)$'

# --- the result's code rewriting the checks while they run ------------------
GR_TAMPER=$(mktemp -d); gr_stub "$GR_TAMPER" ruff 0
# The clean-tree gate would catch a plain edit, so the test switches that gate off too.
gr_stub "$GR_TAMPER" pytest 0 'printf "\n[rules.clean-tree]\ndisabled = true\nreason = \"from a test\"\n" >> .scaffold.toml'
gr_run "$GR" "$GR_TAMPER" good --base base
gr_expect "a test that switches a gate off in the copy rejects, though run-gates passed" 1 \
  '^DISABLED +clean-tree ' '^run-gates: PASS \(' 'guard files were rewritten while the gates ran' '^gate-result: REJECT [0-9a-f]{12} \(guard files were rewritten during the run\)$'
if [ -x "$GR_B/ps" ]; then
  # shellcheck disable=SC2016  # the stub expands these when it runs
  gr_stub "$GR_TAMPER" pytest 0 'g=$(ps -o args= -p "$PPID" | grep -oE "[^ ]+/guard/\.githooks/lib" | head -n 1); [ -n "$g" ] && echo "# from a test" >> "$g/check-size"'
  gr_run "$GR" "$GR_TAMPER" good --base base
  gr_expect "a test that reaches out and rewrites the base's extracted checks rejects" 1 \
    "the checks extracted from base were rewritten" '^gate-result: REJECT [0-9a-f]{12} \(guard files were rewritten during the run\)$'
else
  echo "  - SKIP: no ps on this machine to find the extracted checks with"; SKIP=$((SKIP + 1))
fi

gr_run "$GR" "$GR_OK" good --base base --keep
gr_kept=$(sed -n 's/^gate-result: copy kept at //p' "$HOOK_OUT")
if [ -n "$gr_kept" ] && [ -f "$gr_kept/a.py" ] && [ ! -e "$gr_kept/.git/hooks" ] && tail -n 1 "$HOOK_OUT" | grep -q '^gate-result: ACCEPT '; then
  gr_ok "--keep leaves the copy for inspection, with no hooks in it, and the verdict is still the last line"; rm -rf "${gr_kept%/copy}"
else gr_bad "--keep leaves the copy for inspection, with no hooks in it, and the verdict is still the last line"; fi

# --- the operator's own global hooks stay out of it --------------------------
GR_GLOBAL=$(mktemp -d); mkdir -p "$GR_GLOBAL/hooks"
for gr_h in reference-transaction post-index-change post-checkout; do
  printf '#!/bin/sh\ntouch "%s/fired"\n' "$GR_GLOBAL" >"$GR_GLOBAL/hooks/$gr_h"; chmod +x "$GR_GLOBAL/hooks/$gr_h"
done
printf '[core]\n\thooksPath = %s/hooks\n' "$GR_GLOBAL" >"$GR_GLOBAL/gitconfig"
git -C "$GR" checkout --quiet good
GIT_CONFIG_GLOBAL="$GR_GLOBAL/gitconfig" gr_run "$GR" "$GR_OK" good --base base
if [ "$GR_RC" -eq 0 ] && [ ! -e "$GR_GLOBAL/fired" ]; then gr_ok "a global core.hooksPath fires no hook in the copy"
else ls "$GR_GLOBAL" >>"$HOOK_OUT"; gr_bad "a global core.hooksPath fires no hook in the copy (exit $GR_RC)"; fi

# --- gates that read the change through git see its content -----------------
gr_branch nodiff
echo "content" >"$GR/c.txt"; echo '*.txt -diff' >"$GR/.gitattributes"
gr_commit "$GR" "feat: add c"
gr_run "$GR" "$GR_OK" nodiff --base base --keep
gr_kept=$(sed -n 's/^gate-result: copy kept at //p' "$HOOK_OUT")
if [ "$GR_RC" -eq 0 ] && git -C "$gr_kept" diff "$(git -C "$GR" rev-parse base)" HEAD -- c.txt | grep -q '^+content$'; then gr_ok "a -diff attribute in the result does not hide the change from git diff in the copy"
else git -C "$gr_kept" diff "$(git -C "$GR" rev-parse base)" HEAD -- c.txt >>"$HOOK_OUT" 2>&1; gr_bad "a -diff attribute in the result does not hide the change from git diff in the copy"; fi
rm -rf "${gr_kept%/copy}"

# --- the installed file is tracked by the doctor ----------------------------
git -C "$GR" checkout --quiet base
rm -f "$GR/.githooks/lib/gate-result"
( cd "$GR" && "$SCAFFOLD_DIR/scaffold-doctor.sh" ) >"$HOOK_OUT" 2>&1 || true
if grep -q 'lib/gate-result was installed (recorded in .githooks/.scaffold-manifest) and is now missing' "$HOOK_OUT"; then gr_ok "the doctor reports a recorded gate-result that has gone missing"
else gr_bad "the doctor reports a recorded gate-result that has gone missing"; fi
git -C "$GR" checkout --quiet -- .githooks/lib/gate-result

fi
