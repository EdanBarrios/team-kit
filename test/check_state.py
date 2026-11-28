"""Check a /api/state JSON file against the TEAM shape in ui/app/sample.js: every object has the fields the
page reads, with the right types and allowed values. Exits non-zero with the first problem."""
import json
import sys

REQ = {
    "top": {"project": str, "now": str, "people": list, "areas": list, "edges": list, "needs": list, "posts": list,
            "changes": list, "stats": dict},
    "person": {"id": str, "name": str, "initial": str, "color": int, "state": str, "stateText": str, "since": str,
               "turns": int, "summary": str, "files": list, "assumes": list, "unread": list},
    "file": {"path": str},
    "assume": {"fact": str, "v": int, "status": str},
    "area": {"id": str, "path": str, "owner": str, "what": str, "agents": list, "check": str, "lastPush": str},
    "edge": {"fact": str, "version": int},
    "need": {"id": str, "kind": str, "for": str, "from": str, "age": str, "title": str, "action": str},
    "post": {"id": str, "time": str, "who": str, "text": str},
    "change": {"id": str, "kind": str, "who": str, "title": str, "time": str, "age": str, "areas": list},
}
ALLOWED = {("person", "state"): {"waiting", "working", "failing"}, ("assume", "status"): {"current", "stale", "unread"},
           ("area", "check"): {"passing", "failing", "none"}, ("need", "kind"): {"blocked", "stale", "unbumped", "approve"},
           ("need", "action"): {"Answer", "Remind", "Approve"},
           ("change", "kind"): {"merged", "touched", "blocked", "contract", "held", "unchecked"}}


def check(kind, obj):
    assert isinstance(obj, dict), f"{kind} is not an object"
    for k, t in REQ[kind].items():
        assert k in obj, f"{kind} missing {k}: {obj}"
        assert isinstance(obj[k], t), f"{kind}.{k} should be {t.__name__}: {obj[k]!r}"
        if (kind, k) in ALLOWED:
            assert obj[k] in ALLOWED[kind, k], f"{kind}.{k} = {obj[k]!r}"


t = json.load(open(sys.argv[1]))
check("top", t)
ids = {p["id"] for p in t["people"]}
for p in t["people"]:
    check("person", p)
    [check("file", f) for f in p["files"]]
    [check("assume", a) for a in p["assumes"]]
    if "flag" in p:
        assert p["flag"]["kind"] in ("collision", "unread", "usage", "unpushed") and p["flag"]["text"]
    assert set(p["unread"]) <= {x["id"] for x in t["posts"]}, "unread names unknown posts"
for a in t["areas"]:
    check("area", a)
    assert set(a["agents"]) <= ids
for e in t["edges"]:
    check("edge", e)
    if e.get("inFlight"):
        assert isinstance(e["readBy"], list) and isinstance(e["notReadBy"], list)
    if e.get("stale"):
        assert e["staleNote"]
for n in t["needs"]:
    check("need", n)
for p in t["posts"]:
    check("post", p)
for c in t["changes"]:
    check("change", c)
    assert {a["id"] for a in t["areas"]} >= set(c["areas"]), "change names unknown areas"
# verified marks: only with member tokens on the team-kit server (t["members"]), and then a bool
if t.get("members"):
    assert t["members"] is True
    for x in t["posts"] + t["people"]:
        assert isinstance(x.get("verified"), bool), f"verified should be a bool with members: {x.get('id')}"
else:
    assert not any("verified" in x for x in t["posts"] + t["people"] + t["changes"]), "verified marks without members"
for k in ("timeLeft", "freeze"):
    if k in t:
        assert isinstance(t[k], dict)
