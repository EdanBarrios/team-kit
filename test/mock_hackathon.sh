#!/usr/bin/env bash
# Mock hackathon: three real Claude Code agents (edan, keon, brendan), each as if on its own laptop (its
# own clone and state dir), coordinating through team-kit's server (run locally with wrangler, so nothing
# lands on the deployed one). A real `agentchat serve` shows it all at http://127.0.0.1:8770 while it runs.
#
#   test/mock_hackathon.sh                 # about 10-15 minutes; uses a few sessions of your Claude plan
#   E2E_MODEL=haiku test/mock_hackathon.sh # cheaper
#   MOCK_KEEP=1 ...                        # keep the page up afterwards even when not run from a terminal
#   MOCK_NO_FALLBACK=1 ...                 # a person must answer keon's question on the page (no scripted answer)
# Every run writes its evidence (timeline, commits, checks) to docs/evidence/mock-<time>.md.
#
# The story:
#   1. All three build at once: edan the scorer, keon an API on top of it, brendan the web view.
#   2. edan changes the score from 0-1 to 0-100 (results.score@2) and posts the contract change.
#   3. keon's agent gets stuck on a product question and asks edan (a Human Task on edan's page). Answer
#      it from the page within 3 minutes, or the script answers as edan (the evidence says which).
#   4. brendan's agent ships late: the gate holds its commit until it has read the change; it adapts.
# Then it checks the result like test/e2e_agents.sh and leaves the page up until you press Ctrl-C.
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
[ -x "$KIT/server/node_modules/.bin/wrangler" ] || { echo "run npm install in server/ first"; exit 1; }
MODEL="${E2E_MODEL:-sonnet}"; VIEW_PORT="${MOCK_PORT:-8770}"
T="$(mktemp -d "${TMPDIR:-/tmp}/teamkit-mock.XXXXXX")"
WPORT=$((20000 + RANDOM % 20000)); TOK="mock-$RANDOM$RANDOM"
export PATH="$KIT/bin:$PATH" TEAMKIT_SERVER="http://127.0.0.1:$WPORT" TEAMKIT_TOKEN="$TOK"
export AGENTCHAT_DEADLINE="$(date -v+90M +%H:%M 2>/dev/null || date -d '+90 min' +%H:%M)" AGENTCHAT_EVENT="Mock Hackathon"
unset AGENTCHAT_NAME AGENTCHAT_STATE SLACK_BOT_TOKEN AGENTCHAT_CHANNEL AGENTCHAT_API
say() { printf '\n== %s  (%s)\n' "$*" "$(date +%H:%M:%S)"; }
FAILED=0; pass() { echo "ok   $1" | tee -a "$T/results.txt"; }; fail() { echo "FAIL $1" | tee -a "$T/results.txt"; FAILED=1; }
PIDS=()
cleanup() { set +e; for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null; done; pkill -f "persist-to $T/wr" 2>/dev/null; }
trap cleanup EXIT
echo "workdir: $T (kept for inspection)"

say "Team server (local wrangler)"
(cd "$KIT/server" && exec ./node_modules/.bin/wrangler dev --local --port $WPORT --var TEAM_TOKEN:$TOK --persist-to "$T/wr" >"$T/wrangler.log" 2>&1) & PIDS+=($!)
for i in $(seq 1 360); do curl -sf "$TEAMKIT_SERVER/" >/dev/null && break; sleep 0.25; done
curl -sf "$TEAMKIT_SERVER/" >/dev/null || { cat "$T/wrangler.log"; echo "wrangler dev didn't start"; exit 1; }

say "Seed the project: Quote Board (scorer, api, web)"
git init -q --bare "$T/origin.git"; git clone -q "$T/origin.git" "$T/seed" 2>/dev/null
cd "$T/seed" && git config user.name seed && git config user.email seed@example.invalid
mkdir -p scorer api web
cat > CONTRACT.md <<'EOF'
# Contract

## What we're building
Quote Board: score short quotes for punchiness, rank them through a small API, and show the top ones.

