#!/usr/bin/env bash
# End-to-end test of the kit against a fake Slack. No token, touches nothing outside a temp dir.
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"; AC="$KIT/bin/agentchat"
T="$(mktemp -d)"; PORT=$((20000 + RANDOM % 20000))
python3 -I "$KIT/test/fake_slack.py" "$PORT" & SRV=$!; trap 'kill $SRV 2>/dev/null; wait $SRV 2>/dev/null || true; rm -rf "$T"' EXIT; sleep 0.5
export AGENTCHAT_API="http://127.0.0.1:$PORT" AGENTCHAT_STATE="$T/state" SLACK_BOT_TOKEN=x AGENTCHAT_CHANNEL=C1
pass() { echo "ok   $1"; }; fail() { echo "FAIL $1"; exit 1; }

# install into a throwaway repo (PATH without ~/.local/bin so no symlink is made)
git init -q "$T/proj"; printf 'AGENTCHAT_NAME=bob\n' > "$T/env"
inst() { AGENTCHAT_ENV_FILE="$T/env" PATH=/usr/bin:/bin:$(dirname "$(command -v python3)") "$KIT/install.sh" "$T/proj" >/dev/null; }
inst; inst  # re-run must be safe
P="$T/proj"
python3 -I -c "import json,sys; h=json.load(open(sys.argv[1]))['hooks']; assert len(h['UserPromptSubmit'])==1 and len(h['PreToolUse'])==1 and len(h['PostToolUse'])==1 and 'Bash' in h['PreToolUse'][0]['matcher']" "$P/.claude/settings.local.json" && pass "install is idempotent" || fail "install is idempotent"
[ "$(readlink "$P/.claude/CLAUDE.md")" = "$KIT/claude/team.md" ] && grep -qF "Read \`CONTRACT.md\` first" "$P/.claude/CLAUDE.md" && pass "team rules + event knowledge linked as .claude/CLAUDE.md" || fail "team rules + event knowledge linked as .claude/CLAUDE.md"
[ -L "$P/.claude/skills/archil" ] && [ -f "$P/.claude/skills/archil/SKILL.md" ] && [ ! -e "$P/.claude/skills/meta-model-api" ] && [ -L "$P/.claude/commands/ship.md" ] && pass "skills and commands symlinked" || fail "skills and commands symlinked"
[ -f "$P/CONTRACT.md" ] && [ ! -e "$P/CLAUDE.md" ] && pass "only CONTRACT.md lands in the repo" || fail "only CONTRACT.md lands in the repo"
[ "$(grep -c '(team-kit)' "$P/CLAUDE.local.md")" = 1 ] && grep -q "You work for \*\*bob\*\*" "$P/CLAUDE.local.md" && pass "CLAUDE.local.md names the human, once after re-install" || fail "CLAUDE.local.md names the human, once after re-install"
echo "my own note" >> "$P/CLAUDE.local.md"; inst; grep -qx "my own note" "$P/CLAUDE.local.md" && [ "$(grep -c '(team-kit)' "$P/CLAUDE.local.md")" = 1 ] && pass "re-install keeps personal notes" || fail "re-install keeps personal notes"
(cd "$P" && git add -A && [ "$(git diff --cached --name-only)" = "CONTRACT.md" ]) && pass "git sees nothing from the kit but CONTRACT.md" || fail "git sees nothing from the kit but CONTRACT.md"
(cd "$P" && git reset -q)

# posting
AGENTCHAT_NAME=alice "$AC" merged "verifier: scores diffs" | grep -q "posted: \[alice\] MERGED: verifier: scores diffs" && pass "merged" || fail "merged"
AGENTCHAT_NAME=alice "$AC" blocked bob "need /score schema" >/dev/null && pass "blocked" || fail "blocked"
AGENTCHAT_NAME=alice "$AC" touched bob "renamed score() arg" | grep -q "TOUCHED bob's area: renamed score() arg" && pass "touched" || fail "touched"
"$AC" bogus 2>/dev/null && fail "bad usage should exit nonzero" || pass "bad usage rejected"
curl -s "$AGENTCHAT_API/_human?text=lunch%20is%20here" >/dev/null

