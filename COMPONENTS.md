# Components: adopt what you want, no installer required

This file is the catalog of everything the scaffold ships, one entry per
component, written so that a person or an AI agent can pick pieces and apply
them with plain commands. `install.sh` is a convenience that runs the same
copies for you; nothing here needs it.

Every entry has the same shape:

- **What it does** and what it blocks.
- **Blast radius.** `staged files only` means the guard looks at the files in
  the commit being made and nothing else, so it is safe on any existing
  codebase. `project-wide` means a tool runs against the whole tree, and an
  existing codebase can produce thousands of findings on day one (issue #163
  measured 12,235 from one config file). Read that line before copying.
- **Adopt:** the exact commands. Run them from your project root.
- **Verify:** one command that proves the guard is armed, not just present.
- **Remove:** how to take it back out.

Commands assume `$SCAFFOLD` points at a copy of this repository. Pick one:

```sh
# a pinned clone (no Node needed)
git clone --branch v0.20.0 https://github.com/Sting25/ai-coding-rules-scaffold ~/src/ai-coding-rules-scaffold
export SCAFFOLD=~/src/ai-coding-rules-scaffold
```

```sh
# or the published npm tarball, unpacked, no clone
cd "$(mktemp -d)" && npm pack ai-coding-rules-scaffold@0.20.0 --silent && tar xzf ai-coding-rules-scaffold-*.tgz
export SCAFFOLD="$PWD/package"
```

The catalog is tested: `tests/cases/38-components-catalog.sh` extracts the
fenced `adopt` and `verify` blocks below, runs them in a throwaway repository
(cumulatively, and each scanner alone with only the hook), and fails the suite
if any verify step does not prove its guard. If a command
here is wrong, CI is red.

Hand-copied files are yours. The installer's upgrade logic keys off a manifest
it writes; without one, a later `install.sh` run treats your copies as
hand-edited and preserves them. To upgrade a hand-copied component, re-run its
adopt block against a newer `$SCAFFOLD`.

**Before adopting anything on an existing codebase**, measure what it would
flag. `bash "$SCAFFOLD/scaffold-assess.sh"` (or `npx ai-coding-rules-scaffold
assess`, no clone) runs every scanner read-only against your tracked files and
reports findings per component, says "not applicable" for a language you have
no files in, measures the project-wide configs with the tool itself when it is
installed, and writes nothing. Its output names the entry numbers below.

---

## 1. Commit guard: the hook and its scanners

The pre-commit hook runs every scanner present in `.githooks/lib/`, and
nothing else. Each scanner below is its own component: copy the hook once
(1), then any scanner you want (1a to 1f), in any combination. A scanner you
did not copy is simply not run. `scaffold-doctor.sh` tells "not adopted"
from "removed after install" using the installer's manifest, so a hand-picked
subset is never reported as broken.

All six scanners read the files staged in the commit being made and nothing
else, so every one of them is safe on an existing codebase. They share one
contract: NUL-separated staged paths on stdin, non-zero exit blocks the
commit. `scaffold-config` is an optional sibling that reads `.scaffold.toml`
overrides (entry 13); without it every rule runs at its default. `py-tool` is
the resolver the hook uses to find `ruff` (a project venv, a linked worktree's
main `.venv`, PATH); without it the local ruff pass is skipped with a note.
`gate-status` is the line every gate ends with (`ran`, `skipped` or `empty`, with a
count); a gate that ran on input but evaluated nothing fails.
`refusal-log` records each refusal in `scaffold-blocks.log` under the git
common directory (summarise it with `scaffold-blocks.sh`); without it
refusals are simply not recorded.
`check-branch` is the one gate in `lib/` that reads no staged files: the hook
calls it first and it refuses a commit made directly on the repository's
default branch (read from `origin/HEAD`, else `main`, `master` and
`init.defaultBranch`; with no `origin/HEAD` and no `init.defaultBranch`, a
branch that is neither `main` nor `master` is allowed, fail-open by design).
Concluding a real merge is allowed (content added to a genuine merge commit is
not inspected by this gate, and a clean `git merge` never runs pre-commit). The first commit of a new repository and a detached HEAD
pass. `SCAFFOLD_ALLOW_DEFAULT_BRANCH=1` lets one deliberate commit through, and
`[rules.branch] disabled = true` in `.scaffold.toml` (entry 13) turns it off.
The hook is only a local convenience, because `git commit` with the hook-skip
flag runs no hook. The real guard is GitHub's server-side rule (entry 20),
whose "Do not allow bypassing the above settings" option applies it to admins.
`check-clean-tree` is a CI step, not a commit scanner (entry 4).
`run-gates` is the one command that runs everything this document installs:
the scanners, the linters, the type check, the tests and each opt-in gate. It
prints one line per stage (`PASS`, `FAIL`, `DID-NOT-RUN`) and exits non-zero
when any stage failed or did not run. It is one entry point that a person, a
CI job or an orchestrator judging an agent's work can all call; the shipped
workflows still run their own steps. Commit first, then run
`.githooks/lib/run-gates` (files changed against the base branch) or
`.githooks/lib/run-gates --all`.
`tool-detect` holds the tests for "is this tool installed, does this project
use it"; the hook and `run-gates` source it, so it is required. `tool-preflight`
lists each tool the installed gates need as `ok`, `missing` or `too-old`. A
missing tool is skipped locally with a note unless `.scaffold.toml` sets
`[gates] missing-tool = "error"` (entry 13), which blocks the commit instead.
`gate-result` is for whoever accepts work from agents: run from a checkout the
agent cannot write to, it judges a committed result, merged into the base
branch on a clean copy, with the base's checks and settings, and rejects a
result that changed a hook, a check or a setting the scaffold installed. It needs `.githooks/` and `.githooks/.scaffold-manifest`
committed on the base branch. A pass is not proof that the agent's own tests
are honest.

**Prerequisites:** bash, git. No other tool.

