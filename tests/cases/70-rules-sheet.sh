# shellcheck shell=bash
# cases/70-rules-sheet.sh: rules-sheet.md is installed without a flag and
# scripts/check-rules-sheet.sh keeps it in step with the full rules (#287).
# Sourced into the driver's shell; self-sufficient, so it also runs alone.

echo "cases/70: the short rules sheet installs by default and cannot drift from the full rules (#287)"

rs_ok() { echo "  ✓ $1"; PASS=$((PASS + 1)); }
rs_bad() { echo "  ✗ $1"; sed 's/^/      /' "$HOOK_OUT" | tail -20; FAIL=$((FAIL + 1)); }

# A copy of the four documents and the lock, so each scenario breaks its own.
rs_copy() {
  RS=$(mktemp -d); mkdir -p "$RS/scripts"
  cp "$SCAFFOLD_DIR/rules-sheet.md" "$SCAFFOLD_DIR/coding-rules.md" "$SCAFFOLD_DIR/AGENTS.md.template" "$SCAFFOLD_DIR/operational-rules.md" "$RS/"
  cp "$SCAFFOLD_DIR/scripts/rules-sheet.lock" "$RS/scripts/"
}
rs_check() {
  RS_RC=0
  RULES_SHEET_ROOT="$RS" bash "$SCAFFOLD_DIR/scripts/check-rules-sheet.sh" "$@" >"$HOOK_OUT" 2>&1 || RS_RC=$?
}
# rs_expect TITLE RC PATTERN...
rs_expect() {
  local title=$1 rc=$2 p good=1
  shift 2
  [ "$RS_RC" -eq "$rc" ] || good=0
  for p in "$@"; do grep -qE -- "$p" "$HOOK_OUT" || good=0; done
  if [ "$good" -eq 1 ]; then rs_ok "$title"; else echo "exit $RS_RC, wanted $rc: $*" >>"$HOOK_OUT"; rs_bad "$title"; fi
}
# rs_edit FILE SED-EXPRESSION: BSD and GNU sed disagree on -i.
rs_edit() { sed -e "$2" "$RS/$1" >"$RS/.tmp" && mv "$RS/.tmp" "$RS/$1"; }

rs_copy; rs_check
rs_expect "the shipped sheet is in step with the shipped rules" 0 '^check-rules-sheet: in step \([0-9]+ of 350 words, [0-9]+ of 4000 bytes, [0-9]+ rules classed\)$'

# 1. the size caps
rs_copy; for _ in $(seq 1 30); do echo "- one more line that pads the sheet out" >>"$RS/rules-sheet.md"; done; rs_check
rs_expect "a sheet over the word cap fails" 1 '^check-rules-sheet: rules-sheet\.md is [0-9]+ words; the cap is 350$'
rs_copy; printf '%04100d\n' 0 >>"$RS/rules-sheet.md"; rs_check
rs_expect "a sheet under the word cap and over the byte cap fails" 1 '^check-rules-sheet: rules-sheet\.md is [0-9]+ bytes; the cap is 4000$'
if grep -qE 'words; the cap' "$HOOK_OUT"; then rs_bad "and only the byte cap is named"; else rs_ok "and only the byte cap is named"; fi

rs_copy; rs_pad=$((350 - $(wc -w <"$RS/rules-sheet.md"))); rs_edit rules-sheet.md "s/^Short form of the full rules\\./Short form of the full rules.$(printf ' pad%.0s' $(seq 1 "$rs_pad"))/"; rs_check
rs_expect "a sheet of exactly 350 words passes" 0 '^check-rules-sheet: in step \(350 of 350 words'
rs_copy; rs_edit rules-sheet.md "s/^Short form of the full rules\\./Short form of the full rules.$(printf ' pad%.0s' $(seq 1 $((rs_pad + 1))))/"; rs_check
rs_expect "and one of 351 words fails" 1 '^check-rules-sheet: rules-sheet\.md is 351 words; the cap is 350$'

