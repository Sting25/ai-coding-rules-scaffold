# shellcheck shell=bash
# scaffold-doctor-checks.sh — section 3 of scaffold-doctor.sh: the shipped
# checks (present, executable, and CALLED), and the opt-in checks' call
# sites. SOURCED by scaffold-doctor.sh at the point section 3 used to be
# inline, so it runs with the doctor's counters, helpers and `set -euo
# pipefail`; extracted for the same reason scaffold-doctor-gates.sh was, the
# doctor's own 500-line cap, when the discovery-loop and manifest-aware
# absence logic (COMPONENTS.md entries 1a to 1f) pushed it over. Not a
# standalone script: it has no shebang on purpose.

# --- 3. the shipped checks --------------------------------------------------
# The orchestrator calls these six unguarded, so a missing or non-executable
# one makes the hook error out and BLOCK the commit — noisy, not silent, but
# still broken, and worth naming precisely rather than leaving to a stack trace.
#
# Present and executable is still not the same as RUNNING, which is the whole
# premise of this script and was the one thing this section did not test. Issue
# #72 is exactly that shape: an upgrade preserved a customized
# .github/workflows/lint.yml whose check-large-files call site was never there,
# the script stayed on disk, and this report said "lib/check-large-files armed
# ... 0 gaps" while an 800 KB file committed clean. So each check is now matched
# against its CALLERS too.
#
# check_called_in NAME FILE... (is NAME invoked in any of those files?)
# Comment lines are stripped first: every one of these files discusses the
# checks by name in its own header, and a header is not a call site. The name
# must match as a whole word so one check's name cannot satisfy another's.
#
# Callers are followed ONE hop: a hook or a .github/workflows/*.yml file (not
# a lib file) that names a non-check lib file such as lib/run-checks makes
# that file a caller too, because the wrapper may be what invokes the check
# (issue #244). Installer backups (*.scaffold-bak) are never callers or checks.
# _code_body FILE: the text of FILE where a name can be a CALL. Drops whole
# comment lines, trailing comments, [ ... ] tests and echo/printf statements,
# because a name in a message, a comment or a file test is not an invocation.
# Known limits, all accepted: a `<<$var` here-doc and a `<<` inside a string
# quoted with the other quote type read as code (false ARMED, never a false
# gap); a here-doc inside $( ) is not tracked; and a call reached through a
# variable (GS="$LIB/gate-status"; "$GS") is not hopped.
_code_body() {
  # Here-strings go first (so `<<<` is not read as a here-doc), then here-doc
  # bodies up to their terminator line, then the sed strips; a bare NAME=value
  # line is data, but one holding $( or a backtick runs a command and stays.
  # A `<<` inside (( )) or $(( )) is a shift, not a here-doc, so it is blanked
  # first; only the operator and its word leave the `<<` line, because the rest
  # (`| run-checks`, `&& run-checks`) is still code. Body lines are dropped.
  sed -E -e 's/<<<("[^"]*"|'"'"'[^'"'"']*'"'"'|[^[:space:];&|]*)//g' "$1" 2>/dev/null |
    awk '
      hd != "" { t = $0; sub(/^[\t]+/, "", t); if (t == hdq[1]) { for (i = 1; i < nq; i++) hdq[i] = hdq[i+1]; nq--; if (nq == 0) hd = "" }; next }
      { s = $0; o = ""
        while (match(s, /\(\([^()]*(\([^()]*\)[^()]*)*\)\)/)) {
          a = substr(s, RSTART, RLENGTH); gsub(/</, " ", a)
          o = o substr(s, 1, RSTART - 1) a; s = substr(s, RSTART + RLENGTH) }
        $0 = o s
        nq = 0; o = ""
        while (match($0, /(^|[^<])<<-?[ \t]*["\047\\]?[A-Za-z_][A-Za-z0-9_]*["\047]?/)) {
          m = substr($0, RSTART, RLENGTH); p = index(m, "<<"); pre = o substr($0, 1, RSTART + p - 2)
          w = substr(m, p); sub(/^<<-?[ \t]*["\047\\]?/, "", w); sub(/["\047]$/, "", w)
          if (gsub(/"/, "\"", pre) % 2 == 0 && gsub(/\047/, "\047", pre) % 2 == 0) { hdq[++nq] = w; hd = "x" }
          o = o substr($0, 1, RSTART + p - 2) " "; $0 = substr($0, RSTART + RLENGTH) }
        $0 = o $0
        print }' |
    sed -E -e '/^[[:space:]]*#/d' -e 's/[[:space:]]#.*$//' -e 's/\[\[?[^]]*\]\]?//g' \
      -e 's/(^[[:space:]]*|[;&|(][[:space:]]*)(echo|printf)[[:space:]]+[^;&|]*//g' \
      -e '/\$\(|`/!{/^[[:space:]]*(export |local |readonly )?[A-Za-z_][A-Za-z0-9_]*=("[^"]*"|'"'"'[^'"'"']*'"'"'|[^[:space:]]*)[[:space:]]*$/d;}' || true
}