```sh adopt=hook
mkdir -p .githooks/lib
cp "$SCAFFOLD/githooks/pre-commit.template" .githooks/pre-commit
cp "$SCAFFOLD/githooks/lib/scaffold-config.template" .githooks/lib/scaffold-config
cp "$SCAFFOLD/githooks/lib/py-tool.template" .githooks/lib/py-tool
cp "$SCAFFOLD/githooks/lib/gate-status.template" .githooks/lib/gate-status
cp "$SCAFFOLD/githooks/lib/refusal-log.template" .githooks/lib/refusal-log
cp "$SCAFFOLD/githooks/lib/run-gates.template" .githooks/lib/run-gates
cp "$SCAFFOLD/githooks/lib/tool-detect.template" .githooks/lib/tool-detect
cp "$SCAFFOLD/githooks/lib/tool-preflight.template" .githooks/lib/tool-preflight
cp "$SCAFFOLD/githooks/lib/gate-result.template" .githooks/lib/gate-result
chmod +x .githooks/pre-commit .githooks/lib/scaffold-config .githooks/lib/py-tool .githooks/lib/gate-status .githooks/lib/refusal-log .githooks/lib/run-gates .githooks/lib/tool-detect .githooks/lib/tool-preflight .githooks/lib/gate-result
git config core.hooksPath .githooks
```

If `git config --get core.hooksPath` already pointed somewhere (Husky,
lefthook, a company hook set), do not overwrite it: chain `.githooks/pre-commit`
from your existing pre-commit instead. README "Pairing with Husky / lefthook"
shows both.

```sh verify=hook
set -e
[ "$(git config --get core.hooksPath)" = ".githooks" ] || { echo "NOT WIRED: core.hooksPath is not .githooks"; exit 1; }
test -x .githooks/pre-commit
printf 'ok\n' > scaffold-verify.txt && git add scaffold-verify.txt
git -c commit.gpgsign=false commit -q -m "scaffold verify: hook runs" >/dev/null
git reset -q --soft HEAD~1 && git reset -q scaffold-verify.txt && rm -f scaffold-verify.txt
echo "verified: the hook is wired and runs on commit (no scanners adopted yet, so it blocks nothing)"
```

```sh remove=hook
git config --unset core.hooksPath
rm -rf .githooks
```

### 1a. check-secrets

Blocks credential-shaped strings in staged content: 42 rules covering AWS,
GitHub, Slack, Stripe, private keys, URL-embedded passwords and more. Reads
its rules from `.forbidden-patterns/secrets.txt`, which ships with it and is
scanned itself, so a secret parked in the pattern file is caught too.

```sh adopt=scanner-secrets
mkdir -p .githooks/lib .forbidden-patterns
cp "$SCAFFOLD/githooks/lib/check-secrets.template" .githooks/lib/check-secrets
cp "$SCAFFOLD/forbidden-patterns/secrets.txt.template" .forbidden-patterns/secrets.txt
cp "$SCAFFOLD/githooks/lib/gate-status.template" .githooks/lib/gate-status
chmod +x .githooks/lib/check-secrets .githooks/lib/gate-status
```

The verify step assembles an AWS-shaped key at run time so that this
document does not itself contain one.

```sh verify=scanner-secrets
set -e
printf 'key = "AKIA%s"\n' 'IOSFODNN7EXAMPLE' > scaffold_verify.cfg && git add scaffold_verify.cfg
if git -c commit.gpgsign=false commit -q -m "scaffold verify" >/dev/null 2>&1; then
  git reset -q --soft HEAD~1; git reset -q scaffold_verify.cfg; rm -f scaffold_verify.cfg
  echo "NOT ARMED: an AWS-shaped key was committed"; exit 1
fi
git reset -q scaffold_verify.cfg; rm -f scaffold_verify.cfg
echo "verified: check-secrets refused an AWS-shaped key"
```

```sh remove=scanner-secrets
rm -f .githooks/lib/check-secrets .forbidden-patterns/secrets.txt
```

### 1b. check-filenames

Blocks files by name: `.env` and variants, `id_rsa` and other SSH private
keys, `*.pem`, `*.key`, `.p12`, `.pfx`, `.jks`, `.ppk`. `.env.example` and
`.env.template` are allowed.

```sh adopt=scanner-filenames
mkdir -p .githooks/lib
cp "$SCAFFOLD/githooks/lib/check-filenames.template" .githooks/lib/check-filenames
cp "$SCAFFOLD/githooks/lib/gate-status.template" .githooks/lib/gate-status
chmod +x .githooks/lib/check-filenames .githooks/lib/gate-status
```

```sh verify=scanner-filenames
set -e
printf 'x=1\n' > .env.scaffold-verify && mv .env.scaffold-verify .env && git add -f .env
if git -c commit.gpgsign=false commit -q -m "scaffold verify" >/dev/null 2>&1; then
  git reset -q --soft HEAD~1; git reset -q .env; rm -f .env
  echo "NOT ARMED: a .env file was committed"; exit 1
fi
git reset -q .env; rm -f .env
echo "verified: check-filenames refused .env"
```

```sh remove=scanner-filenames
rm -f .githooks/lib/check-filenames
```

### 1c. check-patterns

Blocks forbidden source patterns per language, read from
`.forbidden-patterns/<lang>.txt` (entry 2 lists them). With no pattern files
present it scans nothing; adopt at least one. The adopt block below takes
`backend.txt` (Python); swap in the languages you write.

```sh adopt=scanner-patterns
mkdir -p .githooks/lib .forbidden-patterns
cp "$SCAFFOLD/githooks/lib/check-patterns.template" .githooks/lib/check-patterns
cp "$SCAFFOLD/githooks/lib/gate-status.template" .githooks/lib/gate-status
chmod +x .githooks/lib/check-patterns .githooks/lib/gate-status
cp "$SCAFFOLD/forbidden-patterns/backend.txt.template" .forbidden-patterns/backend.txt
```

```sh verify=scanner-patterns
set -e
printf 'import os\nbreakpoint()\n' > scaffold_verify.py && git add scaffold_verify.py
if git -c commit.gpgsign=false commit -q -m "scaffold verify" >/dev/null 2>&1; then
  git reset -q --soft HEAD~1; git reset -q scaffold_verify.py; rm -f scaffold_verify.py
  echo "NOT ARMED: a breakpoint() in a .py file was committed"; exit 1
fi
git reset -q scaffold_verify.py; rm -f scaffold_verify.py
echo "verified: check-patterns refused breakpoint() in a staged .py file"
```

```sh remove=scanner-patterns
rm -f .githooks/lib/check-patterns .forbidden-patterns/backend.txt
```

### 1d. check-hygiene

Blocks invisible and direction-changing Unicode (Trojan Source), leftover
merge-conflict markers, case-only filename collisions, and raw control bytes
in source (a NUL can make git show no diff for the file).

