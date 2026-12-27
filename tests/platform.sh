#!/usr/bin/env bash
# Run from Git Bash on Windows or Bash on macOS/Linux. Only modify a new repo.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'cd "$root" && rm -rf "$tmp"' EXIT
mkdir "$tmp/project with spaces"
cd "$tmp/project with spaces"
git init -q -b work
git config user.name "Platform test"
git config user.email "platform@example.invalid"
git config commit.gpgsign false
git config core.autocrlf false
bash "$root/install.sh" --shell --no-install
test "$(git config --local core.hooksPath)" = .githooks
test -f .githooks/pre-commit
printf 'safe\r\n' >"release notes.txt"
git add "release notes.txt"
git commit -qm "test: accept clean CRLF file"

reject() {
  local before
  before=$(git rev-parse HEAD)
  if git commit -qm "test: check platform refusal" >"$tmp/output" 2>&1; then
    echo "Expected the hook to refuse $1" >&2
    exit 1
  fi
  grep -Fq "$1" "$tmp/output" || { cat "$tmp/output" >&2; exit 1; }
  test "$(git rev-parse HEAD)" = "$before"
  echo "Blocked as expected ($1)"
}

git switch -q -c main
printf 'edited\r\n' >"release notes.txt"
git add "release notes.txt"
reject "refusing to commit on the default branch"
git switch -q work
printf 'prefix\000AKIA''IOSFODNN7EXAMPLE\r\n' >"release notes.txt"
git add "release notes.txt"
printf 'clean working copy\n' >"release notes.txt"
reject "AWS access key"
if ! grep -Fxq 'clean working copy' "release notes.txt"; then
  echo "The hook failed to restore the unstaged correction" >&2
  cat "$tmp/output" >&2
  git status --short
  git stash list
  exit 1
fi
git add "release notes.txt"
git show ':release notes.txt' | grep -Fxq 'clean working copy'
printf 'sample\n' >.env
git add -f .env
reject "environment file"
git restore --staged .env
awk 'BEGIN {for (i=0;i<501;i++) print "# line"}' >example.sh
git add example.sh
reject "extract a module"
git restore --staged example.sh
git commit -qm "test: accept corrected file"
echo "Platform hook checks passed"
