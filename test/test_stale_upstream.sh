#!/usr/bin/env bash
# A clone that is behind its upstream must not report an assumption as stale when the team's branch
# already fixed it (the Live page judges staleness on HEAD plus upstream, fetched by `serve`).
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
g() { git -c user.name="$1" -c user.email="$1@x.invalid" -C "$2" "${@:3}"; }
git init -q --bare "$T/origin.git"
git clone -q "$T/origin.git" "$T/a" 2>/dev/null
mkdir -p "$T/a/web" && printf '### results.score@1: scorer -> web\n' > "$T/a/CONTRACT.md" && echo v1 > "$T/a/web/render.py"
g alice "$T/a" add -A && g alice "$T/a" commit -qm "seed" -m "Assumes: results.score@1" && g alice "$T/a" push -q origin HEAD 2>/dev/null
git clone -q "$T/origin.git" "$T/b" 2>/dev/null
printf '### results.score@2: scorer -> web\n' > "$T/b/CONTRACT.md" && echo v2 > "$T/b/web/render.py"
g bob "$T/b" commit -qam "web on @2" -m "Assumes: results.score@2" && g bob "$T/b" push -q origin HEAD 2>/dev/null
g alice "$T/a" fetch -q origin   # alice has the team's history, but hasn't merged it
out=$(cd "$T/a" && AGENTCHAT_STATE="$T/state" python3 -I - "$KIT" <<'PY'
import importlib.util, sys
from pathlib import Path
kit = Path(sys.argv[1])
from importlib.machinery import SourceFileLoader
def load(name, path):  # agentchat has no .py extension, so name the loader explicitly
    loader = SourceFileLoader(name, str(path)); spec = importlib.util.spec_from_loader(name, loader)
    m = importlib.util.module_from_spec(spec); loader.exec_module(m); return m
ac = load("agentchat", kit / "bin" / "agentchat")
sv = load("agentchat_serve", kit / "bin" / "agentchat_serve.py"); sv.AC = ac
t = sv.local_team(repo=Path.cwd())
e = [x for x in t["edges"] if x["fact"] == "results.score"][0]
print(e["version"], bool(e.get("stale")), len([n for n in t["needs"] if n["kind"] == "stale"]))
PY
)
[ "$out" = "2 False 0" ] && echo "ok   a clone behind upstream sees the team's @2 and no stale assumption" || { echo "FAIL: got '$out', want '2 False 0'"; exit 1; }

# The provider bumps a fact in CONTRACT.md with `Assumes: none` (it defines the fact, it doesn't assume it):
# its own file must not show as stale from its earlier commit.
git init -q "$T/p"; cd "$T/p"
mkdir -p scorer; printf '### results.score@1: scorer -> web\n' > CONTRACT.md; echo a > scorer/score.py
g seed "$T/p" add -A && g seed "$T/p" commit -qm "scaffold" -m "Assumes: none"
echo b > scorer/score.py; g edan "$T/p" commit -qam "scorer: punctuation" -m "Assumes: results.score@1"
printf '### results.score@2: scorer -> web\n' > CONTRACT.md; echo c > scorer/score.py
g edan "$T/p" commit -qam "scorer: 0-100" -m "Assumes: none"
out=$(AGENTCHAT_ENV_FILE=/nonexistent "$KIT/bin/agentchat" stale)
[ "$out" = "no stale assumptions" ] && echo "ok   the provider's contract bump counts for its own files" || { echo "FAIL provider bump: $out"; exit 1; }
