"""Write the evidence for one mock hackathon run (test/mock_hackathon.sh) as Markdown: the contract change,
when each other agent first saw it and how, commits the gate held, when stale assumptions appeared on the
page and when they cleared, the human question, every commit with its Assumes trailer, and the final checks.
Built only from what the run left on disk: each laptop's state dir, the page snapshots, git, and results.txt.

    python3 test/mock_evidence.py <workdir> [model]"""
import json
import subprocess
import sys
from datetime import datetime
from pathlib import Path

T = Path(sys.argv[1]); MODEL = sys.argv[2] if len(sys.argv) > 2 else "?"
PEOPLE = ("edan", "keon", "brendan")
t = lambda ts: datetime.fromtimestamp(ts).strftime("%H:%M:%S")


def jsonl(path):
    out = []
    try:
        for line in open(path):
            try:
                out.append(json.loads(line))
            except ValueError:
                pass
    except OSError:
        pass
    return out


rows = []   # (ts, what)
channel = {}
for st in [T / "state-view"] + [T / f"state-{p}" for p in PEOPLE]:
    try:
        for m in json.load(open(st / "channel.json")).get("messages", []):
            channel[m["ts"]] = m["line"]
    except (OSError, ValueError):
        pass
changes = [(float(ts), line) for ts, line in channel.items() if "CONTRACT CHANGE:" in line]
for ts, line in sorted(changes):
    rows.append((ts, f"Contract change posted: `{line[:140]}`"))
    for p in PEOPLE:
        if line.startswith(f"[{p}]"):
            continue
        seen = sorted((d["ts"], d.get("via", "?")) for d in jsonl(T / f"state-{p}" / "deliveries.jsonl")
                      if line in (d.get("lines") or []) and d["ts"] >= ts)
        if seen:
            rows.append((seen[0][0], f"{p}'s agent first saw it ({seen[0][1]}, {round((seen[0][0] - ts) / 60, 1)} min later)"))
        else:
            rows.append((ts, f"{p}'s agent never saw it"))
for ts, line in sorted((float(ts), l) for ts, l in channel.items()):
    if "BLOCKED on" in line or "(human)]" in line:
        rows.append((ts, f"Channel: `{line[:140]}`"))
for p in PEOPLE:
    for e in jsonl(T / f"state-{p}" / "events" / f"{p}.jsonl"):
        if e.get("kind") == "held" and e.get("why"):
            rows.append((e["ts"], f"Assumption tracker held {p}'s {e.get('git', 'commit')} ({e['why']}): {e.get('text', '')}"))
        elif e.get("kind") == "held":
            rows.append((e["ts"], f"Gate held {p}'s commit until it read {e.get('n')} new message(s)"))
        if e.get("kind") == "unchecked":
            rows.append((e["ts"], f"Gate couldn't read the channel at {p}'s {e.get('git', 'commit')} "
                                  f"({'held: strict' if e.get('strict') else 'let it through unchecked'}): {e.get('err', '')}"))
        elif e.get("kind") == "commit":
            rows.append((e["ts"], f"{p} committed: {e.get('msg', '')[:90]} (Assumes: {e.get('assumes') or 'none'})"))
        elif e.get("kind") == "push":
            rows.append((e["ts"], f"{p} pushed"))

# what the page showed over time: stale assumptions and unread contract changes, from the snapshots
shown, prev = [], {}
for snap in jsonl(T / "timeline.jsonl"):
    now = {}
    for n in snap.get("needs", []):
        if n.get("kind") == "stale":
            now[n["id"]] = f"Page: stale assumption for {n['for']}: {n['title']}"
    for e in snap.get("edges", []):
        if e.get("inFlight"):
            now[f"flight-{e['fact']}@{e['version']}"] = f"Page: {e['fact']}@{e['version']} not read by {', '.join(e.get('notReadBy') or [])}"
    ts = snap.get("builtAt", 0)
    for k, v in now.items():
        if k not in prev:
            rows.append((ts, v + " (appeared)"))
    for k, v in prev.items():
        if k not in now:
            rows.append((ts, v + " (cleared)"))
    prev = now
for k, v in prev.items():
    rows.append((max((s.get("builtAt", 0) for s in jsonl(T / "timeline.jsonl")), default=0), v + " (still showing at the end)"))

log = subprocess.run(["git", "-C", str(T / "final"), "log", "--reverse", "--format=%h%x1f%an%x1f%s%x1f%B%x1e"],
                     capture_output=True, text=True).stdout
commits = []
for rec in log.split("\x1e"):
    if rec.strip():
        sha, an, subj, body = rec.strip().split("\x1f", 3)
        assumes = next((l.split(":", 1)[1].strip() for l in body.splitlines() if l.lower().startswith("assumes:")), "-")
        commits.append(f"| `{sha}` | {an} | {subj} | {assumes} |")
results = (T / "results.txt").read_text() if (T / "results.txt").exists() else "(no results recorded)\n"
start = min((r[0] for r in rows), default=0)
out = [f"# Mock hackathon run, {datetime.fromtimestamp(start or 0).strftime('%Y-%m-%d %H:%M')}", "",
       f"Three Claude Code agents ({MODEL}) on separate clones and state dirs, coordinating through a local team-kit "
       "server. Produced by test/mock_hackathon.sh; built from the run's files by test/mock_evidence.py.", "",
       "## Result", "", "```", results.strip(), "```", "", "## Timeline", "", "| Time | What happened |", "|---|---|"]
out += [f"| {t(ts)} | {what.replace('|', '/')} |" for ts, what in sorted(rows)]
out += ["", "## Commits on main", "", "| Commit | Author | Subject | Assumes |", "|---|---|---|---|"] + commits
print("\n".join(out))