```sh adopt=scanner-hygiene
mkdir -p .githooks/lib
cp "$SCAFFOLD/githooks/lib/check-hygiene.template" .githooks/lib/check-hygiene
cp "$SCAFFOLD/githooks/lib/gate-status.template" .githooks/lib/gate-status
chmod +x .githooks/lib/check-hygiene .githooks/lib/gate-status
```

The verify step writes a right-to-left override byte sequence at run time.

```sh verify=scanner-hygiene
set -e
printf 'total = 1 \342\200\256// reversed\n' > scaffold_verify.txt && git add scaffold_verify.txt
if git -c commit.gpgsign=false commit -q -m "scaffold verify" >/dev/null 2>&1; then
  git reset -q --soft HEAD~1; git reset -q scaffold_verify.txt; rm -f scaffold_verify.txt
  echo "NOT ARMED: a bidi override character was committed"; exit 1
fi
git reset -q scaffold_verify.txt; rm -f scaffold_verify.txt
echo "verified: check-hygiene refused a bidi override character"
```

```sh remove=scanner-hygiene
rm -f .githooks/lib/check-hygiene
```

### 1e. check-large-files

Blocks any staged file over 512,000 bytes (raise or lower it per path in
`.scaffold.toml`, entry 13). Large binaries bloat history permanently.

```sh adopt=scanner-large-files
mkdir -p .githooks/lib
cp "$SCAFFOLD/githooks/lib/check-large-files.template" .githooks/lib/check-large-files
cp "$SCAFFOLD/githooks/lib/gate-status.template" .githooks/lib/gate-status
chmod +x .githooks/lib/check-large-files .githooks/lib/gate-status
```

```sh verify=scanner-large-files
set -e
head -c 600000 /dev/zero > scaffold-verify.bin && git add scaffold-verify.bin
if git -c commit.gpgsign=false commit -q -m "scaffold verify" >/dev/null 2>&1; then
  git reset -q --soft HEAD~1; git reset -q scaffold-verify.bin; rm -f scaffold-verify.bin
  echo "NOT ARMED: a 600 KB file was committed"; exit 1
fi
git reset -q scaffold-verify.bin; rm -f scaffold-verify.bin
echo "verified: check-large-files refused a 600 KB file"
```

```sh remove=scanner-large-files
rm -f .githooks/lib/check-large-files
```

### 1f. check-size

Blocks any staged source file over 500 lines, the cap that keeps a file
inside an agent's context window (override per path in `.scaffold.toml`).

```sh adopt=scanner-size
mkdir -p .githooks/lib
cp "$SCAFFOLD/githooks/lib/check-size.template" .githooks/lib/check-size
cp "$SCAFFOLD/githooks/lib/gate-status.template" .githooks/lib/gate-status
chmod +x .githooks/lib/check-size .githooks/lib/gate-status
```

```sh verify=scanner-size
set -e
awk 'BEGIN { for (i = 0; i < 501; i++) print "x = " i }' > scaffold_verify.py && git add scaffold_verify.py
if git -c commit.gpgsign=false commit -q -m "scaffold verify" >/dev/null 2>&1; then
  git reset -q --soft HEAD~1; git reset -q scaffold_verify.py; rm -f scaffold_verify.py
  echo "NOT ARMED: a 501-line file was committed"; exit 1
fi
git reset -q scaffold_verify.py; rm -f scaffold_verify.py
echo "verified: check-size refused a 501-line file"
```

```sh remove=scanner-size
rm -f .githooks/lib/check-size
```

## 2. Language pattern files

`check-patterns` scans whatever `.forbidden-patterns/*.txt` files exist. Each
file names the extensions it applies to in a `# scaffold-extensions:` header.
Adopt the languages you write; a language you have no files in is simply
never scanned.

| File         | Extensions           | Blocks (examples)                                                                          |
| ------------ | -------------------- | ------------------------------------------------------------------------------------------ |
| backend.txt  | py                   | `print(`, `breakpoint()`, `pdb.set_trace()`, `verify=False`                                |
| frontend.txt | js jsx ts tsx svelte | `console.log`, `debugger`, raw `innerHTML` assignment                                      |
| go.txt       | go                   | `InsecureSkipVerify: true`, `fmt.Println` debug prints                                     |
| java.txt     | java                 | `Runtime.exec` on a built string, an empty `checkServerTrusted()`, debug prints            |
| kotlin.txt   | kt kts               | same surfaces as Java, Kotlin syntax                                                       |
| php.txt      | php                  | cURL TLS verification switched off, `eval`, `var_dump`, `dd()`                             |
| ruby.txt     | rb                   | `eval`, `Marshal.load` of untrusted input, `binding.pry`                                   |
| rust.txt     | rs                   | `dbg!`, `println!` debug prints (`unwrap()` and `unsafe` rules ship commented out, opt-in) |

Every security rule in these files was measured against a real third-party
corpus before shipping (CHANGELOG v0.16.0). Rules that could not be made
precise are present but commented out, with a note on when to enable them.

**Blast radius:** staged files only. A rule that fires on your existing code
fires only when you next touch that file. To see how often that would be,
run the assess script, or disable a single rule in `.scaffold.toml` (entry 13)
rather than deleting the file.

**Prerequisites:** entry 1c (check-patterns).

```sh adopt=patterns
cp "$SCAFFOLD/forbidden-patterns/backend.txt.template"  .forbidden-patterns/backend.txt
cp "$SCAFFOLD/forbidden-patterns/frontend.txt.template" .forbidden-patterns/frontend.txt
# add any of: go java kotlin php ruby rust
```

```sh verify=patterns
set -e
printf 'import os\nbreakpoint()\n' > scaffold_verify.py
git add scaffold_verify.py
if git -c commit.gpgsign=false commit -q -m "scaffold verify" >/dev/null 2>&1; then
  git reset -q --soft HEAD~1; git reset -q scaffold_verify.py; rm -f scaffold_verify.py
  echo "NOT ARMED: a breakpoint() in a .py file was committed"; exit 1
fi
git reset -q scaffold_verify.py; rm -f scaffold_verify.py
echo "verified: backend.txt refused breakpoint() in a staged .py file"
```

```sh remove=patterns
rm -f .forbidden-patterns/backend.txt .forbidden-patterns/frontend.txt
```

## 3. CI mirror of the commit guard

