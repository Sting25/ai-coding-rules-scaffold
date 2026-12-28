# ai-coding-rules-scaffold

[![Latest release](https://img.shields.io/github/v/release/Sting25/ai-coding-rules-scaffold)](https://github.com/Sting25/ai-coding-rules-scaffold/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

**Two-layer enforcement (pre-commit hook + CI mirror) for small teams using AI agents** — catches debug leaks (`print`, `console.log`, `breakpoint`, `pdb`), unbounded file growth, nested-if hell, silenced exceptions, hardcoded secrets/tokens, and stray `.env` or private-key files before they merge. The same `lib/check-*` scripts run in both layers, so the hook and CI can't drift apart and `--no-verify` doesn't become the escape hatch.

Built for Claude Code; the commit-time and CI guardrails work with or without an AI agent. Python/FastAPI + TypeScript/React are first-class, with deny-pattern coverage for Vue, Svelte, PHP, Go, Rust, Java, Kotlin, Ruby, and shell. See [Supported stacks](./TECHNICAL.md#supported-stacks) in TECHNICAL.md.

## What it does

Drop-in guardrails that **block bad code from being committed or merged**. One `./install.sh` wires up a local pre-commit hook _and_ a matching CI check — both running the same scripts, so nothing slips through and `--no-verify` can't quietly become the team habit.

**What it stops, out of the box:**

- **Debug leftovers** — `print()`, `console.log`, `debugger`, `breakpoint()`, `pdb`/`ipdb`, `dbg!`, `var_dump`, and the per-language equivalents.
- **Secrets & key files** — AWS / GCP / GitHub / GitLab / OpenAI / Anthropic / Stripe / Slack / Docker tokens, private keys, URL-embedded credentials, and stray `.env` / `*.pem` / SSH-key files.
- **Runaway file growth**, a hard **500-line cap** that forces a file to be split before it outgrows an agent's context window (the one rule never to raise), plus a **500 KB cap** on any single committed file that blocks large binaries (videos, model checkpoints, database dumps, zipped exports).
- **Insecure shortcuts** — `curl | bash`, `rm -rf /`, `chmod 777`, disabled TLS verification (`verify=False`, `curl -k`, `rejectUnauthorized: false`), raw `innerHTML`/XSS sinks, and `git --no-verify` hook bypasses.
- **Commits straight to the default branch, and files the tests leave behind.** The hook refuses a commit on `main` or `master` (one deliberate commit: `SCAFFOLD_ALLOW_DEFAULT_BRANCH=1`), and the test workflows fail when a run leaves untracked or modified files. A local hook can be skipped, so the real guard is GitHub's server-side rule: turn on "Do not allow bypassing the above settings" (see [COMPONENTS.md](./COMPONENTS.md), entry 20).
- **Repo-hygiene rot** — leftover merge-conflict markers, case-only filename collisions, and hidden-Unicode (Trojan-Source) tricks.
- **Lint & type regressions** — `ruff` for Python; type-aware `eslint` + `tsc` + `prettier` for TS/JS; deny-lists for Vue, Svelte, PHP, Go, Rust, Java, Kotlin, Ruby, and shell.

**How it works:**

- **One command to install** — `./install.sh` drops in the hook, the CI workflow, the rule docs, and per-stack configs, auto-detecting Python vs TS/JS.
- **Two layers, one implementation** — the hook and the CI job call the exact same `lib/check-*` scripts, so they can never drift apart.
- **Claude Code first.** Rules live in `AGENTS.md`, with a thin `CLAUDE.md` pointer that pulls them into every Claude Code session.
- **Tunable, not all-or-nothing** — per-path size caps and per-rule disable/warn via `.scaffold.toml`, plus inline `# scaffold-allow` for the rare legitimate exception.
- **Cleanly removable** — `uninstall.sh` reverses everything and never touches the content of your own `CLAUDE.md` / `AGENTS.md` (see [Update & uninstall](./TECHNICAL.md#update--uninstall) in TECHNICAL.md for how to run it per install method).

Full reference detail lives in [TECHNICAL.md](./TECHNICAL.md): every rule the tooling enforces, the file-by-file inventory of what lands in your project, per-project customization (`.scaffold.toml`, per-line escape valves), and update/uninstall instructions. This README stays focused on what the scaffold does and how to get it running.

## Why this exists

This scaffold came out of working on a large federated geospatial pipeline — Python/FastAPI backend with TypeScript on the front, agents writing in both. The intended audience is small teams (2–5 devs) using Claude Code or a similar agent, often with the AI filling the senior-engineering role on a real codebase.

That setup hits four compounding failure modes that ordinary linting alone doesn't catch:

1. **AI writes inconsistent or conflicting patterns across sessions.** A teammate prompts the agent Monday and it picks one convention; on Wednesday, a different teammate prompts the agent on the same area and it picks a different one. Without machine-checkable rules, the codebase grows three flavors of the same thing — different error-handling shapes, different import styles, different naming. Tools that fail the build on rule violations are the only thing that survives across sessions.

2. **Files grow unboundedly.** Agents add to existing files rather than extract new modules — every request becomes a new function in the same file. Past a certain size the agent can no longer fit the file in context, and the bugs that follow are subtle (the agent can't see the whole file either, so it stops noticing the duplication and inconsistency _it_ introduced). The 500-line cap is calibrated well below that threshold so extraction stays cheap.

3. **Debug statements ship silently.** `print()`, `console.log`, `breakpoint()`, `pdb.set_trace()` — agents add them while diagnosing a bug and forget to remove them on the way out. They survive code review because they look like intentional logging at first glance. Commit-time rejection is the only layer that catches them every time.

4. **Forbidden patterns recur.** Agents reach for old import paths, deprecated service names, and outdated idioms because their training data still has them. A per-stack regex deny-list (`backend.txt`, `frontend.txt`, `secrets.txt`, `shell.txt`) is the only durable fix — the agent can't be talked out of recurrent muscle memory, but the build can fail on it.

This scaffold ships the **enforcement layer** that addresses all four directly. Two layers are always-on: commit-time (the pre-commit hook) and merge-time (the CI mirror), both running the same `lib/check-*` scripts. A third opt-in layer, agent-runtime hooks that block bad patterns _before_ they're written, ships via `install.sh --claude` (Claude Code); see [Opt-in layers](./TECHNICAL.md#opt-in-layers) in TECHNICAL.md and [`RECOMMENDATIONS.md`](./RECOMMENDATIONS.md) for the design space and tradeoffs.

Import the rules files once. The pointer `CLAUDE.md` already imports `AGENTS.md`, `coding-rules.md` and `operational-rules.md`, so `AGENTS.md` must not also `@`-import them, and neither should a global `~/.claude/CLAUDE.md` when the project installs them; otherwise the rules load twice and cost context twice.

What the scaffold doesn't try to solve: parallel-session collisions, context-window discipline across long projects, and spec-first workflows. Those belong to git workflow (`git worktree` per session), nested `CLAUDE.md` files, and project-specific spec docs respectively. Recommended patterns for each are documented in `AGENTS.md` and `RECOMMENDATIONS.md`.

## Install

Already using the scaffold? [Upgrade an existing project](#upgrade-an-existing-project) to keep your local rules.

> **AI agents, and anyone adopting this on an existing codebase:** you do not need the installer. [COMPONENTS.md](COMPONENTS.md) lists every component with what it blocks, its blast radius (staged files only, or project-wide), the exact copy commands, a verify command that proves the guard is armed, and how to remove it. Start with `npx ai-coding-rules-scaffold assess`, which measures what each component would flag in this repo and writes nothing. Then pick what you want, run the adopt block, run the verify block, then `scaffold-doctor.sh`. The project-wide entries (tsconfig, ruff, eslint) carry a measurement command to run first with nothing copied; that is how you avoid thousands of findings on day one. The installer below performs the same copies for you in one go. If it errors or is blocked, stop and show your user the error instead of working around it.

**Recommended: clone it, then take what you want.** No package manager, no
installer. Clone a pinned tag, read [COMPONENTS.md](COMPONENTS.md), and copy
the components you want with the commands in each entry; every entry has a
verify step, and `scaffold-assess.sh` measures what each would flag first.

```sh
git clone --branch v0.21.0 https://github.com/Sting25/ai-coding-rules-scaffold ~/src/ai-coding-rules-scaffold
export SCAFFOLD=~/src/ai-coding-rules-scaffold
bash "$SCAFFOLD/scaffold-assess.sh"        # from your project root: what would each component flag?
```

The rest of this section is the installer, which does the same copies in one
go. It is a convenience and the paths below are alternatives to each other.

**`npx`, no clone.** From your project root:

```sh
npx ai-coding-rules-scaffold                  # auto-detects Python / JS
npx ai-coding-rules-scaffold --both           # or pick the stack explicitly
npx ai-coding-rules-scaffold --both --claude  # + Claude Code agent guardrails
```

This fetches the published package and runs the same installer documented below —
every flag in the list further down works after `npx ai-coding-rules-scaffold …`.
To upgrade, run `npx ai-coding-rules-scaffold@latest` (the `@latest` tag forces
npm to re-resolve the current release, bypassing any cached version — bare-spec
`npx` on npm 7–8 can silently reuse a stale cached copy and skip the upgrade).
Needs Node ≥ 14 and `bash` (preinstalled on macOS/Linux; use Git Bash or WSL on
Windows). The package has zero dependencies — it's just the installer + templates.

**Or Homebrew** (macOS/Linux, no Node):

```sh
brew install sting25/tap/ai-coding-rules-scaffold
# then, from your project root:
ai-coding-rules-scaffold            # auto-detects Python / JS
```

**Or clone + run** (language-agnostic, no Node required). Clone the scaffold
somewhere stable:

```sh
# Recommended: pin to a tagged release for reproducibility
git clone --branch v0.21.0 https://github.com/Sting25/ai-coding-rules-scaffold ~/src/ai-coding-rules-scaffold
# Or track main if you want the latest changes
git clone https://github.com/Sting25/ai-coding-rules-scaffold ~/src/ai-coding-rules-scaffold
```

See [Releases](https://github.com/Sting25/ai-coding-rules-scaffold/releases) for available tags.

From your project root:

```sh
~/src/ai-coding-rules-scaffold/install.sh
```

The script auto-detects Python (`pyproject.toml` / `requirements.txt` / `setup.py`) or frontend (`package.json`) and installs the matching pieces. If neither is present, it falls back to **shell mode** when the repo contains any `*.sh`/`*.bash` file (tracked or not yet committed); with no manifest and no shell scripts it exits and asks for the stack explicitly. A manifest always wins over the shell fallback, so a `package.json` project that also ships build scripts is still a frontend install.

Tests run in CI by default: a plain install also drops `.github/workflows/tests.yml`, so pytest/vitest execute on every PR/push with no coverage threshold. `--coverage-gate` swaps that for the stricter patch-coverage gate; `--no-test-workflow` opts out entirely (loudly, with a recorded skip in the install summary) for a repo that genuinely cannot run tests in CI.

```sh
./install.sh --python       # Python only
./install.sh --frontend     # TS/JS only
./install.sh --both         # both stacks
./install.sh --shell        # shell-only project (no Python/TS manifest) — hooks + shell/secrets patterns only
./install.sh --force        # replace scaffold-owned files (hooks, scripts, workflows, pattern files), each backed up to .scaffold-bak; your configs and rules docs stay
./install.sh --force-all    # also replace user-owned files (rules docs, ruff.toml, eslint.config.js, ...), each backed up; CLAUDE.md/AGENTS.md never overwritten
./install.sh --no-verify    # skip the post-install toolchain check (no detect/offer)
./install.sh --claude       # also install opt-in Claude Code agent guardrails
./install.sh --commit-msg   # also install the Conventional-Commits commit-msg hook
./install.sh --gitleaks-hook # also install opt-in local gitleaks pre-commit pass
./install.sh --gitleaks-ci  # also install the gitleaks CI workflow (unskippable gate)
./install.sh --dependency-review # also install the dependency-review CI gate (opt-in: needs GitHub Advanced Security on a private repo, or it errors)
./install.sh --zizmor-ci    # also install the zizmor GitHub Actions audit gate (opt-in: adds a third-party pip package)
./install.sh --tree-lint    # also install the advisory whole-tree lint workflow (weekly and on push to main or master; files one tracking issue, never blocks a PR)
./install.sh --socket-ci    # also install the Socket Firewall supply-chain gate (opt-in: adds a third-party action dependency)
./install.sh --duplication-gate # also install the copy-paste gate: fails when lines a change adds repeat code elsewhere in the tree
./install.sh --test-guard   # also install the red-green test-integrity gate (a new test must fail on the PR base before it may pass), plus an advisory diff-scoped mutation layer (Vitest projects get the same two checks via Stryker; a Vitest test that passes on base by design starts its title with `characterization: <reason>`)
./install.sh --npm-cooldown # also install .npmrc's min-release-age package cooldown (opt-in: needs npm >= 11.10.0, older npm just warns and ignores it)
./install.sh --claude-skill # also install an on-demand Claude Code Skill wrapping coding-rules.md/operational-rules.md
./install.sh --all-langs    # install every language's forbidden-pattern file
./install.sh --coverage-gate # swap the default tests.yml for coverage.yml (tests + patch-coverage gate)
./install.sh --coverage-ratchet # also hold uncovered lines per directory to a committed baseline; turns --coverage-gate on
./install.sh --no-test-workflow # opt out of the default CI test-execution workflow (loud recorded skip)
./install.sh --no-install   # detect missing tools but never auto-run a package manager
./install.sh --interactive  # wizard: prompts for stack + each opt-in flag above (-i, needs a terminal)
./install.sh --help         # show usage
```

With `--coverage-ratchet`, `.githooks/lib/check-coverage-ratchet` holds the number of uncovered lines in each directory to a committed file, `.coverage-baseline`. The number may fall and may not rise, so a change that deletes a test for code it does not touch goes red (the patch-coverage gate cannot see that). A lower count is recorded with `check-coverage-ratchet --update <reports>`; a higher one needs `--update --base <commit> --allow-raise "<reason>"` (the failure message prints it filled in), which writes the reason into the baseline where the diff shows it. It also holds the number of files each directory measures, because a file that leaves the report hides its uncovered lines. It is opt-in, it counts lines a test ran (not lines a test checked), and every pull request that moves a count has to update the baseline. TECHNICAL.md lists the limits.

With `--duplication-gate`, `.githooks/lib/check-duplication` fails a change when a run of 8 or more meaningful lines it adds also stands somewhere else in the tree (blank lines, comment-only lines and lines with fewer than four letters or digits do not count). Moved code passes, and so does duplication nobody touched, including an old repeat that a change only moves or reindents. It is opt-in, runs as a `run-gates` stage and in a pull-request workflow, and is not part of the pre-commit hook. It compares text with the spacing squeezed, so a copy with renamed variables, reordered lines or a comment added to each line is not caught: it stops the plain paste, not a determined rewrite. Docs, data and config file types (`.md`, `.json`, `.toml`, `.yaml`, `.yml`, `.lock`, `.txt`, `.csv`, `.sql`), images and PDFs are not checked. Set the number with `[duplication] min-lines` and leave paths out with `[rules.duplication] exclude` in `.scaffold.toml`. A `# scaffold-allow: <reason>` comment on the line above a repeated run passes that one run and is counted in the status line: it is for a repeat you mean to keep, such as a block of imports or a licence header. The default of 8 comes from a small sample (TECHNICAL.md has the numbers): tune it for your code.

With `--test-guard`, a test that was moved to another file (with or without reformatting) is exempt from the red-green gate when its body, its class and the module-level names it uses (imports, constants, helpers, fixtures) are unchanged and the original is gone from the old location. A copy that leaves the original in place, a new parametrize case, and a test whose new file rebinds a name it uses are still checked. Names are followed through the module's own helpers and fixtures, fixtures named by string count, and a module with a star import is never exempt. The exemption is one fail-closed predicate in the CI check: if the file at the PR head cannot be read or parsed, the test stays an offender. A fixture or helper defined outside the module is not compared.

Before it copies anything else, every run (including the first) adds
`*.scaffold-bak`, `*.scaffold-bak.*`, `.githooks/.scaffold-manifest.new.*` and
`.githooks/.scaffold-manifest.tmp.*` to your `.gitignore`, creating the file
if you don't already have one, so an upgrade's backup copies never end up
tracked. That happens before the symlink checks that can make the rest of
the run refuse to write and exit non-zero, so a failed install still leaves
this `.gitignore` change behind. See [What lands in your project](./TECHNICAL.md#what-lands-in-your-project)
in TECHNICAL.md.

Language pattern files are auto-installed when their manifest is detected
(`go.mod`, `Cargo.toml`, `composer.json`, `pom.xml`/`build.gradle`, `Gemfile`,
…); `--all-langs` installs them all. See [Opt-in layers](./TECHNICAL.md#opt-in-layers)
in TECHNICAL.md for what `--claude` and `--commit-msg` add.

**The scaffold ships configs + enforcement; the tools themselves are project
deps.** At the end, `install.sh` runs a **detect → offer** pass: it checks for
each tool its configs assume (`ruff`, `pytest`+coverage / `eslint`, `tsc`,
`prettier`, `vitest`) and, for anything missing, offers to install it. The
auto-install only runs when it's **safe** — an interactive terminal, not
`--no-verify`, not inside CI (`$CI`), and not `--no-install`. In any other
non-interactive context it falls back to just printing the command, so CI
and piped/scripted runs never mutate your `package.json` or environment.
Outside CI, point `SCAFFOLD_VERIFY_TTY` at a file of canned replies (one
per prompt, in prompt order, e.g. `y`/`n` lines) to answer those prompts
without a real terminal, for a scripted install that still wants a per-tool
yes/no; `$CI` being set overrides it back to print-only. The package
manager is detected from your lockfiles (`npm`/`pnpm`/`yarn`, `pip`/`uv`).

To install the linters by hand instead:

```sh
pip install ruff pytest pytest-cov  # Python
npm i -D eslint @eslint/js @eslint/compat typescript-eslint eslint-plugin-import-x eslint-plugin-unused-imports typescript prettier vitest @vitest/coverage-v8  # TS/JS
```

### Already have commit history? Scan it once for secrets

`check-secrets` (always on) and `gitleaks.yml` (opt in, see below) only ever look at commits made **after** you install this scaffold. If this repo already has history from before today, an old leaked credential sitting in an earlier commit is invisible to every check above: a clean install does not mean "my repo is safe now" for anything that was already committed.

Run a one-time full-history scan:

```sh
gitleaks git .   # or trufflehog's history mode, e.g. `trufflehog git file://.`
```

If it finds something, **rotate or revoke that credential first**: that is the actual fix, and it's something you can do alone right now. Treat rewriting history (`git-filter-repo` or BFG Repo-Cleaner; never `git filter-branch`, deprecated by Git itself) as optional cleanup afterward, not a substitute for rotation: it force-pushes and rewrites every existing clone, which is exactly the kind of change `AGENTS.md`'s git-discipline rules ask an agent to route through a human rather than do on its own. A first scan on an old repo can also turn up false positives, so treat a hit as "go rotate that credential," not "the repo is broken."

### More secret-scanning layers: push protection and gitleaks

`check-secrets` (the always-on hook and CI check) is a narrow, offline regex gate over the specific token shapes in `.forbidden-patterns/secrets.txt`, not a full secret-scanning boundary: it's the fast net that catches the shapes already known. Two more layers exist, worth knowing about even though only one is opt-in in this scaffold:

- **GitHub push protection** is the zero-effort layer: free and already on by default for a public repo (it blocks a push containing a well-known secret pattern before it lands), no install, no flag, nothing to configure beyond confirming it's on in your repo's Settings > Code security and analysis. Private and internal repos need the paid GitHub Secret Protection add-on to get it; `--gitleaks-ci` below is the free equivalent there.
- **gitleaks** is the broad entropy-plus-~150-rule backstop `check-secrets` defers to. `./install.sh --gitleaks-hook` adds a local pre-commit pass; `./install.sh --gitleaks-ci` adds the unskippable CI gate, which is the actual authoritative boundary (the local pass fails open when the binary isn't installed; CI never does). See [Opt-in layers](./TECHNICAL.md#opt-in-layers) in TECHNICAL.md for the full detail on both.

### Pairing with Husky / lefthook

If your project already uses Husky or lefthook, `install.sh` detects the existing `core.hooksPath` and won't overwrite it. Two ways forward:

1. **Switch to `.githooks`** — point `core.hooksPath` at `.githooks` and migrate any existing hooks into it. Simplest if your existing hooks are minimal.
2. **Chain** — keep your existing tool and have it invoke the scaffold hook as a step. Husky example:
   ```sh
   # .husky/pre-commit
   .githooks/pre-commit
   ```

Either way, the `lib/check-*` scripts in `.githooks/lib/` are also runnable directly. They read a **NUL-separated** file list on stdin (`git ls-files -z | .githooks/lib/check-secrets`), not newline-separated; a plain `git ls-files |` pipe (no `-z`) silently scans nothing. So you can wire them into any orchestrator.

## Upgrade an existing project

Start with a clean working tree. Check `git status --short` and stop if it lists changes. If you edited the hook itself, move your custom checks into `.githooks/local.d/` first. The installer refreshes the hook on each upgrade.

Run these commands from the project root in Bash or Git Bash. Use the same stack and optional flags you used originally. For example, append `--both --claude` to the installer command if you previously selected both stacks and Claude integration.

```bash
git switch -c chore/scaffold-0-21
npx ai-coding-rules-scaffold@0.21.0
npx ai-coding-rules-scaffold@0.21.0 doctor
git status --short
git diff
```

For a source install, run `bash "$SCAFFOLD/install.sh"` and `bash "$SCAFFOLD/scaffold-doctor.sh"` instead of the two npm commands. Set `SCAFFOLD` to the path of your v0.21.0 checkout.

| What you customized                                           | What a normal upgrade does                                                                     |
| ------------------------------------------------------------- | ---------------------------------------------------------------------------------------------- |
| AGENTS.md and CLAUDE.md                                       | Keeps AGENTS.md and merges the Claude imports without replacing your instructions.             |
| Coding rules, operational rules, rules sheet and tool configs | Keeps existing files. New templates do not automatically shorten your local rules.             |
| Workflows and forbidden patterns                              | Refreshes unchanged managed files. Keeps local edits and reports drift.                        |
| Hooks and scanner scripts                                     | Refreshes changed code after saving a `.scaffold-bak` copy. Leaves `.githooks/local.d/` alone. |

**To adopt the shorter instructions**, compare your AGENTS.md with [AGENTS.md.template](AGENTS.md.template) and your coding rules with [coding-rules.md](coding-rules.md). Merge only the generic changes. Preserve local commands, architecture decisions, exceptions and stricter safeguards. Review the rules sheet for consistency.

Avoid `--force` and `--force-all` during a routine update. Review drift notices, new files and the diff before committing. Resolve doctor gaps and run your project tests. Commit `.githooks/.scaffold-manifest` with the reviewed changes so the next upgrade can recognize local edits. Keep backup files out of Git. See [update and uninstall details](TECHNICAL.md#update--uninstall).

## AI agent integration

The rules live in `AGENTS.md`, the cross-tool standard file ([agents.md](https://agents.md)). Claude Code reads `CLAUDE.md`, so `install.sh` drops a `CLAUDE.md` whose `@AGENTS.md`, `@coding-rules.md`, and `@operational-rules.md` imports pull all three rule files into context at session start.

### Use the rules without the rest of the scaffold

You can use `operational-rules.md` (and/or `coding-rules.md`) standalone, without the linter / hook / CI scaffolding. Drop the file(s) into your project root and reference them from `CLAUDE.md`:

```
@operational-rules.md
@coding-rules.md
```

The `@` directive auto-loads on session start.

No `install.sh`, no hooks, no CI — the docs are useful in isolation. The full scaffold layers on the enforcement (commit hooks + CI mirror) that turns the rules into machine-checkable failures.

### Scaling context across a large codebase

Root-level `AGENTS.md` is reread on every turn, so its token cost is paid for every prompt. For codebases over ~50 files, drop a nested `AGENTS.md` in each major directory (`app/api/`, `app/web/`, `lib/`) with area-specific gotchas — a nested file adds context under its directory (the stricter rule still applies), and agents read the nearest one walking up from the file being edited, keeping root-level context small and area context relevant. For Claude Code, a nested `CLAUDE.md` works the same way.

For parallel agent sessions, use `git worktree add ../proj-feat-x -b feat-x` so each session has an isolated working tree on its own branch. Two agents in the same checkout will overwrite each other. If you add a hook that confines file access to the repo root, decide membership by `git -C <dir> rev-parse --path-format=absolute --git-common-dir` matching your own (after `realpath`), which admits linked worktrees; home-directory caches and deliberate symlinks outside the repo need an explicit allowlist, because a path-prefix compare blocks all three.

### Codex, local models and other agents

The Claude Code layer (`--claude`: the runtime hooks that stop a command before it runs) exists only for Claude Code. Everything else in the scaffold is plain git and CI, and applies to whatever wrote the change.

For a model with little context, give it `rules-sheet.md` as its preamble in place of the three rule files. It is installed with them, at most 350 words and 4,000 bytes, and holds only what an agent must do while writing; everything a script checks is left to `run-gates`. Each line carries a tag naming the full rule it stands for. The scaffold's own tests fail when the sheet goes over its cap, has a line with no tag, cites a rule that is gone or retitled, or when any text in the three rule files changes or is added without the sheet being reviewed. That check forces a re-read; it cannot prove the short wording means the same as the long one. If you edit your project's rule files, edit your copy of the sheet to match: the check runs in the scaffold, not in your repository.

| Layer                                   | Enforced for a non-Claude agent?                                                                                                                               |
| --------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `.githooks/pre-commit` and `commit-msg` | Yes, when the agent commits through git in a clone where `core.hooksPath` is set. An agent can bypass them, or work in a clone where they were never wired up. |
| CI workflows                            | Yes, once the work is pushed and a pull request is open.                                                                                                       |
| `.githooks/lib/gate-result`             | Yes. You run it, not the agent.                                                                                                                                |
| Claude Code runtime hooks               | No.                                                                                                                                                            |
| `AGENTS.md` and the rule files          | Only as far as the agent reads and follows them.                                                                                                               |

If you accept agent work on the strength of the gates, run `gate-result` yourself on each finished result, from a repository the agent cannot write to. That includes its object store: give each agent its own clone, not a linked worktree of the repository you judge from.

```sh
.githooks/lib/gate-result agent/task-17                      # a branch or commit in this repository
.githooks/lib/gate-result --from /work/agent-3/repo          # the HEAD of the agent's own clone
.githooks/lib/gate-result agent/task-17 --setup 'npm ci'     # install dependencies in the copy first
```

With no trusted checkout to hand, take the command from the base branch itself. Extract it to a file first: piped straight into bash, a mistyped ref runs an empty script, which exits 0.

```sh
f=$(mktemp) && git show origin/main:.githooks/lib/gate-result >"$f" && bash "$f" agent/task-17
```

It judges what would land: the result merged into the base branch, in a clean copy, with the base branch's hooks, checks and settings, run by the base's `run-gates`. It needs no configuration per agent, and git 2.38 or newer. Exit 0 is accept, 1 is reject, 2 means it could not judge (for example the base branch has no committed install). The last line is `gate-result: ACCEPT <commit>` or `gate-result: REJECT <commit> (<reasons>)`. A result is rejected when:

- a gate failed, or did not run (a missing tool is not a pass);
- it changes a guard file. The `guard` stage names each one. Guard files are every file recorded in the base branch's `.githooks/.scaffold-manifest` (hooks, checks, `.scaffold.toml`, lint configs, workflows, the rule files), all of `.githooks/`, plus `.ruff.toml`, `.gitleaks.toml`, `.gitleaksignore`, a zizmor config (`zizmor.yml` or `.yaml`, at the root or under `.github/`), and the directories the gates take tools from: `.venv/`, `venv/`, `node_modules/` and `vendor/bin/`. A guard change is its own reviewed change to the base branch;
- it does not merge cleanly into the base, or merging it changes nothing;
- it is not committed (`--from` with a dirty tree);
- the `--setup` command failed, or a guard file was rewritten while the gates ran.

What a pass does not prove:

- **It is not a sandbox.** `--setup` and the test stages execute the agent's code as you, and so can any other stage: a linter loads plugins named in its config, and `python3 -m ruff` imports a `ruff.py` at the root when ruff is not installed. Run it in a container or on a machine you can throw away.
- **It does not prove the agent's tests are honest.** The tests are the agent's own code, running in the process whose exit code is the verdict. A test file can assert nothing, and a `conftest.py` can exit 0 before any test runs. `gate-result` catches a weakened check; it does not catch a forged test result. The opt-in test-guard checks (red-green, mutation) narrow this and do not close it. Read the tests, or have a second agent that did not write them review them.
- **Project settings outside the guard list are judged as the agent left them.** `pyproject.toml`, `package.json` and `.npmrc` decide which tools are installed and how they run, so a result can change them and pass (one `.npmrc` line can replace the shell every `npx` gate runs in). The same holds for ignore files, a lint config in a subdirectory that overrides the guarded one at the root, a `.prettierrc`, an `.editorconfig`, a test runner's own config, and any config the project had before the scaffold was installed (the manifest records only what the installer wrote, so a `ruff.toml` you already owned is not a guard file). `AGENTS.md`, `CLAUDE.md` and `.gitignore` are installed but not recorded in the manifest, so they are not guard files either. If a result touches any of these, read that part of the diff.

### Known Claude Code harness behaviors

Three behaviors of the Claude Code harness cost time when they surprise you. Each has a working pattern.

- **Subagent permission denials.** The auto-mode permission classifier can refuse a command class to a subagent that it allows the main session, typically long-running remote operations, SSH sequences and repository-settings changes. Route those commands through the main session, and have a subagent that hits a denial stop and report it verbatim (see "Sort a refusal before you act on it" in `operational-rules.md`).
- **Long CI-style waits.** No single mechanism fits a CI-length wait: a foreground `sleep` is blocked, and the polling primitive expires before a typical CI run finishes. Have the subagent finish its own work and hand the wait back to the orchestrating session, which watches CI.
- **Output-style plugins overriding reply length.** An output-style plugin's `SessionStart` hook (for example `explanatory-output-style`) can inject verbosity guidance that overrides your project's reply-length convention. When replies run long against the stated convention, check the enabled plugins and disable or override the one responsible.

## Verify it works

After install, confirm the hook rejects bad code:

```sh
echo 'print("test")' >> some_module.py
git add some_module.py
git commit -m "should be rejected"
# → hook prints: ✗ some_module.py: Use structlog (or the project's logger), not print()
```

To run every installed gate at once (the hook's scanners, the linters, the type check, the tests and each opt-in gate), use the one command the installer adds:

```sh
.githooks/lib/run-gates          # files changed against the base branch
.githooks/lib/run-gates --all    # every tracked file
```

Commit first: the verdict covers committed work. It prints one line per stage (`PASS`, `FAIL` or `DID-NOT-RUN`) and exits non-zero when any stage failed or did not run: a stage whose tool is missing is reported as `DID-NOT-RUN`, not as a pass. It is one entry point that a person, a CI job or an orchestrator judging an agent's work can all call. The shipped CI workflows still run their own steps. With `--coverage-gate`, the `patch-coverage` stage can fail but cannot yet pass outside CI.

By default a gate whose tool is not installed (ruff, eslint, prettier, TypeScript, php, phpcs, gitleaks) is skipped locally with a note, and CI runs it. On a machine with no CI behind the commit, such as an agent worker, that gate never runs. Two things close that:

```sh
.githooks/lib/tool-preflight     # each tool the installed gates need: ok, missing or too-old
```

```toml
# .scaffold.toml: a gate that could not run blocks the commit, with the install command
[gates]
missing-tool = "error"
```

The preflight exits non-zero unless every tool is `ok`. The mode is off unless you set it. A rule you disabled in `.scaffold.toml`, and a tool your project never asked for, do not block.

Want to confirm the guardrails are actually wired up, not just present? `scaffold-doctor.sh` is not installed into your project, so run `npx ai-coding-rules-scaffold doctor` from inside your project (works no matter how you installed); or, if you have a git clone of this scaffold repo, run `<path to that clone>/scaffold-doctor.sh` with your project as the working directory. See [Check whether it's armed](./TECHNICAL.md#check-whether-its-armed) in TECHNICAL.md for what it checks.

## Platform notes

- **macOS / Linux:** first-class.
- **Windows** — Open Git Bash from Git for Windows. From the scaffold checkout run `bash tests/platform.sh`. It installs shell-mode hooks in a disposable repository, checks clean and rejected commits, and verifies recovery of partially staged work. It leaves your project alone. Use WSL with Linux Git and a separate checkout in the Linux filesystem for the full Unix test harness (`bash tests/run.sh`). Keep one Git environment per checkout.

For scaffold contributors, PRs and pushes to main run every Linux case plus installed-hook checks on macOS and Windows. Both protected test results require all three platforms. The complete macOS suite runs nightly, on manual dispatch and before release. A macOS-only regression outside the focused checks may surface after merge. This schedule applies to this repository, not to generated project workflows.

## License

MIT — see [LICENSE](LICENSE).
