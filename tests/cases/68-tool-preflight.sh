# shellcheck shell=bash
# cases/68-tool-preflight.sh: lib/tool-preflight (each tool the installed gates
# need is ok, missing, too old or unverified) and the opt-in local fail-closed
# mode, .scaffold.toml [gates] missing-tool = "error" (#285). Sourced into the
# driver's shell (PASS/FAIL/SKIP/HOOK_OUT/SCAFFOLD_DIR and fixture_* in scope);
# self-sufficient, so it also runs alone.
#
# Every tool is a STUB on an isolated PATH: a tool is "missing" because it is
# not on that PATH and "too old" because its stub prints an old version, so
# nothing here depends on what this machine has installed.

echo "cases/68: tool-preflight reports missing and too-old tools; fail-closed mode blocks the commit (#285)"

tp_ok() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
tp_bad() { echo "  ✗ $1"; sed 's/^/      /' "$HOOK_OUT" | tail -30; FAIL=$((FAIL + 1)); }

# The plumbing the hook and the scripts need, and nothing under test.
TP_B=$(mktemp -d)
for t in bash env git awk tr wc cat mktemp rm sed grep head tail sort uniq cut basename dirname ls mkdir cp mv date printf sh tee xargs find stat id uname readlink ln touch chmod cmp diff; do
  p=$(command -v "$t" 2>/dev/null) && ln -sf "$p" "$TP_B/$t"
done
TP_UNREACHABLE=1
for t in ruff pytest python3 py php phpcs npx node gitleaks zizmor diff-cover jq; do
  if ( hash -r; PATH="$TP_B" command -v "$t" ) >/dev/null 2>&1; then TP_UNREACHABLE=0; fi
done

# tp_tool <bin-dir> <tool> <version banner> [exit-code]: a stub that prints the
# banner for a version query and otherwise exits with the code (default 0).
tp_tool() {
  mkdir -p "$1"
  # shellcheck disable=SC2016  # the stub expands $1 when it runs, not here
  printf '#!/bin/sh\ncase "$1" in --version|version) echo "%s"; exit 0 ;; esac\nexit %s\n' "$3" "${4:-0}" >"$1/$2"
  chmod +x "$1/$2"
}
# tp_path <extra-dir or ->: the isolated PATH, with one stub directory in front.
tp_path() { if [ "$1" = - ]; then printf '%s' "$TP_B"; else printf '%s:%s' "$1" "$TP_B"; fi; }
# tp_run <dir> <extra-dir or -> <command> [args...]: run under the isolated PATH.
tp_run() {
  local dir=$1 path rc=0
  path=$(tp_path "$2")
  shift 2
  ( cd "$dir" && env -u VIRTUAL_ENV -u SCAFFOLD_GATE_LOG -u SCAFFOLD_GATE_STRICT PATH="$path" "$@" ) >"$HOOK_OUT" 2>&1 || rc=$?
  TP_RC=$rc
}
# tp_expect <description> <want-rc> <regex>...: exit code and every line match.
tp_expect() {
  local desc=$1 want=$2 s
  shift 2
  for s in "$@"; do
    grep -qE -- "$s" "$HOOK_OUT" || { tp_bad "$desc (output lacks: $s)"; return; }
  done
  if [ "$TP_RC" -eq "$want" ]; then tp_ok "$desc"; else tp_bad "$desc (want exit $want, got $TP_RC)"; fi
}
# tp_lacks <description> <regex>: the last output has no such line.
tp_lacks() {
  if grep -qE -- "$2" "$HOOK_OUT"; then tp_bad "$1 (output has: $2)"; else tp_ok "$1"; fi
}
# tp_commit <dir> <extra-dir or -> <message>: stage everything and commit with
# the fixture's own hooks, under the isolated PATH. A refused commit is undone
# so the next step starts from a clean tree.
tp_commit() {
  git -C "$1" add -A
  tp_run "$1" "$2" git commit -m "$3"
  if [ "$TP_RC" -ne 0 ]; then git -C "$1" reset --quiet --hard HEAD; git -C "$1" clean -fdq; fi
}
tp_mode() { printf '[gates]\nmissing-tool = "%s"\n%s' "$2" "${3:-}" >"$1/.scaffold.toml"; }

if [ "$TP_UNREACHABLE" -eq 0 ]; then
  echo "  - SKIP: a tool under test is reachable on the isolated PATH, so no tool can be forced to missing"
  SKIP=$((SKIP + 94))
else

TP_PF=.githooks/lib/tool-preflight
TP_NEW=$(mktemp -d); tp_tool "$TP_NEW" ruff "ruff 0.8.0"; tp_tool "$TP_NEW" pytest "pytest 9.1.1"
TP_OLD=$(mktemp -d); tp_tool "$TP_OLD" ruff "ruff 0.7.4"; tp_tool "$TP_OLD" pytest "pytest 9.1.1"

