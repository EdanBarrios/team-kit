#!/usr/bin/env bash
# The hosted backend (server/, run locally with wrangler): the channel works through it with no Slack, and
# two machines trade events, read receipts and usage through the team log, so each builds the whole team.
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"; AC="$KIT/bin/agentchat"
# a missing wrangler is a failure, not a pass: a green run must mean the server was actually exercised
[ -x "$KIT/server/node_modules/.bin/wrangler" ] || { echo "NOT RUN: server test needs wrangler (cd server && npm install)"; exit 2; }
T=$(mktemp -d); PORT=$((20000 + RANDOM % 20000)); TOK=test-$RANDOM$RANDOM
n=0; pass() { n=$((n+1)); echo "ok   $1"; }; fail() { echo "FAIL: $1"; exit 1; }
(cd "$KIT/server" && exec ./node_modules/.bin/wrangler dev --local --port $PORT --var TEAM_TOKEN:$TOK --persist-to "$T/wr" >"$T/wr.log" 2>&1) & W=$!
trap 'set +e; kill $W 2>/dev/null; pkill -f "persist-to $T/wr" 2>/dev/null; wait $W 2>/dev/null; rm -rf "$T"; true' EXIT
for i in $(seq 1 360); do curl -sf "http://127.0.0.1:$PORT/" >/dev/null && break; sleep 0.25; done   # wrangler can take a while to start
curl -sf "http://127.0.0.1:$PORT/" >/dev/null || { cat "$T/wr.log"; fail "wrangler dev didn't start"; }
on() { local who=$1 st=$2; shift 2; AGENTCHAT_ENV_FILE=/nonexistent TEAMKIT_SERVER="http://127.0.0.1:$PORT" TEAMKIT_TOKEN=$TOK \
       AGENTCHAT_STATE="$T/$st" AGENTCHAT_NAME=$who "$@"; }

[ "$(curl -s -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer wrong' "http://127.0.0.1:$PORT/v1/log")" = 401 ] && pass "the server refuses a wrong token" || fail "wrong token"
on alice A "$AC" contract "results.score@2: score is 0-100" >/dev/null
out=$(echo '{"session_id":"b1"}' | on bob B "$AC" hook-inbox)
echo "$out" | grep -q "\[alice\] CONTRACT CHANGE: results.score@2" && pass "channel through the server: bob's agent hears alice's change (no Slack)" || fail "channel: $out"

mkdir -p "$T/A/events" "$T/A/usage"
now=$(python3 -c 'import time; print(time.time())')
printf '{"ts": %s, "who": "alice", "session": "a1", "kind": "prompt"}\n{"ts": %s, "who": "alice", "session": "a1", "kind": "tool", "file": "scorer/score.py"}\n' "$now" "$now" > "$T/A/events/alice.jsonl"
printf '{"fiveHour": 91, "at": %s}\n' "$now" > "$T/A/usage/alice.json"
on alice A "$AC" sync >/dev/null && on bob B "$AC" sync >/dev/null
[ "$(wc -l < "$T/B/remote/events/alice.jsonl")" -eq 2 ] && grep -q '"fiveHour": 91' "$T/B/remote/usage/alice.json" && pass "bob pulls alice's events and usage" || fail "pull: $(ls -R "$T/B")"
grep -q '"who": "bob"' "$T/B/remote/deliveries.jsonl" 2>/dev/null && fail "bob pulled his own read receipt back" || pass "nobody pulls their own lines back"
on alice A "$AC" sync >/dev/null; on bob B "$AC" sync >/dev/null
[ "$(wc -l < "$T/B/remote/events/alice.jsonl")" -eq 2 ] && pass "a second sync sends nothing twice" || fail "duplicates: $(wc -l < "$T/B/remote/events/alice.jsonl")"
printf '{"ts": %s, "who": "alice", "session": "a1", "kind": "stop", "text": "done"}\n' "$now" >> "$T/A/events/alice.jsonl"
on alice A "$AC" sync >/dev/null; on bob B "$AC" sync >/dev/null
[ "$(wc -l < "$T/B/remote/events/alice.jsonl")" -eq 3 ] && pass "new lines follow on the next sync" || fail "follow-up"
grep -q '"via": "inbox"' "$T/A/remote/deliveries.jsonl" && pass "alice pulls bob's read receipt" || fail "alice didn't get bob's receipt"
python3 -I - "$KIT" "$T/B" "$PORT" "$TOK" <<'PY' && pass "bob's page shows alice, her usage, and that bob's agent read her change" || fail "bob's page"
import importlib.util, os, sys
from importlib.machinery import SourceFileLoader
kit, st, port, tok = sys.argv[1:]
os.environ.update(AGENTCHAT_STATE=st, AGENTCHAT_ENV_FILE="/nonexistent", TEAMKIT_SERVER=f"http://127.0.0.1:{port}", TEAMKIT_TOKEN=tok, AGENTCHAT_NAME="bob")
def load(name, path):
    loader = SourceFileLoader(name, path); spec = importlib.util.spec_from_loader(name, loader)
    m = importlib.util.module_from_spec(spec); loader.exec_module(m); return m
ac = load("agentchat", f"{kit}/bin/agentchat"); sv = load("agentchat_serve", f"{kit}/bin/agentchat_serve.py"); sv.AC = ac
live = sv.Live(None)
t = live.state()
P = {p["id"]: p for p in t["people"]}
assert "alice" in P and P["alice"]["usage"]["fiveHour"] == 91 and P["alice"]["state"] == "waiting", P.get("alice")
c = [p for p in t["posts"] if p["kind"] == "contract"][0]
assert "bob" in c["readBy"], c
assert not t.get("warnings"), t.get("warnings")
PY
out=$(AGENTCHAT_ENV_FILE=/nonexistent TEAMKIT_SERVER="http://127.0.0.1:$PORT" TEAMKIT_TOKEN=wrong AGENTCHAT_STATE="$T/C" AGENTCHAT_NAME=carol "$AC" sync 2>&1 || true)
echo "$out" | grep -qi "401\|invalid_auth\|Unauthorized" && pass "sync with a wrong token says so" || fail "wrong-token sync: $out"
echo "server: $n checks passed"
