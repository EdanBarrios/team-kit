"""agentchat serve: the Live page's local backend. Loaded by `agentchat serve`, not run on its own.

GET  /api/state   the team as JSON, in the shape of ui/app/sample.js (window.TEAM), built from the hook
                  event spool (STATE/events/*.jsonl), read receipts (STATE/deliveries.jsonl), CONTRACT.md,
                  the repo's git log and the team channel. Nothing is made up: what we can't know is left
                  empty or out.
POST /api/post    {"text": "..."} posts to the channel as this machine's human, `[name (human)] ...`.
anything else     static files from ui/app/.

Every build is also saved as STATE/team.json (with builtAt). local_team() builds the same object from local
files only (no Slack: the channel as the hooks or serve last read it, in STATE/channel.json), for the status
line and notifier. Needs keep the same id across builds.

Bound to 127.0.0.1, and requests must name 127.0.0.1 or localhost as their Host, so other machines and
other websites (DNS rebinding) can't read the state or post. Stdlib only.
"""
import json
import os
import re
import subprocess
import sys
import threading
import time
from datetime import datetime
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

POSTS_EVERY = 10          # seconds between channel reads
UNPUSHED_AFTER = 15 * 60  # commits sitting unpushed this long get a flag
BRANCH_EVERY = 30         # seconds between looks at the team's branch for a new commit to check
BRANCH_TIMEOUT = 15 * 60  # a ./check run on the team's branch gives up after this
SYNC_EVERY = 5            # seconds between trades with the team log (TEAMKIT_SERVER)
POSTS_LIMIT = 20          # newest channel messages shown
CHANGES_LIMIT = 12        # newest Recent Changes rows
FRESH = 10 * 60           # an area merged into this recently lights up on the map
FILES_WINDOW = 3 * 3600   # edits older than this aren't "current files"
MAP_SLOTS = 6             # the page lays out six area cards; more would pile up
# top-level folders that are rarely anyone's area: guessed areas (no Owners table) take these last
NOT_AREAS = {"docs", "doc", "test", "tests", "spec", "vendor", "third_party", "scripts", "examples", "example",
             "assets", "public", "static", "dist", "build", "out", "bin", "tools", "config", "fixtures", "archive"}
WAITING_NOTES = {"permission_prompt", "idle_prompt", "elicitation_dialog", "elicitation_url_dialog",
                 "agent_needs_input"}
READ_TOOLS = {"Read", "Grep", "Glob", "LS", "NotebookRead"}
POST_KINDS = [(re.compile(r"MERGED:\s*(.*)", re.S), "merged", "Shipped {}"),
              (re.compile(r"CONTRACT CHANGE:\s*(.*)", re.S), "contract", "{}"),
              (re.compile(r"BLOCKED on ([\w.-]+):\s*(.*)", re.S), "blocked", "Blocked on {}: {}"),
              (re.compile(r"TOUCHED ([\w.-]+)'s area:\s*(.*)", re.S), "touched", "Touched {}'s area: {}")]


# ---------- small helpers ----------

def cap(name):
    """How a person's name reads on the page: Edan, not edan. Ids stay lowercase."""
    return name[:1].upper() + name[1:] if name else name


def clock(ts):
    d = datetime.fromtimestamp(ts)
    return f"{d.hour % 12 or 12}:{d.minute:02d} {'AM' if d.hour < 12 else 'PM'}"