`lint.yml` runs every scanner present in `.githooks/lib/` server-side on
every pull request and push, the same discovery loop the hook runs, so the
hook and CI cannot drift and a hand-picked subset is mirrored as-is. Secrets and filenames are scanned whole-tree; the quality gates run on
changed files only. It also runs ruff, eslint, prettier, tsc and phpcs when
their configs are present (entries 6 to 12 decide that).

**Blast radius:** changed files for the scanners; whole tree for the secrets
and filename scans (a leaked credential anywhere fails the job, which is the
point). The linters follow their own configs' scope.

**Prerequisites:** entry 1 plus at least one scanner, GitHub Actions.

```sh adopt=ci-lint
mkdir -p .github/workflows
cp "$SCAFFOLD/.github/workflows/lint.yml.template" .github/workflows/lint.yml
cp "$SCAFFOLD/githooks/lib/ci-changed-files.template" .githooks/lib/ci-changed-files
chmod +x .githooks/lib/ci-changed-files
```

A workflow can only be proven by a run. This verify step checks the file is a
valid workflow (with actionlint if you have it) and that it calls every scanner
the hook calls, so hook and CI agree before the first push.

```sh verify=ci-lint
set -e
grep -q 'for check in .githooks/lib/check-\*' .github/workflows/lint.yml || { echo "NOT MIRRORED: lint.yml does not run the scanners present in lib/"; exit 1; }
if command -v actionlint >/dev/null 2>&1; then actionlint -shellcheck= -pyflakes= .github/workflows/lint.yml; fi
echo "verified: lint.yml runs every scanner present in .githooks/lib/, the same loop the hook runs"
```

```sh remove=ci-lint
rm -f .github/workflows/lint.yml .githooks/lib/ci-changed-files
```

## 4. Tests in CI

`tests.yml` runs pytest and/or vitest on every pull request and push, with no
coverage threshold. `coverage.yml` is the stricter alternative: it fails a PR
whose changed lines are not covered.

Both workflows end with a `check-clean-tree` step that fails when the suite
left untracked or modified files in the checkout, so a stray test artifact is a
red check instead of a file in the next `git add -A`. It ignores the output
the workflows themselves produce (`__pycache__`, coverage reports,
`package-lock.json`); add more paths under `[rules.clean-tree] exclude` in
`.scaffold.toml` (entry 13), or switch it off with `disabled = true`.

**Blast radius:** runs your whole test suite in CI. If the suite is red today,
CI is red tomorrow. That is information, not a scaffold bug, but know it before
you adopt.

**Prerequisites:** a test runner the workflow can invoke (`pytest`, `vitest`).
`coverage.yml` also needs the coverage config from entries 8 and 11.

```sh adopt=ci-tests
mkdir -p .github/workflows
cp "$SCAFFOLD/.github/workflows/tests.yml.template" .github/workflows/tests.yml
mkdir -p .githooks/lib
for f in gate-status check-clean-tree scaffold-config refusal-log; do
  cp "$SCAFFOLD/githooks/lib/$f.template" ".githooks/lib/$f"; chmod +x ".githooks/lib/$f"
done
# stricter: replace with coverage.yml instead of tests.yml
# cp "$SCAFFOLD/.github/workflows/coverage.yml.template" .github/workflows/coverage.yml
```

```sh verify=ci-tests
set -e
test -f .github/workflows/tests.yml
if command -v actionlint >/dev/null 2>&1; then actionlint -shellcheck= -pyflakes= .github/workflows/tests.yml; fi
echo "verified: tests.yml is present and valid"
```

```sh remove=ci-tests
rm -f .github/workflows/tests.yml .github/workflows/coverage.yml
```

If `install.sh` put `coverage.yml` there, also delete its line from
`.githooks/.scaffold-manifest`. `run-gates` reports a recorded workflow that
is missing as `DID-NOT-RUN` until the line is gone.

## 5. The rules documents and the agent entry point

`coding-rules.md` and `operational-rules.md` are the rules an AI agent follows
in your codebase; `AGENTS.md` is the short always-loaded summary that points at
them, and `rules-sheet.md` is the short form of all three (at most 350 words)
for a model with little context. These are documents, not code. They are the most-adopted piece of the
scaffold and need nothing else. README "Use the rules without the rest of the
scaffold" covers the Claude Code wiring.

**Blast radius:** none on your files. They change what an agent does next.

```sh adopt=rules
cp "$SCAFFOLD/coding-rules.md"      coding-rules.md
cp "$SCAFFOLD/operational-rules.md" operational-rules.md
cp "$SCAFFOLD/rules-sheet.md"       rules-sheet.md
[ -f AGENTS.md ] || cp "$SCAFFOLD/AGENTS.md.template" AGENTS.md
# Claude Code: make CLAUDE.md load them on session start
[ -f CLAUDE.md ] && grep -q '@AGENTS.md' CLAUDE.md || printf '@AGENTS.md\n@coding-rules.md\n@operational-rules.md\n' >> CLAUDE.md
```

```sh verify=rules
set -e
test -s coding-rules.md && test -s operational-rules.md && test -s rules-sheet.md && test -s AGENTS.md
grep -q '@AGENTS.md' CLAUDE.md
echo "verified: rules documents present and CLAUDE.md imports AGENTS.md"
```

```sh remove=rules
rm -f coding-rules.md operational-rules.md rules-sheet.md AGENTS.md
# then delete the three @ lines from CLAUDE.md
```

## 6. ruff config (Python lint)

`ruff.toml` is an opinionated ruleset: security (S), bugbear (B), async (ASYNC),
logging (G, LOG), blind-except (BLE), and more. The hook lints staged `.py`
files with it; `lint.yml` lints changed files.

**Blast radius: project-wide config, staged-file enforcement.** The config
governs every `.py` file, but the hook and CI only run ruff on the files in the
change, so an existing codebase is not blocked wholesale. Expect the first
touch of an old file to surface its findings. Measure first:
`ruff check --config "$SCAFFOLD/ruff.toml.template" .` prints the count with
nothing copied.

**Prerequisites:** entry 1 for the hook to use it; `ruff` on PATH or in a venv.

```sh adopt=ruff
[ -f ruff.toml ] && echo "ruff.toml exists, merge by hand: $SCAFFOLD/ruff.toml.template" || cp "$SCAFFOLD/ruff.toml.template" ruff.toml
```