# 2. a sheet line names a rule that is gone or retitled
rs_copy; rs_edit rules-sheet.md 's/\[c13\]/[c99]/'; rs_check
rs_expect "a tag for a coding rule that does not exist fails" 1 '^check-rules-sheet: the sheet cites \[c99\], which is not a rule'
rs_copy; rs_edit operational-rules.md 's/^### Ask before expanding scope$/### Ask before growing scope/'; rs_check
rs_expect "a retitled operational rule the sheet cites fails" 1 '^check-rules-sheet: the sheet cites \[o: Ask before expanding scope\], which is not a rule'
rs_copy; rs_edit AGENTS.md.template 's/^## Untrusted content$/## Content from elsewhere/'; rs_check
rs_expect "a retitled AGENTS section the sheet cites fails" 1 '^check-rules-sheet: the sheet cites \[a: Untrusted content\], which is not a rule'

rs_copy; echo "- Push to main whenever you like." >>"$RS/rules-sheet.md"; rs_check
rs_expect "a sheet line with no tag fails" 1 '^check-rules-sheet: this sheet line has no rule tag: - Push to main whenever you like\.$'
rs_copy; rs_edit rules-sheet.md 's/\[c13\]/[C13]/'; rs_check
rs_expect "a tag the check cannot read fails" 1 '^check-rules-sheet: the sheet has a tag the check cannot read, in: .*\[C13\]$'
rs_copy; rs_edit rules-sheet.md 's/\[c13\]$/[c13] [c14/'; rs_check
rs_expect "and so does a tag with no closing bracket" 1 '^check-rules-sheet: the sheet has a tag the check cannot read, in: .*\[c14$'
for rs_form in '* Skip tests.' '  - Skip tests.' '1. Skip tests.' 'Skip tests.' '#Skip tests.'; do
  rs_copy; printf '\n%s\n' "$rs_form" >>"$RS/rules-sheet.md"; rs_check
  rs_expect "an untagged rule written as \"$rs_form\" fails" 1 '^check-rules-sheet: this sheet line has no rule tag: .*Skip tests\.$'
done

rs_copy; rs_edit rules-sheet.md 's/^Short form of the full rules\. /Short form of the full rules.\
/'; rs_check
rs_expect "only the first paragraph line goes untagged: a wrapped opening fails" 1 '^check-rules-sheet: this sheet line has no rule tag: A tag names the full rule'

# 3. every full rule has a class, and the class matches the sheet
rs_copy; printf '\n### A brand new rule\n\nDo the new thing.\n' >>"$RS/operational-rules.md"; rs_check
rs_expect "a new full rule with no class fails" 1 '^check-rules-sheet: "o: A brand new rule" is a full rule with no class'
rs_copy; printf '\n16. **A sixteenth rule.** Text.\n' >>"$RS/coding-rules.md"; rs_check
rs_expect "a new numbered coding rule with no class fails" 1 '^check-rules-sheet: "c16" is a full rule with no class'
rs_copy; rs_edit rules-sheet.md 's/ \[c14\]//'; rs_check
rs_expect "a rule classed sheet that the sheet no longer cites fails" 1 '^check-rules-sheet: "c14" is classed sheet but no sheet line cites it$'
rs_copy; rs_edit rules-sheet.md 's/\[c5\]/[c5] [c1]/'; rs_check
rs_expect "a rule classed gate that the sheet cites fails" 1 '^check-rules-sheet: "c1" is cited by the sheet but classed gate$'
rs_copy; rs_edit rules-sheet.md 's/\[c5\]/[c5] [o: Pause signals stop work]/'; rs_check
rs_expect "a rule classed omit that the sheet cites fails" 1 '^check-rules-sheet: "o: Pause signals stop work" is cited by the sheet but classed omit$'
rs_copy; rs_edit scripts/rules-sheet.lock 's/^omit \(.* o: Pause signals stop work\)$/later \1/'; rs_check
rs_expect "an unknown class fails" 1 '^check-rules-sheet: "o: Pause signals stop work" has the unknown class "later"'
rs_copy; rs_edit operational-rules.md '/^### Pause signals stop work$/,/^### Ask before expanding scope$/{/^### Ask/!d;}'; rs_check
rs_expect "a lock line for a rule that was removed fails" 1 '^check-rules-sheet: scripts/rules-sheet\.lock lists "o: Pause signals stop work", which is no longer a rule'