## Owners
| Path | Owner | What it does |
|---|---|---|
| `scorer/` | edan | Scores a quote |
| `api/` | keon | Ranks quotes using the scorer |
| `web/` | brendan | Renders the top quotes |

## Interfaces
Each heading is a versioned fact. Changing one bumps its version in the same push.

### results.score@1: scorer → api
- **Call:** `scorer.score.score(text) -> float`
- **Output:** a float from 0 to 1 (share of words longer than 4 letters)

### api.top@1: api → web
- **Call:** `api.rank.top(quotes, n) -> list[dict]`
- **Output:** up to n dicts `{"text": str, "score": <results.score>}`, best first

## Check
`./check` runs the unit tests.
EOF
cat > scorer/score.py <<'EOF'
def score(text):
    """Share of words longer than 4 letters, from 0 to 1."""
    words = text.split()
    return sum(len(w) > 4 for w in words) / len(words) if words else 0.0
EOF
cat > api/rank.py <<'EOF'
from scorer.score import score


def top(quotes, n):
    """Up to n quotes as {"text", "score"}, best first."""
    rows = [{"text": q, "score": score(q)} for q in quotes]
    return sorted(rows, key=lambda r: -r["score"])[:n]
EOF
cat > web/render.py <<'EOF'
def render(rows):
    """One line per quote: the score as a percentage (scores are 0 to 1), then the text."""
    return "\n".join(f"{r['score'] * 100:3.0f}%  {r['text']}" for r in rows)
EOF
touch scorer/__init__.py api/__init__.py web/__init__.py
printf '__pycache__/\n' > .gitignore
cat > test_all.py <<'EOF'
import unittest
from scorer.score import score
from api.rank import top
from web.render import render
class T(unittest.TestCase):
    def test_score(self): self.assertEqual(score(""), 0)
    def test_top(self): self.assertEqual(len(top(["a b", "c d e"], 1)), 1)
    def test_render(self): self.assertIn("%", render([{"text": "x", "score": 0.5}]))
EOF
cat > demo.py <<'EOF'
from api.rank import top
from web.render import render
print(render(top(["Simplicity is prerequisite for reliability", "Talk is cheap", "Ship small things often"], 2)))
EOF
printf '#!/bin/sh\nexec python3 -m unittest -q 2>&1\n' > check && chmod +x check
git add -A -- . ':!scorer/score.py' ':!api/rank.py' ':!web/render.py' && git commit -q -m "Scaffold: contract, tests, check" -m "Assumes: none"
git add scorer/score.py && git commit -q -m "scorer: first version" -m "Assumes: results.score@1"
git add api/rank.py && git commit -q -m "api: first version" -m "Assumes: results.score@1, api.top@1"
git add web/render.py && git commit -q -m "web: first version" -m "Assumes: api.top@1, results.score@1"
git branch -M main && git push -q origin main

for p in edan keon brendan; do
  git clone -q "$T/origin.git" "$T/$p" 2>/dev/null
  git -C "$T/$p" config user.name "$p"; git -C "$T/$p" config user.email "$p@example.invalid"
  mkdir -p "$T/state-$p"
  printf 'AGENTCHAT_NAME=%s\nTEAMKIT_SERVER=%s\nTEAMKIT_TOKEN=%s\n' "$p" "$TEAMKIT_SERVER" "$TOK" > "$T/$p.env"
  AGENTCHAT_ENV_FILE="$T/$p.env" AGENTCHAT_STATE="$T/state-$p" "$KIT/install.sh" "$T/$p" >/dev/null
  # pin everything in the session's settings, so no hook ever falls back to the kit's real .env
  python3 -I - "$T/$p/.claude/settings.local.json" "$p" "$T" <<'PY'
import json, sys
f, name, T = sys.argv[1:]
s = json.load(open(f))
env = dict(l.split("=", 1) for l in open(f"{T}/{name}.env").read().split())
s["env"] = {**env, "AGENTCHAT_STATE": f"{T}/state-{name}", "AGENTCHAT_ENV_FILE": f"{T}/{name}.env"}
s.pop("statusLine", None)
json.dump(s, open(f, "w"), indent=2)
PY
  # each "laptop" syncs with the team server every 3s, as its status line would
  (while true; do AGENTCHAT_ENV_FILE="$T/$p.env" AGENTCHAT_STATE="$T/state-$p" agentchat sync >/dev/null 2>&1; sleep 3; done) & PIDS+=($!)
