#!/usr/bin/env bash
# The team's branch: serve runs ./check on a clean copy whenever it moves, remembers when it broke and whose
# merge broke it, and clears that once it passes again. Also: commits sitting unpushed get a flag, and an
# agent waiting in its terminal is a task with no reply box.
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
g() { git -c user.name="$1" -c user.email="$1@x.invalid" -C "$2" "${@:3}"; }
git init -q --bare "$T/origin.git"; git clone -q "$T/origin.git" "$T/a" 2>/dev/null
printf '#!/bin/sh\ntest "$(cat state)" = ok\n' > "$T/a/check"; chmod +x "$T/a/check"; echo ok > "$T/a/state"
g alice "$T/a" add -A && g alice "$T/a" commit -qm "seed" && g alice "$T/a" push -q origin HEAD 2>/dev/null
cd "$T/a" && python3 -I - "$KIT" "$T" <<'PY'
import importlib.util, subprocess, sys, time
from importlib.machinery import SourceFileLoader
from pathlib import Path
kit, T = Path(sys.argv[1]), Path(sys.argv[2])
def load(name, path):
    loader = SourceFileLoader(name, str(path)); spec = importlib.util.spec_from_loader(name, loader)
    m = importlib.util.module_from_spec(spec); loader.exec_module(m); return m
ac = load("agentchat", kit / "bin" / "agentchat"); sv = load("agentchat_serve", kit / "bin" / "agentchat_serve.py"); sv.AC = ac
repo, st = T / "a", T / "state"; st.mkdir()
def commit(who, state, msg):
    (repo / "state").write_text(state + "\n")
    for c in (["commit", "-qam", msg], ["push", "-q", "origin", "HEAD"]):
        subprocess.run(["git", "-c", f"user.name={who}", "-c", f"user.email={who}@x.invalid", *c], cwd=repo, check=True, capture_output=True)
bc = sv.BranchCheck(repo, st)
bc.once()
v = sv.branch_view(st, ["alice", "keon"], time.time())
assert v["state"] == "passing" and v["name"] == "main" and "since" not in v, v
assert not (repo / "state").read_text() == "" and (st / "branch-check").is_dir()
commit("keon", "broken", "sandbox: pool rewrite")
bc.once(); v = sv.branch_view(st, ["alice", "keon"], time.time())
assert v["state"] == "failing" and v["by"] == "Keon" and v["subject"] == "sandbox: pool rewrite" and v["since"], v
first = sv.read_branch_file(st)["since"]
commit("alice", "still broken", "web: tweak")
bc.once(); b = sv.read_branch_file(st); v = sv.branch_view(st, ["alice", "keon"], time.time())
assert b["since"] == first and v["by"] == "Keon", (b, v)   # broken since the first failing merge, not the latest
commit("alice", "ok", "fix the pool")
bc.once(); v = sv.branch_view(st, ["alice", "keon"], time.time())
assert v["state"] == "passing" and "since" not in v and "by" not in v, v
wt = subprocess.run(["git", "worktree", "list"], cwd=repo, capture_output=True, text=True).stdout
assert "branch-check" in wt, wt

now = time.time()
ev = [{"ts": now - 1500, "who": "alice", "kind": "prompt"}, {"ts": now - 1400, "who": "alice", "kind": "commit", "msg": "a"},
      {"ts": now - 1300, "who": "alice", "kind": "commit", "msg": "b"}, {"ts": now - 60, "who": "alice", "kind": "tool", "tool": "Edit"},
      {"ts": now - 100, "who": "bob", "kind": "prompt"}, {"ts": now - 50, "who": "bob", "kind": "notify", "type": "permission_prompt", "text": "Claude needs your permission to use Bash"}]
t = sv.build_state(ev, [], None, [], now=now, env={})
P = {p["id"]: p for p in t["people"]}
assert P["alice"]["flag"] == {"kind": "unpushed", "text": "2 commits not pushed for 23 min"}, P["alice"].get("flag")
assert P["alice"]["unpushed"]["n"] == 2 and "unpushed" not in P["bob"], P
n = [x for x in t["needs"] if x["for"] == "bob"][0]
assert n["where"] == "terminal" and "draft" not in n and "placeholder" not in n and n["title"] == "Bob's agent needs permission", n

# a stale file last committed by someone not on the team goes to the area's owner from CONTRACT.md
r = T / "own"; r.mkdir()
def gg(who, *a): subprocess.run(["git", "-c", f"user.name={who}", "-c", f"user.email={who}@x.invalid", *a], cwd=r, check=True, capture_output=True)
gg("x", "init", "-q"); (r / "web").mkdir()
(r / "CONTRACT.md").write_text("## Owners\n| Path | Owner | What it does |\n|---|---|---|\n| `web/` | brendan | Page |\n### results.score@1: scorer -> web\n")
(r / "web" / "render.py").write_text("x\n"); gg("seed", "add", "-A"); gg("seed", "commit", "-qm", "scaffold", "-m", "Assumes: results.score@1")
(r / "CONTRACT.md").write_text((r / "CONTRACT.md").read_text().replace("@1", "@2")); gg("seed", "commit", "-qam", "bump", "-m", "Assumes: none")
t = sv.build_state([{"ts": now - 10, "who": "brendan", "kind": "prompt"}], [], r, [], now=now, env={})
st = [x for x in t["needs"] if x["kind"] == "stale"]
assert st and st[0]["for"] == "brendan", st
PY
echo "ok   branch check: passing, broken since the first bad merge (and by whom), fixed; unpushed commits; terminal waits"
