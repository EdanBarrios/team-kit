#!/usr/bin/env bash
# Every automated suite, with its output kept: prints a summary and writes docs/evidence/tests-<time>.txt.
# The live-agent runs (test/e2e_agents.sh, test/mock_hackathon.sh) use your Claude plan and aren't included.
set -uo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$KIT"
OUT="docs/evidence/tests-$(date +%Y%m%d-%H%M).txt"; mkdir -p docs/evidence
{ echo "team-kit test run, $(date '+%Y-%m-%d %H:%M'), commit $(git rev-parse --short HEAD)$(git diff --quiet || echo ' (plus uncommitted changes)')"
  echo "python $(python3 --version 2>&1 | cut -d' ' -f2), node $(node --version 2>/dev/null), wrangler $(server/node_modules/.bin/wrangler --version 2>/dev/null | tail -1)"; echo; } > "$OUT"
bad=0
for t in test.sh test_team_status.sh test_stale_upstream.sh test_changes.sh test_map.sh test_stats.sh test_branch.sh test_server.sh; do
  s=$(date +%s); log=$(bash "test/$t" 2>&1); rc=$?
  n=$(grep -cE '^ok|checks passed|^all passed' <<<"$log")
  st=$([ $rc = 0 ] && echo PASS || echo FAIL); [ $rc = 0 ] || bad=1
  printf '%-26s %s  (%ss)\n' "$t" "$st" "$(( $(date +%s) - s ))" | tee -a "$OUT"
  { echo "--- $t (exit $rc)"; echo "$log"; echo; } >> "$OUT.log"
done
cat "$OUT.log" >> "$OUT"; rm -f "$OUT.log"
echo "full output: $OUT"
exit $bad
