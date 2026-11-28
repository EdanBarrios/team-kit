#!/usr/bin/env bash
# Checks for bin/team-status: the team status line and Human Task notifications.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
n=0; pass() { n=$((n+1)); }; fail() { echo "FAIL: $1"; exit 1; }
strip() { sed 's/\x1b\[[0-9;]*m//g; s/\x1b\]8;;[^\x1b]*\x1b\\//g; s/\x1b\]8;;\x1b\\//g'; }

node -e "global.window={}; require('./ui/app/sample.js'); const t=window.TEAM; t.builtAt=Date.now()/1000;
require('fs').writeFileSync('$T/team.json', JSON.stringify(t));"
line() { echo '{}' | TEAMKIT_NO_NOTIFY=1 AGENTCHAT_STATE=$T AGENTCHAT_NAME=$1 TEAMKIT_STATUSLINE_NEXT="${2:-}" COLUMNS=${3:-160} python3 bin/team-status line | strip; }

out=$(line edan)
[[ $out == *"⚑ 3 for you"* ]] || fail "edan sees his 3 tasks: $out"; pass
[[ $out == *"collision in pool.py"* ]] || fail "edan sees his collision: $out"; pass
[[ $out == *"1h 18m left"* ]] || fail "time left shown: $out"; pass

out=$(line edan "" 90)
[[ $out == *"1h 18m left"* ]] || fail "time left survives a narrow terminal: $out"; pass
[[ ${#out} -le 92 ]] || fail "row fits 90 columns (${#out})"; pass

out=$(line brendan)
[[ $out == *"1 unread for you"* && $out == *"your check is failing"* ]] || fail "brendan's own view: $out"; pass
[[ $out != *"for you:"* ]] || fail "brendan has no tasks: $out"; pass

out=$(line keon "echo my-own-line")
[[ $(echo "$out" | head -1) == "my-own-line" ]] || fail "your own status line comes first"; pass
[[ $(echo "$out" | wc -l | tr -d ' ') == 2 ]] || fail "then one team row"; pass

echo 'not json' > "$T/bad.json"
out=$(echo '{}' | TEAMKIT_SNAPSHOT=$T/bad.json TEAMKIT_STATUSLINE_NEXT="echo mine" python3 bin/team-status line)
[[ $out == "mine" ]] || fail "a broken snapshot never blanks your own line: $out"; pass

out=$(echo '{}' | AGENTCHAT_STATE=$T/nowhere TEAMKIT_STATUSLINE_NEXT="echo mine" python3 bin/team-status line)
[[ $out == "mine" ]] || fail "no snapshot: just your own line"; pass

notify() { AGENTCHAT_STATE=$T AGENTCHAT_NAME=$1 TEAMKIT_NOTIFY_DRY=1 python3 bin/team-status notify; }
[[ -z $(notify edan) ]] || fail "first run is silent"; pass
python3 -c "import json; p='$T/team.json'; t=json.load(open(p)); t['needs'].append({'id':'n9','for':'edan','action':'Answer','title':'new ask'}); json.dump(t,open(p,'w'))"
[[ $(notify edan) == *"new ask"* ]] || fail "a new task for you alerts"; pass
[[ -z $(notify edan) ]] || fail "only once"; pass
echo '{"n9": 1' > "$T/notified.json"   # a damaged file (two writers at once used to cause this)
python3 -c "import json; p='$T/team.json'; t=json.load(open(p)); t['needs'].append({'id':'n9b','for':'edan','action':'Answer','title':'after damage'}); json.dump(t,open(p,'w'))"
[[ $(notify edan) == *"after damage"* ]] || fail "a damaged seen-file alerts rather than going silent"; pass
ls "$T"/notified.json.*.tmp >/dev/null 2>&1 && fail "no temp file left behind"; pass
rm -f "$T/notified.json"; notify keon >/dev/null
python3 -c "import json; p='$T/team.json'; t=json.load(open(p)); t['needs'].append({'id':'n10','for':'edan','title':'not keon'}); json.dump(t,open(p,'w'))"
[[ -z $(notify keon) ]] || fail "someone else's task doesn't alert you"; pass

python3 -c "import json,time; p='$T/team.json'; t=json.load(open(p)); t['builtAt']=time.time()-3600; t['needs'].append({'id':'n11','for':'edan','title':'old'}); json.dump(t,open(p,'w'))"
[[ -z $(notify edan) ]] || fail "an hour-old snapshot doesn't alert"; pass
[[ $(line edan) == *"as of 60 min ago"* ]] || fail "an old snapshot says how old it is"; pass

# usage: your status line saves your reading for the team; a teammate near the limit shows in yours
echo '{"rate_limits":{"five_hour":{"used_percentage":91.4,"resets_at":1790000000},"seven_day":{"used_percentage":40}}}' |
  TEAMKIT_NO_NOTIFY=1 AGENTCHAT_STATE=$T AGENTCHAT_NAME=keon TEAMKIT_STATUSLINE_NEXT= python3 bin/team-status line >/dev/null
python3 -c "import json; u=json.load(open('$T/usage/keon.json')); assert u['fiveHour']==91 and u['sevenDay']==40, u" || fail "keon's usage saved"; pass
python3 -c "import json,time; p='$T/team.json'; t=json.load(open(p)); t['builtAt']=time.time(); [x.update(usage={'fiveHour':91}) for x in t['people'] if x['id']=='keon']; t['needs']=[]; json.dump(t,open(p,'w'))"
[[ $(line edan) == *"Keon at 91% usage"* ]] || fail "edan sees keon near the limit: $(line edan)"; pass
[[ $(line keon) != *"Keon at 91%"* ]] || fail "keon isn't told about himself (his own line shows it)"; pass

# the status line itself sends notifications (dry run here)
rm -f "$T/notified.json"
echo '{}' | TEAMKIT_NOTIFY_DRY=1 AGENTCHAT_STATE=$T AGENTCHAT_NAME=edan TEAMKIT_STATUSLINE_NEXT= python3 bin/team-status line >/dev/null
python3 -c "import json,time; p='$T/team.json'; t=json.load(open(p)); t['builtAt']=time.time(); t['needs']=[{'id':'n20','for':'edan','title':'from the status line'}]; json.dump(t,open(p,'w'))"
[[ $(echo '{}' | TEAMKIT_NOTIFY_DRY=1 AGENTCHAT_STATE=$T AGENTCHAT_NAME=edan TEAMKIT_STATUSLINE_NEXT= python3 bin/team-status line) == *"NOTIFY For Edan"*"from the status line"* ]] || fail "status line notifies a new task"; pass

# inside cmux, the alert goes through `cmux notify` so it rings this agent's pane
mkdir -p "$T/bin"; printf '#!/bin/sh\nprintf "%%s|" "$@" > "%s/cmux.args"\n' "$T" > "$T/bin/cmux"; chmod +x "$T/bin/cmux"
python3 -c "import json,time; p='$T/team.json'; t=json.load(open(p)); t['builtAt']=time.time(); t['needs'].append({'id':'n21','for':'edan','title':'in cmux'}); json.dump(t,open(p,'w'))"
PATH="$T/bin:$PATH" CMUX_SURFACE_ID=s1 AGENTCHAT_STATE=$T AGENTCHAT_NAME=edan python3 bin/team-status notify
for i in $(seq 1 30); do [ -s "$T/cmux.args" ] && break; sleep 0.1; done
[[ $(cat "$T/cmux.args" 2>/dev/null) == "notify|--title|For Edan: Human Task|--subtitle|team-kit|--body|in cmux|" ]] || fail "cmux notify: $(cat "$T/cmux.args" 2>/dev/null)"; pass

# the team's branch failing ./check, and your own commits sitting unpushed
python3 -c "import json,time; p='$T/team.json'; t=json.load(open(p)); t['builtAt']=time.time(); t['needs']=[]; t['branch']={'name':'main','state':'failing','since':'8:31 PM','by':'Keon'}; [x.update(flag={'kind':'unpushed','text':'3 commits not pushed for 40 min'}) for x in t['people'] if x['id']=='brendan']; json.dump(t,open(p,'w'))"
[[ $(line edan) == *"main broken since 8:31 PM, Keon's merge"* ]] || fail "branch broken shows: $(line edan)"; pass
[[ $(line brendan) == *"3 commits not pushed for 40 min"* ]] || fail "your unpushed commits show: $(line brendan)"; pass
[[ $(line edan) != *"not pushed"* ]] || fail "someone else's unpushed commits stay off your line"; pass

echo "team-status: $n checks passed"