_expand_callers() {
  local f lib b body
  for f in "$@"; do
    [ -f "$f" ] || continue
    case "$f" in *.scaffold-bak*) continue ;; esac
    printf '%s\n' "$f"
    case "$f" in .githooks/lib/*) continue ;; esac
    body=$(_code_body "$f")
    for lib in .githooks/lib/*; do
      [ -f "$lib" ] || continue
      b=${lib##*/}
      case "$b" in check-*|*.scaffold-bak*) continue ;; esac
      if [[ $body =~ (^|[^A-Za-z0-9_.-])${b}([^A-Za-z0-9_.-]|$) ]]; then
        printf '%s\n' "$lib"
      fi
    done
  done
}

# The remote host decides whether a missing GitHub workflow is a gap: a repo
# hosted elsewhere cannot run it, so the doctor says it cannot check CI there.
doctor_remote_url() { git config --get remote.origin.url 2>/dev/null || true; }
# Any host named github.* counts (github.com and GitHub Enterprise); the host
# must START with "github.", so notgithub.com stays "not GitHub".
remote_is_github() { case "$1" in github.*|*://github.*|*@github.*) return 0 ;; esac; return 1; }

check_called_in() {
  local name=$1
  shift
  local re="(^|[^A-Za-z0-9_.-])${name}([^A-Za-z0-9_.-]|\$)" f body callers
  # The whole list is read before the scan: with `< <(_expand_callers)` the
  # early return below closes the pipe on a live writer, and where SIGPIPE is
  # ignored (GitHub's ubuntu runner) its printf logs "write error: Broken pipe".
  callers=$(_expand_callers "$@")
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    body=$(_code_body "$f")
    if grep -qE "$re" <<<"$body"; then
      return 0
    fi
    # The hook and lint.yml run every present lib/check-* through a discovery
    # loop rather than naming each scanner (COMPONENTS.md entries 1a to 1f),
    # so a `check-*` glob over lib/ is a call site for every check-* name.
    case "$name" in check-*)
      if grep -q -e "\$LIB\"/check-\*" -e "\$LIB/check-\*" -e ".githooks/lib/check-\*" <<<"$body"; then
        return 0
      fi ;;
    esac
  done <<<"$callers"
  return 1
}
section "shipped checks"
for chk in check-size check-large-files check-patterns check-filenames check-secrets check-hygiene; do
  if [ ! -f ".githooks/lib/$chk" ]; then
    # Absent is two different things. The hook runs whatever is present, so a
    # scanner that was never adopted is a note (COMPONENTS.md lets a project
    # take a subset). One the installer RECORDED in its manifest and that is
    # now gone was removed, and the hook went quiet about it: that is a gap.
    if [ -f .githooks/.scaffold-manifest ] && grep -qE "[[:space:]]\.githooks/lib/$chk\$" .githooks/.scaffold-manifest; then
      gap "lib/$chk was installed (recorded in .githooks/.scaffold-manifest) and is now missing — the hook silently skips it" \
          "re-run install.sh to restore it, or remove its manifest line if dropping it was deliberate"
    else
      note "lib/$chk not adopted (COMPONENTS.md entry 1) — the hook runs only the scanners present"
    fi
  elif [ ! -x ".githooks/lib/$chk" ]; then
    gap "lib/$chk is not executable — every commit will error on it" "chmod +x .githooks/lib/$chk"
  elif ! check_called_in "$chk" .githooks/pre-commit .githooks/commit-msg \
                         .githooks/pre-push .githooks/post-* \
                         .githooks/local.d/* .github/workflows/*.yml; then
    gap "lib/$chk is installed and executable but nothing calls it: no invocation in .githooks/pre-commit, pre-push, a wrapper script they run, or .github/workflows/, so it is decoration and the commits it should block are not blocked (issue #72)" \
        "re-run install.sh to restore the call sites, then re-apply any customization you had made to the hook or workflow"
  elif [ -f .github/workflows/lint.yml ] && ! check_called_in "$chk" .github/workflows/*.yml; then
    # Half-wired, not inert: the hook still runs it locally, so this is a note
    # rather than a gap. But --no-verify, a push from a machine without the
    # hooks wired, and a web-UI edit all reach main with nobody having run it,
    # which is what makes it worth saying out loud even under --quiet.
    note_always "lib/$chk runs in the pre-commit hook but NO CI call site invokes it: a --no-verify commit or a push from an unwired clone reaches main unchecked (issue #72)"
  else
    ok "lib/$chk armed"
  fi
done
# run-gates is the one command that runs every gate (#284). Absent is "not
# adopted"; recorded in the manifest and now gone or not executable is a gap,
# because whoever accepts work on that command's verdict has lost it.
if [ -x .githooks/lib/run-gates ]; then
  ok "lib/run-gates installed (every gate, one verdict: .githooks/lib/run-gates)"
elif [ -f .githooks/.scaffold-manifest ] && grep -qE "[[:space:]]\.githooks/lib/run-gates\$" .githooks/.scaffold-manifest; then
  gap "lib/run-gates was installed (recorded in .githooks/.scaffold-manifest) and is now missing or not executable" \
      "re-run install.sh to restore it"
fi
# gate-result (#286): an orchestrator that lost it is back to trusting the
# agent's own tree.
if [ ! -x .githooks/lib/gate-result ] && [ -f .githooks/.scaffold-manifest ] && grep -qE "[[:space:]]\.githooks/lib/gate-result\$" .githooks/.scaffold-manifest; then
  gap "lib/gate-result was installed (recorded in .githooks/.scaffold-manifest) and is now missing or not executable" \
      "re-run install.sh to restore it"
fi
# lib/tool-detect holds the tests the hook sources; without it the hook refuses
# every commit that reaches the linters. Held only where the hook sources it.
if [ -f .githooks/pre-commit ] && grep -q 'tool-detect' .githooks/pre-commit && [ ! -r .githooks/lib/tool-detect ]; then
  gap "lib/tool-detect is missing: the hook refuses every commit (it says so), and run-gates and tool-preflight cannot run" \
      "re-run install.sh, or copy githooks/lib/tool-detect.template to .githooks/lib/tool-detect"
fi
# tool-preflight (#285) is what the Tools section below runs; same rule.
if [ ! -x .githooks/lib/tool-preflight ] && [ -f .githooks/.scaffold-manifest ] && grep -qE "[[:space:]]\.githooks/lib/tool-preflight\$" .githooks/.scaffold-manifest; then
  gap "lib/tool-preflight was installed (recorded in .githooks/.scaffold-manifest) and is now missing or not executable: nothing reports a missing or too-old gate tool" \
      "re-run install.sh to restore it"
fi
# The opt-in checks arrive only with their flag, so absence is not a gap. Once
# one IS on disk the same rule applies: a check nothing calls is decoration,
# whichever flag installed it.
for chk_path in .githooks/lib/check-*; do
  [ -f "$chk_path" ] || continue
  chk=$(basename "$chk_path")
  case "$chk" in
    check-size|check-large-files|check-patterns|check-filenames|check-secrets|check-hygiene) continue ;;
    *.scaffold-bak*) continue ;;
  esac
  if ! check_called_in "$chk" .githooks/pre-commit .githooks/commit-msg \
                       .githooks/pre-push .githooks/post-* \
                       .githooks/local.d/* .github/workflows/*.yml; then
    gap "lib/$chk is installed but nothing calls it: no invocation in .githooks/ or .github/workflows/, so it never runs" \
        "re-run install.sh with the flag that installed it, to restore its call site"
  fi
done

# lib/py-tool is the Python tool resolver the hook sources for ruff. Missing, the
# hook prints a note and SKIPS the local ruff pass on every commit, so staged
# .py files go unlinted locally and CI is the only gate. Only a hook that
# actually sources it is held to it (an install that predates py-tool has none).
if [ -f .githooks/pre-commit ] && grep -q 'py-tool' .githooks/pre-commit; then
  if [ ! -r .githooks/lib/py-tool ]; then
    gap "lib/py-tool is missing: the hook skips the local ruff pass on every commit (it prints a note and moves on)" \
        "re-run install.sh to restore .githooks/lib/py-tool"
  else
    ok "lib/py-tool present (the hook resolves ruff through it)"
  fi
fi

# --- worktree parity (advisory) ----------------------------------------------
# Issue #211, advisory part only. A linked worktree copies tracked files and
# nothing else, so it can pass its own checks while running against another
# checkout's hooks, a stale node_modules or a venv that imports the wrong copy
# of the project. Five cheap conditions, each reported with `note` and NEVER with
# `gap`: nothing here blocks pre-commit or pre-push or counts toward the exit
# status. Every check is skipped quietly when its inputs are absent (no
# node_modules, no venv, no pyproject.toml); no network, no installs.
# OUT OF SCOPE: comparing installed tool VERSIONS against the lockfile (#211
# stays open for it), and any blocking variant. Called from scaffold-doctor.sh as
# doctor_worktree_parity, after the other sections.
#   1 core.hooksPath resolves outside this worktree
#   2 node_modules/.package-lock.json differs from package-lock.json
#   3 the venv imports the project from outside this worktree
#   4 a gate tool (ruff, pytest, eslint, prettier) is missing from the environment
#     the hook would use (python via lib/py-tool, JS via node's resolver, as
#     pre-commit's js_tool_installed does)
#   5 the gate interpreter is older than pyproject's requires-python minimum
# prettier_config_present: copied byte-for-byte from .githooks/lib/tool-detect
# (githooks/lib/tool-detect.template), the one predicate the hook and CI share, so the
# doctor never reports on a prettier pass the hook would not run. Keep in step.
prettier_config_present() {
  local c
  for c in .prettierrc .prettierrc.json .prettierrc.json5 .prettierrc.yaml \
           .prettierrc.yml .prettierrc.toml .prettierrc.js .prettierrc.mjs \
           .prettierrc.cjs .prettierrc.ts .prettierrc.mts .prettierrc.cts \
           prettier.config.js prettier.config.mjs prettier.config.cjs \
           prettier.config.ts prettier.config.mts prettier.config.cts; do
    if [ -f "$c" ]; then
      return 0
    fi
  done
  if [ -f package.json ] && command -v node >/dev/null 2>&1 \
     && node -e 'process.exit(Object.prototype.hasOwnProperty.call(require("./package.json"), "prettier") ? 0 : 1)' >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

# doctor_tools (#285): one line per tool the installed gates need, from
# lib/tool-preflight (the one table of minimum versions and install commands).
# A missing, too-old or unverifiable tool is a NOTE by default, because the
# hook then skips that gate and allows the commit, as it always has. With
# .scaffold.toml [gates] missing-tool = "error" the project has said a gate
# that cannot run must block, so the same line is a GAP. A tool that is fine is
# printed but not counted as a running check.
doctor_tools() {
  local st tool rest mode="" out rc=0
  [ -x .githooks/lib/tool-preflight ] || return 0
  section "tools the installed gates need (.githooks/lib/tool-preflight)"
  # Same reading as the hook: the reader's last line is the answer, earlier
  # lines are warnings about the file, and any other answer means it cannot
  # read a setting the file mentions.
  [ ! -x .githooks/lib/scaffold-config ] || mode=$(.githooks/lib/scaffold-config missing-tool 2>&1) || mode=""
  case ${mode##*$'\n'} in
    error|skip)
      case $mode in *$'\n'*) note_always "${mode%%$'\n'*}" ;; esac
      mode=${mode##*$'\n'} ;;
    *)
      mode=""
      if grep -qsiE "^[[:space:]]*([^#=:]*missing[-_]?tool[\"']?[[:space:]]*[=:]|gates[[:space:]]*=.*missing[-_]?tool)" .scaffold.toml; then
        gap ".scaffold.toml mentions missing-tool but lib/scaffold-config cannot read it: the hook refuses every commit" "re-run install.sh"
      fi ;;
  esac
  out=$(.githooks/lib/tool-preflight 2>&1) || rc=$?
  if [ "$rc" -ge 2 ]; then
    gap "lib/tool-preflight could not run (exit $rc): ${out%%$'\n'*}" "re-run install.sh"
    return 0
  fi
  while read -r st tool rest; do
    case $st in
      ok) [ "$QUIET" -eq 1 ] || echo "  ✓ $tool $rest" ;;
      missing|too-old|wrong-version|unknown-version)
        if [ "$mode" = error ]; then gap "$tool is $st: $rest" "install or upgrade it, then re-run .githooks/lib/tool-preflight"
        else note "$tool is $st: $rest"; fi ;;
    esac
  done <<EOF_TOOLS
$out
EOF_TOOLS
  if [ "$mode" = error ]; then
    ok "fail-closed mode is on (.scaffold.toml [gates] missing-tool = \"error\"): a gate that cannot run blocks the commit"
  else
    note "a gate whose tool is missing is skipped locally and the commit is allowed; to block instead, set [gates] missing-tool = \"error\" in .scaffold.toml"
  fi
}

# doctor_worktree_parity: see the section comment above.
doctor_worktree_parity() {
  local top hp hpdir pyname pyproj=0 interp="" out pyver req pt here
  top=$(pwd -P)
  here=$top  # py-tool, sourced below in a subshell, assigns its own `top`
  # 1. core.hooksPath. Unset is section 1's gap, and so is a path elsewhere; this adds the note.
  hp=$(git config --type=path --get core.hooksPath 2>/dev/null || true)
  if [ -n "$hp" ]; then
    case $hp in /*) ;; *) hp="$top/$hp" ;; esac
    hpdir=$(cd "$hp" 2>/dev/null && pwd -P) || hpdir=$hp
    case $hpdir/ in "$top"/*) ;; *)
      if [ -d "$hp" ]; then
        note "core.hooksPath resolves to $hpdir, outside this worktree ($top): the hooks that run are another checkout's. Fix: git config core.hooksPath .githooks (in this worktree)"
      else
        note "core.hooksPath resolves to $hpdir, outside this worktree ($top), and that directory does not exist: no hooks run at all. Fix: git config core.hooksPath .githooks (in this worktree)"
      fi ;;
    esac
  fi
  # 2. node_modules vs the lockfile (packages maps; the root and optional/dev entries are not
  #    compared one way, so an `npm ci --omit=dev` tree is not a false positive)
  if [ -f package-lock.json ] && [ -f node_modules/.package-lock.json ]; then
    local lockcmp='
const [a,b]=process.argv.slice(1).map(f=>JSON.parse(require("fs").readFileSync(f,"utf8")).packages||{});
let bad=0;for(const k of Object.keys(b)){if(!a[k]||a[k].version!==b[k].version)bad=1}
for(const k of Object.keys(a)){if(k!==""&&!a[k].optional&&!a[k].dev&&!a[k].devOptional&&!a[k].link&&!b[k])bad=1}
process.exit(bad)'
    if command -v node >/dev/null 2>&1; then
      node -e "$lockcmp" package-lock.json node_modules/.package-lock.json >/dev/null 2>&1 ||
        note "installed node_modules do not match the lockfile; run npm ci"
    elif command -v python3 >/dev/null 2>&1; then
      python3 -c '
import json,sys
a=json.load(open(sys.argv[1])).get("packages",{});b=json.load(open(sys.argv[2])).get("packages",{})
bad=any(k not in a or a[k].get("version")!=v.get("version") for k,v in b.items())
bad=bad or any(k and not (v.get("optional") or v.get("dev") or v.get("devOptional") or v.get("link")) and k not in b for k,v in a.items())
sys.exit(1 if bad else 0)' package-lock.json node_modules/.package-lock.json >/dev/null 2>&1 ||
        note "installed node_modules do not match the lockfile; run npm ci"
    else
      note "lockfile parity check skipped: neither node nor python3 is available to compare package-lock.json with node_modules/.package-lock.json"
    fi
  fi
  # Python: the interpreter the gates would use is the venv's, else python3.
  if [ -f pyproject.toml ]; then
    pyproj=1
    if [ -n "${VIRTUAL_ENV:-}" ] && [ -x "$VIRTUAL_ENV/bin/python" ]; then interp=$VIRTUAL_ENV/bin/python
    elif [ -x .venv/bin/python ]; then interp=.venv/bin/python
    elif [ -x venv/bin/python ]; then interp=venv/bin/python
    elif command -v python3 >/dev/null 2>&1; then interp=python3; fi
  fi
  # 3. the gate venv imports the project from inside this worktree. The name comes from a file
  #    the project controls, so it is validated and passed as argv, never put in code; -I keeps
  #    the cwd and PYTHON* env out of sys.path; find_spec reads the location without running the
  #    project's __init__ (a dotted name still imports its parents).
  pyname=$(awk '/^\[/{p=($0 ~ /^\[project\][[:space:]]*(#.*)?$/)} p&&/^name[[:space:]]*=/{gsub(/^[^=]*=[[:space:]]*["'\'']|["'\''][[:space:]]*(#.*)?$/,"");print;exit}' pyproject.toml 2>/dev/null || true)
  pyname=${pyname//-/_}; pyname=${pyname%%.*}  # top-level package only: find_spec on a.b imports a
  if [ -n "$pyname" ] && [ "$interp" != python3 ] && [ -n "$interp" ] &&
     [[ $pyname =~ ^[A-Za-z_][A-Za-z0-9_.]*$ ]]; then
    out=$("$interp" -I -c 'import importlib.util as u, sys; s = u.find_spec(sys.argv[1]); print(s.origin if s and s.origin else (list(s.submodule_search_locations)[0] if s and s.submodule_search_locations else ""))' "$pyname" 2>/dev/null || true)
    out=${out%%$'\n'*}
    if [ -z "$out" ]; then
      # a scripts-only app has no package to import; note only when one exists here
      if [ -d "src/$pyname" ] || [ -d "$pyname" ]; then
        note "the gate venv ($interp) cannot import $pyname: it is not installed there, or installed from elsewhere"
      fi
    elif [ "${out#/}" != "$out" ]; then
      if [ -d "$out" ]; then out=$(cd "$out" 2>/dev/null && pwd -P || echo "$out")
      else out=$(cd "${out%/*}" 2>/dev/null && pwd -P || echo "${out%/*}"); fi
      case $out/ in "$top"/*) ;; *) note "the venv imports $pyname from $out, outside this worktree" ;; esac
    fi
  fi
  # 4. gate tools missing from the environment the gates use
  if [ "$pyproj" -eq 1 ] || [ -f ruff.toml ]; then
    if [ -r .githooks/lib/py-tool ]; then
      # shellcheck source=githooks/lib/py-tool.template
      ( . .githooks/lib/py-tool; py_tool ruff ) >/dev/null 2>&1 ||
        note "ruff is not resolvable by the hook's lib/py-tool (venv, PATH, python3 -m): the local lint pass is skipped here"
      if grep -q pytest pyproject.toml 2>/dev/null; then
        # py-tool prints a BORROWED note on stderr for a main-worktree venv; keep the resolved path instead
        # shellcheck source=githooks/lib/py-tool.template
        pt=$( . .githooks/lib/py-tool; if py_tool pytest 2>/dev/null; then printf '%s' "${PY_TOOL_CMD[0]}"; else printf '%s' '?'; fi )
        if [ "$pt" = '?' ]; then
          note "pytest is not resolvable by lib/py-tool (venv, PATH, python3 -m): tests cannot run here"
        else
          case $pt in
            /*) pt=$(cd "${pt%/*}" 2>/dev/null && pwd -P || echo "${pt%/*}")
                case $pt/ in "$here"/*) ;; *) note "pytest runs from a venv outside this worktree; anything that imports project code may import another checkout's" ;; esac ;;
          esac
        fi
      fi
    fi
  fi
  if [ -f package.json ] && command -v node >/dev/null 2>&1 && command -v npx >/dev/null 2>&1; then
    local jt want
    for jt in eslint prettier; do
      want=0
      if [ "$jt" = prettier ]; then
        prettier_config_present && want=1
      else
        # eslint is configured (flat config file) or declared, as lib/scaffold-config's --ci test does
        if [ -f eslint.config.js ] || [ -f eslint.config.cjs ] || [ -f eslint.config.mjs ] ||
           node -e 'const p=require("./package.json");process.exit((p.dependencies||{}).eslint||(p.devDependencies||{}).eslint?0:1)' >/dev/null 2>&1; then
          want=1
        fi
      fi
      [ "$want" -eq 1 ] || continue
      node -e "require.resolve('$jt/package.json')" >/dev/null 2>&1 ||
        note "$jt is not installed in this worktree's node_modules: the hook skips the local $jt pass"
    done
  fi
  # 5. interpreter vs requires-python (>=X.Y or >=X.Y,<...; anything else is skipped)
  req=$(sed -n 's/^requires-python[[:space:]]*=[[:space:]]*["'\'']>=[[:space:]]*\([0-9][0-9]*\.[0-9][0-9]*\)\(\.[0-9]*\)\{0,1\}\(,[^"'\'']*\)\{0,1\}["'\''].*/\1/p' pyproject.toml 2>/dev/null || true)
  req=${req%%$'\n'*}
  if [ -n "$req" ] && [ -n "$interp" ]; then
    pyver=$("$interp" -c 'import sys; print("%d.%d" % sys.version_info[:2])' 2>/dev/null || true)
    if [ -n "$pyver" ]; then
      # pure-bash major.minor compare (no sort/head: the doctor runs under a narrowed PATH too)
      if [ "${pyver%%.*}" -lt "${req%%.*}" ] ||
         { [ "${pyver%%.*}" -eq "${req%%.*}" ] && [ "${pyver#*.}" -lt "${req#*.}" ]; }; then
        note "the gate interpreter ($interp) is Python $pyver, below pyproject.toml's requires-python >=$req"
      fi
    fi
  fi
  return 0
}