# inbox hook: first prompt sees backlog, labels humans, hides own posts, second prompt sees only new
AGENTCHAT_NAME=bob "$AC" merged "bob's own post" >/dev/null
OUT=$(echo '{"session_id":"s1"}' | AGENTCHAT_NAME=bob "$AC" hook-inbox)
echo "$OUT" | grep -q "BLOCKED on bob: need /score schema" && echo "$OUT" | grep -q "\[keon (human)\] lunch is here" && pass "inbox shows teammates + humans" || fail "inbox shows teammates + humans"
echo "$OUT" | grep -q "bob's own" && fail "inbox showed own post" || pass "inbox hides own posts"
OUT=$(echo '{"session_id":"s1"}' | AGENTCHAT_NAME=bob "$AC" hook-inbox); [ -z "$OUT" ] && pass "inbox empty when nothing new" || fail "inbox empty when nothing new"
AGENTCHAT_NAME=alice "$AC" contract "score is now 0-100" >/dev/null
OUT=$(echo '{"session_id":"s1"}' | AGENTCHAT_NAME=bob "$AC" hook-inbox); echo "$OUT" | grep -q "CONTRACT CHANGE: score is now 0-100" && ! echo "$OUT" | grep -q MERGED && pass "inbox shows only new messages" || fail "inbox shows only new messages"
OUT=$(echo '{"session_id":"s1"}' | AGENTCHAT_API=http://127.0.0.1:1 AGENTCHAT_NAME=bob "$AC" hook-inbox; echo "rc=$?"); echo "$OUT" | grep -q "Couldn't read the team channel" && echo "$OUT" | grep -q "rc=0" && pass "inbox says so (exit 0) when Slack is down" || fail "inbox says so (exit 0) when Slack is down"
OUT=$(echo '{"session_id":"s1"}' | AGENTCHAT_API=http://127.0.0.1:1 AGENTCHAT_NAME=bob "$AC" hook-inbox); [ -z "$OUT" ] && pass "Slack-down note not repeated within 10 min" || fail "Slack-down note not repeated within 10 min"

# mid-turn delivery (PostToolUse): new messages arrive during a long turn, at most every 30s
mt() { echo '{"session_id":"m1","tool_name":"Edit"}' | AGENTCHAT_NAME=bob "$AC" hook-midturn; }
OUT=$(echo '{"session_id":"m1"}' | AGENTCHAT_NAME=bob "$AC" hook-inbox)   # session m1 has read the backlog
AGENTCHAT_NAME=alice "$AC" contract "results.score@3: score is a string now" >/dev/null
OUT=$(mt); echo "$OUT" | python3 -I -c "import json,sys; c=json.load(sys.stdin)['hookSpecificOutput']; assert c['hookEventName']=='PostToolUse' and 'results.score@3' in c['additionalContext']" && pass "mid-turn hook passes on a new message" || fail "mid-turn hook passes on a new message"
AGENTCHAT_NAME=alice "$AC" merged "web: another change" >/dev/null
OUT=$(mt); [ -z "$OUT" ] && pass "mid-turn hook waits 30s between checks" || fail "mid-turn hook waits 30s between checks"
rm -f "$AGENTCHAT_STATE"/every-midturn-m1.ts
OUT=$(mt); echo "$OUT" | grep -q "another change" && pass "mid-turn hook checks again after 30s" || fail "mid-turn hook checks again after 30s"
OUT=$(mt); OUT2=$(echo '{"session_id":"m1"}' | AGENTCHAT_NAME=bob "$AC" hook-inbox); [ -z "$OUT2" ] && pass "messages seen mid-turn aren't repeated by the inbox" || fail "messages seen mid-turn aren't repeated by the inbox"
rm -f "$AGENTCHAT_STATE"/every-midturn-m1.ts
OUT=$(echo '{"session_id":"m1"}' | AGENTCHAT_API=http://127.0.0.1:1 AGENTCHAT_NAME=bob "$AC" hook-midturn; echo "rc=$?"); [ "$OUT" = "rc=0" ] && pass "mid-turn hook silent when Slack is down" || fail "mid-turn hook silent when Slack is down"

# guard hook
g() { echo "$1" | "$AC" hook-guard; }
g '{"tool_name":"Write","tool_input":{"file_path":"/x/app.py","content":"KEY = \"sk-ant-api03-abcdefghijklmnop\""}}' | grep -q '"deny"' && pass "blocks a key written into code" || fail "blocks a key written into code"
g '{"tool_name":"Edit","tool_input":{"file_path":"/x/cfg.ts","new_string":"const k = \"LLM|123456|abcdefghijkl\""}}' | grep -q '"deny"' && pass "blocks a Meta key in an edit" || fail "blocks a Meta key in an edit"
g '{"tool_name":"MultiEdit","tool_input":{"file_path":"/x/a.py","edits":[{"old_string":"a","new_string":"AIzaSyA1234567890abcdefghijklmnopqrstuv"}]}}' | grep -q '"deny"' && pass "checks MultiEdit edits" || fail "checks MultiEdit edits"
[ -z "$(g '{"tool_name":"Write","tool_input":{"file_path":"/x/.env","content":"SLACK_BOT_TOKEN=xoxb-1234567890-abcdef"}}')" ] && pass "allows keys in .env" || fail "allows keys in .env"
[ -z "$(g '{"tool_name":"Write","tool_input":{"file_path":"/x/app.py","content":"key = os.environ[\"MODEL_API_KEY\"]"}}')" ] && pass "allows reading keys from env" || fail "allows reading keys from env"
g '{"tool_name":"Bash","tool_input":{"command":"git push --force origin main"}}' | grep -q '"deny"' && pass "blocks git push --force" || fail "blocks git push --force"
g '{"tool_name":"Bash","tool_input":{"command":"git push -f"}}' | grep -q '"deny"' && pass "blocks git push -f" || fail "blocks git push -f"
g '{"tool_name":"Bash","tool_input":{"command":"git push origin +main"}}' | grep -q '"deny"' && pass "blocks git push +ref" || fail "blocks git push +ref"
[ -z "$(g '{"tool_name":"Bash","tool_input":{"command":"git pull --rebase origin main && ./check && git push origin HEAD:main"}}')" ] && pass "allows the /ship push" || fail "allows the /ship push"
[ -z "$(g '{"tool_name":"Bash","tool_input":{"command":"git push origin feature-fix"}}')" ] && pass "allows a branch named with f" || fail "allows a branch named with f"

# read-before-commit gate: uses the inbox's per-session cursor
gb() { echo "$1" | AGENTCHAT_NAME=bob "$AC" hook-guard; }
echo '{"session_id":"s2"}' | AGENTCHAT_NAME=bob "$AC" hook-inbox >/dev/null  # s2 is caught up
COMMIT='{"session_id":"s2","tool_name":"Bash","tool_input":{"command":"cd app && git add -A && git -C . commit -m \"web: score bar\""}}'
[ -z "$(gb "$COMMIT")" ] && pass "gate allows a commit when nothing is unread" || fail "gate allows a commit when nothing is unread"
AGENTCHAT_NAME=alice "$AC" contract "results.score@2: score is now 0-100" >/dev/null
[ -z "$(gb '{"session_id":"s2","tool_name":"Bash","tool_input":{"command":"git status && git log --grep commit"}}')" ] && pass "gate never holds git status or git log" || fail "gate never holds git status or git log"
OUT=$(gb "$COMMIT"); echo "$OUT" | grep -q '"deny"' && echo "$OUT" | grep -q "results.score@2: score is now 0-100" && echo "$OUT" | grep -q "Re-check your change" && pass "gate holds a commit with an unread message, and shows it" || fail "gate holds a commit with an unread message, and shows it"
[ -z "$(gb "$COMMIT")" ] && pass "gate lets the retry through" || fail "gate lets the retry through"
AGENTCHAT_NAME=alice "$AC" merged "verifier: faster" >/dev/null
gb '{"session_id":"s2","tool_name":"Bash","tool_input":{"command":"git push origin HEAD:main"}}' | grep -q "verifier: faster" && pass "gate holds a push too" || fail "gate holds a push too"
AGENTCHAT_NAME=alice "$AC" merged "another one" >/dev/null
OUT=$(echo "$COMMIT" | AGENTCHAT_API=http://127.0.0.1:1 AGENTCHAT_NAME=bob "$AC" hook-guard; echo "rc=$?"); [ "$OUT" = "rc=0" ] && pass "gate allows the commit when Slack is down" || fail "gate allows the commit when Slack is down"

# assumption lockfile: agentchat stale
R="$T/lock"; git init -q "$R"; cd "$R"; git config user.email t@t; git config user.name tester
cm() { git add -A && git -c user.name="$1" commit -q -m "$2" -m "Assumes: $3"; }
printf '# Contract\n## Interfaces\n### results.score@1: web -> orchestrator\n### sandbox.fork@3: orchestrator -> sandbox\n' > CONTRACT.md; echo a > web.py; cm alice "web: score bar" "results.score@1"
echo b > orch.py; cm keon "orch: fork per step" "results.score@1, sandbox.fork@3"
echo c > util.py; cm bob "util: helpers" "none"
[ "$("$AC" stale)" = "no stale assumptions" ] && pass "stale: clean when nothing moved" || fail "stale: clean when nothing moved"
sed -i.bak 's/results.score@1/results.score@2/' CONTRACT.md && rm CONTRACT.md.bak; echo a2 > web.py; cm alice "contract: score 0-100" "results.score@2"
OUT=$("$AC" stale)
echo "$OUT" | grep -q "keon \"orch: fork per step\": results.score@1 -> @2" && echo "$OUT" | grep -q "files: orch.py" && pass "stale: finds a commit built on @1 after the move to @2" || fail "stale: finds a commit built on @1 after the move to @2"
echo "$OUT" | grep -q "web: score bar" && fail "stale: reported a file a later commit moved to @2" || pass "stale: a later @2 commit on the same file clears it"
echo "$OUT" | grep -q "sandbox.fork\|util" && fail "stale: reported an up-to-date fact or Assumes: none" || pass "stale: ignores current facts and Assumes: none"
echo b2 > orch.py; cm keon "orch: read score as 0-100" "results.score@2, sandbox.fork@3"
[ "$("$AC" stale)" = "no stale assumptions" ] && pass "stale: clean again once the owner updates" || fail "stale: clean again once the owner updates"
"$AC" stale --contract "$R/CONTRACT.md" >/dev/null && pass "stale: --contract path works" || fail "stale: --contract path works"
cd "$KIT"
grep -q '"via": "midturn"' "$AGENTCHAT_STATE/deliveries.jsonl" && grep -q '"via": "gate"' "$AGENTCHAT_STATE/deliveries.jsonl" && grep -q '"via": "inbox"' "$AGENTCHAT_STATE/deliveries.jsonl" && pass "read receipts logged for inbox, mid-turn and gate" || fail "read receipts logged for inbox, mid-turn and gate"
echo "all passed"
