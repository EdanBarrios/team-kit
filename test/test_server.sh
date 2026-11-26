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
# lost reply: the server stored alice's push but she never heard back, so her offsets weren't saved and she
# sends the same lines again. They must not land twice.
python3 -I -c 'import json,sys; f=sys.argv[1]; s=json.load(open(f)); s["offsets"]={}; json.dump(s, open(f,"w"))' "$T/A/sync.json"
on alice A "$AC" sync >/dev/null; on bob B "$AC" sync >/dev/null
[ "$(wc -l < "$T/B/remote/events/alice.jsonl")" -eq 3 ] && pass "a push resent after a lost reply isn't stored twice" || fail "resend duplicated: $(wc -l < "$T/B/remote/events/alice.jsonl") lines"
# a file that was replaced (it shrank) reuses byte offsets, but its new lines are new: they must still go through
printf '{"ts": %s, "who": "alice", "session": "a2", "kind": "prompt"}\n' "$now" > "$T/A/events/alice.jsonl"
on alice A "$AC" sync >/dev/null; on bob B "$AC" sync >/dev/null
[ "$(wc -l < "$T/B/remote/events/alice.jsonl")" -eq 4 ] && pass "a replaced file's new lines aren't mistaken for resends" || fail "replaced file: $(wc -l < "$T/B/remote/events/alice.jsonl") lines"
# a pull that died after appending but before saving its cursor: the next sync cuts the partial append back
python3 -I - "$T/B" "$PORT" "$TOK" <<'PY'
import json, os, sys, urllib.request
st, port, tok = sys.argv[1:]; f = f"{st}/remote/events/alice.jsonl"; sf = f"{st}/sync.json"
req = urllib.request.Request(f"http://127.0.0.1:{port}/v1/log?after=0&limit=5000", headers={"Authorization": f"Bearer {tok}"})
seq = [it["seq"] for it in json.load(urllib.request.urlopen(req))["items"] if it["data"].get("session") == "a2"][-1]
# the state a pull leaves if it dies after appending alice's a2 line: size recorded before it, cursor before it
lines = open(f).read().splitlines(True); assert '"a2"' in lines[-1], lines[-1]
s = json.load(open(sf)); s["pending"] = {"remote/events/alice.jsonl": os.path.getsize(f) - len(lines[-1].encode())}
s["cursor"] = seq - 1; json.dump(s, open(sf, "w"))
PY
on bob B "$AC" sync >/dev/null
[ "$(wc -l < "$T/B/remote/events/alice.jsonl")" -eq 4 ] && ! grep -q pending "$T/B/sync.json" && pass "an interrupted pull is undone, then re-pulled once" || fail "interrupted pull: $(wc -l < "$T/B/remote/events/alice.jsonl") lines"
# a channel backlog bigger than one history page, through the server's history (newest first, has_more, latest)
for i in $(seq 1 250); do on alice A "$AC" merged "m$i" >/dev/null; done
out=$(echo '{"session_id":"b1"}' | on bob B "$AC" hook-inbox | grep '^- ')
[ "$(echo "$out" | wc -l | tr -d ' ')" = 250 ] && [ "$(echo "$out" | head -1)" = "- [alice] MERGED: m1" ] && [ "$(echo "$out" | tail -1)" = "- [alice] MERGED: m250" ] \
  && pass "bob reads a 250-message backlog through the server in full, in order" || fail "server backlog: $(echo "$out" | wc -l) lines"
out=$(AGENTCHAT_ENV_FILE=/nonexistent TEAMKIT_SERVER="http://127.0.0.1:$PORT" TEAMKIT_TOKEN=wrong AGENTCHAT_STATE="$T/C" AGENTCHAT_NAME=carol "$AC" sync 2>&1 || true)
echo "$out" | grep -qi "401\|invalid_auth\|Unauthorized" && pass "sync with a wrong token says so" || fail "wrong-token sync: $out"

# per-person tokens: the server, not the sender, says who posted a message or an event
U="http://127.0.0.1:$PORT"
ATOK=$(on edan E "$AC" member add alice 2>/dev/null | sed -n 's/^TEAMKIT_TOKEN=//p')
[ "${ATOK#tkm_}" != "$ATOK" ] && pass "the admin token mints a member token" || fail "member add: '$ATOK'"
asA() { local who=$1; shift; on "$who" MA env TEAMKIT_TOKEN="$ATOK" "$@"; }
on edan E "$AC" member list | grep -qx alice && pass "member list shows alice" || fail "member list"
asA alice "$AC" merged "web: on her own token" >/dev/null || fail "member post"
curl -s -H "Authorization: Bearer $TOK" "$U/api/conversations.history?limit=1" | python3 -I -c 'import json,sys; m=json.load(sys.stdin)["messages"][0]; assert m["text"]=="[alice] MERGED: web: on her own token" and m["verified"] is True, m' \
  && pass "a member's post is marked verified" || fail "verified post"
out=$(asA bob "$AC" merged "spoofed" 2>&1; echo "rc=$?"); echo "$out" | grep -q "name_mismatch" && ! echo "$out" | grep -q "rc=0" && pass "alice's token can't post as bob" || fail "spoof post: $out"
curl -s -H "Authorization: Bearer $ATOK" -H 'Content-Type: application/json' -d '{"text":"hello"}' "$U/api/chat.postMessage" >/dev/null
curl -s -H "Authorization: Bearer $TOK" "$U/api/conversations.history?limit=1" | grep -q '"text":"\[alice\] hello"' && pass "a member post with no name gets hers" || fail "unprefixed post"
curl -s -H "Authorization: Bearer $TOK" -H 'Content-Type: application/json' -d '{"text":"[alice] shared"}' "$U/api/chat.postMessage" >/dev/null
curl -s -H "Authorization: Bearer $TOK" "$U/api/conversations.history?limit=1" | grep -q '"verified":false' && pass "a shared-token post is marked unverified" || fail "unverified post"
mkdir -p "$T/MA/events"; printf '{"ts": %s, "who": "mallory", "session": "m9", "kind": "prompt"}\n' "$now" > "$T/MA/events/mallory.jsonl"
asA alice "$AC" sync >/dev/null && on bob B "$AC" sync >/dev/null
grep -q '"session": "m9"' "$T/B/remote/events/alice.jsonl" && [ ! -e "$T/B/remote/events/mallory.jsonl" ] && pass "a member's events carry her name, whatever the line says" || fail "event who: $(ls "$T/B/remote/events")"
[ "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $ATOK" "$U/v1/members")" = 403 ] && pass "a member token can't manage members" || fail "member managed members"
on edan E "$AC" member require on >/dev/null
out=$(on carol C "$AC" merged "x" 2>&1; echo "rc=$?"); echo "$out" | grep -q "members_only" && ! echo "$out" | grep -q "rc=0" && asA alice "$AC" merged "still works" >/dev/null \
  && pass "require on: the shared token can't post, members still can" || fail "require on: $out"
on edan E "$AC" member require off >/dev/null; on carol C "$AC" merged "back" >/dev/null && pass "require off: the shared token works again" || fail "require off"
on edan E "$AC" member rm alice >/dev/null
out=$(asA alice "$AC" merged "after rm" 2>&1; echo "rc=$?"); echo "$out" | grep -q "invalid_auth" && ! echo "$out" | grep -q "rc=0" && pass "a removed member's token stops working" || fail "rm: $out"
echo "server: $n checks passed"
