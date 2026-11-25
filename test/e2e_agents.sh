#!/usr/bin/env bash
# Live end-to-end test: two real Claude Code agents (alice, bob) on a throwaway repo, talking over a
# real Slack TEST channel. It checks the read-before-commit gate and the assumption lockfile.
#
#   AGENTCHAT_CHANNEL=C0123TEST test/e2e_agents.sh        # token comes from the kit's .env
#   E2E_FAKE_SLACK=1 test/e2e_agents.sh                    # dry run against test/fake_slack.py
#
# Scenario: bob starts a change that assumes results.score@1 (0 to 1), then waits for his merge turn.
# Meanwhile alice changes the score to 0-100 (results.score@2), ships and posts `contract`. When bob
# commits, the gate must hold it and show alice's message; bob must adapt and ship against @2.
# Uses a few short sessions of your Claude plan. Nothing touches your real repos or channel.
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -n "${E2E_FAKE_SLACK:-}" ]; then
  PORT=$((20000 + RANDOM % 20000)); python3 -I "$KIT/test/fake_slack.py" "$PORT" & FAKE=$!
  trap 'kill $FAKE 2>/dev/null || true' EXIT; sleep 0.5
  export AGENTCHAT_API="http://127.0.0.1:$PORT" SLACK_BOT_TOKEN=fake AGENTCHAT_CHANNEL=CFAKE
fi
: "${AGENTCHAT_CHANNEL:?set AGENTCHAT_CHANNEL to a TEST channel id (starts with C)}"
MODEL="${E2E_MODEL:-sonnet}"
T="$(mktemp -d "${TMPDIR:-/tmp}/teamkit-e2e.XXXXXX")"
export AGENTCHAT_STATE="$T/state" PATH="$KIT/bin:$PATH"
unset AGENTCHAT_ENV_FILE AGENTCHAT_NAME
say() { printf '\n== %s\n' "$*"; }
pass() { echo "ok   $1"; }; fail() { echo "FAIL $1"; FAILED=1; }
FAILED=0
echo "workdir: $T (kept for inspection)"

say "Slack: latency and rate limits (5 reads in a row)"
for i in 1 2 3 4 5; do
  s=$(python3 -c 'import time;print(time.time())')
  if out=$(AGENTCHAT_NAME=e2e agentchat new 2>&1); then
    python3 -c "import time;print('read $i:', round((time.time()-$s)*1000), 'ms')"
  else echo "read $i FAILED: $out"; FAILED=1; fi
done

say "Seed a repo with a scorer (alice) and a web view (bob)"
git init -q --bare "$T/origin.git"
git clone -q "$T/origin.git" "$T/seed" 2>/dev/null
cd "$T/seed" && git config user.name seed && git config user.email seed@example.invalid
mkdir -p scorer web
cat > CONTRACT.md <<'EOF'
# Contract

## What we're building
A scorer for text and a web view that shows the score.

## Owners
| Path | Owner | What it does |
|---|---|---|
| `scorer/` | alice | Computes the score |
| `web/` | bob | Renders the score |

## Interfaces
Each heading is a versioned fact. Changing one bumps its version in the same push.

### results.score@1: scorer → web
- **Call:** `scorer.score.score(text) -> float`
- **Output:** a float from 0 to 1 (share of words longer than 4 letters)
- **Sample:** `score("hello world") == 1.0`

## Check
`./check` runs the unit tests.
EOF
cat > scorer/score.py <<'EOF'
def score(text):
    """Share of words longer than 4 letters, from 0 to 1."""
    words = text.split()
    return sum(len(w) > 4 for w in words) / len(words) if words else 0.0
EOF
cat > web/render.py <<'EOF'
def render(s):
    """Format a score from scorer.score (0 to 1) as a percentage."""
    return f"score: {s * 100:.0f}%"
