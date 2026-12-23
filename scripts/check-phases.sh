#!/usr/bin/env bash
# Blocks promotion while any multi-phase plan in docs/plans/ is unfinished.
# A plan is finished only when it has a line "Status: complete" and no
# unchecked "- [ ]" items. Archive finished plans in docs/plans/archive/.
set -euo pipefail

shopt -s nullglob
failed=0
for plan in docs/plans/*.md; do
  [ "$(basename "$plan")" = "README.md" ] && continue
  status=$(grep -iE '^status:' "$plan" | head -1 | sed -E 's/^[Ss]tatus:[[:space:]]*//' | tr -d '[:space:]' | tr 'A-Z' 'a-z' || true)
  open=$(grep -cE '^[[:space:]]*[-*] \[ \]' "$plan" || true)
  if [ "$status" != "complete" ] || [ "$open" -gt 0 ]; then
    echo "::error file=$plan::Plan not finished (status='${status:-missing}', unchecked items: $open). Finish all phases before promoting to rc."
    failed=1
  fi
done
[ "$failed" -eq 0 ] && echo "Phase gate passed: no unfinished plans."
exit "$failed"
