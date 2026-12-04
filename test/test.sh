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
skills_ok=1; for d in "$KIT"/skills/*/; do [ -d "$d" ] || continue; [ -f "$P/.claude/skills/$(basename "$d")/SKILL.md" ] || skills_ok=0; done
[ "$skills_ok" = 1 ] && [ ! -L "$P/.claude/skills/*" ] && [ ! -e "$P/.claude/skills/meta-model-api" ] && [ -L "$P/.claude/commands/ship.md" ] && pass "skills (none is fine) and commands symlinked" || fail "skills (none is fine) and commands symlinked"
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
tail -1 "$AGENTCHAT_STATE/events/bob.jsonl" | python3 -I -c 'import json,sys; e=json.load(sys.stdin); assert e["kind"]=="unchecked" and e["git"]=="commit" and e["err"] and e["session"]=="s2", e' \
  && pass "an unchecked commit is logged (for the Live page), not silent" || fail "unchecked event: $(tail -1 "$AGENTCHAT_STATE/events/bob.jsonl")"
mtd() { echo '{"session_id":"s2","tool_name":"Bash"}' | AGENTCHAT_API=http://127.0.0.1:1 AGENTCHAT_NAME=bob "$AC" hook-midturn; }
OUT=$(mtd); echo "$OUT" | python3 -I -c 'import json,sys; c=json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"]; assert "went through without the read-before-commit check" in c and "Tell your human" in c, c' \
  && pass "the agent hears on its next tool call that the commit wasn't checked" || fail "unchecked note: $OUT"
[ -z "$(mtd)" ] && pass "the unchecked note is said once" || fail "unchecked note repeated"
OUT=$(echo "$COMMIT" | AGENTCHAT_GATE=strict AGENTCHAT_API=http://127.0.0.1:1 AGENTCHAT_NAME=bob "$AC" hook-guard)
echo "$OUT" | grep -q '"deny"' && echo "$OUT" | grep -q "AGENTCHAT_GATE=strict" && [ -z "$(mtd)" ] && pass "AGENTCHAT_GATE=strict holds the commit instead (and leaves no note)" || fail "strict gate: $OUT"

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

# the assumption tracker at the gate: a commit names its facts at their current versions, a fact edit bumps
# the version, a push doesn't ship work a contract change made stale (channel off, so only this is tested)
gl() { python3 -I -c 'import json,sys; print(json.dumps({"session_id":"t1","cwd":sys.argv[1],"tool_name":"Bash","tool_input":{"command":sys.argv[2]}}))' "$R" "$1" | AGENTCHAT_CHANNEL= AGENTCHAT_NAME=keon "$AC" hook-guard; }
held() { echo "$1" | grep -q '"deny"' && echo "$1" | grep -q "$2"; }
echo b3 > orch.py
held "$(gl 'git add -A && git commit -m "orch: tidy"')" "has no .Assumes:. line" && pass "gate: holds a commit with no Assumes: line" || fail "gate: no Assumes: $(gl 'git add -A && git commit -m "orch: tidy"')"
held "$(gl 'git commit -am "orch: tidy" -m "Assumes: results.score@1"')" "results.score@1 (the contract has @2)" && pass "gate: holds a commit that assumes an old version" || fail "gate: old version"
held "$(gl 'git commit -am "orch: tidy" -m "Assumes: results.score@99"')" "results.score@99 (the contract has @2)" && pass "gate: holds a commit naming a version the contract doesn't have yet" || fail "gate: ahead version"
held "$(gl 'git commit -am "orch: tidy" -m "Assumes: results.scor@2"')" "isn't in CONTRACT.md" && pass "gate: holds a commit naming a fact the contract doesn't have" || fail "gate: unknown fact"
[ -z "$(gl 'git commit -am "orch: tidy" -m "Assumes: results.score@2, sandbox.fork@3"')" ] && [ -z "$(gl 'git commit -am "util: x" -m "Assumes: none"')" ] && pass "gate: current versions and Assumes: none go through" || fail "gate: current versions"
HD=$'git commit -am "$(cat <<\'EOF\'\norch: tidy\n\nAssumes: results.score@2\nEOF\n)"'
[ -z "$(gl "$HD")" ] && held "$(gl "${HD/Assumes: results.score@2/Refs: none}")" "has no .Assumes:. line" && pass "gate: reads the trailer from a heredoc message (how Claude Code commits)" || fail "gate: heredoc"
[ -z "$(gl 'git commit --amend --no-edit')" ] && [ -z "$(gl 'python3 -m pytest -q && git commit')" ] && pass "gate: no message on the line (editor, --no-edit, a python -m elsewhere) passes" || fail "gate: no message"
python3 -I -c 'import sys; f=sys.argv[1]; t=open(f).read().replace("### results.score@2: web -> orchestrator\n", "### results.score@2: web -> orchestrator\n- score is rounded to 1 decimal\n"); open(f,"w").write(t)' CONTRACT.md
held "$(gl 'git add -A && git commit -m "contract: rounding" -m "Assumes: none"')" "changes results.score in CONTRACT.md without bumping" && pass "gate: holds a fact edit without a version bump" || fail "gate: unbumped"
[ -z "$(gl 'git add -A && git commit -m "contract: rounding" -m "Assumes: none" -m "Contract-wording: results.score"')" ] && pass "gate: Contract-wording: lets a wording-only edit through" || fail "gate: wording"
[ -z "$(gl 'git commit -m "orch: x" -m "Assumes: none"')" ] && pass "gate: an unstaged contract edit isn't this commit's (index, not working tree)" || fail "gate: unstaged edit"
git add -A && git -c user.name=keon commit -q -m "contract: rounding" -m "Assumes: none"   # straight to git: past the gate
OUT=$("$AC" stale); echo "$OUT" | grep -q "changed a fact without bumping" && echo "$OUT" | grep -q "\"contract: rounding\": results.score@2 changed, still @2" && pass "stale: lists a fact edit that kept its version" || fail "stale unbumped: $OUT"
AGENTCHAT_API=http://127.0.0.1:1 AGENTCHAT_ENV_FILE=/nonexistent python3 -I - "$KIT" "$R" "$T/nostate" <<'PY' && pass "page: a fact edit without a bump is a need for its author" || fail "page: unbumped need"
import importlib.util, sys
from importlib.machinery import SourceFileLoader
def load(name, path):
    loader = SourceFileLoader(name, path); spec = importlib.util.spec_from_loader(name, loader)
    m = importlib.util.module_from_spec(spec); loader.exec_module(m); return m
kit, repo, st = sys.argv[1:]
ac = load("agentchat", f"{kit}/bin/agentchat"); sv = load("agentchat_serve", f"{kit}/bin/agentchat_serve.py"); sv.AC = ac
n = [x for x in sv.local_team(repo=repo, states=[st])["needs"] if x["kind"] == "unbumped"]
assert len(n) == 1 and n[0]["for"] == "keon" and "results.score changed in CONTRACT.md" in n[0]["title"], n
PY
# the commit-msg backstop: the same checks on the message git records, for commits the gate can't read
# (an editor, -F, --amend). Holds an agent's commit (CLAUDECODE=1), only warns a human.
C="$T/cm"; git init -q "$C"; git -C "$C" config user.email t@t; git -C "$C" config user.name keon
printf '# Contract\n\n### results.score@2: web -> orchestrator\n\n- score is 0-100\n' > "$C/CONTRACT.md"
git -C "$C" add -A && git -C "$C" commit -q -m "contract" -m "Assumes: none"
instc() { AGENTCHAT_ENV_FILE="$T/env" PATH=/usr/bin:/bin:$(dirname "$(command -v python3)") "$KIT/install.sh" "$1" 2>&1; }
instc "$C" >/dev/null; instc "$C" | grep "commit-msg hook ->" >/dev/null && [ "$(grep -c 'team-kit: agentchat hook-commit-msg' "$C/.git/hooks/commit-msg")" = 1 ] \
  && [ ! -e "$C/.git/hooks/commit-msg.pre-team-kit" ] && pass "install adds the commit-msg hook, once after re-install" || fail "commit-msg install: $(ls "$C/.git/hooks")"
printf '#!/bin/sh\nprintf "%%s\\n" "$MSG" > "$1"\n' > "$T/ed.sh"; chmod +x "$T/ed.sh"   # an "editor" that writes $MSG
cmt() { (cd "$C" && echo x >> web.py && git add -A && MSG="$1" GIT_EDITOR="$T/ed.sh" AGENTCHAT_NAME=keon "${@:2}" git commit -q 2>&1; echo "rc=$?"); }
OUT=$(cmt "web: tidy" env CLAUDECODE=1)
echo "$OUT" | grep -q "rc=1" && echo "$OUT" | grep -q "has no .Assumes:. line" && [ "$(git -C "$C" rev-list --count HEAD)" = 1 ] \
  && pass "commit-msg: holds an agent's editor commit with no Assumes: line" || fail "commit-msg agent: $OUT"
tail -1 "$AGENTCHAT_STATE/events/keon.jsonl" | python3 -I -c 'import json,sys; e=json.load(sys.stdin); assert e["kind"]=="held" and e["why"]=="assumes-missing" and e["via"]=="commit-msg", e' \
  && pass "commit-msg: the hold is logged for Caught by the Gate" || fail "commit-msg event: $(tail -1 "$AGENTCHAT_STATE/events/keon.jsonl")"
OUT=$(cmt "web: tidy" env -u CLAUDECODE)
echo "$OUT" | grep -q "rc=0" && echo "$OUT" | grep -q "an agent's commit would be held here" && [ "$(git -C "$C" rev-list --count HEAD)" = 2 ] \
  && pass "commit-msg: a human's commit goes through with a one-line warning" || fail "commit-msg human: $OUT"
printf 'web: tidy\n\nAssumes: results.score@1\n' > "$T/msg.txt"
OUT=$(cd "$C" && echo y >> web.py && git add -A && CLAUDECODE=1 AGENTCHAT_NAME=keon git commit -q -F "$T/msg.txt" 2>&1; echo "rc=$?")
echo "$OUT" | grep -q "rc=1" && echo "$OUT" | grep -q "results.score@1 (the contract has @2)" && pass "commit-msg: holds git commit -F naming an old version" || fail "commit-msg -F: $OUT"
OUT=$(cmt $'web: tidy\n\n# Assumes: results.score@2 (a comment git drops)\nAssumes: results.score@2' env CLAUDECODE=1)
echo "$OUT" | grep -q "rc=0" && [ "$(git -C "$C" rev-list --count HEAD)" = 3 ] && pass "commit-msg: a current Assumes: line goes through" || fail "commit-msg ok: $OUT"
OUT=$(cd "$C" && git checkout -q -b side && echo s > side.txt && git add -A && git commit -q -m "side" -m "Assumes: none" && git checkout -q - \
  && echo m > main.txt && git add -A && git commit -q -m "main" -m "Assumes: none" && CLAUDECODE=1 git merge -q --no-edit side 2>&1; echo "rc=$?")
echo "$OUT" | grep -q "rc=0" && git -C "$C" log -1 --format=%s | grep -q "^Merge" && pass "commit-msg: a merge commit passes (it replays work)" || fail "commit-msg merge: $OUT"
# a repo's own commit-msg hook keeps running first, and its verdict stands; re-installing doesn't stack
C2="$T/cm2"; git init -q "$C2"; git -C "$C2" config user.email t@t; git -C "$C2" config user.name keon; cp "$C/CONTRACT.md" "$C2/"
printf '#!/bin/sh\necho ran >> "%s"\ngrep -q NOPE "$1" && exit 3\nexit 0\n' "$T/foreign.log" > "$C2/.git/hooks/commit-msg"; chmod +x "$C2/.git/hooks/commit-msg"
instc "$C2" >/dev/null; instc "$C2" >/dev/null
grep -q "ran >>" "$C2/.git/hooks/commit-msg.pre-team-kit" && [ "$(grep -c 'team-kit: agentchat hook-commit-msg' "$C2/.git/hooks/commit-msg")" = 1 ] \
  && pass "install keeps a repo's own commit-msg hook (moved to commit-msg.pre-team-kit), once" || fail "foreign hook: $(ls "$C2/.git/hooks" | grep commit-msg)"
OUT=$(cd "$C2" && git add -A && CLAUDECODE=1 git commit -q -m "c" -m "Assumes: results.score@2" 2>&1; echo "rc=$?"); OUT2=$(cd "$C2" && git commit -q --allow-empty -m "NOPE" -m "Assumes: none" 2>&1; echo "rc=$?")
# git reports any failed commit-msg hook as exit 1, whatever the hook's own code was
echo "$OUT" | grep -q "rc=0" && [ "$(grep -c ran "$T/foreign.log")" = 2 ] && echo "$OUT2" | grep -q "rc=1" && ! git -C "$C2" log --format=%s | grep -qx NOPE \
  && pass "the repo's own hook runs first and can still refuse a commit" || fail "chain: $OUT / $OUT2 / $(cat "$T/foreign.log" 2>/dev/null)"
C3="$T/cm3"; git init -q "$C3"; git -C "$C3" config core.hooksPath "$T/shared-hooks"
instc "$C3" | grep "outside this repo's .git, so no commit-msg hook was added" >/dev/null && [ ! -e "$T/shared-hooks" ] \
  && pass "install never writes into a shared core.hooksPath" || fail "hooksPath: $(ls "$T/shared-hooks" 2>&1)"
cd "$R"

sed -i.bak 's/results.score@2/results.score@3/' CONTRACT.md && rm CONTRACT.md.bak; echo a3 > web.py; cm alice "contract: score 0-1000" "results.score@3"
"$AC" stale | grep -q "changed a fact without bumping" && fail "stale: a later bump should clear the unbumped edit" || pass "stale: a later bump clears it"
git init -q --bare "$T/lock.git" && git remote add origin "$T/lock.git" && git push -q -u origin HEAD 2>/dev/null
echo b4 > orch.py; cm keon "orch: more" "results.score@2, sandbox.fork@3"
held "$(gl 'git push')" "orch: more..: results.score@2, the contract has @3 (orch.py)" && pass "gate: holds a push of commits a contract change made stale" || fail "gate: push-stale $(gl 'git push')"
echo b5 > orch.py; cm keon "orch: on @3" "results.score@3, sandbox.fork@3"
[ -z "$(gl 'git push')" ] && pass "gate: the push goes through once a newer commit moves those files to @3" || fail "gate: push after fix"
grep -q '"why": "push-stale"' "$AGENTCHAT_STATE/events/keon.jsonl" && grep -q '"why": "unbumped"' "$AGENTCHAT_STATE/events/keon.jsonl" && pass "gate: tracker holds are logged (Caught by the Gate counts them)" || fail "gate: held events"

# facts and their Check lines (``` fences don't end a section)
python3 -I -c 'import sys; f=sys.argv[1]; t=open(f).read().replace("### sandbox.fork@3", "```python\n# score is 0-1000\n```\n- **Check:** `test -f orch.py`\n### sandbox.fork@3", 1) + "- Check: false\n"; open(f,"w").write(t)' CONTRACT.md
OUT=$("$AC" facts); echo "$OUT" | grep -q "results.score@3  check: test -f orch.py" && echo "$OUT" | grep -q "sandbox.fork@3  check: false" && pass "facts: lists each fact and its Check line" || fail "facts: $OUT"
OUT=$("$AC" facts --check; echo "rc=$?"); echo "$OUT" | grep -q "^ok   results.score@3" && echo "$OUT" | grep -q "^FAIL sandbox.fork@3" && echo "$OUT" | grep -q "1/2 fact checks passed" && echo "$OUT" | grep -q "rc=1" && pass "facts --check: runs the checks, exit 1 on a failure" || fail "facts --check: $OUT"
git checkout -q CONTRACT.md
R2="$T/tpl"; git init -q "$R2"; cp "$KIT/template/CONTRACT.md" "$R2/"; OUT=$(cd "$R2" && "$AC" facts --check; echo "rc=$?")
echo "$OUT" | grep -q "no fact has a Check line" && echo "$OUT" | grep -q "rc=0" && pass "facts --check: the template's placeholder isn't run as a command" || fail "facts template: $OUT"
cd "$KIT"
grep -q '"via": "midturn"' "$AGENTCHAT_STATE/deliveries.jsonl" && grep -q '"via": "gate"' "$AGENTCHAT_STATE/deliveries.jsonl" && grep -q '"via": "inbox"' "$AGENTCHAT_STATE/deliveries.jsonl" && pass "read receipts logged for inbox, mid-turn and gate" || fail "read receipts logged for inbox, mid-turn and gate"

# Live page events: each hook appends what the agent is doing to STATE/events/<who>.jsonl (local, fail-open)
python3 -I -c "import json,sys; h=json.load(open(sys.argv[1]))['hooks']; assert all(len(h[e])==1 and 'hook-event' in h[e][0]['hooks'][0]['command'] for e in ('Notification','Stop','SessionEnd','PostToolUseFailure'))" "$P/.claude/settings.local.json" && pass "install wires the event hooks" || fail "install wires the event hooks"
PORT2=$((PORT + 1)); python3 -I "$KIT/test/fake_slack.py" "$PORT2" & SRV2=$!; SRV3=""; SRV4=""; sleep 0.5
trap 'kill $SRV $SRV2 $SRV3 $SRV4 2>/dev/null; wait $SRV $SRV2 $SRV3 $SRV4 2>/dev/null || true; rm -rf "$T"' EXIT
L="$T/live"; ES="$T/evstate"
hk() { AGENTCHAT_ENV_FILE=/nonexistent AGENTCHAT_API="http://127.0.0.1:$PORT2" AGENTCHAT_STATE="$ES" AGENTCHAT_NAME="$1" "$AC" "$2"; }  # channel is empty during these
j() { printf '{"session_id":"%s","cwd":"%s","hook_event_name":"%s",%s}' "$1" "$L" "$2" "$3"; }
OUT=$(j a1 UserPromptSubmit '"prompt":"make the score 0-100"' | hk alice hook-inbox; j a1 PostToolUse '"tool_name":"Edit","tool_input":{"file_path":"'"$L"'/scorer/score.py"}' | hk alice hook-midturn)
[ -z "$OUT" ] && grep -q '"kind": "prompt"' "$ES/events/alice.jsonl" && grep -q '"file": "scorer/score.py"' "$ES/events/alice.jsonl" && pass "events: prompt and edited file (relative to the repo)" || fail "events: prompt and edited file (relative to the repo)"
j a1 PostToolUse '"tool_name":"Bash","tool_input":{"command":"./check && git commit -qm \"scorer: 0-100\" -m \"Assumes: results.score@2\" && git push origin HEAD:main"}' | hk alice hook-midturn
python3 -I -c "
import json,sys; ev=[json.loads(l) for l in open(sys.argv[1])]; k={e['kind']:e for e in ev}
assert k['check']['ok'] is True and k['commit']['msg']=='scorer: 0-100' and k['commit']['assumes']=='results.score@2' and 'push' in k" "$ES/events/alice.jsonl" && pass "events: check, commit (with Assumes) and push from one Bash call" || fail "events: check, commit (with Assumes) and push from one Bash call"
j b1 UserPromptSubmit '"prompt":"x"' | hk bob hook-inbox
j b1 PostToolUse '"tool_name":"Edit","tool_input":{"file_path":"'"$L"'/web/render.py"}' | hk bob hook-midturn
OUT=$(j b1 PostToolUseFailure '"tool_name":"Bash","tool_input":{"command":"./check"},"error":"Exit code 1"' | hk bob hook-event)
[ -z "$OUT" ] && grep -q '"kind": "check", "ok": false' "$ES/events/bob.jsonl" && pass "events: a failing ./check (PostToolUseFailure)" || fail "events: a failing ./check (PostToolUseFailure)"
j b9 PostToolUseFailure '"tool_name":"Bash","tool_input":{"command":"git pull && ./check"},"error":"Exit code 1"' | hk zed hook-event
j b9 PostToolUse '"tool_name":"Bash","tool_input":{"command":"./check | tail -5"}' | hk zed hook-midturn
! grep -q '"kind": "check"' "$ES/events/zed.jsonl" && pass "events: no check result when the shell line can't tell" || fail "events: no check result when the shell line can't tell"
j a1 PostToolUse '"tool_name":"Edit","tool_input":{"file_path":"'"$L"'/web/render.py"}' | hk alice hook-midturn
OUT=$(j a1 Notification '"message":"Claude needs your permission to use Bash","notification_type":"permission_prompt"' | hk alice hook-event; j z1 Stop '"last_assistant_message":"## Done\nShipped it."' | hk zed hook-event; j z1 SessionEnd '"reason":"other"' | hk zed hook-event)
[ -z "$OUT" ] && grep -q '"kind": "notify", "type": "permission_prompt"' "$ES/events/alice.jsonl" && grep -q '"kind": "stop", "text": "Done"' "$ES/events/zed.jsonl" && grep -q '"kind": "end"' "$ES/events/zed.jsonl" && pass "events: permission ask, end of turn, end of session" || fail "events: permission ask, end of turn, end of session"
touch "$T/notadir"; OUT=$(for h in hook-event hook-midturn hook-inbox; do j f1 PostToolUseFailure '"tool_name":"Bash","tool_input":{"command":"./check"},"error":"x"' | AGENTCHAT_STATE="$T/notadir" AGENTCHAT_ENV_FILE=/nonexistent AGENTCHAT_API=http://127.0.0.1:1 AGENTCHAT_NAME=bob "$AC" $h; echo "rc=$?"; done; echo 'not json' | AGENTCHAT_STATE="$T/notadir" "$AC" hook-event; echo "rc=$?")
[ "$(echo $OUT)" = "rc=0 rc=0 rc=0 rc=0" ] && pass "event hooks fail open: unwritable spool or bad input, exit 0, no output" || fail "event hooks fail open: $OUT"
S=$(python3 -c 'import time;print(time.time())'); for i in 1 2 3 4 5; do j s1 Stop '"last_assistant_message":"x"' | AGENTCHAT_API=http://10.255.255.1 SLACK_BOT_TOKEN=x AGENTCHAT_CHANNEL=C1 AGENTCHAT_STATE="$T/fast" AGENTCHAT_NAME=bob "$AC" hook-event; done
python3 -c "import sys,time; sys.exit(0 if (time.time()-$S)/5 < 2 else 1)" && [ "$(wc -l < "$T/fast/events/bob.jsonl")" -eq 5 ] && pass "event hook never waits on the network (Slack unreachable)" || fail "event hook never waits on the network (Slack unreachable)"

# agentchat serve: /api/state in the shape of ui/app/sample.js, from a fixture spool, repo and channel
git init -q "$L"; cd "$L"; git config user.email t@t; git config user.name tester; mkdir -p scorer web
printf '# Contract\n## Owners\n| Path | Owner | What it does |\n|---|---|---|\n| `scorer/` | alice | Computes the score |\n| `web/` | bob | Renders the score |\n| `src/<area>/` | <name> | |\n## Interfaces\n### results.score@1: scorer → web\n' > CONTRACT.md
echo a > scorer/score.py; echo b > web/render.py; cm bob "web: render" "results.score@1"
sed -i.bak 's/results.score@1/results.score@2/' CONTRACT.md && rm CONTRACT.md.bak; echo a2 > scorer/score.py; cm alice "scorer: 0-100" "results.score@2"
cd "$KIT"
AGENTCHAT_API="http://127.0.0.1:$PORT2" AGENTCHAT_NAME=alice "$AC" contract "results.score@2: score is 0-100" >/dev/null
AGENTCHAT_API="http://127.0.0.1:$PORT2" AGENTCHAT_NAME=bob "$AC" blocked alice "is 100 the max?" >/dev/null
LP=$((PORT + 2)); export AGENTCHAT_DEADLINE=23:59
AGENTCHAT_API="http://127.0.0.1:$PORT2" AGENTCHAT_STATE="$ES" AGENTCHAT_NAME=alice "$AC" serve --port $LP --repo "$L" --state "$ES" >/dev/null 2>&1 & SRV3=$!
for i in $(seq 1 50); do curl -sf "http://127.0.0.1:$LP/api/state" >/dev/null && break; sleep 0.1; done
curl -sf "http://127.0.0.1:$LP/api/state" > "$T/state.json" && python3 -I "$KIT/test/check_state.py" "$T/state.json" && pass "/api/state has the sample.js TEAM shape" || fail "/api/state has the sample.js TEAM shape"
python3 -I -c 'import json,sys; t=json.load(open(sys.argv[1])); assert t["posts"] and "members" not in t and not any("verified" in x for x in t["posts"] + t["people"] + t["changes"]), t.get("members")' "$T/state.json" \
  && pass "on Slack nothing is marked verified or unverified" || fail "Slack mode shows verified marks"
python3 -I - "$T/state.json" <<'PY' && pass "/api/state: states, collision, stale, unread fact, needs, recent changes" || fail "/api/state: states, collision, stale, unread fact, needs, recent changes"
import json, sys
t = json.load(open(sys.argv[1])); P = {p["id"]: p for p in t["people"]}
a, b = P["alice"], P["bob"]
assert set(P) == {"alice", "bob", "zed"}, P.keys()
assert a["state"] == "waiting" and "permission to use Bash" in a["summary"] and a["turns"] == 1, a
assert b["state"] == "failing" and b["summary"].startswith("./check failing"), b
assert P["zed"]["stateText"] == "Session ended"
assert {"path": "web/render.py", "collision": "bob"} in a["files"] and a["flag"]["kind"] == "collision", a
assert "scorer/score.py" not in [f["path"] for f in a["files"]]  # pushed, so no longer current
assert {"fact": "results.score", "v": 1, "current": 2, "status": "unread"} in b["assumes"], b["assumes"]
assert {"fact": "results.score", "v": 2, "current": 2, "status": "current"} in a["assumes"], a["assumes"]
A = {x["id"]: x for x in t["areas"]}
assert set(A) == {"scorer", "web"} and A["web"]["owner"] == "bob" and A["web"]["collision"] == "web/render.py"
assert sorted(A["web"]["agents"]) == ["alice", "bob"] and A["web"]["check"] == "failing" and A["scorer"]["lastPush"]
e = t["edges"][0]
assert (e["fact"], e["version"], e["from"], e["to"]) == ("results.score", 2, "scorer", "web"), e
assert e["stale"] and "web/render.py" in e["staleNote"] and e["inFlight"] and e["notReadBy"] == ["bob", "zed"] and e["readBy"] == ["alice"], e
K = {n["kind"]: n for n in t["needs"]}
assert K["approve"]["for"] == "alice" and K["stale"]["for"] == "bob" and "web/render.py" in K["stale"]["title"], K
assert K["blocked"]["for"] == "alice" and K["blocked"]["from"] == "bob" and "is 100 the max?" in K["blocked"]["title"], K
assert [p["kind"] for p in t["posts"]] == ["blocked", "contract"] and t["posts"][1]["fact"] == "results.score@2"
C = {}
[C.setdefault(c["kind"], c) for c in t["changes"]]
assert C["blocked"]["askedOf"] == "alice" and not C["blocked"]["resolved"] and C["contract"]["fact"] == "results.score@2", C
assert C["merged"]["title"] == "scorer: 0-100" and C["merged"]["who"] == "alice" and C["merged"]["areas"] == ["scorer"], C["merged"]
assert t["timeLeft"]["h"] >= 0 and t["source"] == "live"
PY
echo '{"session_id":"b2"}' | AGENTCHAT_ENV_FILE=/nonexistent AGENTCHAT_API="http://127.0.0.1:$PORT2" AGENTCHAT_STATE="$ES" AGENTCHAT_NAME=bob "$AC" hook-inbox >/dev/null
sleep 0.1; curl -s "http://127.0.0.1:$LP/api/state" | python3 -I -c "
import json,sys; t=json.load(sys.stdin); e=t['edges'][0]; b=[p for p in t['people'] if p['id']=='bob'][0]
assert 'bob' in e['readBy'] and {'fact':'results.score','v':1,'current':2,'status':'stale'} in b['assumes'], (e, b['assumes'])" && pass "/api/state: read receipts move once bob's agent reads the change" || fail "/api/state: read receipts move once bob's agent reads the change"
lsof -nP -iTCP:$LP -sTCP:LISTEN 2>/dev/null | grep -q "127.0.0.1:$LP" && ! lsof -nP -iTCP:$LP -sTCP:LISTEN 2>/dev/null | grep -q "\*:$LP" && pass "serve listens on 127.0.0.1 only" || fail "serve listens on 127.0.0.1 only"
[ "$(curl -s -o /dev/null -w '%{http_code}' -H 'Host: evil.example' "http://127.0.0.1:$LP/api/state")" = 403 ] && pass "serve refuses other Host names (DNS rebinding)" || fail "serve refuses other Host names (DNS rebinding)"
curl -sf "http://127.0.0.1:$LP/" | grep 'sample.js' >/dev/null && curl -sf "http://127.0.0.1:$LP/feed.js" | grep 'team:update' >/dev/null && pass "serve serves ui/app" || fail "serve serves ui/app"
[ "$(curl -s -o /dev/null -w '%{http_code}' -d 'text=hi' "http://127.0.0.1:$LP/api/post")" = 415 ] && [ "$(curl -s -o /dev/null -w '%{http_code}' -H 'Origin: http://evil.example' -H 'Content-Type: application/json' -d '{"text":"hi"}' "http://127.0.0.1:$LP/api/post")" = 403 ] && pass "post refuses form posts and other origins" || fail "post refuses form posts and other origins"
curl -sf -H 'Content-Type: application/json' -d '{"text":"OK to ship"}' "http://127.0.0.1:$LP/api/post" | grep -q '"posted": "\[alice (human)\] OK to ship"' && OUT=$(echo '{"session_id":"a9"}' | AGENTCHAT_ENV_FILE=/nonexistent AGENTCHAT_API="http://127.0.0.1:$PORT2" AGENTCHAT_STATE="$ES" AGENTCHAT_NAME=alice "$AC" hook-inbox) && echo "$OUT" | grep -q "\[alice (human)\] OK to ship" && pass "post from the page reaches the channel as the human, and their own agent sees it" || fail "post from the page reaches the channel as the human, and their own agent sees it"
python3 -I - "$KIT" "$ES" "$L" <<'PY' && pass "team.json snapshot; local_team() builds TEAM without Slack; need ids are stable" || fail "team.json snapshot; local_team() builds TEAM without Slack; need ids are stable"
import importlib.util, json, os, sys
kit, es, repo = sys.argv[1:]
snap = json.load(open(f"{es}/team.json"))
assert snap["builtAt"] > 0 and snap["source"] == "live"
os.environ.update(AGENTCHAT_API="http://127.0.0.1:1", AGENTCHAT_ENV_FILE="/nonexistent")  # Slack is down
spec = importlib.util.spec_from_file_location("serve", f"{kit}/bin/agentchat_serve.py")
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
t1, t2 = m.local_team(repo=repo, states=[es]), m.local_team(repo=repo, states=[es])
assert t1["posts"][0]["text"] == "OK to ship" and t1["posts"][0].get("human"), t1["posts"][0]
ids = lambda t: {n["id"]: n["for"] for n in t["needs"]}
assert ids(t1) == ids(t2) and len(ids(t1)) == len(t1["needs"]), (ids(t1), ids(t2))
# the stale need is the same need in the served snapshot and here; alice's prompt (her inbox read) ended her
# wait, and her post answered bob's question, so those two are gone
assert [k for k in ids(snap) if k.startswith("stale-")] == list(ids(t1)) and len(ids(t1)) == 1, (ids(snap), ids(t1))
PY

# a backlog bigger than one history page (200): every message arrives, oldest first, and the commit gate too
echo '{"session_id":"big"}' | AGENTCHAT_NAME=bob "$AC" hook-inbox >/dev/null   # cursor at the channel's end
for i in $(seq 1 450); do curl -s "$AGENTCHAT_API/_human?text=b$i" >/dev/null; done
OUT=$(echo '{"session_id":"big"}' | AGENTCHAT_NAME=bob "$AC" hook-inbox | grep '^- ')
[ "$(echo "$OUT" | wc -l | tr -d ' ')" = 450 ] && [ "$(echo "$OUT" | head -1)" = "- [keon (human)] b1" ] && [ "$(echo "$OUT" | tail -1)" = "- [keon (human)] b450" ] \
  && pass "inbox reads a 450-message backlog in full, in order (3 history pages)" || fail "backlog: $(echo "$OUT" | wc -l) lines, $(echo "$OUT" | head -1)"
OUT=$(echo '{"session_id":"big"}' | AGENTCHAT_NAME=bob "$AC" hook-inbox); [ -z "$OUT" ] && pass "after the backlog, nothing is shown twice" || fail "backlog repeated: $OUT"
for i in $(seq 1 250); do curl -s "$AGENTCHAT_API/_human?text=g$i" >/dev/null; done
OUT=$(echo '{"session_id":"big","tool_name":"Bash","tool_input":{"command":"git commit -m x"}}' | AGENTCHAT_NAME=bob "$AC" hook-guard)
python3 -I -c 'import json,sys; r=json.loads(sys.argv[1])["hookSpecificOutput"]["permissionDecisionReason"]; assert "- [keon (human)] g1\n" in r and "- [keon (human)] g250\n" in r and r.count("\n- ") == 250, r[:300]' "$OUT" \
  && pass "the commit gate holds with all 250 unread messages, not just the newest page" || fail "gate backlog: ${OUT:0:300}"
# a server from before paging (ignores `latest`, no `has_more`): the newest page once, no repeats, and a note
PORT3=$((PORT + 3)); python3 -I "$KIT/test/fake_slack.py" "$PORT3" old & SRV4=$!; sleep 0.5
old() { AGENTCHAT_API="http://127.0.0.1:$PORT3" AGENTCHAT_STATE="$T/oldsrv" AGENTCHAT_NAME=bob "$AC" "$@"; }
curl -s "http://127.0.0.1:$PORT3/api/_human?text=seed" >/dev/null; old new >/dev/null
for i in $(seq 1 250); do curl -s "http://127.0.0.1:$PORT3/api/_human?text=o$i" >/dev/null; done
OUT=$(old new); kill $SRV4 2>/dev/null; wait $SRV4 2>/dev/null || true
[ "$(echo "$OUT" | grep -c '(human)\] o')" = 200 ] && [ "$(echo "$OUT" | sort | uniq -d | wc -l | tr -d ' ')" = 0 ] && echo "$OUT" | head -1 | grep -q "older ones aren't shown"   && pass "an old server that can't page: newest 200 once, no repeats, and it says older ones are missing" || fail "old server: $(echo "$OUT" | wc -l) lines, $(echo "$OUT" | sort | uniq -d | wc -l) repeated"
echo "all passed"