# --- the preflight on a Python project --------------------------------------
fixture_repo TP
fixture_install "$TP" --python --no-verify
printf 'def f() -> int:\n    return 1\n' >"$TP/a.py"
tp_commit "$TP" "$TP_NEW" "chore: install scaffold"

tp_run "$TP" - "$TP_PF"
tp_expect "a tool that is not on PATH is missing, with its install command, exit 1" 1 \
  '^missing +ruff +needs >= 0\.8\.0; install it with: pip install ruff' '^missing +pytest +install it with: pip install pytest' '^tool-preflight: FAIL \(0 ok, 2 '
tp_run "$TP" "$TP_OLD" "$TP_PF"
tp_expect "a tool below its minimum is too-old, exit 1" 1 '^too-old +ruff +0\.7\.4 found.*needs >= 0\.8\.0' '^ok +pytest +9\.1\.1' '^tool-preflight: FAIL \(1 ok, 1 '
tp_run "$TP" "$TP_NEW" "$TP_PF"
tp_expect "a tool exactly at its minimum is ok, and all ok exits 0" 0 '^ok +ruff +0\.8\.0 .*needs >= 0\.8\.0' '^ok +pytest ' '^tool-preflight: OK \(2 tool'
TP_TEN=$(mktemp -d); tp_tool "$TP_TEN" ruff "ruff 0.10.0"; tp_tool "$TP_TEN" pytest "pytest 9.1.1"
tp_run "$TP" "$TP_TEN" "$TP_PF"
tp_expect "versions compare as numbers: 0.10.0 is above 0.8.0" 0 '^ok +ruff +0\.10\.0 '
TP_MUTE=$(mktemp -d); tp_tool "$TP_MUTE" ruff "no number here"; tp_tool "$TP_MUTE" pytest "pytest 9.1.1"
tp_run "$TP" "$TP_MUTE" "$TP_PF"
tp_expect "a tool with a minimum whose version cannot be read is unknown-version, exit 1" 1 '^unknown-version +ruff +found.*needs >= 0\.8\.0'

# [tools.min] raises, lowers or removes a minimum; a malformed value is ignored.
printf '[tools.min]\nruff = "0.9.0"\n' >"$TP/.scaffold.toml"
tp_run "$TP" "$TP_NEW" "$TP_PF"
tp_expect "[tools.min] raises a minimum" 1 '^too-old +ruff +0\.8\.0 found.*needs >= 0\.9\.0'
printf '[tools.min]\nruff = "0.7.0"\n' >"$TP/.scaffold.toml"
tp_run "$TP" "$TP_OLD" "$TP_PF"
tp_expect "[tools.min] lowers a minimum" 0 '^ok +ruff +0\.7\.4 .*needs >= 0\.7\.0'
printf '[tools.min]\nruff = "0"\n' >"$TP/.scaffold.toml"
tp_run "$TP" "$TP_MUTE" "$TP_PF"
tp_expect "[tools.min] 0 removes a minimum" 0 '^ok +ruff +version not read'
printf '[tools.min]\nruff = "latest"\n' >"$TP/.scaffold.toml"
tp_run "$TP" "$TP_OLD" "$TP_PF"
tp_expect "a malformed [tools.min] value is named and the built-in minimum stands" 1 'ignoring \[tools\.min\] ruff = "latest"' '^too-old +ruff .*needs >= 0\.8\.0'
rm -f "$TP/.scaffold.toml"

tp_run "$TP" - "$TP_PF" --hint ruff
tp_expect "--hint prints one gate's install command" 0 '^  ruff: install it with: pip install ruff$'
tp_run "$TP" - "$TP_PF" --bogus
tp_expect "an unknown argument is a usage error, exit 2" 2 'usage: tool-preflight'
TP_NOGIT=$(mktemp -d); mkdir -p "$TP_NOGIT/.githooks/lib"; cp "$TP/.githooks/lib/tool-preflight" "$TP_NOGIT/.githooks/lib/"
tp_run "$TP_NOGIT" - "$TP_PF"
tp_expect "outside a git repository is exit 2" 2 'not inside a git repository'