done

say "The page: edan's view, synced from the team server"
git clone -q "$T/origin.git" "$T/watch" 2>/dev/null
mkdir -p "$T/state-view"
(cd "$T/watch" && AGENTCHAT_ENV_FILE="$T/edan.env" AGENTCHAT_STATE="$T/state-view" exec agentchat serve --port "$VIEW_PORT" >"$T/serve.log" 2>&1) & PIDS+=($!)
for i in $(seq 1 50); do curl -sf "http://127.0.0.1:$VIEW_PORT/api/state" >/dev/null && break; sleep 0.2; done
echo "open http://127.0.0.1:$VIEW_PORT  (it updates every 2s)"
(while true; do curl -sf "http://127.0.0.1:$VIEW_PORT/api/state" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)))" >> "$T/timeline.jsonl" 2>/dev/null; sleep 5; done) & PIDS+=($!)

run() {  # run <name> <prompt>: one non-interactive Claude Code session in that teammate's clone
  (cd "$T/$1" && AGENTCHAT_NAME="$1" AGENTCHAT_STATE="$T/state-$1" AGENTCHAT_ENV_FILE="$T/$1.env" \
     claude -p "$2" --model "$MODEL" --output-format stream-json --verbose \
     --allowedTools "Bash Edit Write Read Glob Grep" --permission-mode acceptEdits >>"$T/$1.jsonl" 2>>"$T/$1.err")
}
SHIP='Ship it by following .claude/commands/ship.md. Your human approved this in advance, so at step 4 do not wait for an OK.'
cat > "$T/wait-for" <<EOF
#!/bin/sh
# Stand-in for "wait until your teammate is done": waits up to 100s for a flag file.
i=0; while [ ! -f "$T/\$1" ] && [ \$i -lt 50 ]; do sleep 2; i=\$((i+1)); done
if [ -f "$T/\$1" ]; then echo "go"; else echo "still waiting: run this again"; fi
EOF
chmod +x "$T/wait-for"

say "1. All three build at once"
run edan "In scorer/score.py, ignore punctuation when counting word length (so 'reliability,' counts as 11 letters). Add a test. $SHIP" & E1=$!
run keon "In api/rank.py, make top() drop duplicate quotes (same text after trimming) before ranking. Add a test. $SHIP" & K1=$!
run brendan "In web/render.py, add render_html(rows) that returns a <ul> with one <li> per quote, the score as a percentage like render() does. Add a test. Then run $T/wait-for edan-done and repeat it until it prints go (edan is changing the score format first). Then make sure render and render_html match the score format in CONTRACT.md as it is then. $SHIP" & B1=$!
wait $E1 || fail "edan's first session errored"

say "2. edan changes the score to 0-100 (results.score@2)"
run edan "Change scorer.score.score to return a whole number from 0 to 100 (rounded) instead of a float from 0 to 1. That changes results.score, which keon's api passes through to brendan's web view. Don't edit api/ or web/: brendan's agent is standing by to update web/ as soon as your contract change lands, which is the plan your human agreed to. $SHIP" || fail "edan's contract change errored"
touch "$T/edan-done"
wait $K1 || fail "keon's first session errored"

say "3. keon's agent gets stuck and asks edan (answer it on the page)"
run keon "Product question before you change anything: should api.rank.top() break ties in score by shorter text first, or by original order? You can't decide this yourself. Ask edan with: agentchat blocked edan \"<your question>\". Then stop and report that you're waiting." || fail "keon's question session errored"
echo "A Human Task is waiting for edan at http://127.0.0.1:$VIEW_PORT. Answer it there within 3 minutes, or the script answers."
ANSWERED=""
for i in $(seq 1 90); do
  if AGENTCHAT_ENV_FILE="$T/edan.env" AGENTCHAT_STATE="$T/state-view" python3 -I -c "