# 4. the text of a full rule changed since the last review
rs_copy; rs_edit coding-rules.md 's/Never raise the limit\./Raise the limit when needed./'; rs_check
rs_expect "a reworded coding rule fails until it is reviewed" 1 '^check-rules-sheet: "c1" changed since the sheet was last reviewed'
rs_copy; rs_edit AGENTS.md.template 's/^- \*\*Branch before committing\.\*\*.*$/- Commit wherever you like./'; rs_check
rs_expect "a reworded AGENTS section fails until it is reviewed" 1 '^check-rules-sheet: "a: Git discipline" changed since the sheet was last reviewed'
if [ "$(grep -c 'changed since' "$HOOK_OUT")" -eq 1 ]; then rs_ok "and only the section that changed is named"; else rs_bad "and only the section that changed is named"; fi
rs_copy; echo "One more sentence." >>"$RS/operational-rules.md"; rs_check
rs_expect "a reworded operational rule the sheet does not carry fails too" 1 '^check-rules-sheet: "o: One writer per repo at a time" changed since'

# Text that belongs to no numbered rule or heading is fingerprinted too: a rule
# written without its number, or a changed preamble, is still a changed rule.
rs_copy; printf '\n16) **Log everything.** Always.\n' >>"$RS/coding-rules.md"; rs_check
rs_expect "a rule added without the numbered form fails" 1 '^check-rules-sheet: "c: outside the rules" changed since'
rs_copy; rs_edit coding-rules.md 's/^## Structure$/## Structure\
\
Copy logic freely./'; rs_check
rs_expect "a sentence added under a section heading fails" 1 '^check-rules-sheet: "c: outside the rules" changed since'
rs_copy; rs_edit operational-rules.md 's/the stricter one applies/the looser one applies/'; rs_check
rs_expect "a reworded operational preamble fails" 1 '^check-rules-sheet: "o: outside the rules" changed since'
rs_copy; rs_edit AGENTS.md.template 's/^Instructions for AI coding agents/Suggestions for AI coding agents/'; rs_check
rs_expect "a reworded AGENTS preamble fails" 1 '^check-rules-sheet: "a: outside the rules" changed since'

