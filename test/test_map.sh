#!/usr/bin/env bash
# The Codebase Map holds six cards. A repo with no Owners table and twenty top-level folders shows the six
# busiest (an agent in one first, then the most recently committed, docs/ and test/ last) and counts the rest;
# an Owners table with six rows or fewer shows them all, in order, with nothing hidden.
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
g() { git -c user.name=alice -c user.email=alice@x.invalid -C "$T/r" "$@"; }
git init -q "$T/r"
for d in docs tests api web cli core db auth jobs mail ui infra sdk admin billing search chat cache queue lab; do
  mkdir -p "$T/r/$d"; echo x > "$T/r/$d/f.txt"
done
g add -A && g commit -qm seed
for d in docs tests lab queue cache chat search; do   # newest last: search, chat, cache, queue, lab, tests, docs
  sleep 1; echo y >> "$T/r/$d/f.txt"; g commit -qam "$d"
done
mkdir -p "$T/state/events"
python3 -c "import json,time; print(json.dumps({'ts': time.time(), 'who': 'bob', 'session': 's', 'kind': 'tool', 'tool': 'Edit', 'file': 'billing/f.txt'}))" > "$T/state/events/bob.jsonl"
cd "$T/r" && AGENTCHAT_API=http://127.0.0.1:1 AGENTCHAT_ENV_FILE=/nonexistent python3 -I - "$KIT" "$T/state" <<'PY'
import importlib.util, sys
from importlib.machinery import SourceFileLoader
from pathlib import Path
kit = Path(sys.argv[1])
def load(name, path):
    loader = SourceFileLoader(name, str(path)); spec = importlib.util.spec_from_loader(name, loader)
    m = importlib.util.module_from_spec(spec); loader.exec_module(m); return m
ac = load("agentchat", kit / "bin" / "agentchat")
sv = load("agentchat_serve", kit / "bin" / "agentchat_serve.py"); sv.AC = ac
t = sv.local_team(repo=Path.cwd(), states=[sys.argv[2]])
ids = [a["id"] for a in t["areas"]]
assert ids == ["billing", "cache", "chat", "lab", "queue", "search"], ids   # bob's area, then the newest, docs/tests skipped
assert t["areasHidden"] == 14 and t["areasGuessed"] is True, (t.get("areasHidden"), t.get("areasGuessed"))
Path("CONTRACT.md").write_text("# Contract\n## Owners\n| Path | Owner | What |\n|---|---|---|\n"
                               "| `web/` | alice | |\n| `api/` | bob | |\n| `docs/` | alice | |\n")
t = sv.local_team(repo=Path.cwd(), states=[sys.argv[2]])
assert [a["id"] for a in t["areas"]] == ["web", "api", "docs"], t["areas"]
assert "areasHidden" not in t and "areasGuessed" not in t, t
print("ok")
PY
echo "PASS map: six cards at most, busiest first, the rest counted"