def span(seconds):
    m = int(max(0, seconds) // 60)
    if m < 1:
        return "now"
    if m >= 48 * 60:
        return f"{m // 1440} days"
    return f"{m} min" if m < 60 else f"{m // 60} h" + (f" {m % 60} min" if m % 60 else "")


def ago(ts, now):
    s = span(now - ts)
    return "just now" if s == "now" else f"{s} ago"


class Spool:
    """Reads JSONL files incrementally: only the bytes appended since the last read are parsed."""

    def __init__(self):
        self.files = {}  # path -> (offset, [records])

    def read(self, path):
        off, recs = self.files.get(path, (0, []))
        try:
            size = path.stat().st_size
            if size < off:  # truncated or replaced: start over
                off, recs = 0, []
            if size > off:
                with open(path, "rb") as f:
                    f.seek(off)
                    chunk = f.read(size - off)
                end = chunk.rfind(b"\n") + 1  # leave a half-written last line for next time
                for line in chunk[:end].splitlines():
                    try:
                        r = json.loads(line)
                        if isinstance(r, dict):
                            recs.append(r)
                    except ValueError:
                        pass
                off += end
        except OSError:
            return recs
        self.files[path] = (off, recs)
        return recs


# ---------- inputs ----------

def owners_table(text):
    """Rows of the Owners table in CONTRACT.md: [{path, owner, what}], skipping template placeholders."""
    rows, inside = [], False
    for line in text.splitlines():
        if re.match(r"#{1,6}\s", line):
            inside = bool(re.match(r"#{1,6}\s+owners\b", line, re.I))
            continue
        if not inside or not line.strip().startswith("|"):
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if len(cells) < 2 or set(cells[0]) <= set("-: ") or cells[0].lower() == "path":
            continue
        path = cells[0].strip("` ")
        if not path or "<" in path:
            continue
        owner = cells[1].strip("` ").lower()
        rows.append({"path": path, "owner": "" if "<" in owner else owner,
                     "what": cells[2] if len(cells) > 2 and "<" not in cells[2] else ""})
    return rows


def contract_edges(text):
    """Facts from headings `### results.score@2: scorer -> web`: [{fact, version, ends: (a, b) or None}]."""
    out = {}
    for line in text.splitlines():
        m = re.match(r"#{1,6}\s+([A-Za-z_][A-Za-z0-9_.-]*)@(\d+)\s*:?\s*(.*)$", line)
        if not m:
            continue
        fact, v, rest = m.group(1), int(m.group(2)), m.group(3)
        ends = re.split(r"\s*(?:→|->)\s*", rest.strip())
        ends = (ends[0].strip("` ").lower(), ends[1].strip("` ").lower()) if len(ends) == 2 and all(ends) else None
        if fact not in out or v > out[fact]["version"]:
            out[fact] = {"fact": fact, "version": v, "ends": ends}
    return list(out.values())


def parse_post(m, line):
    """A channel message -> a post (without id/readBy). `line` is how agents saw it (agentchat.msg_line)."""
    who, human, body = "", not (m.get("bot_id") or m.get("bot")), line
    hm = re.match(r"\[([^\]]+?)( \(human\))?\]\s*(.*)$", line, re.S)
    if hm:
        who, body = hm.group(1).strip().lower(), hm.group(3)
        human = human or bool(hm.group(2))
    post = {"who": who, "kind": "human" if human else "note", "text": body.strip()}
    if human:
        post["human"] = True
    for rx, kind, fmt in POST_KINDS:
        km = rx.match(body)
        if km and not human:
            post["kind"] = kind
            post["text"] = fmt.format(*km.groups()).strip()
            if kind == "blocked":
                post["askedOf"] = km.group(1).lower()
            if kind == "contract":
                fm = re.match(r"([A-Za-z_][A-Za-z0-9_.-]*@\d+)\s*:\s*(.*)$", km.group(1), re.S)
                if fm:
                    post["fact"], post["text"] = fm.group(1), fm.group(2).strip()
            break
    if "fact" not in post:
        fm = re.search(r"\b([A-Za-z_][A-Za-z0-9_.-]*\.[A-Za-z0-9_.-]+@\d+)\b", body)
        if fm:
            post["fact"] = fm.group(1)
    return post


def matches_author(person, author, email):
    a = author.strip().lower()
    return person in (a, a.split(" ")[0] if a else "", email.split("@")[0].lower())


# ---------- the state ----------

def person_state(evs):
    """(state, since_ts, summary, last_waiting_event) from one person's events, oldest first."""
    rel = [e for e in evs if not (e.get("kind") == "notify" and e.get("type") and e["type"] not in WAITING_NOTES)]
    last = rel[-1]
    waiting = lambda e: e.get("kind") in ("stop", "notify", "end")
    if waiting(last):
        i = len(rel) - 1
        while i > 0 and waiting(rel[i - 1]):
            i -= 1
        if last.get("kind") == "end":
            return "waiting", last["ts"], "Session ended", None
        ask = next((e for e in reversed(rel) if e.get("kind") == "notify"), None) if last["kind"] == "notify" else last
        text = (ask or {}).get("text") or "the turn ended"
        return "waiting", rel[i]["ts"], f"Waiting for a human: {text}", ask
    checks = [e for e in rel if e.get("kind") == "check"]
    turn_start = next((e["ts"] for e in reversed(rel) if waiting(e)), None)
    since = next((e["ts"] for e in rel if turn_start is None or e["ts"] > turn_start), last["ts"])
    edits = [e for e in rel if e.get("file") and (turn_start is None or e["ts"] > turn_start)]
    if checks and checks[-1].get("ok") is False:
        first_fail = checks[-1]["ts"]
        for c in reversed(checks):
            if c.get("ok") is not False:
                break
            first_fail = c["ts"]
        later = [e for e in edits if e["ts"] > checks[-1]["ts"]]
        return "failing", first_fail, "./check failing" + (f". Editing {later[-1]['file']}" if later else ""), None
    k, tool = last.get("kind"), last.get("tool")
    commit = next((e for e in reversed(rel) if e.get("kind") == "commit"), None)
    if k == "tool" and last.get("file"):
        s = f"Editing {last['file']}"
    elif k == "push":
        s = f"Shipped: {commit['msg']}" if commit and commit.get("msg") else "Pushed"
    elif k == "commit":
        s = f"Committed: {last['msg']}" if last.get("msg") else "Committed"
    elif k == "check":
        s = "./check passing"
    elif k == "held" and last.get("why"):
        s = f"{(last.get('git') or 'commit').capitalize()} held by the assumption tracker"
    elif k == "held":
        s = f"Commit held until it reads {last.get('n', 'new')} team message(s)"
    elif k == "unchecked":
        s = (f"{(last.get('git') or 'commit').capitalize()} held: the team channel can't be read" if last.get("strict")
             else f"{(last.get('git') or 'commit').capitalize()} went through without the channel check")
    elif edits:
        s = f"Working on {edits[-1]['file']}"
    elif k == "prompt":
        s = "Starting a turn"
    elif tool in READ_TOOLS:
        s = "Reading the code"
    elif tool == "Bash":
        s = "Running shell commands"
    elif tool in ("WebFetch", "WebSearch"):
        s = "Reading the web"
    elif tool in ("Task", "Agent"):
        s = "Running a subagent"
    else:
        s = f"Using {tool}" if tool else "Working"
    return "working", since, s, None


FETCH = False          # serve turns this on; local_team() (the status line's snapshot) never touches the network
_last_fetch = {}


def upstream(repo):
    """The upstream branch of the clone (e.g. origin/main), fetched at most every 30s when serving."""
    try:
        up = AC.git("-C", repo, "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}").strip()
    except (subprocess.CalledProcessError, OSError):
        return None
    if FETCH and time.time() - _last_fetch.get(str(repo), 0) > 30:
        _last_fetch[str(repo)] = time.time()
        remote = up.split("/", 1)[0]
        try:
            subprocess.run(["git", "-C", str(repo), "fetch", "-q", remote], capture_output=True, timeout=10)
        except (subprocess.SubprocessError, OSError):
            pass
    return up


def facts_from_text(text, ac):
    facts = {}
    for line in text.splitlines():
        if re.match(r"#{1,6}\s", line):
            for name, v in ac.FACT.findall(line):
                facts[name] = max(int(v), facts.get(name, 0))
    return facts


def contract_text_facts(text, ac):
    """A rough 'how far along' score for a CONTRACT.md: the sum of its fact versions."""
    return sum(facts_from_text(text or "", ac).values())


def build_state(events, deliveries, repo, messages, now=None, name="", env=None, usage=None, me_verified=False):
    """The TEAM object. events/deliveries: lists of dicts from the spool. repo: project root or None.
    messages: [(slack message, line as agents saw it)], newest first. me_verified: this machine syncs with
    its own member token (its own lines never come back from the server, so they carry no mark)."""
    now = now or time.time()
    env = env if env is not None else os.environ
    warnings = []

    # people and their events
    by = {}
    for e in sorted(events, key=lambda e: e.get("ts", 0)):
        w = str(e.get("who") or "").lower()
        if w and w != "unknown" and isinstance(e.get("ts"), (int, float)):
            by.setdefault(w, []).append(e)
    names = sorted(by)
    read = {}  # who -> set of lines delivered to their agent
    for d in deliveries:
        w = str(d.get("who") or "").lower()
        if w:
            read.setdefault(w, set()).update(x for x in d.get("lines") or [] if isinstance(x, str))

    # contract and git
    contract_text, commits, stale, unbumped, facts, up = "", [], [], [], {}, None
    if repo:
        cf = Path(repo) / "CONTRACT.md"
        if cf.exists():
            contract_text = cf.read_text(errors="replace")
        try:
            # Judge staleness on the team's history, not only this clone's: read the union of HEAD and the
            # upstream branch, and the upstream CONTRACT.md when there is one. (serve fetches it every 30s.)
            up = upstream(repo)
            revs = ("HEAD", up) if up else ()
            commits = AC.commit_log(repo, revs)
            live = set(AC.git("-C", repo, "ls-files").splitlines())
            if up:
                live |= set(AC.git("-C", repo, "ls-tree", "-r", "--name-only", up).splitlines())
                try:
                    shared = AC.git("-C", repo, "show", f"{up}:CONTRACT.md")
                    if contract_text_facts(shared, AC) >= contract_text_facts(contract_text, AC):
                        contract_text = shared
                except subprocess.CalledProcessError:
                    pass
            if contract_text:
                facts = facts_from_text(contract_text, AC)
                stale = AC.stale_assumptions(repo, facts, commits, live=live)
                unbumped = AC.unbumped_edits(facts, commits)
        except (subprocess.CalledProcessError, OSError) as e:
            warnings.append(f"git: {str(e)[:120]}")

    # posts, newest first, with read receipts
    # Who's verified: only once the team uses member tokens on the team-kit server (any line the server
    # vouched for). On Slack, or with the shared token only, nothing is marked either way: no noise.
    members = bool(me_verified) or any(m.get("verified") is True for m, _ in messages) \
        or any(e.get("verified") is True for e in events)

    posts, line_of = [], {}
    for m, line in messages[:POSTS_LIMIT]:
        p = parse_post(m, line)
        ts = float(m.get("ts", 0))
        p = {"id": m.get("ts", ""), "ts": ts, "time": clock(ts), **p}
        if members:   # the server matched the name in this post to the member token that sent it
            p["verified"] = m.get("verified") is True
        line_of[p["id"]] = line
        rb = [n for n in names if n == p["who"] and not p.get("human") or line in read.get(n, ())]
        p["readBy"] = rb
        p["notReadBy"] = [n for n in names if n not in rb and not (n == p["who"] and not p.get("human"))]
        posts.append(p)
    fact_post = {}
    for p in posts:  # newest `contract` post per fact@version (other posts may only mention the fact)
        if p.get("fact") and p["kind"] == "contract":
            fact_post.setdefault(p["fact"], p)

    # current files and collisions
    files = {}
    for n in names:
        last_push = max((e["ts"] for e in by[n] if e.get("kind") == "push"), default=0)
        seen = []
        for e in reversed(by[n]):
            f = e.get("file")
            if f and e["ts"] > last_push and now - e["ts"] < FILES_WINDOW and f not in seen:
                seen.append(f)
        files[n] = seen[:6]

    def others_on(n, f):
        return [o for o in names if o != n and f in files[o]]

    people, needs = [], []
    for i, n in enumerate(names):
        evs = by[n]
        state, since, summary, ask = person_state(evs)
        flist = []
        for f in files[n]:
            o = others_on(n, f)
            flist.append({"path": f, "collision": o[0]} if o else {"path": f})
        # assumptions: their newest commit naming each fact, from the repo and from their own commit events
        named = {}
        for c in commits:  # newest first
            if matches_author(n, c["author"], c["email"]):
                for fact, v in c["assumed"].items():
                    named.setdefault(fact, (c["ts"], v))
        for e in evs:
            if e.get("kind") == "commit" and e.get("assumes"):
                for fact, v in AC.FACT.findall(e["assumes"]):
                    if e["ts"] >= named.get(fact, (0, 0))[0]:
                        named[fact] = (e["ts"], int(v))
        assumes = []
        for fact, (_, v) in sorted(named.items()):
            cur = facts.get(fact)
            status = "current"
            if cur is None or v < cur:
                p = fact_post.get(f"{fact}@{cur}")
                status = "unread" if p and n in p["notReadBy"] else "stale"
            assumes.append({"fact": fact, "v": v, "current": cur, "status": status})
        unread = [p["id"] for p in posts if n in p["notReadBy"] and p["ts"] >= evs[0]["ts"]]
        person = {"id": n, "name": cap(n), "initial": n[:1].upper(), "color": i % 3 + 1, "state": state,
                  "stateText": {"waiting": "Session ended" if summary == "Session ended" else f"Waiting on {cap(n)}",
                                "working": "Working", "failing": "Check failing"}[state],
                  "since": span(now - since), "turns": sum(1 for e in evs if e.get("kind") == "prompt"),
                  "summary": summary, "files": flist, "assumes": assumes, "unread": unread,
                  "lastSeen": ago(evs[-1]["ts"], now)}
        if members:   # their newest line came in on their own member token (or it's us, syncing on ours)
            person["verified"] = (n == name and bool(me_verified)) or evs[-1].get("verified") is True
        u = (usage or {}).get(n)
        if u and now - u.get("at", 0) < 900:   # only a recent reading: windows reset and sessions end
            person["usage"] = {k: u[k] for k in ("fiveHour", "resetsAt", "sevenDay") if u.get(k) is not None}
        last_push = max((e["ts"] for e in evs if e.get("kind") == "push"), default=0)
        held_back = [e for e in evs if e.get("kind") == "commit" and e["ts"] > last_push]
        if held_back:
            person["unpushed"] = {"n": len(held_back), "since": span(now - held_back[0]["ts"]), "ts": held_back[0]["ts"]}
        coll = next((x for x in flist if x.get("collision")), None)
        unread_fact = next((a for a in assumes if a["status"] == "unread"), None)
        if coll:
            person["flag"] = {"kind": "collision",
                              "text": f"Also editing {coll['path']}, where {cap(coll['collision'])}'s agent is working"}
        elif unread_fact:
            person["flag"] = {"kind": "unread",
                              "text": f"Hasn't read {unread_fact['fact']}@{unread_fact['current']}"}
        elif person.get("usage", {}).get("fiveHour", 0) >= 85:
            u = person["usage"]
            reset = f", resets {clock(u['resetsAt'])}" if u.get("resetsAt") else ""
            person["flag"] = {"kind": "usage", "text": f"Usage at {u['fiveHour']}% of the 5-hour limit{reset}"}
        elif held_back and now - held_back[0]["ts"] >= UNPUSHED_AFTER:
            k = len(held_back)
            person["flag"] = {"kind": "unpushed",
                              "text": f"{k} commit{'' if k == 1 else 's'} not pushed for {span(now - held_back[0]['ts'])}"}
        people.append(person)
        if ask is not None:
            perm = ask.get("kind") == "notify" and ask.get("type") == "permission_prompt"
            # id from when the wait began, so it stays the same while the agent keeps waiting
            need = {"id": f"wait-{n}-{int(since)}", "kind": "approve" if perm else "blocked", "for": n,
                    "from": n, "age": span(now - ask["ts"]),
                    "title": f"{cap(n)}'s agent needs permission" if perm else f"{cap(n)}'s agent is waiting for {cap(n)}",
                    "action": "Approve" if perm else "Answer", "where": "terminal"}
            if ask.get("text"):
                need["detail"] = ask["text"]
            needs.append(need)

    # areas
    rows, guessed = owners_table(contract_text), False
    if not rows and repo:
        try:
            tops = sorted({f.split("/")[0] for f in AC.git("-C", repo, "ls-files").splitlines()
                           if "/" in f and not f.startswith(".")})
            rows, guessed = [{"path": t + "/", "owner": "", "what": ""} for t in tops], True
        except (subprocess.CalledProcessError, OSError):
            pass
    areas, area_of, tests, last_ts = [], {}, [], {}
    for r in rows:
        path = r["path"] if r["path"].endswith("/") or "." in Path(r["path"]).name else r["path"] + "/"
        aid = Path(path.rstrip("/")).name.lower() or path
        under = lambda f, path=path: f == path or f.startswith(path) if path.endswith("/") else f == path
        agents = [n for n in names if any(under(f) for f in files[n])]
        coll = next((f for n in agents for f in files[n] if under(f) and others_on(n, f)), None)
        results = [next((e["ok"] for e in reversed(by[n]) if e.get("kind") == "check"), None) for n in agents]
        results = [x for x in results if x is not None]
        last = next((c["ts"] for c in commits if any(under(f) for f in c["files"])), None)
        a = {"id": aid, "path": path, "owner": r["owner"], "what": r["what"], "agents": agents,
             "check": "failing" if False in results else "passing" if results else "none",
             "lastPush": ago(last, now) if last else ""}
        if coll:
            a["collision"] = coll
        areas.append(a)
        tests.append((aid, under))
        last_ts[aid] = last or 0
        for key in (aid, path.rstrip("/").lower(), r["owner"]):
            if key:
                area_of.setdefault(key, aid)
    # The map holds MAP_SLOTS cards. Past that, keep the areas with an agent in them, then the most recently
    # committed to (guessed folders like docs/ or test/ last), in their table order, and count the rest.
    shown, hidden = areas, 0
    if len(areas) > MAP_SLOTS:
        rank = sorted(areas, key=lambda a: (not a["agents"], guessed and a["id"] in NOT_AREAS, -last_ts[a["id"]]))
        keep = {a["id"] for a in rank[:MAP_SLOTS]}
        shown, hidden = [a for a in areas if a["id"] in keep], len(areas) - MAP_SLOTS

    # edges: the contract's facts
    edges = []
    for f in contract_edges(contract_text):
        e = {"fact": f["fact"], "version": f["version"]}
        if f["ends"]:
            a, b = (area_of.get(x, x) for x in f["ends"])
            e["from"], e["to"] = a, b
        hits = [s for s in stale if s["fact"] == f["fact"]]
        if hits:
            e["stale"] = True
            fl = sorted({x for s in hits for x in s["files"]})
            olds = sorted({s["v"] for s in hits})
            e["staleNote"] = (f"{', '.join(fl)} still assume{'s' if len(fl) == 1 else ''} "
                              f"@{', @'.join(map(str, olds))}")
        p = fact_post.get(f"{f['fact']}@{f['version']}")
        if p:
            e["changed"], e["readBy"], e["notReadBy"] = p["time"], p["readBy"], p["notReadBy"]
            if p["notReadBy"]:
                e["inFlight"] = True
        edges.append(e)

    # needs: stale assumptions, contract edits without a bump, unanswered questions on the channel
    def fixer(s, files):
        who = next((n for n in names if matches_author(n, s["author"], s["email"])), None)
        if who is None:   # written by someone not on the team (a scaffold commit, say): the area's owner fixes it
            owners = {a["id"]: a["owner"].lower() for a in areas if a.get("owner")}
            who = next((owners[aid] for f in files for aid, under in tests if under(f) and aid in owners),
                       s["author"].lower())
        return who

    for s in stale:
        who = fixer(s, s["files"])
        files_txt = ", ".join(s["files"])
        cur = f"@{s['current']}" if s["current"] is not None else "removed"
        p = fact_post.get(f"{s['fact']}@{s['current']}")
        need = {"id": f"stale-{s['sha']}-{s['fact']}", "kind": "stale", "for": who, "from": who,
                "age": span(now - p["ts"]) if p else "",
                "title": f"{files_txt} still assume{'s' if len(s['files']) == 1 else ''} {s['fact']}@{s['v']}",
                "detail": f"The contract is on {cur}." if s["current"] is not None
                          else f"{s['fact']} is no longer in the contract.",
                "action": "Remind",
                "draft": f"{cap(who)}'s agent: {files_txt} still assume{'s' if len(s['files']) == 1 else ''} "
                         f"{s['fact']}@{s['v']}." + (f" Move it to {cur}." if s["current"] is not None else "")}
        needs.append(need)
    for u in unbumped:
        who = fixer(u, [])
        needs.append({"id": f"unbumped-{u['sha']}-{u['fact']}", "kind": "unbumped", "for": who, "from": who, "age": "",
                      "title": f"{u['fact']} changed in CONTRACT.md without a version bump",
                      "detail": f"{u['sha']} \"{u['subject']}\" edited it but left it on @{u['v']}, so nothing built on "
                                "the old meaning shows as stale.",
                      "action": "Remind",
                      "draft": f"{cap(who)}'s agent: {u['fact']} changed in CONTRACT.md ({u['sha']}) but is still "
                               f"@{u['v']}. If the shape or meaning changed, bump it to @{u['v'] + 1} and post it."})
    for i, p in enumerate(posts):
        if p.get("kind") != "blocked":
            continue
        answered = any(q["who"] == p["askedOf"] for q in posts[:i])  # anything later from them counts
        if not answered:
            needs.append({"id": f"ask-{p['id']}", "kind": "blocked", "for": p["askedOf"], "from": p["who"],
                          "age": span(now - p["ts"]), "title": f"{cap(p['who'])}'s agent asks: {p['text'].split(': ', 1)[-1]}",
                          "action": "Answer", "draft": "", "placeholder": f"Answer {cap(p['who'])}'s agent"})

    changes = recent_changes(repo, up, commits, posts, by, names, tests, area_of, now)
    areas_of = lambda fl: [aid for aid, under in tests if any(under(f) for f in fl)]
    stats = build_stats(by, names, git_merges(repo, up, commits, names, areas_of, 400,
                                              since=now - 7 * 86400), posts, line_of, deliveries, now, env)
    for a in shown:
        if any(c["kind"] == "merged" and a["id"] in c["areas"] and now - c["ts"] < FRESH for c in changes):
            a["fresh"] = True

    team = {"source": "live", "project": env.get("AGENTCHAT_PROJECT") or (Path(repo).name if repo else ""),
            "now": clock(now), "me": name, "people": people, "areas": shown, "edges": edges, "needs": needs,
            "posts": posts, "changes": changes, "stats": stats}
    if members:
        team["members"] = True
    if hidden:
        team["areasHidden"] = hidden
    if guessed:
        team["areasGuessed"] = True
    if env.get("AGENTCHAT_EVENT"):
        team["event"] = env["AGENTCHAT_EVENT"]
    for key, var in (("deadline", "AGENTCHAT_DEADLINE"), ("freeze", "AGENTCHAT_FREEZE")):
        at = at_today(env.get(var, ""), now)
        if at is None:
            continue
        left = max(0, int(at - now) // 60)
        if key == "deadline":
            team["timeLeft"] = {"h": left // 60, "m": left % 60}
        else:
            team["freeze"] = {"at": clock(at), "inMin": left}
    if warnings:
        team["warnings"] = warnings
    return team


def git_merges(repo, up, commits, names, areas_of, limit, since=0):
    """What merged into the team's branch, newest first: direct commits and merge commits (a merged PR is one
    row, titled by the PR), not a merged branch's own commits and nothing that is only in this clone."""
    out = []
    if not repo or not commits:
        return out
    try:
        main = set(AC.git("-C", repo, "rev-list", "--first-parent", "-n", str(max(60, limit * 3)), up or "HEAD").split())
    except (subprocess.CalledProcessError, OSError):
        return out
    for c in commits:   # newest first
        if len(out) >= limit or c["ts"] < since:
            break
        if not any(full.startswith(c["sha"]) for full in main):
            continue
        files, title = c["files"], c["subject"]
        try:
            if not files:   # a merge commit: what the merge brought in
                parents = AC.git("-C", repo, "rev-list", "--parents", "-n", "1", c["sha"]).split()
                if len(parents) > 2:
                    files = [f for f in AC.git("-C", repo, "diff", "--name-only", parents[1], c["sha"]).splitlines() if f]
                    pr = re.match(r"Merge pull request (#\d+)", title)
                    body = [l.strip() for l in AC.git("-C", repo, "log", "-1", "--format=%b", c["sha"]).splitlines() if l.strip()]
                    if pr and body:
                        title = f"{body[0]} ({pr.group(1)})"
        except (subprocess.CalledProcessError, OSError):
            pass
        if not files:
            continue
        who = next((n for n in names if matches_author(n, c["author"], c["email"])),
                   (c["author"].split() or [""])[0].lower())
        out.append({"id": f"commit-{c['sha']}", "ts": c["ts"], "kind": "merged", "who": who, "title": title,
                    "files": files[:6], "nfiles": len(files), "areas": areas_of(files), "sha": c["sha"]})
    return out


def wait_episodes(evs, now):
    """[(start, end or None, who)]: stretches where this agent sat waiting on its person. A wait starts when a
    turn ends or Claude Code asks for something, and ends when the person prompts or the agent acts again.
    A session ending closes it without counting it (nobody was being waited on)."""
    out, start = [], None
    for e in evs:
        k = e.get("kind")
        if k == "stop" or (k == "notify" and e.get("type") in WAITING_NOTES):
            if start is None:
                start = e["ts"]
        elif k == "end":
            start = None
        elif k in ("prompt", "tool", "check", "commit", "push", "held", "unchecked") and start is not None:
            out.append((start, e["ts"]))
            start = None
    if start is not None:
        out.append((start, None))
    return out


STEPS = (5, 10, 15, 20, 30, 60, 120, 180, 360, 720, 1440)   # minutes per bar on Stats


def build_stats(by, names, merges, posts, line_of, deliveries, now, env):
    """The Stats tab and the after-hackathon report: merges over time and by person, how long agents waited
    on a person, how fast contract changes reached every agent, and what the gate caught."""
    starts = [e["ts"] for n in names for e in by[n]] + [m["ts"] for m in merges]
    start = at_today(env.get("AGENTCHAT_START", ""), now) or (min(starts) if starts else now - 3600)
    start = min(start, now - 600)
    span = (now - start) / 60
    step = next((m for m in STEPS if span / m <= 16), STEPS[-1])
    t0 = datetime.fromtimestamp(start)   # the first bar starts on a round time
    unit = min(step, 60)
    t0 = t0.replace(minute=t0.minute // unit * unit, second=0, microsecond=0).timestamp()
    buckets = []
    t = t0
    while t < now:
        buckets.append({"t": clock(t), "ts": t, "by": {}})
        t += step * 60
    merges = [m for m in merges if m["ts"] >= t0]
    for m in merges:
        b = buckets[min(len(buckets) - 1, int((m["ts"] - t0) // (step * 60)))]
        b["by"][m["who"]] = b["by"].get(m["who"], 0) + 1

    waits = []
    for n in names:
        for a, z in wait_episodes(by[n], now):
            if (z or now) >= t0:
                waits.append({"who": n, "ts": a, "t": clock(a), "min": round(((z or now) - a) / 60, 1), "open": z is None})
    done = sorted(w["min"] for w in waits if not w["open"])
    median = lambda xs: (xs[len(xs) // 2] if len(xs) % 2 else (xs[len(xs) // 2 - 1] + xs[len(xs) // 2]) / 2) if xs else None

    seen = {}   # who -> [(ts, lines)], oldest first
    for d in sorted(deliveries, key=lambda d: d.get("ts", 0)):
        w = str(d.get("who") or "").lower()
        if w and isinstance(d.get("ts"), (int, float)):
            seen.setdefault(w, []).append((d["ts"], set(x for x in d.get("lines") or [] if isinstance(x, str))))
    changes = []
    for p in reversed(posts):   # oldest first
        if p.get("kind") != "contract" or p["ts"] < t0:
            continue
        line, readers, unread = line_of.get(p["id"]), [], []
        for n in names:
            if n == p["who"]:
                continue
            at = next((ts for ts, ls in seen.get(n, ()) if line in ls), None)
            if at is None:
                unread.append(n)
            else:
                readers.append({"who": n, "min": round(max(0, at - p["ts"]) / 60, 1)})
        changes.append({"fact": p.get("fact", ""), "who": p["who"], "t": p["time"], "ts": p["ts"], "text": p["text"],
                        "readers": readers, "unread": unread})
    reads = sorted(r["min"] for c in changes for r in c["readers"])

    held = {n: sum(1 for e in by[n] if e.get("kind") == "held" and e["ts"] >= t0) for n in names}
    unchecked = {n: sum(1 for e in by[n] if e.get("kind") == "unchecked" and not e.get("strict") and e["ts"] >= t0)
                 for n in names}
    people = []
    for n in sorted(set(names) | {m["who"] for m in merges}):
        evs = [e for e in by.get(n, []) if e["ts"] >= t0]
        ws = [w for w in waits if w["who"] == n]
        checks = [e.get("ok") for e in evs if e.get("kind") == "check"]
        people.append({"id": n, "merges": sum(1 for m in merges if m["who"] == n),
                       "turns": sum(1 for e in evs if e.get("kind") == "prompt"),
                       "checks": {"pass": checks.count(True), "fail": checks.count(False)},
                       "waits": len(ws), "waitMin": round(sum(w["min"] for w in ws)),
                       "longestWait": max((w["min"] for w in ws), default=0), "held": held.get(n, 0),
                       "unchecked": unchecked.get(n, 0)})
    return {"since": clock(t0), "sinceTs": t0, "until": clock(now), "step": step,
            "merges": {"total": len(merges), "buckets": [{"t": b["t"], "by": b["by"]} for b in buckets],
                       "list": [{k: m[k] for k in ("who", "title", "ts", "areas")} | {"t": clock(m["ts"])} for m in merges]},
            "waits": {"count": len(waits), "open": sum(1 for w in waits if w["open"]),
                      "median": median(done), "longest": max((w["min"] for w in waits), default=None),
                      "list": sorted(waits, key=lambda w: w["ts"])},
            "contract": {"changes": changes, "medianRead": median(reads), "slowestRead": reads[-1] if reads else None},
            "caught": {"held": sum(held.values()), "unchecked": sum(unchecked.values())},
            "people": people}


def recent_changes(repo, up, commits, posts, by, names, tests, area_of, now):
    """Recent Changes, newest first: what merged into the team's branch (and which areas it touched), who
    touched someone else's area, who got blocked, contract changes, commits the gate held, and commits that
    went through without the gate's check because the channel couldn't be read."""
    def areas_of(files):
        return [aid for aid, under in tests if any(under(f) for f in files)]

    out = git_merges(repo, up, commits, names, areas_of, CHANGES_LIMIT)
    merges = list(out)

    def lead_area(text):   # "web: the tree renders" names the web area
        m = re.match(r"\s*([\w./-]+?)/?:", text)
        return [area_of[m.group(1).lower()]] if m and m.group(1).lower() in area_of else []

    for i, p in enumerate(posts):
        k, base = p.get("kind"), {"id": f"post-{p['id']}", "ts": p["ts"], "who": p["who"],
                                  **({"verified": p["verified"]} if "verified" in p else {})}
        if k == "merged":
            # an agent's MERGED post for a commit already listed from git says the same thing
            if any(c["who"] == p["who"] and -120 <= p["ts"] - c["ts"] < 1800 for c in merges):
                continue
            title = re.sub(r"^Shipped\s+", "", p["text"])
            out.append({**base, "kind": "merged", "title": title, "areas": lead_area(title)})
        elif k == "touched":
            m = re.match(r"Touched ([\w.-]+)'s area:\s*(.*)", p["text"], re.S)
            owner = m.group(1).lower() if m else ""
            out.append({**base, "kind": "touched", "title": m.group(2) if m else p["text"], "owner": owner,
                        "areas": [area_of[owner]] if owner in area_of else []})
        elif k == "blocked":
            answered = any(q["who"] == p["askedOf"] for q in posts[:i])
            out.append({**base, "kind": "blocked", "title": p["text"].split(": ", 1)[-1], "askedOf": p["askedOf"],
                        "resolved": answered, "areas": []})
        elif k == "contract":
            out.append({**base, "kind": "contract", "title": p["text"], "fact": p.get("fact", ""),
                        "readBy": p["readBy"], "notReadBy": p["notReadBy"], "areas": []})
    for n in names:
        for e in by[n]:
            if e.get("kind") == "held" and e.get("why"):
                out.append({"id": f"held-{n}-{int(e['ts'])}", "ts": e["ts"], "kind": "held", "who": n, "areas": [],
                            "title": f"{(e.get('git') or 'commit').capitalize()} held by the assumption tracker: "
                                     f"{e.get('text', '')}"})
            elif e.get("kind") == "held":
                k = e.get("n") or 0
                out.append({"id": f"held-{n}-{int(e['ts'])}", "ts": e["ts"], "kind": "held", "who": n, "areas": [],
                            "title": f"Commit held until the agent read {k} new message{'' if k == 1 else 's'}"})
            elif e.get("kind") == "unchecked":
                what = e.get("git") or "commit"
                title = (f"{what.capitalize()} held: the team channel couldn't be read (strict gate)" if e.get("strict")
                         else f"{what.capitalize()} went through without the read-before-commit check: the channel "
                              "couldn't be read")
                out.append({"id": f"unchecked-{n}-{int(e['ts'])}", "ts": e["ts"], "kind": "unchecked", "who": n,
                            "areas": [], "title": title, "strict": bool(e.get("strict")), "err": e.get("err", "")})
    out.sort(key=lambda c: -c["ts"])
    for c in out[:CHANGES_LIMIT]:
        c["time"], c["age"] = clock(c["ts"]), ago(c["ts"], now)
    return out[:CHANGES_LIMIT]


def at_today(hhmm, now):
    m = re.match(r"^\s*(\d{1,2}):(\d{2})\s*$", hhmm or "")
    if not m:
        return None
    d = datetime.fromtimestamp(now).replace(hour=int(m.group(1)), minute=int(m.group(2)), second=0, microsecond=0)
    return d.timestamp()


# ---------- the server ----------

AC = None  # the agentchat module: set by run(), or loaded by agentchat() for local_team()


def agentchat():
    """The agentchat module (bin/agentchat has no .py, so it's loaded by path), with .env applied."""
    global AC
    if AC is None:
        import importlib.machinery
        import importlib.util
        loader = importlib.machinery.SourceFileLoader("agentchat", str(Path(__file__).resolve().with_name("agentchat")))
        mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("agentchat", loader))
        loader.exec_module(mod)
        mod.load_env()
        AC = mod
    return AC


def cached_channel(states):
    """[(message, line)] newest first, from each state dir's channel.json (what the hooks and serve last read)."""
    keep = {}
    for st in states:
        try:
            for m in json.loads((Path(st) / "channel.json").read_text()).get("messages", []):
                if m.get("ts") and m.get("line"):
                    keep[m["ts"]] = m
        except (OSError, ValueError, AttributeError):
            pass
    return [(m, m["line"]) for m in sorted(keep.values(), key=lambda m: -float(m["ts"]))]


def synced_as(state_dir):
    """The member this machine last synced as (the server's word, in STATE/sync.json), or None."""
    try:
        a = json.loads((Path(state_dir) / "sync.json").read_text()).get("actor")
        return a if isinstance(a, str) and a else None
    except (OSError, ValueError, AttributeError):
        return None


def read_usage(states):
    """{person: {fiveHour, resetsAt, sevenDay, at}} from STATE/usage/<person>.json (written by the status line)."""
    out = {}
    for st in states:
        for f in sorted((Path(st) / "usage").glob("*.json")):
            try:
                u = json.loads(f.read_text())
            except (OSError, ValueError):
                continue
            if u.get("at", 0) > out.get(f.stem, {}).get("at", 0):
                out[f.stem] = u
    return out


def gather(states, spool=None):
    """All events and read receipts from the state dirs."""
    spool, events, deliveries = spool or Spool(), [], []
    for st in states:
        st = Path(st)
        for f in sorted((st / "events").glob("*.jsonl")):
            events += spool.read(f)
        deliveries += spool.read(st / "deliveries.jsonl")
    return events, deliveries


def write_snapshot(team, state_dir):
    """STATE/team.json: the last TEAM built, for readers that can't wait for a build (the status line)."""
    try:
        tmp = Path(state_dir) / f".team.{os.getpid()}.{threading.get_ident()}.tmp"
        tmp.write_text(json.dumps(team))
        os.replace(tmp, Path(state_dir) / "team.json")
    except OSError:
        pass


def local_team(repo=None, states=None, now=None, write=False):
    """The TEAM dict from local files only, no network: the event spool, read receipts, the channel as last
    read (channel.json), CONTRACT.md and git log in `repo` (default: the git repo around the cwd, if any).
    states: state dirs to merge (default AGENTCHAT_STATE). write=True also saves it as team.json."""
    ac = agentchat()
    states = [Path(s) for s in states] if states else ac.states()
    if repo is None:
        try:
            repo = Path(ac.git("rev-parse", "--show-toplevel").strip())
        except (subprocess.CalledProcessError, OSError):
            repo = None
    events, deliveries = gather(states)
    team = build_state(events, deliveries, repo, cached_channel(states), now=now, name=ac.me(), usage=read_usage(states),
                       me_verified=synced_as(states[0]) == ac.me())
    team["builtAt"] = round(now or time.time(), 3)
    b = branch_view(states[0], [p["id"] for p in team["people"]], now or time.time())
    if b:
        team["branch"] = b
    if write:
        write_snapshot(team, states[0])
    return team


class BranchCheck(threading.Thread):
    """Runs ./check on a clean copy of the team's branch (upstream, or HEAD without one) whenever it moves,
    in a worktree under STATE/branch-check, and records the result in STATE/branch.json. Ignored files such
    as installed dependencies stay between runs. Off with TEAMKIT_BRANCH_CHECK=0."""
    daemon = True

    def __init__(self, repo, state_dir):
        super().__init__(name="branch-check")
        self.repo, self.state_dir = Path(repo), Path(state_dir)
        self.wt = self.state_dir / "branch-check" / re.sub(r"[^A-Za-z0-9_.-]", "_", self.repo.name or "repo")

    def run(self):
        while True:
            try:
                self.once()
            except Exception as e:   # never take serve down; say what happened
                write_branch(self.state_dir, {**read_branch_file(self.state_dir), "error": str(e)[:160]})
            time.sleep(BRANCH_EVERY)

    def once(self):
        up = upstream(self.repo)
        ref = up or "HEAD"
        sha = AC.git("-C", self.repo, "rev-parse", ref).strip()
        cur = read_branch_file(self.state_dir)
        if cur.get("sha") == sha and cur.get("state") in ("passing", "failing", "none"):
            return
        base = {"ref": ref, "sha": sha}
        try:
            AC.git("-C", self.repo, "cat-file", "-e", f"{sha}:check")
        except subprocess.CalledProcessError:
            write_branch(self.state_dir, {**base, "state": "none", "at": time.time()})
            return
        if not (self.wt / ".git").exists():
            self.wt.parent.mkdir(parents=True, exist_ok=True)
            AC.git("-C", self.repo, "worktree", "prune")
            AC.git("-C", self.repo, "worktree", "add", "--detach", "-f", str(self.wt), sha)
        else:
            AC.git("-C", self.wt, "checkout", "--detach", "--force", "-q", sha)
            AC.git("-C", self.wt, "clean", "-fdq")   # keeps ignored files, so installed dependencies stay
        write_branch(self.state_dir, {**cur, **base, "state": "running", "started": time.time()})
        t0 = time.time()
        try:
            r = subprocess.run(["./check"], cwd=self.wt, capture_output=True, text=True, timeout=BRANCH_TIMEOUT,
                               stdin=subprocess.DEVNULL)
            ok, out = r.returncode == 0, (r.stdout or "") + (r.stderr or "")
        except subprocess.TimeoutExpired:
            ok, out = False, f"./check took longer than {BRANCH_TIMEOUT // 60} min"
        an, ae, subject = (AC.git("-C", self.repo, "log", "-1", "--format=%an%x1f%ae%x1f%s", sha).strip().split("\x1f") + ["", "", ""])[:3]
        res = {**base, "state": "passing" if ok else "failing", "at": time.time(), "took": round(time.time() - t0, 1),
               "author": an, "email": ae, "subject": subject,
               "tail": [l for l in out.strip().splitlines() if l.strip()][-6:]}
        if not ok:   # broken since the first failing commit, not the latest
            res["since"] = cur.get("since") or time.time()
            res["brokeBy"] = cur.get("brokeBy") if cur.get("since") else {"author": an, "email": ae, "subject": subject, "sha": sha}
        write_branch(self.state_dir, res)


def read_branch_file(state_dir):
    try:
        return json.loads((Path(state_dir) / "branch.json").read_text())
    except (OSError, ValueError):
        return {}


def write_branch(state_dir, data):
    try:
        tmp = Path(state_dir) / f".branch.{os.getpid()}.tmp"
        tmp.write_text(json.dumps(data))
        os.replace(tmp, Path(state_dir) / "branch.json")
    except OSError:
        pass


def branch_view(state_dir, names, now):
    """What the header and status line say about the team's branch, from STATE/branch.json (None if unknown)."""
    b = read_branch_file(state_dir)
    if b.get("state") not in ("passing", "failing", "running") or not b.get("ref"):
        return None
    name = b["ref"].split("/", 1)[-1] if b["ref"] != "HEAD" else "this branch"
    v = {"name": name, "state": b["state"], "sha": (b.get("sha") or "")[:7]}
    if b.get("at"):
        v["checked"] = ago(b["at"], now)
    if b["state"] == "running" and b.get("since"):
        v["was"] = "failing"
    if b.get("since") and b["state"] != "passing":
        v["since"] = clock(b["since"])
        brk = b.get("brokeBy") or {}
        who = next((n for n in names if matches_author(n, brk.get("author", ""), brk.get("email", ""))),
                   (brk.get("author", "").split() or [""])[0].lower())
        v["by"], v["subject"] = cap(who), brk.get("subject", "")
    if b.get("tail") and b["state"] == "failing":
        v["tail"] = b["tail"]
    return v


class Live:
    def __init__(self, repo, states=None):
        self.repo, self.fixed, self.spool = repo, bool(states), Spool()
        self.states = states or AC.states()
        self.lock = threading.Lock()
        self.read_at, self.slack_error = 0.0, None
        self.sync_at, self.sync_error = 0.0, None

    def sync(self):
        """With TEAMKIT_SERVER: trade events with the team log at most every SYNC_EVERY seconds."""
        if not AC.server() or time.time() - self.sync_at < SYNC_EVERY:
            return
        self.sync_at = time.time()
        try:
            AC.sync(timeout=3)
            self.sync_error = None
        except Exception as e:
            self.sync_error = str(e)[:120]
        if not self.fixed:
            self.states = AC.states()   # STATE/remote appears after the first pull

    def refresh_channel(self):
        """Read the channel from Slack at most every POSTS_EVERY seconds, into channel.json."""
        if not AC.channel_configured():
            return
        if time.time() - self.read_at < POSTS_EVERY:
            return
        self.read_at = time.time()
        try:
            ms = AC.slack("conversations.history", {"channel": AC.channel(),
                                                    "limit": POSTS_LIMIT + 10}, timeout=3).get("messages", [])
            self.states[0].mkdir(parents=True, exist_ok=True)
            AC.remember_channel([(m, line) for m in ms for line in [AC.msg_line(m, 1.0)] if line], self.states[0])
            self.slack_error = None
        except Exception as e:  # show the last good read
            self.slack_error = str(e)[:120]

    def state(self):
        with self.lock:
            self.refresh_channel()
            self.sync()
            events, deliveries = gather(self.states, self.spool)
            now = time.time()
            team = build_state(events, deliveries, self.repo, cached_channel(self.states),
                               now=now, name=AC.me(), usage=read_usage(self.states),
                               me_verified=synced_as(self.states[0]) == AC.me())
            team["builtAt"] = round(now, 3)
            if self.slack_error:
                team.setdefault("warnings", []).append(f"channel: {self.slack_error}")
            if self.sync_error:
                team.setdefault("warnings", []).append(f"sync: {self.sync_error}")
            b = branch_view(self.states[0], [p["id"] for p in team["people"]], now)
            if b:
                team["branch"] = b
            write_snapshot(team, self.states[0])
            return team

    def post(self, text):
        with self.lock:
            msg = AC.post(text, human=True)
            self.read_at = 0  # show it on the next poll
            return msg


def handler(live, port):
    hosts = {f"127.0.0.1:{port}", f"localhost:{port}"}
    origins = {f"http://{h}" for h in hosts}

    class H(SimpleHTTPRequestHandler):
        def __init__(self, *a, **kw):
            super().__init__(*a, directory=str(AC.KIT / "ui" / "app"), **kw)

        def log_message(self, *a):
            pass

        def send_json(self, code, body):
            b = json.dumps(body).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(b)))
            self.end_headers()
            self.wfile.write(b)

        def allowed(self):
            if self.headers.get("Host") not in hosts:
                self.send_json(403, {"ok": False, "error": "local only"})
                return False
            return True

        def do_GET(self):
            if not self.allowed():
                return
            if self.path.split("?")[0] == "/api/state":
                try:
                    return self.send_json(200, live.state())
                except Exception as e:
                    return self.send_json(500, {"ok": False, "error": str(e)[:200]})
            return super().do_GET()

        def do_HEAD(self):
            if self.allowed():
                super().do_HEAD()

        def do_POST(self):
            if not self.allowed():
                return
            if self.path != "/api/post":
                return self.send_json(404, {"ok": False, "error": "not found"})
            origin = self.headers.get("Origin")
            if origin and origin not in origins:
                return self.send_json(403, {"ok": False, "error": "local only"})
            if not (self.headers.get("Content-Type") or "").startswith("application/json"):
                return self.send_json(415, {"ok": False, "error": "send JSON"})
            try:
                n = int(self.headers.get("Content-Length") or 0)
                text = json.loads(self.rfile.read(min(n, 16384)) or b"{}").get("text", "")
            except (ValueError, AttributeError):
                return self.send_json(400, {"ok": False, "error": "bad JSON"})
            text = str(text).strip()
            if not text or len(text) > 2000:
                return self.send_json(400, {"ok": False, "error": "text must be 1 to 2000 characters"})
            try:
                return self.send_json(200, {"ok": True, "posted": live.post(text)})
            except (Exception, SystemExit) as e:
                return self.send_json(502, {"ok": False, "error": str(e)[:200]})

    return H


def run(ac, argv):
    global AC, FETCH
    AC, FETCH = ac, True
    port, repo, states = 8766, None, []
    args = list(argv)
    while args:
        a = args.pop(0)
        if a == "--port" and args:
            port = int(args.pop(0))
        elif a == "--repo" and args:
            repo = Path(args.pop(0)).resolve()
        elif a == "--state" and args:
            states.append(Path(args.pop(0)).expanduser())
        else:
            raise SystemExit("agentchat: usage: agentchat serve [--port 8766] [--repo DIR] [--state DIR ...]")
    if repo is None:
        try:
            repo = Path(AC.git("rev-parse", "--show-toplevel").strip())
        except (subprocess.CalledProcessError, FileNotFoundError):
            print("agentchat serve: not in a git repo, so no contract or git history (use --repo)", file=sys.stderr)
    live = Live(repo, states)
    if repo and os.environ.get("TEAMKIT_BRANCH_CHECK", "1") != "0":
        BranchCheck(repo, live.states[0]).start()
    srv = ThreadingHTTPServer(("127.0.0.1", port), handler(live, port))
    print(f"agentchat serve: http://127.0.0.1:{port}/  (repo {repo or '-'}, state "
          f"{', '.join(map(str, live.states))})", flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