# --update records a review; it never classes a new rule
rs_copy; rs_edit coding-rules.md 's/Never raise the limit\./Never raise it./'; rs_check --update
rs_expect "--update after a reworded rule puts the sheet back in step" 0 '^check-rules-sheet: in step '
rs_check
rs_expect "and a plain run then agrees" 0 '^check-rules-sheet: in step '
rs_copy; printf '\n### A brand new rule\n\nDo the new thing.\n' >>"$RS/operational-rules.md"; rs_check --update
rs_expect "--update does not class a new rule" 1 '^check-rules-sheet: "o: A brand new rule" is a full rule with no class'
rs_copy; printf '%s' "$(cat "$RS/scripts/rules-sheet.lock")" >"$RS/scripts/rules-sheet.lock"; rs_edit coding-rules.md 's/Never raise the limit\./Never raise it./'; rs_check --update
rs_expect "--update keeps a last lock line that has no newline" 0 '^check-rules-sheet: in step .* 53 rules classed\)$'
rs_copy; rs_edit operational-rules.md '/^### Pause signals stop work$/,/^### Ask before expanding scope$/{/^### Ask/!d;}'; rs_check --update
rs_expect "--update says which line it dropped" 0 '^check-rules-sheet: dropped "o: Pause signals stop work" from the lock' '^check-rules-sheet: in step '
rs_copy; rs_check --frobnicate
rs_expect "an unknown mode is exit 2" 2 '^usage: check-rules-sheet\.sh '
rs_copy; rm "$RS/operational-rules.md"; rs_check
rs_expect "a missing rule document is exit 2" 2 'operational-rules\.md is missing$'
rs_copy; : >"$RS/coding-rules.md"; : >"$RS/AGENTS.md.template"; : >"$RS/operational-rules.md"; rs_check
rs_expect "documents with no rules in them are not in step" 1 'is not a rule in the full documents'
if [ "$(id -u)" -ne 0 ]; then
  rs_copy; chmod 000 "$RS/scripts/rules-sheet.lock"; rs_check --update
  rs_expect "--update on a lock it cannot read is exit 2" 2 'rules-sheet\.lock cannot be read$'
  chmod 600 "$RS/scripts/rules-sheet.lock"
  if [ -s "$RS/scripts/rules-sheet.lock" ]; then rs_ok "and the lock is left as it was"; else : >"$HOOK_OUT"; rs_bad "and the lock is left as it was"; fi
  rs_copy; rs_edit coding-rules.md 's/Never raise the limit\./Never raise it./'; chmod 555 "$RS/scripts"; rs_check --update; chmod 755 "$RS/scripts"
  rs_expect "--update that cannot write the lock is exit 2" 2 'could not write .*rules-sheet\.lock$'
  # Unread, the document would look like one whose rules were all removed.
  rs_copy; chmod 000 "$RS/operational-rules.md"; rs_check --update
  rs_expect "--update with a rule document it cannot read is exit 2" 2 'operational-rules\.md cannot be read$'
  if [ "$(grep -c . "$RS/scripts/rules-sheet.lock")" -eq 53 ]; then rs_ok "and the lock keeps all 53 lines"; else : >"$HOOK_OUT"; rs_bad "and the lock keeps all 53 lines"; fi
else
  echo "  - SKIP: running as root, an unreadable file cannot be made"; SKIP=$((SKIP + 5))
fi
rs_copy; printf 'omit 0 o: A rule that was removed' >>"$RS/scripts/rules-sheet.lock"; rs_check
rs_expect "a stale last lock line with no newline is still read" 1 '^check-rules-sheet: scripts/rules-sheet\.lock lists "o: A rule that was removed"'
rs_copy; rm "$RS/scripts/rules-sheet.lock"; rs_check
rs_expect "a missing lock is exit 2, not a pass" 2 'rules-sheet\.lock is missing$'

# install and uninstall
fixture_repo RSI
fixture_install "$RSI" --python
if cmp -s "$RSI/rules-sheet.md" "$SCAFFOLD_DIR/rules-sheet.md" && grep -qE '^[0-9a-f]{64} [^ ]+ rules-sheet\.md$' "$RSI/.githooks/.scaffold-manifest" && [ ! -d "$RSI/.claude" ]; then
  rs_ok "a plain install writes rules-sheet.md and records it, with no Claude wiring"
else
  ls -a "$RSI" >"$HOOK_OUT"; rs_bad "a plain install writes rules-sheet.md and records it, with no Claude wiring"
fi
if grep -qF '](./rules-sheet.md)' "$RSI/AGENTS.md"; then rs_ok "AGENTS.md points at the sheet"; else : >"$HOOK_OUT"; rs_bad "AGENTS.md points at the sheet"; fi
( cd "$RSI" && "$SCAFFOLD_DIR/uninstall.sh" ) >"$HOOK_OUT" 2>&1
if [ -f "$RSI/rules-sheet.md" ] && grep -qE '^ +rules-sheet\.md$' "$HOOK_OUT"; then rs_ok "a safe uninstall keeps the sheet and names it"; else rs_bad "a safe uninstall keeps the sheet and names it"; fi
rm -rf "$RSI"; fixture_repo RSI; fixture_install "$RSI" --python
( cd "$RSI" && "$SCAFFOLD_DIR/uninstall.sh" --all ) >"$HOOK_OUT" 2>&1
if [ ! -e "$RSI/rules-sheet.md" ]; then rs_ok "uninstall --all removes it"; else rs_bad "uninstall --all removes it"; fi
rm -rf "$RSI" "$RS"
unset -f rs_ok rs_bad rs_copy rs_check rs_expect rs_edit