# The exact pin of the mutation check: any other version is wrong-version.
printf '#!/usr/bin/env python3\n' >"$TP/.githooks/lib/check-mutation-diff"
for tp_v in 3.6.0 4.0.0; do
  TP_MM=$(mktemp -d); cp "$TP_NEW"/* "$TP_MM/"
  printf '#!/bin/sh\ncase "$*" in *mutmut*) echo %s ;; esac\nexit 0\n' "$tp_v" >"$TP_MM/python3"; chmod +x "$TP_MM/python3"
  tp_run "$TP" "$TP_MM" "$TP_PF"
  tp_expect "mutmut $tp_v against the exact pin is wrong-version, exit 1" 1 "^wrong-version +mutmut +$tp_v found, the gate accepts exactly 3\\.7\\.0"
done
printf '#!/bin/sh\ncase "$*" in *mutmut*) echo 3.7.0 ;; esac\nexit 0\n' >"$TP_MM/python3"
tp_run "$TP" "$TP_MM" "$TP_PF"
tp_expect "mutmut at the pin is ok" 0 '^ok +mutmut +3\.7\.0'
printf '[tools.min]\nmutmut = "0"\n' >"$TP/.scaffold.toml"
printf '#!/bin/sh\ncase "$*" in *mutmut*) echo 3.6.0 ;; esac\nexit 0\n' >"$TP_MM/python3"
tp_run "$TP" "$TP_MM" "$TP_PF"
tp_expect "[tools.min] cannot loosen an exact pin" 1 '^wrong-version +mutmut +3\.6\.0'
rm -f "$TP/.scaffold.toml" "$TP/.githooks/lib/check-mutation-diff"

# --- run-gates, the doctor and the audit read the same script ----------------
git -C "$TP" branch base
printf 'def g() -> int:\n    return 2\n' >"$TP/b.py"
tp_commit "$TP" "$TP_NEW" "feat: add b"
tp_run "$TP" "$TP_NEW" .githooks/lib/run-gates --base base
tp_expect "run-gates passes its tools stage when every tool is ok" 0 '^PASS +tools +every tool the installed gates need'
tp_run "$TP" "$TP_OLD" .githooks/lib/run-gates --base base
tp_expect "run-gates fails on a too-old tool even though the tool's own stage passed" 1 '^FAIL +tools ' '^too-old +ruff ' '^PASS +ruff '

tp_run "$TP" "$TP_OLD" "$SCAFFOLD_DIR/scaffold-doctor.sh"
tp_expect "the doctor reports a too-old tool as a note by default" "$TP_RC" '^  ! ruff is too-old: 0\.7\.4 found' '^  ✓ pytest 9\.1\.1' '^  ! a gate whose tool is missing is skipped locally'
tp_lacks "the doctor does not call it a gap by default" '^  ✗ (\[[^]]*\] )?ruff is too-old'
TP_DOC_RC=$TP_RC
tp_mode "$TP" error
tp_run "$TP" "$TP_OLD" "$SCAFFOLD_DIR/scaffold-doctor.sh"
tp_expect "with the mode on the doctor reports it as a gap and exits 1" 1 '^  ✗ ruff is too-old: 0\.7\.4 found' 'fail-closed mode is on'
tp_run "$TP" "$TP_NEW" "$SCAFFOLD_DIR/scaffold-doctor.sh"
tp_expect "with the mode on and every tool ok the doctor's exit is what it was without the mode" "$TP_DOC_RC" '^  ✓ ruff 0\.8\.0' 'fail-closed mode is on'
tp_lacks "and it reports no tool gap" '^  ✗ (\[[^]]*\] )?(ruff|pytest) is '
tp_run "$TP" - .githooks/lib/scaffold-audit
tp_expect "scaffold-audit lists the [gates] setting" 0 '\[gates\] local behaviour' 'missing-tool = error'
rm -f "$TP/.scaffold.toml"
mv "$TP/.githooks/lib/tool-preflight" "$TP/.githooks/lib/tool-preflight.off"
tp_run "$TP" "$TP_NEW" "$SCAFFOLD_DIR/scaffold-doctor.sh"
tp_expect "the doctor reports a deleted tool-preflight as a gap" 1 'lib/tool-preflight was installed .* and is now missing'
tp_run "$TP" "$TP_NEW" .githooks/lib/run-gates --base base
tp_expect "run-gates reports a deleted tool-preflight as DID-NOT-RUN" 1 '^DID-NOT-RUN +tool-preflight +\.githooks/lib/tool-preflight is recorded'
mv "$TP/.githooks/lib/tool-preflight.off" "$TP/.githooks/lib/tool-preflight"

# --- fail-closed mode at commit time: ruff ----------------------------------
printf 'def h() -> int:\n    return 3\n' >"$TP/c.py"
tp_commit "$TP" - "feat: add c, ruff missing, mode off"
tp_expect "mode off: a missing ruff is a skipped note and the commit is allowed" 0 'note: 1 gate\(s\) skipped: ruff \(ruff not installed'
tp_lacks "mode off: no fail-closed message" 'missing-tool'
tp_mode "$TP" warn
printf 'def i() -> int:\n    return 4\n' >"$TP/d.py"
tp_commit "$TP" - "feat: add d, mode set to something else"
tp_expect "any value other than \"error\" leaves the mode off" 0 'gate\(s\) skipped: ruff'
tp_mode "$TP" error
printf 'def j() -> int:\n    return 5\n' >"$TP/e.py"
tp_commit "$TP" - "feat: add e, ruff missing, mode on"
tp_expect "mode on: a missing ruff blocks the commit and names the install command" 1 \
  '\[gates\] missing-tool = "error": a gate that could not run blocks the commit' '^  ruff: install it with: pip install ruff$' 'Pre-commit failed'
if [ -z "$(git -C "$TP" log --oneline --grep 'add e, ruff missing' | head -n 1)" ]; then tp_ok "mode on: no commit was created"
else echo "the refused commit exists" >"$HOOK_OUT"; tp_bad "mode on: no commit was created"; fi
tp_mode "$TP" error
printf 'def j() -> int:\n    return 5\n' >"$TP/e.py"
tp_commit "$TP" "$TP_NEW" "feat: add e, ruff present, mode on"
tp_expect "mode on: with ruff installed the same commit passes" 0
tp_lacks "mode on: a passing commit prints no fail-closed message" 'missing-tool'
# Other valid spellings of the setting turn the mode on too; a near miss is
# named, never silently off.
tp_n=0
for tp_cfg in "[gates]\nmissing-tool = 'error'\n" 'gates.missing-tool = "error"\n' "[gates]\n'missing-tool' = \"error\"\n" \
              '\357\273\277[gates]\nmissing-tool = "error"\n' '[gates]\r\nmissing-tool = "ERROR"  # why\r\n' \
              '["gates"]\nmissing-tool = "error"\n' 'gates . "missing-tool" = "error"\n'; do
  tp_n=$((tp_n + 1))
  # shellcheck disable=SC2059  # the config text carries its own escapes
  printf "$tp_cfg" >"$TP/.scaffold.toml"; printf 'def k() -> int:\n    return %s\n' "$tp_n" >"$TP/k$tp_n.py"
  tp_commit "$TP" - "feat: add k$tp_n, ruff missing, spelling $tp_n"
  tp_expect "mode on, spelling $tp_n (single quotes, dotted key, quoted key, byte-order mark, CRLF and upper case, quoted table, spaced dotted key)" 1 '^  ruff: install it with: pip install ruff$'
  tp_lacks "spelling $tp_n is read as written, not rescued as an unrecognised value" 'is not "error" or "skip"'
done
printf '[Gates]\nmissing-tool = "error"\n' >"$TP/.scaffold.toml"
printf 'def l() -> int:\n    return 1\n' >"$TP/l.py"
tp_commit "$TP" - "feat: add l, ruff missing, wrong table name"
tp_expect "a setting under the wrong table is named on every commit" 0 'mentions missing-tool, but not as'
git -C "$TP" reset --quiet --hard HEAD~1
tp_mode "$TP" true
printf 'def l() -> int:\n    return 1\n' >"$TP/l.py"
tp_commit "$TP" - "feat: add l, ruff missing, unrecognised value"
tp_expect "an unrecognised value is named and counts as \"error\"" 1 'missing-tool = "true" is not "error" or "skip"; treating it as "error"' '^  ruff: install it with'
printf '[gates]\nmissing_tool = "error"\n' >"$TP/.scaffold.toml"
printf 'def l() -> int:\n    return 1\n' >"$TP/l.py"
tp_commit "$TP" - "feat: add l, ruff missing, misspelt key"
tp_expect "a misspelt key in [gates] is named on every commit" 0 '\[gates\] has an unknown key \(missing_tool\)'
tp_mode "$TP" ""
printf 'def n() -> int:\n    return 1\n' >"$TP/n1.py"
tp_commit "$TP" - "feat: add n1, ruff missing, empty value"
tp_expect "an empty value is named and counts as \"error\"" 1 'missing-tool = "" is not "error" or "skip"' '^  ruff: install it with'
printf 'gates = { missing-tool = "error" }\n' >"$TP/.scaffold.toml"
printf 'def n() -> int:\n    return 3\n' >"$TP/n3.py"
tp_commit "$TP" - "feat: add n3, ruff missing, inline table"
tp_expect "an inline table (not parsed) is named on every commit, not silently off" 0 'mentions missing-tool, but not as'
git -C "$TP" reset --quiet --hard HEAD~1
# The word inside another setting's text is not the setting.
printf '[rules.no-eval]\nreason = "the missing-tool page needs eval"\nexclude = ["docs/missing-tool.md"]\n[rules.size]\nexclude = [\n  "docs/missing-tool.md",\n]\n' >"$TP/.scaffold.toml"
printf 'def n() -> int:\n    return 2\n' >"$TP/n2.py"
tp_commit "$TP" - "feat: add n2, ruff missing, the word in a reason string"
tp_expect "the word in a reason string or a path leaves the mode off" 0 'gate\(s\) skipped: ruff'
tp_lacks "and prints no message about the setting" 'mentions missing-tool'
git -C "$TP" reset --quiet --hard HEAD~1
# The setting is present and its reader cannot run: refuse, do not fall back to off.
tp_mode "$TP" error
chmod -x "$TP/.githooks/lib/scaffold-config"
printf 'def m() -> int:\n    return 1\n' >"$TP/m.py"
tp_commit "$TP" - "feat: add m, scaffold-config not executable"
tp_expect "mode set but lib/scaffold-config cannot run: the commit is refused" 1 'mentions missing-tool but \.githooks/lib/scaffold-config could not read it'
chmod +x "$TP/.githooks/lib/scaffold-config"; git -C "$TP" reset --quiet --hard HEAD
tp_mode "$TP" error
printf '#!/bin/sh\nexit 1\n' >"$TP/.githooks/lib/scaffold-config"
tp_run "$TP" "$TP_NEW" "$SCAFFOLD_DIR/scaffold-doctor.sh"
tp_expect "the doctor reports a reader that cannot read the setting as a gap" 1 'mentions missing-tool but lib/scaffold-config cannot read it'
printf 'def m() -> int:\n    return 1\n' >"$TP/m.py"
tp_commit "$TP" - "feat: add m, scaffold-config crashes"
tp_expect "mode set and lib/scaffold-config crashes: the commit is refused" 1 'mentions missing-tool but \.githooks/lib/scaffold-config could not read it'
tp_mode "$TP" error
printf '#!/bin/sh\necho skip\nexit 1\n' >"$TP/.githooks/lib/scaffold-config"
printf 'def m() -> int:\n    return 1\n' >"$TP/m.py"
tp_commit "$TP" - "feat: add m, scaffold-config answers then fails"
tp_expect "a reader that answers and then exits non-zero is not believed" 1 'mentions missing-tool but \.githooks/lib/scaffold-config could not read it'
# A broken reader refuses only when the file really sets the key: the word in a path is not that.
printf '[rules.size]\nexclude = [\n  "docs/missing-tool.md",\n]\n' >"$TP/.scaffold.toml"
printf '#!/bin/sh\nexit 1\n' >"$TP/.githooks/lib/scaffold-config"
tp_run "$TP" "$TP_NEW" "$SCAFFOLD_DIR/scaffold-doctor.sh"
tp_lacks "broken reader, the word only in a path: the doctor reports no missing-tool gap" 'mentions missing-tool'
printf 'def m() -> int:\n    return 1\n' >"$TP/m.py"
tp_commit "$TP" "$TP_NEW" "feat: add m, broken reader, the word only in a path"
tp_expect "broken reader, the word only in a path: the commit is not refused" 0
git -C "$TP" reset --quiet --hard HEAD~1
# The hook, the reader and the doctor each carry the pattern for "the file sets the key": one literal, three places.
tp_pat() { grep -o '"\^\[\[:space:\]\]\*(\[^#=:\]\*missing[^ ]*' "$SCAFFOLD_DIR/$1" | head -n 1; }
tp_p1=$(tp_pat githooks/pre-commit.template); tp_p2=$(tp_pat githooks/lib/scaffold-config.template); tp_p3=$(tp_pat scaffold-doctor-checks.sh)
if [ -n "$tp_p1" ] && [ "$tp_p1" = "$tp_p2" ] && [ "$tp_p1" = "$tp_p3" ]; then tp_ok "the hook, the reader and the doctor carry the same missing-tool pattern"
else printf 'hook:   %s\nreader: %s\ndoctor: %s\n' "$tp_p1" "$tp_p2" "$tp_p3" >"$HOOK_OUT"; tp_bad "the hook, the reader and the doctor carry the same missing-tool pattern"; fi
git -C "$TP" reset --quiet --hard HEAD; rm -f "$TP/.scaffold.toml"

# "Declared" means asked for or installed, never merely mentioned (real
# lockfiles name eslint as an optional peer and phpcs in a dependency's own
# require-dev). tp_decl_is <function> <yes|no> <file> <content>...
tp_decl_is() {
  local fn=$1 want=$2 d got bad=""
  shift 2
  while [ $# -ge 2 ]; do
    d=$(mktemp -d); printf '%s\n' "$2" >"$d/$1"
    # shellcheck source=githooks/lib/tool-detect.template
    if ( cd "$d" && . "$SCAFFOLD_DIR/githooks/lib/tool-detect.template" && "$fn" ); then got=yes; else got=no; fi
    [ "$got" = "$want" ] || bad="$bad [$1: $2]"
    rm -rf "$d"; shift 2
  done
  if [ -z "$bad" ]; then tp_ok "$fn is $want for each shape that should be $want"
  else echo "$fn should be $want for:$bad" >"$HOOK_OUT"; tp_bad "$fn is $want for each shape that should be $want"; fi
}
tp_decl_is eslint_declared yes \
  package.json '{ "devDependencies": { "eslint": "^9.35.0" } }' package.json '{ "eslintConfig": { "root": true } }' \
  .eslintrc.yml 'root: true' eslint.config.mts 'export default [];' \
  yarn.lock 'eslint@^9.35.0:' yarn.lock '"eslint@npm:^9.35.0":' pnpm-lock.yaml '  eslint@9.35.0:' pnpm-lock.yaml '  /eslint/8.57.0:' \
  package-lock.json '    "node_modules/eslint": {' bun.lock '    "eslint": ["eslint@9.35.0", "", {}],'
tp_decl_is eslint_declared no \
  package.json '{ "name": "x" }' package.json '{ "description": "my eslint plugin" }' \
  package.json '{"name":"x","files":["dist","scripts"],"keywords":["eslint","tooling"],"scripts":{"test":"jest"}}' \
  package.json '{ "scripts": { "lint": "eslint ." } }' package.json '{ "description": "eslint rules for our team" }' \
  pnpm-lock.yaml '    peerDependenciesMeta:
      eslint:
        optional: true' \
  \
  package.json '{ "devDependencies": { "eslint-config-prettier": "9" } }' package.json '{ "devDependencies": { "@typescript-eslint/parser": "8" } }' \
  package.json '{ "scripts": { "eslint-fix-later": "echo" } }' pnpm-lock.yaml "      eslint: '>=7'" pnpm-lock.yaml '  eslint-plugin-x@1.0.0:' \
  pnpm-lock.yaml "  '@eslint/js@9.35.0':" yarn.lock 'eslint-scope@^8.0.0:' package-lock.json '    "node_modules/eslint-scope": {'
tp_decl_is phpcs_declared yes \
  phpcs.xml.dist '<ruleset/>' .phpcs.xml '<ruleset/>' composer.json '{ "require-dev": { "squizlabs/php_codesniffer": "^3" } }' \
  composer.json '{ "require-dev": { "squizlabs/PHP_CodeSniffer": "^3" } }' composer.json '{ "require-dev": { "wp-coding-standards/wpcs": "^3" } }' \
  composer.lock '            "name": "squizlabs/php_codesniffer",'
tp_decl_is phpcs_declared no \
  composer.json '{}' composer.json '{ "description": "our coding-standard notes" }' \
  composer.json '{ "config": { "allow-plugins": { "dealerdirect/phpcodesniffer-composer-installer": false } } }' \
  composer.json '{ "require": { "foo/phpcs-report-viewer": "1" } }' \
  composer.lock '                "doctrine/coding-standard": "^12.0 || ^14.0",' composer.lock '                "squizlabs/php_codesniffer": "^3.7",' \
  composer.lock '            "keywords": ["phpcs", "static analysis"],'

# A tool that is on disk but cannot run is not ok; stderr noise is not a version.
TP_DEAD=$(mktemp -d); tp_tool "$TP_DEAD" pytest "pytest 9.1.1"
printf '#!/bin/sh\necho "Segmentation fault: 11" >&2\nexit 139\n' >"$TP_DEAD/ruff"; chmod +x "$TP_DEAD/ruff"
tp_run "$TP" "$TP_DEAD" "$TP_PF"
tp_expect "a tool whose version command fails is missing (does not run), never ok" 1 '^missing +ruff +found at .*does not run'
printf '#!/bin/sh\necho "warning: config 9 deprecated" >&2\necho "ruff 0.7.0"\nexit 0\n' >"$TP_DEAD/ruff"
tp_run "$TP" "$TP_DEAD" "$TP_PF"
tp_expect "a number on stderr is not read as the version" 1 '^too-old +ruff +0\.7\.0 found'
printf '#!/usr/bin/env python3\n' >"$TP/.githooks/lib/check-red-green"
tp_run "$TP" "$TP_NEW" "$TP_PF"
tp_expect "an installed test-guard check needs python3" 1 '^missing +python3 '
rm -f "$TP/.githooks/lib/check-red-green"

# --- fail-closed mode: JS, TS, PHP and gitleaks; declared and undeclared -----
fixture_repo TJ
fixture_install "$TJ" --shell --no-verify
TP_NODE=$(mktemp -d)   # node and npx exist, nothing resolves from node_modules
# shellcheck disable=SC2016  # the stub expands $1 when it runs, not here
printf '#!/bin/sh\ncase "$1" in --version) echo v22.0.0; exit 0 ;; esac\nexit 1\n' >"$TP_NODE/node"; chmod +x "$TP_NODE/node"
tp_tool "$TP_NODE" npx "11.0.0" 1
tp_tool "$TP_NODE" php "PHP 8.3.0 (cli)"
tp_commit "$TJ" "$TP_NODE" "chore: install scaffold"
tp_mode "$TJ" error
printf '{ "name": "x" }\n' >"$TJ/package.json"; printf '{}\n' >"$TJ/composer.json"
printf 'export const a = 1;\n' >"$TJ/a.js"; printf '<?php echo 1;\n' >"$TJ/a.php"
tp_commit "$TJ" "$TP_NODE" "feat: package.json and composer.json that never ask for eslint or phpcs"
tp_expect "mode on: eslint and phpcs the project never declared do not block" 0 'gate\(s\) skipped: .*eslint \(eslint not installed' 'phpcs \(phpcs not installed'
tp_lacks "mode on: an undeclared tool prints no fail-closed message" 'missing-tool'
tp_run "$TJ" "$TP_NODE" "$TP_PF"
tp_expect "the preflight does not list a tool the project never declared" 0 '^ok +php +8\.3\.0'
tp_lacks "no eslint line" '^[a-z-]+ +eslint '
tp_lacks "no phpcs line" '^[a-z-]+ +phpcs '

printf '{ "name": "x", "devDependencies": { "eslint": "9.35.0" } }\n' >"$TJ/package.json"
printf 'export const b = 1;\n' >"$TJ/b.js"
tp_commit "$TJ" "$TP_NODE" "feat: eslint declared, not installed"
tp_expect "mode on: a declared eslint that is missing blocks, with its install command" 1 '^  eslint: install it with: npm install' 'Pre-commit failed'
printf '{ "name": "x" }\n' >"$TJ/package.json"; printf '{}\n' >"$TJ/.prettierrc"; printf 'export const c = 1;\n' >"$TJ/c.js"
tp_commit "$TJ" "$TP_NODE" "feat: prettier configured, not installed"
tp_expect "mode on: a missing prettier blocks" 1 '^  prettier: install it with: npm install'
printf '{}\n' >"$TJ/tsconfig.json"; printf 'export const d = 1;\n' >"$TJ/d.ts"
tp_commit "$TJ" "$TP_NODE" "feat: tsconfig, TypeScript not installed"
tp_expect "mode on: a missing TypeScript blocks" 1 '^  typescript: install it with: npm install'
tp_mode "$TJ" error '[rules.tsc]
disabled = true
'
printf '{}\n' >"$TJ/tsconfig.json"; printf 'export const d = 1;\n' >"$TJ/d.ts"
tp_commit "$TJ" "$TP_NODE" "feat: tsconfig, tsc disabled in .scaffold.toml"
tp_expect "mode on: a rule disabled in .scaffold.toml does not block" 0 'typescript \(disabled: \.scaffold\.toml \[rules\.tsc\]\)'
printf '<ruleset name="x"/>\n' >"$TJ/phpcs.xml"; printf '<?php echo 2;\n' >"$TJ/b.php"
tp_commit "$TJ" "$TP_NODE" "feat: phpcs ruleset, phpcs not installed"
tp_expect "mode on: a declared phpcs that is missing blocks" 1 '^  phpcs: install it with: composer require --dev squizlabs/php_codesniffer'
printf '<?php echo 3;\n' >"$TJ/c.php"
tp_commit "$TJ" - "feat: php file, php not installed"
tp_expect "mode on: a missing php blocks" 1 '^  php: install it with: '

# More ways a project declares eslint or phpcs: each one makes a missing tool block.
tp_decl() {  # <description> <want hint for> ; the fixture files are already in place
  printf 'export const n = %s;\n' "$RANDOM" >"$TJ/n.js"; printf '<?php echo %s;\n' "$RANDOM" >"$TJ/n.php"
  tp_commit "$TJ" "$TP_NODE" "feat: $1"
  tp_expect "mode on: $1 blocks" 1 "^  $2: install it with: "
}
printf '{ "root": true }\n' >"$TJ/.eslintrc.json"; tp_decl "a legacy .eslintrc.json, eslint missing" eslint
printf 'eslint@^9.35.0:\n  version "9.35.0"\n' >"$TJ/yarn.lock"; tp_decl "eslint in yarn.lock, eslint missing" eslint
printf "  eslint@9.35.0:\n" >"$TJ/pnpm-lock.yaml"; tp_decl "eslint resolved in pnpm-lock.yaml, eslint missing" eslint
printf '<ruleset name="x"/>\n' >"$TJ/.phpcs.xml"; tp_decl "a .phpcs.xml ruleset, phpcs missing" phpcs
# node itself missing, and package.json carries a prettier setting only node can read.
printf '{ "name": "x", "prettier": { "semi": true } }\n' >"$TJ/package.json"; printf 'export const p = 1;\n' >"$TJ/p.js"
tp_commit "$TJ" - "feat: prettier key in package.json, node missing, mode on"
tp_expect "mode on: node missing with a package.json prettier setting blocks" 1 'gate=node skipped' '^  node: install it with: '
rm -f "$TJ/.scaffold.toml"
printf '{ "name": "x", "prettier": { "semi": true } }\n' >"$TJ/package.json"; printf 'export const p = 1;\n' >"$TJ/p.js"
tp_commit "$TJ" - "feat: prettier key in package.json, node missing, mode off"
tp_expect "mode off: the same commit is allowed, as before" 0
tp_lacks "mode off: and says nothing about node" 'node not installed'
git -C "$TJ" checkout --quiet HEAD~1 -- .scaffold.toml 2>/dev/null || tp_mode "$TJ" error
# An eslint that is installed without being declared still runs in run-gates, so its minimum applies.
TP_ES=$(mktemp -d)
# shellcheck disable=SC2016  # the stub expands $1 when it runs, not here
printf '#!/bin/sh\ncase "$1" in --version) echo v22.0.0 ;; -p) echo 8.0.0 ;; esac\nexit 0\n' >"$TP_ES/node"; chmod +x "$TP_ES/node"
tp_tool "$TP_ES" npx "11.0.0"; tp_tool "$TP_ES" php "PHP 8.3.0 (cli)"
printf '{ "name": "x" }\n' >"$TJ/package.json"
tp_run "$TJ" "$TP_ES" "$TP_PF"
tp_expect "an installed eslint nothing declares is still held to its minimum" 1 '^too-old +eslint +8\.0\.0 found.*needs >= 9\.35\.0'
git -C "$TJ" reset --quiet --hard HEAD

fixture_repo TG
fixture_install "$TG" --shell --gitleaks-hook --no-verify
tp_commit "$TG" - "chore: install scaffold, gitleaks missing, mode off"
tp_expect "mode off: a missing gitleaks is a skipped note" 0 'gate\(s\) skipped: gitleaks'
tp_mode "$TG" error
tp_commit "$TG" - "chore: turn the mode on, gitleaks missing"
# gitleaks skips inside lib/check-gitleaks, a child script: the mode reaches it too.
tp_expect "mode on: a missing gitleaks blocks, with its install command" 1 '^  gitleaks: install it with: brew install gitleaks'
TP_GL=$(mktemp -d); tp_tool "$TP_GL" gitleaks "8.19.3"
tp_run "$TG" "$TP_GL" "$TP_PF"
tp_expect "gitleaks below 8.20.0 is too-old" 1 '^too-old +gitleaks +8\.19\.3 found.*needs >= 8\.20\.0'

# An environment that already sets SCAFFOLD_GATE_STRICT=1 is untouched by the mode.
if ( cd "$TJ" && git add -A 2>/dev/null; printf 'export const z = 1;\n' >z.js; git add z.js
     env -u VIRTUAL_ENV SCAFFOLD_GATE_STRICT=1 PATH="$(tp_path "$TP_NODE")" git commit -m "feat: strict from the environment" ) >"$HOOK_OUT" 2>&1; then
  tp_bad "SCAFFOLD_GATE_STRICT=1 from the environment still fails every skip"
elif grep -q 'missing-tool' "$HOOK_OUT"; then tp_bad "SCAFFOLD_GATE_STRICT=1 from the environment still fails every skip (fail-closed message printed)"
else tp_ok "SCAFFOLD_GATE_STRICT=1 from the environment still fails every skip"; fi

# The hook says so when the shared predicate file is gone.
rm -f "$TP/.githooks/lib/tool-detect"
printf 'y\n' >"$TP/note2.txt"
tp_commit "$TP" "$TP_NEW" "docs: note2, tool-detect deleted"
tp_expect "the hook refuses with a clear message when lib/tool-detect is missing" 1 'lib/tool-detect is missing; re-run install\.sh'
rm -f "$TP/.githooks/lib/tool-detect"  # the refused commit's reset restored it
tp_run "$TP" "$TP_NEW" "$SCAFFOLD_DIR/scaffold-doctor.sh"
tp_expect "the doctor reports the missing lib/tool-detect as a gap" 1 'lib/tool-detect is missing: the hook refuses every commit'
tp_expect "the doctor reports a preflight that could not run as a gap, not an empty section" 1 'lib/tool-preflight could not run \(exit 2\)'

rm -rf "$TP_NEW" "$TP_OLD" "$TP_TEN" "$TP_MUTE" "$TP_MM" "$TP_NODE" "$TP_GL" "$TP_NOGIT" "$TP_DEAD" "$TP_ES"
fi
rm -rf "$TP_B"