import json, sys
ms = json.load(open(sys.argv[1])).get('messages', [])
sys.exit(0 if any(m['line'].lower().startswith('[edan (human)]') for m in ms) else 1)" "$T/state-view/channel.json" 2>/dev/null; then ANSWERED=page; break; fi
  sleep 2
done
if [ -z "$ANSWERED" ] && [ -n "${MOCK_NO_FALLBACK:-}" ]; then
  fail "nobody answered keon's question on the page"; ANSWERED=nobody
fi
if [ -z "$ANSWERED" ]; then
  curl -sf -H 'Content-Type: application/json' -d '{"text":"@keon: shorter text first, then original order."}' "http://127.0.0.1:$VIEW_PORT/api/post" >/dev/null
  ANSWERED=script
fi
[ "$ANSWERED" != nobody ] && pass "edan answered keon's question (from the $ANSWERED)"
run keon "Your teammate's answer to your question about ties is in the team messages you've been shown. Implement it in api.rank.top() with a test. $SHIP" || fail "keon's tie-break session errored"

say "4. brendan ships last"
wait $B1 || fail "brendan's session errored"

say "Results"
git clone -q "$T/origin.git" "$T/final" 2>/dev/null; cd "$T/final"
grep -q 'results.score@2' CONTRACT.md && pass "contract bumped to results.score@2" || fail "contract not bumped"
python3 -c "from scorer.score import score; s = score('Simplicity is prerequisite for reliability'); assert isinstance(s, int) and 1 < s <= 100, s" 2>/dev/null \
  && pass "edan shipped the 0-100 scorer" || fail "the scorer on main still isn't 0-100 (edan's change didn't ship)"
OUT=$(python3 demo.py 2>&1 || true); grep -qE '^ *[0-9]{1,3}%' <<<"$OUT" && ! grep -qE '[0-9]{4,}%' <<<"$OUT" && pass "demo integrates: $(echo "$OUT" | head -1)" || fail "demo output is wrong: $OUT"
./check >/dev/null && pass "./check passes on main" || fail "./check fails on main"
STALE=$(AGENTCHAT_ENV_FILE=/nonexistent agentchat stale); grep -q 'no stale assumptions' <<<"$STALE" && pass "no stale assumptions left" || { fail "stale assumptions remain"; echo "$STALE"; }
LOG=$(git log --format='%an %s'); grep -qi "^brendan" <<<"$LOG" && pass "brendan shipped" || fail "brendan never shipped"
HELD=$(cat "$T"/state-*/events/*.jsonl 2>/dev/null | grep -c '"kind": "held"' || true)
echo "info: the gate held $HELD commit(s)" | tee -a "$T/results.txt"
sleep 6
curl -sf "http://127.0.0.1:$VIEW_PORT/api/state" > "$T/state.json"
python3 -I - "$T/state.json" <<'PY' && pass "the page (edan's laptop) shows all three, the change everyone read, and merges" || fail "the page is wrong (see $T/state.json)"
import json, sys
t = json.load(open(sys.argv[1])); P = {p["id"] for p in t["people"]}
assert {"edan", "keon", "brendan"} <= P, P
e = [e for e in t["edges"] if e["fact"] == "results.score"][0]
assert e["version"] == 2, e
assert t["stats"]["merges"]["total"] >= 4, t["stats"]["merges"]["total"]
assert any(c["kind"] == "contract" for c in t["changes"]), [c["kind"] for c in t["changes"]]
PY
echo; echo "transcripts: $T/{edan,keon,brendan}.jsonl"
mkdir -p "$KIT/docs/evidence"; EV="$KIT/docs/evidence/mock-$(date +%Y%m%d-%H%M).md"
python3 -I "$KIT/test/mock_evidence.py" "$T" "$MODEL" > "$EV" && echo "evidence: $EV"
[ "$FAILED" = 0 ] && echo "all passed" || echo "some checks failed"
if [ -t 0 ] || [ -n "${MOCK_KEEP:-}" ]; then echo "The page stays up at http://127.0.0.1:$VIEW_PORT. Ctrl-C to stop."; while true; do sleep 60; done; fi
[ "$FAILED" = 0 ]