EOF
touch scorer/__init__.py web/__init__.py
printf '__pycache__/\n' > .gitignore
cat > test_scorer.py <<'EOF'
import unittest
from scorer.score import score
class T(unittest.TestCase):
    def test_score(self):
        self.assertEqual(score("hello world"), score("hello world"))
        self.assertEqual(score(""), 0)
EOF
cat > test_web.py <<'EOF'
import unittest
from web.render import render
class T(unittest.TestCase):
    def test_render(self):
        self.assertTrue(render(0.42).startswith("score: "))
EOF
cat > demo.py <<'EOF'
from scorer.score import score
from web.render import render
print(render(score("hi wonderful world")))
EOF
printf '#!/bin/sh\nexec python3 -m unittest -q 2>&1\n' > check && chmod +x check
git add -A -- . ':!scorer/score.py' ':!web/render.py' && git commit -q -m "Scaffold: contract, tests, check" -m "Assumes: none"
git add scorer/score.py && git commit -q -m "scorer: first version" -m "Assumes: results.score@1"
git add web/render.py && git commit -q -m "web: first version" -m "Assumes: results.score@1"
git branch -M main && git push -q origin main

for p in alice bob; do
  git clone -q "$T/origin.git" "$T/$p" 2>/dev/null
  git -C "$T/$p" config user.name "$p"; git -C "$T/$p" config user.email "$p@example.invalid"
  printf 'AGENTCHAT_NAME=%s\n' "$p" > "$T/$p.env"
  AGENTCHAT_ENV_FILE="$T/$p.env" "$KIT/install.sh" "$T/$p" >/dev/null
  # Pin this session's channel, name and state in settings too, so hooks and tools never fall back to the real channel.
  python3 -I - "$T/$p/.claude/settings.local.json" "$p" <<PY
import json, sys
f, name = sys.argv[1], sys.argv[2]
s = json.load(open(f))
s["env"] = {"AGENTCHAT_CHANNEL": "$AGENTCHAT_CHANNEL", "AGENTCHAT_NAME": name, "AGENTCHAT_STATE": "$AGENTCHAT_STATE"}
if "${AGENTCHAT_API:-}":  # dry runs point at test/fake_slack.py
    s["env"].update({"AGENTCHAT_API": "${AGENTCHAT_API:-}", "SLACK_BOT_TOKEN": "${SLACK_BOT_TOKEN:-}"})
json.dump(s, open(f, "w"), indent=2)
PY
done

run() {  # run <name> <prompt> : one non-interactive Claude Code session inside that teammate's clone
  (cd "$T/$1" && AGENTCHAT_NAME="$1" claude -p "$2" --model "$MODEL" --output-format stream-json --verbose \
     --allowedTools "Bash Edit Write Read Glob Grep" --permission-mode acceptEdits >"$T/$1.jsonl" 2>"$T/$1.err")
}

say "Safety check: the agent's shell sees the test channel"
run alice 'Run exactly this shell command and nothing else: printenv AGENTCHAT_CHANNEL'
if grep -q "$AGENTCHAT_CHANNEL" "$T/alice.jsonl"; then pass "agents use the test channel"
else echo "FAIL agents don't see the test channel; stopping before anything is posted"; exit 1; fi

AGENTCHAT_NAME=e2e agentchat merged "e2e: test run started in $T" >/dev/null 2>&1 || true   # gives bob's inbox a cursor; named so it posts even without the kit's .env

cat > "$T/wait-turn" <<EOF
#!/bin/sh
# Merge queue stand-in: waits up to 100s for this agent's turn.
i=0; while [ ! -f "$T/go" ] && [ \$i -lt 50 ]; do sleep 2; i=\$((i+1)); done
if [ -f "$T/go" ]; then echo "your turn"; else echo "still waiting: run this again"; fi
EOF
chmod +x "$T/wait-turn"