```sh verify=ruff
set -e
test -f ruff.toml
if command -v ruff >/dev/null 2>&1 || python3 -m ruff --version >/dev/null 2>&1; then
  ruff check --config ruff.toml --quiet --exit-zero . >/dev/null || python3 -m ruff check --config ruff.toml --quiet --exit-zero . >/dev/null
  echo "verified: ruff loads ruff.toml"
else
  echo "verified: ruff.toml present (ruff not installed here, so it was not exercised)"
fi
```

```sh remove=ruff
rm -f ruff.toml
```

## 7. pytest config

`pytest.ini` sets `testpaths = tests` and strict markers.

**Blast radius: project-wide.** A root `pytest.ini` overrides any nested one
and, if `tests/` does not exist, pytest collects from the repo root. The
installer refuses to write it when a nested pytest config exists; do the same
check by hand.

```sh adopt=pytest
if [ -f pytest.ini ] || [ -f pyproject.toml ] && grep -q '\[tool.pytest' pyproject.toml 2>/dev/null; then
  echo "a pytest config already exists, merge by hand: $SCAFFOLD/pytest.ini.template"
else
  cp "$SCAFFOLD/pytest.ini.template" pytest.ini
  [ -d tests ] || echo "note: pytest.ini points testpaths at ./tests/, which does not exist yet"
fi
```

```sh verify=pytest
set -e
test -f pytest.ini || { echo "pytest.ini not written (a config already existed)"; exit 0; }
grep -q 'testpaths' pytest.ini
echo "verified: pytest.ini present"
```

```sh remove=pytest
rm -f pytest.ini
```

## 8. coverage config (Python)

`.coveragerc` sets branch coverage and the omit list `coverage.yml` expects.

**Blast radius:** none until `coverage.yml` (entry 4) or a local coverage run
reads it.

```sh adopt=coveragerc
[ -f .coveragerc ] || cp "$SCAFFOLD/.coveragerc.template" .coveragerc
```

```sh verify=coveragerc
set -e
test -f .coveragerc && echo "verified: .coveragerc present"
```

```sh remove=coveragerc
rm -f .coveragerc
```

## 9. eslint config (JS/TS lint)

`eslint.config.js` is a flat config with type-aware rules (`no-floating-promises`,
`no-explicit-any`, security plugin). It derives its ignore list from
`.gitignore`, which is why the doctor and the hook guard `.gitignore` against
being used to un-lint source. The hook lints staged JS/TS files.

**Blast radius: project-wide config, staged-file enforcement**, same as ruff.
Measure first: `npx eslint -c "$SCAFFOLD/eslint.config.js.template" .` with the
plugins installed.

**Prerequisites:** `eslint`, `typescript-eslint` and `eslint-plugin-security`
in `node_modules`. The config's header lists the exact packages.

```sh adopt=eslint
[ -f eslint.config.js ] && echo "eslint.config.js exists, merge by hand" || cp "$SCAFFOLD/eslint.config.js.template" eslint.config.js
```

```sh verify=eslint
set -e
test -f eslint.config.js && echo "verified: eslint.config.js present (run npx eslint . to exercise it)"
```

```sh remove=eslint
rm -f eslint.config.js
```

## 10. tsconfig (TypeScript type check)

`tsconfig.json` enables `strict`, `exactOptionalPropertyTypes` and
`noUncheckedIndexedAccess`, with no `jsx`, no DOM lib and no path aliases.

**Blast radius: PROJECT-WIDE, and the hook runs it project-wide.** When a root
`tsconfig.json` exists and a commit touches any JS/TS file, the hook runs
`tsc --noEmit` on the whole tree, because tsc ignores its config when given
file arguments. On an existing codebase that was not written for these
options, every commit prints those errors, as a WARNING: the commit is allowed
and `lint.yml` fails the pull request on them. `[rules.tsc]` with
`severity = "error"` in `.scaffold.toml` makes the hook block instead;
`disabled = true` skips the local run. Issue #163 measured 12,235 errors in a
workspaces monorepo from this one file.

