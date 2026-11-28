#!/usr/bin/env bash
# Recent Changes: what merged into the team's branch (a PR merge as one row, titled by the PR, not its branch's
# own commits; nothing that is only local), which areas it touched, and commits the gate held.
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
g() { git -c user.name="$1" -c user.email="$1@x.invalid" -C "$2" "${@:3}"; }
git init -q --bare "$T/origin.git"
git clone -q "$T/origin.git" "$T/a" 2>/dev/null
mkdir -p "$T/a/web" "$T/a/scorer"
printf '# Contract\n## Owners\n| Path | Owner | What it does |\n|---|---|---|\n| `scorer/` | alice | Score |\n| `web/` | bob | Page |\n' > "$T/a/CONTRACT.md"
echo s > "$T/a/scorer/score.py"; echo w > "$T/a/web/render.py"
g alice "$T/a" add -A && g alice "$T/a" commit -qm "seed" && g alice "$T/a" push -q origin HEAD 2>/dev/null
g bob "$T/a" checkout -qb fix
echo w2 > "$T/a/web/render.py"; g bob "$T/a" commit -qam "wip 1"
echo w3 > "$T/a/web/render.py"; g bob "$T/a" commit -qam "wip 2"
g bob "$T/a" checkout -q -
g bob "$T/a" merge -q --no-ff fix -m "Merge pull request #7 from bob/fix" -m "Fix the score render"
echo s2 > "$T/a/scorer/score.py"; g alice "$T/a" commit -qam "scorer: 0-100"
g alice "$T/a" push -q origin HEAD 2>/dev/null
echo s3 > "$T/a/scorer/score.py"; g alice "$T/a" commit -qam "local only"   # not on the team's branch yet
mkdir -p "$T/state/events"
python3 -c "import json,time; print(json.dumps({'ts': time.time(), 'who': 'bob', 'session': 's', 'kind': 'held', 'n': 2})); print(json.dumps({'ts': time.time(), 'who': 'bob', 'session': 's', 'kind': 'unchecked', 'git': 'push', 'err': 'timed out'}))" > "$T/state/events/bob.jsonl"
cd "$T/a" && AGENTCHAT_API=http://127.0.0.1:1 AGENTCHAT_ENV_FILE=/nonexistent python3 -I - "$KIT" "$T/state" <<'PY'
import importlib.util, sys
from importlib.machinery import SourceFileLoader
from pathlib import Path
kit = Path(sys.argv[1])
def load(name, path):  # agentchat has no .py extension, so name the loader explicitly
    loader = SourceFileLoader(name, str(path)); spec = importlib.util.spec_from_loader(name, loader)
    m = importlib.util.module_from_spec(spec); loader.exec_module(m); return m
ac = load("agentchat", kit / "bin" / "agentchat")
sv = load("agentchat_serve", kit / "bin" / "agentchat_serve.py"); sv.AC = ac
t = sv.local_team(repo=Path.cwd(), states=[sys.argv[2]])
ch = t["changes"]
merged = [(c["title"], c["who"], c["areas"]) for c in ch if c["kind"] == "merged"]
assert merged == [("scorer: 0-100", "alice", ["scorer"]), ("Fix the score render (#7)", "bob", ["web"]),
                  ("seed", "alice", ["scorer", "web"])], merged
held = [c for c in ch if c["kind"] == "held"]
assert len(held) == 1 and held[0]["who"] == "bob" and "2 new messages" in held[0]["title"], held
unc = [c for c in ch if c["kind"] == "unchecked"]
assert len(unc) == 1 and unc[0]["title"].startswith("Push went through without the read-before-commit check") and not unc[0]["strict"], unc
assert all(c["time"] and c["age"] for c in ch), ch
A = {a["id"]: a for a in t["areas"]}
assert A["web"].get("fresh") and A["scorer"].get("fresh"), A
PY
echo "ok   recent changes: merges on the team's branch (PR merge as one row), areas touched, gate holds, unchecked pushes"
