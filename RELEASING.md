# Releasing

The **git tag is the single source of truth** for the version. Everything else
(the `package.json` version, the README clone pin, the Homebrew formula) is a
derived copy that must be updated to match in the same release. This checklist
keeps them from drifting.

The version lives in these places — all must agree on `vX.Y.Z`:

| Place      | File                                                       | What to change                             |
| ---------- | ---------------------------------------------------------- | ------------------------------------------ |
| git tag    | —                                                          | annotated tag `vX.Y.Z`                     |
| changelog  | `CHANGELOG.md`                                             | promote `[Unreleased]` → `[vX.Y.Z] - DATE` |
| README pin | `README.md`                                                | the `git clone --branch vX.Y.Z` line       |
| metadata   | `package.json`                                             | `"version": "X.Y.Z"`                       |
| Homebrew   | `packaging/homebrew/ai-coding-rules-scaffold.rb` + the tap | `url` (tag) + `sha256`                     |

## 1. Prepare (PR to `main`)

Version bumps travel only in this release PR: a feature PR that bumps `package.json` strands `main`
on an unreleased number, and installs tracking the branch pick it up.

1. Make sure `main` is green on both runners and `CHANGELOG.md`'s `[Unreleased]`
   section lists everything since the last tag. (If entries were missed, back-fill
   them — the changelog is the release notes.)
2. Pick `X.Y.Z` per SemVer: bug-fix-only → patch; new features / behavior changes
   → minor; breaking consumer-facing changes → major.
3. In one PR:
   - Promote `[Unreleased]` → `## [vX.Y.Z] - YYYY-MM-DD` in `CHANGELOG.md`.
   - Bump the `git clone --branch` pin in `README.md`.
   - Bump `"version"` in `package.json`.
   - Run a self-lint dry run before pushing (a fat changelog can trip the secret
     scanner on its own prose):
     ```sh
     mkdir -p .githooks/lib .forbidden-patterns
     for t in githooks/lib/*.template; do cp "$t" ".githooks/lib/$(basename "$t" .template)"; done
     for t in forbidden-patterns/*.txt.template; do cp "$t" ".forbidden-patterns/$(basename "$t" .template)"; done
     chmod +x .githooks/lib/*
     git -c core.quotepath=off ls-files -z | .githooks/lib/check-secrets --ci
     ```
   - Commit these changes with message `chore(release): vX.Y.Z` (the commit-msg
     hook requires conventional commit types; bare "release:" type is rejected).
   - Open the PR, wait for CI green on **both** runners, merge (`--merge`, never
     `--auto`). `--merge` is safe because main requires the six CI contexts, strict and admin-enforced (issue #172); the merge button, not the operator's read of the check list, is the gate.

## 2. Push the tag for the GitHub release

Use the reviewed merge commit that contains the GitHub-only release workflow. Never tag an older commit that still publishes to npm.

```sh
git fetch origin main
git tag -a vX.Y.Z -m "vX.Y.Z" <reviewed-merge-sha>
git push origin refs/tags/vX.Y.Z
```

Monitor release.yml in Actions. It requires the full suite, matching project version and changelog section. Confirm the tag and notes with `gh release view vX.Y.Z`. The private package.json records the project version. There is no npm release step.

## 3. Update the Homebrew tap — automated

The tap (`Sting25/homebrew-tap`) **bumps its own formula**. A `bump-formula`
workflow there points `Formula/ai-coding-rules-scaffold.rb` at the latest upstream
release (recomputing the `sha256`), using the tap's own `GITHUB_TOKEN` — no secret.

- **Instant:** after cutting the release, open the tap's **Actions → bump-formula
  → Run workflow**. It bumps within ~10s (or no-ops if already current).
- **Hands-off:** a 6-hour schedule catches it otherwise.

It's fail-safe: it validates the formula's Ruby syntax and that the new `url` +
`sha256` landed before committing, and leaves the formula untouched otherwise.

Also update the **canonical copy** in this repo (`packaging/homebrew/ai-coding-rules-scaffold.rb`)
in the next convenient PR so it doesn't drift from the tap — it's the versioned source of truth.

### Manual fallback (if the workflow is unavailable)

```sh
SHA=$(curl -fsSL https://github.com/Sting25/ai-coding-rules-scaffold/archive/refs/tags/vX.Y.Z.tar.gz | shasum -a 256 | awk '{print $1}')
echo "$SHA"
```

Edit `packaging/homebrew/ai-coding-rules-scaffold.rb` (canonical source) — set the
`url` tag to `vX.Y.Z` and `sha256` to `$SHA` — then copy the file into the tap
(`Sting25/homebrew-tap` → `Formula/ai-coding-rules-scaffold.rb`) and push.

Validate before pushing the tap (with Homebrew installed):

```sh
brew style  packaging/homebrew/ai-coding-rules-scaffold.rb   # via a local tap; see below
brew install sting25/tap/ai-coding-rules-scaffold            # after the tap push
brew test    sting25/tap/ai-coding-rules-scaffold            # runs the install-into-a-repo assertions
brew uninstall ai-coding-rules-scaffold                      # clean up
```

> `brew style`/`audit` only apply the formula cops inside a tap. To lint locally:
> `brew tap-new you/localtest --no-git`, copy the `.rb` into its `Formula/`, then
> `brew style you/localtest/ai-coding-rules-scaffold`. Untap when done.