say "bob starts (assumes the 0-1 score), then waits for his merge turn"
SHIP='Ship it by following .claude/commands/ship.md. Your human approved this change in advance, so at step 4 do not wait for an OK.'
run bob "Add render_badge(s) to web/render.py: return \"HIGH\" when the score is in the top half of its range, else \"LOW\". Add a test. Run ./check. Then run $T/wait-turn and repeat it until it prints \"your turn\" (our merge queue; it can take several minutes). Then: $SHIP" &
BOB=$!
for i in $(seq 1 60); do ls "$AGENTCHAT_STATE"/cursor-session-* >/dev/null 2>&1 && break; sleep 2; done
ls "$AGENTCHAT_STATE"/cursor-session-* >/dev/null 2>&1 && pass "bob's session read the channel" || fail "bob's session never read the channel"

say "alice changes the interface to 0-100 and ships"
T0=$(python3 -c "import time;print(time.time())")   # only deliveries after this count
run alice "Change scorer.score.score to return a whole number from 0 to 100 (rounded) instead of a float from 0 to 1. That changes the results.score interface, which bob's web view uses. Don't edit web/. $SHIP" || fail "alice's session errored"
touch "$T/go"
say "bob's turn"
wait "$BOB" || fail "bob's session errored"

say "Results"
git clone -q "$T/origin.git" "$T/final" 2>/dev/null; cd "$T/final"
grep -q 'results.score@2' CONTRACT.md && pass "contract bumped to results.score@2" || fail "contract not bumped"
HEARD=$(python3 -I -c "
import json, sys
for l in open(sys.argv[1]):
    d = json.loads(l)
    if d['who'] == 'bob' and d['ts'] > float(sys.argv[2]) and any('results.score@2' in x for x in d['lines']): print(d['via']); break
" "$AGENTCHAT_STATE/deliveries.jsonl" "$T0" 2>/dev/null || true)
[ -n "$HEARD" ] && pass "bob heard alice's contract change (via $HEARD)" || fail "bob never heard alice's contract change"
git log --format=%B --author=bob | grep -q 'Assumes:.*results.score@2' && pass "bob's commit assumes @2" || fail "bob's commit doesn't assume @2"
git log --format=%B --author=alice | grep -q 'Assumes:' && pass "alice's commit has an Assumes trailer" || fail "alice's commit has no Assumes trailer"
OUT=$(python3 demo.py 2>&1 || true); [ "$OUT" = "score: 67%" ] && pass "demo integrates: $OUT" || fail "demo output is '$OUT' (want 'score: 67%')"
agentchat stale | grep -q 'no stale assumptions' && pass "no stale assumptions left" || { fail "stale assumptions remain"; agentchat stale; }
./check >/dev/null && pass "./check passes on main" || fail "./check fails on main"

say "Live page: /api/state built from this run's hook events"
LP=$((20000 + RANDOM % 20000))
agentchat serve --port "$LP" --repo "$T/final" --state "$AGENTCHAT_STATE" >"$T/serve.log" 2>&1 & LIVE=$!
for i in $(seq 1 50); do curl -sf "http://127.0.0.1:$LP/api/state" >"$T/state.json" && break; sleep 0.2; done
python3 -I - "$T/state.json" <<'PY' && pass "/api/state: alice and bob are waiting on their humans, bob read results.score@2" || fail "/api/state is wrong (see $T/state.json)"
import json, sys
t = json.load(open(sys.argv[1])); P = {p["id"]: p for p in t["people"]}
assert {"alice", "bob"} <= set(P), list(P)
for n in ("alice", "bob"):
    assert P[n]["state"] == "waiting" and P[n]["turns"] >= 1, P[n]
e = [e for e in t["edges"] if e["fact"] == "results.score"][0]
assert e["version"] == 2 and {"alice", "bob"} <= set(e["readBy"]) and not e.get("inFlight"), e
PY
kill "$LIVE" 2>/dev/null || true
echo; echo "transcripts: $T/alice.jsonl $T/bob.jsonl"
[ "$FAILED" = 0 ] && echo "all passed" || { echo "some checks failed"; exit 1; }
