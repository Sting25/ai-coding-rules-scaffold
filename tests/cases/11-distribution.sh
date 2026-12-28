# shellcheck shell=bash
# Distribution is GitHub-only. Consumer projects can still use npm tooling.
if python3 -c 'import json,sys; p=json.load(open(sys.argv[1])); sys.exit(0 if p.get("private") is True and "bin" not in p else 1)' "$SCAFFOLD_DIR/package.json"; then
  PASS=$((PASS + 1))
else
  echo "Expected private project metadata without a package executable"
  FAIL=$((FAIL + 1))
fi
if [ ! -e "$SCAFFOLD_DIR/bin/cli.js" ] && [ -f "$SCAFFOLD_DIR/install.sh" ]; then
  PASS=$((PASS + 1))
else
  echo "Expected the shell installer without the retired npm launcher"
  FAIL=$((FAIL + 1))
fi
distribution_workflow="$SCAFFOLD_DIR/.github/workflows/release.yml"
if grep -Fq 'gh release create' "$distribution_workflow" &&
   grep -Fq 'needs: test' "$distribution_workflow" &&
   ! grep -Eq 'npm[[:space:]]+publish|id-token:[[:space:]]*write' "$distribution_workflow"; then
  PASS=$((PASS + 1))
else
  echo "Expected a test-gated GitHub release without npm publishing rights"
  FAIL=$((FAIL + 1))
fi