Do not adopt this on an existing codebase unless the measurement below is zero
or you intend to fix everything it reports. Never adopt it at the root of a
monorepo that has per-package tsconfigs; those already do the job. Skip it in a
repo with no TypeScript files at all (none tracked or untracked-unignored,
ignoring `node_modules`, `vendor`, `dist`, `build` and the scaffold's own
`vitest.config.ts`): there is nothing to type-check, `install.sh` does not add
it there either (#191), and the block below skips on its own. Add it when the
first `.ts` lands.

Measure first, nothing copied (only when the repo has `.ts` files; this is the
same measurement `scaffold-assess.sh` runs):
`npx --no-install tsc --noEmit -p "$SCAFFOLD/tsconfig.json.template" 2>&1 | grep -c 'error TS'`

```sh adopt=tsconfig
if [ -f tsconfig.json ]; then echo "tsconfig.json exists, leave it";
elif grep -q '"workspaces"' package.json 2>/dev/null || [ -f pnpm-workspace.yaml ]; then echo "workspaces monorepo: do not add a root tsconfig.json";
elif [ -n "$(find . -maxdepth 3 \( -name .git -o -name node_modules -o -name vendor -o -name dist -o -name build \) -prune -o -type f -name tsconfig.json -print 2>/dev/null)" ]; then echo "per-directory tsconfig.json files exist: do not add a root one, it would type-check the whole tree";
elif ts=$({ git -c core.quotepath=off ls-files --cached --others --exclude-standard -- '*.ts' '*.tsx' '*.mts' '*.cts' 2>/dev/null || find . -maxdepth 6 \( -name .git -o -name node_modules -o -name vendor -o -name dist -o -name build \) -prune -o -type f \( -name '*.ts' -o -name '*.tsx' -o -name '*.mts' -o -name '*.cts' \) -print 2>/dev/null; } | sed 's#^\./##' | grep -vE '(^|/)(node_modules|vendor|dist|build)/|^vitest\.config\.(ts|mts|cts)$' || true) && [ -z "$ts" ]; then echo "no TypeScript files: do not add a root tsconfig.json (#191); add it when the first .ts lands";
else cp "$SCAFFOLD/tsconfig.json.template" tsconfig.json; fi
```

```sh verify=tsconfig
set -e
[ -f tsconfig.json ] || { echo "tsconfig.json not written (existing config, monorepo or no TypeScript files)"; exit 0; }
echo "verified: tsconfig.json present; the hook will now type-check the whole tree on JS/TS commits"
```

```sh remove=tsconfig
rm -f tsconfig.json
```

## 11. prettier, vitest, npm cooldown (frontend extras)

- `.prettierrc.json` and `.prettierignore`: the hook runs `prettier --check` on
  staged JS/TS when a config is present. Staged files only.
- `vitest.config.ts`: coverage settings `coverage.yml` reads. No effect until a
  test run.
- `.npmrc` with `min-release-age=7`: npm refuses packages published in the last
  seven days (supply-chain cooldown). **Silently changes dependency resolution**
  on every machine that has the file; needs npm 11.10 or newer, older npm
  ignores it with a warning. Adopt deliberately and commit it, so it is visible.

```sh adopt=frontend-extras
[ -f .prettierrc.json ] || cp "$SCAFFOLD/.prettierrc.json.template" .prettierrc.json
[ -f .prettierignore ]  || cp "$SCAFFOLD/.prettierignore.template"  .prettierignore
[ -f vitest.config.ts ] || cp "$SCAFFOLD/vitest.config.ts.template" vitest.config.ts
# opt-in, read its header first:
# cp "$SCAFFOLD/.npmrc.template" .npmrc
```

```sh verify=frontend-extras
set -e
test -f .prettierrc.json && test -f .prettierignore && test -f vitest.config.ts
echo "verified: prettier and vitest configs present"
```

```sh remove=frontend-extras
rm -f .prettierrc.json .prettierignore vitest.config.ts .npmrc
```

## 12. Conventional Commits check

`commit-msg` rejects a commit whose subject is not `type(scope): description`
with a known type. Merge, revert, fixup and squash subjects are exempt.

**Blast radius:** every new commit message. Existing history is untouched.

**Prerequisites:** entry 1 (uses the same `core.hooksPath`).

```sh adopt=commit-msg
cp "$SCAFFOLD/githooks/commit-msg.template" .githooks/commit-msg
chmod +x .githooks/commit-msg
```

```sh verify=commit-msg
set -e
printf 'ok\n' > scaffold-verify.txt && git add scaffold-verify.txt
if git -c commit.gpgsign=false commit -q -m "not a conventional subject" >/dev/null 2>&1; then
  git reset -q --soft HEAD~1; git reset -q scaffold-verify.txt; rm -f scaffold-verify.txt
  echo "NOT ARMED: a non-conventional subject was accepted"; exit 1
fi
git reset -q scaffold-verify.txt; rm -f scaffold-verify.txt
echo "verified: commit-msg refused a non-conventional subject"
```

```sh remove=commit-msg
rm -f .githooks/commit-msg
```

## 13. Per-project overrides

`.scaffold.toml` turns a single rule down to `warn` or off, or raises the size
caps, with a recorded reason. `scaffold-audit` lists every active override so
they do not accumulate invisibly. Prefer fixing the file; use this for a
genuine false positive.

**Blast radius:** loosens the guards you name, nothing else.

```sh adopt=overrides
[ -f .scaffold.toml ] || cp "$SCAFFOLD/.scaffold.toml.template" .scaffold.toml
cp "$SCAFFOLD/githooks/lib/scaffold-audit.template" .githooks/lib/scaffold-audit
chmod +x .githooks/lib/scaffold-audit
```

```sh verify=overrides
set -e
test -f .scaffold.toml
.githooks/lib/scaffold-audit >/dev/null
echo "verified: .scaffold.toml present and scaffold-audit runs"
```

```sh remove=overrides
rm -f .scaffold.toml .githooks/lib/scaffold-audit
```

## 14. Project-local checks

Any executable you place in `.githooks/local.d/` runs from the hook and from
`lint.yml` under the same contract as the shipped scanners: NUL-separated
staged paths on stdin, non-zero exit blocks the commit. This is the extension
point; do not edit `pre-commit` itself.

```sh adopt=local-d
mkdir -p .githooks/local.d
cp "$SCAFFOLD/githooks/local.d/README.md.template" .githooks/local.d/README.md
```

```sh verify=local-d
set -e
test -f .githooks/local.d/README.md && echo "verified: local.d extension point present"
```

```sh remove=local-d
rm -rf .githooks/local.d
```

## 15. AI agent guardrails (Claude Code)

`agent-precheck` is a PreToolUse hook: it blocks an agent that is about to write
a credential-shaped string or run a dangerous shell pattern.
`.claude/settings.json` wires the hook and also denies credential-file reads
natively through `permissions.deny`.

**Blast radius:** the agent's tool calls in this repo. No effect on commits or
files.

**Prerequisites:** `.forbidden-patterns/secrets.txt` (entry 1a) and
`shell.txt` (copy it from `$SCAFFOLD/forbidden-patterns/shell.txt.template`),
`jq` on PATH (fails open without it, and says so).

```sh adopt=agent-guard
cp "$SCAFFOLD/githooks/lib/agent-precheck.template" .githooks/lib/agent-precheck
chmod +x .githooks/lib/agent-precheck
mkdir -p .claude
[ -f .claude/settings.json ] && echo ".claude/settings.json exists, merge the hooks key from $SCAFFOLD/claude-settings.json.template" || cp "$SCAFFOLD/claude-settings.json.template" .claude/settings.json
```

```sh verify=agent-guard
set -e
test -x .githooks/lib/agent-precheck
grep -q 'agent-precheck' .claude/settings.json
echo "verified: agent-precheck present and referenced from .claude/settings.json"
```

```sh remove=agent-guard
rm -f .githooks/lib/agent-precheck
# then delete the hooks entry from .claude/settings.json
```

## 16. gitleaks (second secret scanner)

`check-gitleaks` runs the gitleaks binary on staged files as a second opinion
next to `check-secrets`; the hook runs it only when the file exists.
`gitleaks.yml` is the CI gate, which a developer cannot skip.

**Blast radius:** staged files locally; whole history in CI on the first run.

**Prerequisites:** `gitleaks` on PATH for the local pass (skips loudly if
absent); GitHub Actions for the CI gate.

```sh adopt=gitleaks
cp "$SCAFFOLD/githooks/lib/check-gitleaks.template" .githooks/lib/check-gitleaks
cp "$SCAFFOLD/githooks/lib/gate-status.template" .githooks/lib/gate-status
chmod +x .githooks/lib/check-gitleaks .githooks/lib/gate-status
mkdir -p .github/workflows
cp "$SCAFFOLD/.github/workflows/gitleaks.yml.template" .github/workflows/gitleaks.yml
```

```sh verify=gitleaks
set -e
test -x .githooks/lib/check-gitleaks && test -f .github/workflows/gitleaks.yml
echo "verified: gitleaks local pass and CI gate present"
```

```sh remove=gitleaks
rm -f .githooks/lib/check-gitleaks .github/workflows/gitleaks.yml
```

If `install.sh` put these there, also delete their lines from
`.githooks/.scaffold-manifest`: `run-gates` reports a recorded file that is
missing as `DID-NOT-RUN` until its line is gone.

## 17. Supply-chain CI gates

Each is one workflow file, each adds a third-party dependency, so each is a
separate decision.

- `dependency-review.yml`: fails a PR that adds a dependency with a known
  advisory. Needs GitHub Advanced Security on private repos, or it errors.
- `zizmor.yml`: static audit of your own GitHub Actions workflows (unpinned
  actions, credential persistence, over-broad permissions).
- `socket-security.yml`: checks a newly added package is legitimate before it
  is installed.
- `lint-tree.yml`: advisory whole-tree lint (ruff, eslint, prettier, tsc over
  every tracked file) weekly and on push to main or master, never on a PR.
  On failure it opens or updates one `Lint baseline` issue; it never blocks a
  merge. It needs no third-party dependency beyond the linters you already use.

**Blast radius:** CI only, and only on the events each workflow watches.

```sh adopt=supply-chain-ci
mkdir -p .github/workflows
cp "$SCAFFOLD/.github/workflows/dependency-review.yml.template" .github/workflows/dependency-review.yml
cp "$SCAFFOLD/.github/workflows/zizmor.yml.template"            .github/workflows/zizmor.yml
# cp "$SCAFFOLD/.github/workflows/socket-security.yml.template" .github/workflows/socket-security.yml
# cp "$SCAFFOLD/.github/workflows/lint-tree.yml.template"       .github/workflows/lint-tree.yml
```

```sh verify=supply-chain-ci
set -e
test -f .github/workflows/dependency-review.yml && test -f .github/workflows/zizmor.yml
echo "verified: dependency-review and zizmor workflows present"
```

```sh remove=supply-chain-ci
rm -f .github/workflows/dependency-review.yml .github/workflows/zizmor.yml .github/workflows/socket-security.yml .github/workflows/lint-tree.yml
```

If `install.sh` put `zizmor.yml` there, also delete its line from
`.githooks/.scaffold-manifest` (see entry 16).

## 18. Test-integrity gate (red-green and mutation)

`check-red-green` runs every new test against the PR's base commit and requires
it to fail there, so a test that could never fail cannot ship. An exemption
marker exists for characterization tests. `check-mutation-diff` mutates the
changed lines and warns about survivors; advisory, never fails the job. Each
has a Vitest/Stryker twin (`check-red-green-ts`, `check-mutation-diff-ts`);
there the exemption is a test title starting with `characterization: <reason>`,
and mutation is scoped to the changed line ranges (a new file is mutated whole).
`worktree-sweep` runs at the start of each Python gate and removes the temp
worktrees of a run that was killed (only worktrees this repository lists, named
`redgreen-*` or `mutdiff-*` directly under `$TMPDIR`, older than two hours,
never a locked one or a symlink; the age is compared in whole minutes, rounded
up, and `SCAFFOLD_WORKTREE_SWEEP_MAX_AGE=0` is safe only in a private fixture
repository); a Python gate that receives SIGTERM cleans up
and exits 143. Known limit: a killed TypeScript twin leaves its temp directories
behind (plain directories, never registered as worktrees), with no automatic
cleanup. To list every registered worktree of
a repository (branch, age, merged or not, directory missing), run
`bash "$SCAFFOLD/scaffold-worktree-report.sh"`: it only reports and always exits 0.

**Blast radius:** every PR that adds a test. Register the marker in
`pytest.ini` (the template already does). Make `test-guard` a required status
check, or an agent that can merge will route around it.

**Prerequisites:** Python and pytest, or Vitest, for the gate; CI installs
`mutmut` or Stryker.

```sh adopt=test-guard
cp "$SCAFFOLD/githooks/lib/check-red-green.template"     .githooks/lib/check-red-green
cp "$SCAFFOLD/githooks/lib/check-mutation-diff.template" .githooks/lib/check-mutation-diff
cp "$SCAFFOLD/githooks/lib/gate-status.template" .githooks/lib/gate-status
cp "$SCAFFOLD/githooks/lib/check-red-green-ts.template"     .githooks/lib/check-red-green-ts
cp "$SCAFFOLD/githooks/lib/check-mutation-diff-ts.template" .githooks/lib/check-mutation-diff-ts
cp "$SCAFFOLD/githooks/lib/worktree-sweep.template" .githooks/lib/worktree-sweep
chmod +x .githooks/lib/check-red-green .githooks/lib/check-mutation-diff .githooks/lib/gate-status
chmod +x .githooks/lib/check-red-green-ts .githooks/lib/check-mutation-diff-ts .githooks/lib/worktree-sweep
mkdir -p .github/workflows
cp "$SCAFFOLD/.github/workflows/test-guard.yml.template" .github/workflows/test-guard.yml
grep -q 'test-guard:begin' coding-rules.md 2>/dev/null || cat "$SCAFFOLD/coding-rules-test-guard.md" >> coding-rules.md
```

```sh verify=test-guard
set -e
test -x .githooks/lib/check-red-green && test -f .github/workflows/test-guard.yml
test -x .githooks/lib/check-red-green-ts && test -x .githooks/lib/check-mutation-diff-ts
test -x .githooks/lib/worktree-sweep
grep -q 'test-guard:begin' coding-rules.md
echo "verified: test-guard gate present and its rules section is in coding-rules.md"
```

```sh remove=test-guard
rm -f .githooks/lib/check-red-green .githooks/lib/check-mutation-diff .github/workflows/test-guard.yml
rm -f .githooks/lib/check-red-green-ts .githooks/lib/check-mutation-diff-ts .githooks/lib/worktree-sweep
# then delete the test-guard:begin ... test-guard:end block from coding-rules.md
```

## 19. Claude Code skill (on-demand rules loading)

A skill that loads `coding-rules.md` and `operational-rules.md` when a task
needs them, complementing the always-loaded `AGENTS.md`.

```sh adopt=claude-skill
mkdir -p .claude/skills/coding-rules
cp "$SCAFFOLD/claude-skill/coding-rules/SKILL.md.template" .claude/skills/coding-rules/SKILL.md
```

```sh verify=claude-skill
set -e
test -s .claude/skills/coding-rules/SKILL.md && echo "verified: coding-rules skill present"
```

```sh remove=claude-skill
rm -rf .claude/skills/coding-rules
```

## 20. Required status checks on the default branch

Every CI gate above only blocks a merge if the branch requires it. Measured
on this scaffold's own repository (issue #172): a protection object existed
and required zero checks, so pull requests merged on an operator's reading of
the check list rather than on the repository's say-so. `scaffold-doctor.sh`
reports this as a gap when it can measure it (needs the `gh` CLI, logged in).

The template is an importable GitHub ruleset: blocks deletion and force-push
of the default branch, requires a pull request with every review thread
resolved (zero approvals, so a solo maintainer is not locked out; raise it
for a team), and requires the `guardrails` check from `lint.yml` to pass on
an up-to-date branch. Add the other contexts you adopted (`pytest` or
`vitest` from `tests.yml`, `gitleaks`, `dependency-review`, `test-guard`) to
`required_status_checks`; a context named here that never reports blocks the
merge forever, so name only jobs that run on every pull request.

This server-side rule is the real guard behind the local `check-branch` gate
(entry 1): a hook can be skipped, a ruleset cannot. In the GitHub UI the option
that applies it to admins is "Do not allow bypassing the above settings"; for a
ruleset, keep the bypass list empty (the shipped template does).

**Blast radius:** every merge into the default branch, from the moment the
ruleset is active. Import it as `"evaluate"` first on a busy repo.

**Prerequisites:** entry 3 (the `guardrails` job), a GitHub repository.

```sh adopt=branch-protection
mkdir -p .github/rulesets
cp "$SCAFFOLD/.github/rulesets/main-protection.json.template" .github/rulesets/main-protection.json
echo "import it: Settings > Rules > Rulesets > New ruleset > Import a ruleset, or:"
echo "  gh api -X POST repos/OWNER/REPO/rulesets --input .github/rulesets/main-protection.json"
```

```sh verify=branch-protection
set -e
python3 -c 'import json,sys; d=json.load(open(".github/rulesets/main-protection.json")); assert any(r["type"]=="required_status_checks" for r in d["rules"]); assert d["bypass_actors"]==[]' \
  || jq -e '.rules[] | select(.type=="required_status_checks")' .github/rulesets/main-protection.json >/dev/null
echo "verified: ruleset file is valid, requires status checks, and has no bypass actors (import it to arm it; scaffold-doctor.sh measures the live setting)"
```

```sh remove=branch-protection
rm -f .github/rulesets/main-protection.json
# then delete the ruleset in Settings > Rules > Rulesets
```

## 21. Duplicate-code gate

`check-duplication` fails a change when a run of 8 or more meaningful lines it
adds also stands somewhere else in the tree. Moved code and duplication nobody
touched pass. It is plain shell and awk, runs as a stage of `run-gates` and in
a pull-request workflow, and is not part of the pre-commit hook. It compares
text, so a copy with renamed variables is not caught. Tune it in
`.scaffold.toml`: `[duplication] min-lines`, `[rules.duplication] exclude`.

**Prerequisites:** entry 1 (`gate-status`, `scaffold-config`, `refusal-log`);
`run-gates` for the local stage.

**Blast radius:** a pull request that pastes code goes red. Nothing changes
at commit time.

```sh adopt=duplication
cp "$SCAFFOLD/githooks/lib/check-duplication.template" .githooks/lib/check-duplication
chmod +x .githooks/lib/check-duplication
mkdir -p .github/workflows
cp "$SCAFFOLD/.github/workflows/duplication.yml.template" .github/workflows/duplication.yml
```

```sh verify=duplication
set -e
test -x .githooks/lib/check-duplication && test -f .github/workflows/duplication.yml
echo "verified: duplication gate present with its pull-request workflow"
```

```sh remove=duplication
rm -f .githooks/lib/check-duplication .github/workflows/duplication.yml
```

## 22. Coverage ratchet

`check-coverage-ratchet` holds the number of uncovered lines in each directory
to a committed file, `.coverage-baseline`. The number may fall and may not
rise. Patch coverage (entry 4, `coverage.yml`) only looks at the lines a change
touches, so a change that deletes a test for code it leaves alone stays green
there; this is the check that sees it. It reads the Cobertura reports the test
run already writes, runs as a step of `coverage.yml` and as a stage of
`run-gates`, and is not part of the pre-commit hook.

The baseline also records how many files each directory measures, because a
file that drops out of the report takes its uncovered lines with it. A raise, a
fall in files measured, or a new directory with uncovered lines needs a reason,
written into the baseline by `--update --base <commit> --allow-raise "<reason>"`
so it shows in the diff. The failure message prints the full command.

**Prerequisites:** entry 1 (`gate-status`, `scaffold-config`, `refusal-log`);
entry 4 with `coverage.yml` (it runs the tests with coverage and holds the
step); `run-gates` for the local stage.

**Blast radius:** every pull request fails until `.coverage-baseline` is
committed. After that, a pull request that changes any directory's count fails
until the baseline is updated in the same pull request.

```sh adopt=coverage-ratchet
cp "$SCAFFOLD/githooks/lib/check-coverage-ratchet.template" .githooks/lib/check-coverage-ratchet
chmod +x .githooks/lib/check-coverage-ratchet
# Then, after a test run with coverage, create the baseline and commit it:
#   .githooks/lib/check-coverage-ratchet --update coverage.xml
```

```sh verify=coverage-ratchet
set -e
test -x .githooks/lib/check-coverage-ratchet
echo "verified: coverage ratchet present"
```

```sh remove=coverage-ratchet
rm -f .githooks/lib/check-coverage-ratchet .coverage-baseline
```

---

## After adopting: check what is armed

`scaffold-doctor.sh` reports, per component, whether it is present, wired and
actually called, and names every gap. It works on hand-copied installs; it
does not need the installer's manifest. It also notes when your installed
AGENTS.md or coding-rules.md is missing a section the shipped template
carries, so an install adopted before a later release does not fall behind
without saying so.

```sh
bash "$SCAFFOLD/scaffold-doctor.sh"      # or: npx ai-coding-rules-scaffold doctor
```

Two things the doctor cannot see: whether CI ran (push and look), and whether
a project-wide config from entries 6 to 10 will flag your existing code (run
the measurement command in that entry first).
