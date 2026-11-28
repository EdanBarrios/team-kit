#!/usr/bin/env bash
# Stats: merges per bar and per person, waits on a person (closed, open, and not counted after a session
# ends), how fast a contract change reached each agent, and commits the gate held.
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
python3 -I - "$KIT" <<'PY'
import importlib.util, sys
from importlib.machinery import SourceFileLoader
from pathlib import Path
kit = Path(sys.argv[1])
loader = SourceFileLoader("sv", str(kit / "bin" / "agentchat_serve.py")); spec = importlib.util.spec_from_loader("sv", loader)
sv = importlib.util.module_from_spec(spec); loader.exec_module(sv)
from datetime import datetime
T0 = datetime(2026, 11, 24, 19, 0).timestamp(); now = T0 + 100 * 60; m = lambda x: T0 + x * 60
by = {"alice": [{"ts": m(1), "kind": "prompt"}, {"ts": m(5), "kind": "tool", "file": "a.py"}, {"ts": m(10), "kind": "stop"},
                {"ts": m(16), "kind": "prompt"}, {"ts": m(20), "kind": "check", "ok": False}, {"ts": m(30), "kind": "check", "ok": True},
                {"ts": m(31), "kind": "held", "n": 1}, {"ts": m(32), "kind": "unchecked", "git": "commit", "err": "x"},
                {"ts": m(33), "kind": "unchecked", "git": "commit", "err": "x", "strict": True},
                {"ts": m(40), "kind": "notify", "type": "permission_prompt"},
                {"ts": m(42), "kind": "tool"}, {"ts": m(90), "kind": "stop"}],
      "bob": [{"ts": m(2), "kind": "prompt"}, {"ts": m(50), "kind": "stop"}, {"ts": m(60), "kind": "end"}]}
merges = [{"who": "alice", "ts": m(35), "title": "b", "areas": ["web"]}, {"who": "bob", "ts": m(12), "title": "a", "areas": []},
          {"who": "alice", "ts": m(14), "title": "c", "areas": []}]
posts = [{"id": "p1", "kind": "contract", "who": "alice", "ts": m(20), "time": "7:20 PM", "fact": "score@2", "text": "0-100"}]
deliveries = [{"ts": m(26), "who": "bob", "lines": ["[alice] CONTRACT CHANGE: score@2: 0-100"]}]
st = sv.build_stats(by, ["alice", "bob"], merges, posts, {"p1": "[alice] CONTRACT CHANGE: score@2: 0-100"}, deliveries, now,
                    {"AGENTCHAT_START": "19:00"})
assert st["since"] == "7:00 PM" and st["step"] == 10 and len(st["merges"]["buckets"]) == 10, (st["since"], st["step"], len(st["merges"]["buckets"]))
B = st["merges"]["buckets"]
assert B[1]["by"] == {"bob": 1, "alice": 1} and B[3]["by"] == {"alice": 1} and st["merges"]["total"] == 3, B
W = st["waits"]
assert [(w["who"], w["min"], w["open"]) for w in W["list"]] == [("alice", 6.0, False), ("alice", 2.0, False), ("alice", 10.0, True)], W["list"]
assert W["median"] == 4.0 and W["open"] == 1 and W["longest"] == 10.0, W   # bob's wait ended with his session: not counted
c = st["contract"]["changes"][0]
assert c["readers"] == [{"who": "bob", "min": 6.0}] and c["unread"] == [] and st["contract"]["medianRead"] == 6.0, c
P = {p["id"]: p for p in st["people"]}
assert P["alice"]["merges"] == 2 and P["alice"]["checks"] == {"pass": 1, "fail": 1} and P["alice"]["held"] == 1, P["alice"]
assert P["alice"]["turns"] == 2 and P["bob"]["waits"] == 0 and st["caught"]["held"] == 1, P
assert st["caught"]["unchecked"] == 1 and P["alice"]["unchecked"] == 1, st["caught"]   # a strict hold isn't unchecked
PY
echo "ok   stats: merges per bar and person, waits on a person, contract read times, gate holds"
