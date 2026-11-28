// Sample data for the Live page: the Archil team at 8:42 PM, deadline 10:00 PM.
// Shaped like what the hooks will emit; every summary is built from events, not written by a model.
window.TEAM = {
  project: "Fork Swarm",
  event: "Archil Hackathon",
  now: "8:42 PM",
  me: "edan",          // whose page this is: their Human Tasks come first
  branch: { name: "main", state: "passing", checked: "2 min ago", sha: "4f2a9c1" },
  timeLeft: { h: 1, m: 18 },
  freeze: { at: "9:10 PM", inMin: 28 },

  people: [
    { id: "edan", name: "Edan", initial: "E", color: 1, state: "waiting", stateText: "Waiting on Edan", since: "4 min", turns: 41,
      summary: "Wants an OK to ship: run each agent step in its own forked sandbox",
      flag: { kind: "collision", text: "Also editing src/sandbox/pool.py, where Keon's agent is working" },
      files: [{ path: "src/orchestrator/runner.py" }, { path: "src/sandbox/pool.py", collision: "keon" }],
      assumes: [{ fact: "sandbox.fork", v: 2, current: 3, status: "stale" }, { fact: "results.score", v: 2, current: 2, status: "current" }],
      unread: [], usage: { fiveHour: 58, sevenDay: 31 } },
    { id: "keon", name: "Keon", initial: "K", color: 3, state: "working", stateText: "Working", since: "22 min", turns: 33,
      summary: "Building pause and resume in the sandbox pool. Asked Edan which checkpoint fork() should take",
      flag: { kind: "collision", text: "Edan's agent is also editing src/sandbox/pool.py" },
      files: [{ path: "src/sandbox/pool.py", collision: "edan" }, { path: "src/sandbox/checkpoint.py" }],
      assumes: [{ fact: "sandbox.fork", v: 3, current: 3, status: "current" }, { fact: "results.score", v: 2, current: 2, status: "current" }],
      unread: [], usage: { fiveHour: 91, resetsAt: "9:00 PM", sevenDay: 64 } },
    { id: "brendan", name: "Brendan", initial: "B", color: 2, state: "failing", stateText: "Check failing", since: "9 min", turns: 29,
      summary: "2 web tests failing in web/scores.ts",
      flag: { kind: "unread", text: "Hasn't read results.score@2, which web/ uses" },
      files: [{ path: "web/scores.ts" }, { path: "web/tree.tsx" }],
      assumes: [{ fact: "results.score", v: 1, current: 2, status: "unread" }, { fact: "demo.inputs", v: 1, current: 1, status: "current" }],
      unread: ["p1"], usage: { fiveHour: 34, sevenDay: 22 } },
  ],

  areas: [
    { id: "orchestrator", path: "src/orchestrator/", owner: "edan", what: "Agent loop, one fork per step",
      agents: ["edan"], check: "passing", lastPush: "12 min ago" },
    { id: "sandbox", path: "src/sandbox/", owner: "keon", what: "Archil pool, pause and resume",
      agents: ["keon", "edan"], check: "passing", lastPush: "3 min ago", collision: "src/sandbox/pool.py", fresh: true },
    { id: "web", path: "web/", owner: "brendan", what: "Live tree of forks for the demo",
      agents: ["brendan"], check: "failing", lastPush: "25 min ago" },
    { id: "demo", path: "demo/", owner: "brendan", what: "Script, sample inputs, pitch",
      agents: [], check: "none", lastPush: "1 h ago" },
  ],

  // interfaces between areas: the contract's facts
  edges: [
    { from: "orchestrator", to: "sandbox", fact: "sandbox.fork", version: 3, provider: "sandbox", stale: true,
      staleNote: "runner.py still assumes @2" },
    { from: "sandbox", to: "web", fact: "results.score", version: 2, provider: "sandbox", inFlight: true,
      readBy: ["edan", "keon"], notReadBy: ["brendan"] },
    { from: "web", to: "demo", fact: "demo.inputs", version: 1, provider: "demo" },
  ],

  // what needs a person; each action posts to the team channel, where agents read it mid-turn
  needs: [
    { id: "n1", kind: "blocked", for: "edan", from: "keon", age: "11 min",
      title: "Keon's agent asks: which checkpoint should fork() take for a past step?",
      action: "Answer", draft: "", placeholder: "Answer Keon's agent" },
    { id: "n2", kind: "stale", for: "edan", from: "edan", age: "6 min",
      title: "src/orchestrator/runner.py still assumes sandbox.fork@2",
      detail: "The contract is on @3: fork() takes checkpoint = current or previous.",
      action: "Remind", draft: "Edan's agent: runner.py still assumes sandbox.fork@2. Move it to @3 (checkpoint = current or previous)." },
    { id: "n3", kind: "approve", for: "edan", from: "edan", age: "4 min", where: "terminal",
      title: "Edan's agent needs permission",
      detail: "Claude needs your permission to use Bash: git push origin main",
      action: "Approve" },
    { id: "n4", kind: "blocked", for: "keon", from: "brendan", age: "2 min",
      title: "Brendan's agent asks: does /api/tree page its results?",
      action: "Answer", draft: "", placeholder: "Answer Brendan's agent" },
  ],

  // the contract: every change to a fact, newest first, and the facts as they stand now
  contract: {
    since: "7:31 PM",
    facts: [
      { fact: "sandbox.fork", v: 3, provider: "sandbox", users: ["orchestrator"],
        text: "fork(step, checkpoint) returns a sandbox id. checkpoint is current or previous" },
      { fact: "results.score", v: 2, provider: "sandbox", users: ["web"],
        text: "score is an integer from 0 to 100" },
      { fact: "demo.inputs", v: 1, provider: "demo", users: ["web"],
        text: "demo/inputs.json is a list of { prompt, expected }" },
    ],
    changes: [
      { id: "c5", time: "8:39 PM", who: "keon", fact: "results.score", from: 1, to: 2,
        before: "score is a float from 0 to 1", after: "score is an integer from 0 to 100",
        why: "The demo shows percentages; the float kept rounding to 0.67 on screen",
        read: [{ who: "edan", at: "8:40 PM", via: "mid-turn" }, { who: "keon", at: "8:39 PM", via: "author" }], unread: ["brendan"],
        behind: [{ file: "web/scores.ts", who: "brendan", assumes: 1 }] },
      { id: "c4", time: "8:05 PM", who: "keon", fact: "sandbox.fork", from: 2, to: 3,
        before: "fork(step) returns a sandbox id, always from the current state",
        after: "fork(step, checkpoint) returns a sandbox id. checkpoint is current or previous",
        why: "Replaying a past step needs the state from before it",
        read: [{ who: "edan", at: "8:07 PM", via: "commit gate" }, { who: "brendan", at: "8:06 PM", via: "mid-turn" }, { who: "keon", at: "8:05 PM", via: "author" }], unread: [],
        behind: [{ file: "src/orchestrator/runner.py", who: "edan", assumes: 2 }] },
      { id: "c3", time: "7:44 PM", who: "keon", fact: "sandbox.fork", from: 1, to: 2,
        before: "fork(step) returns a Sandbox object", after: "fork(step) returns a sandbox id, always from the current state",
        why: "Sandbox objects can't cross the process boundary",
        read: [{ who: "edan", at: "7:45 PM", via: "prompt" }, { who: "brendan", at: "7:47 PM", via: "prompt" }, { who: "keon", at: "7:44 PM", via: "author" }], unread: [], behind: [] },
      { id: "c2", time: "7:38 PM", who: "brendan", fact: "demo.inputs", from: 0, to: 1,
        before: "", after: "demo/inputs.json is a list of { prompt, expected }",
        why: "Added so web/ can load the demo's sample inputs",
        read: [{ who: "edan", at: "7:40 PM", via: "prompt" }, { who: "keon", at: "7:39 PM", via: "mid-turn" }, { who: "brendan", at: "7:38 PM", via: "author" }], unread: [], behind: [] },
      { id: "c1", time: "7:31 PM", who: "all", fact: "contract", from: 0, to: 1,
        before: "", after: "Written together: 4 areas, sandbox.fork@1 and results.score@1, the demo in 5 steps",
        why: "The kickoff", read: [], unread: [], behind: [] },
    ],
  },

  // Recent Changes, newest first: merges into the team's branch (from git), and the agents' MERGED, TOUCHED,
  // BLOCKED and CONTRACT CHANGE posts, plus commits the read-before-commit gate held
  changes: [
    { id: "c-m14", time: "8:39 PM", age: "3 min ago", kind: "merged", who: "keon", title: "Pause and resume for pooled sandboxes (#14)",
      areas: ["sandbox"], files: ["src/sandbox/pool.py", "src/sandbox/checkpoint.py", "src/sandbox/test_pool.py"], nfiles: 3 },
    { id: "c-k2", time: "8:39 PM", age: "3 min ago", kind: "contract", who: "keon", fact: "results.score@2", title: "Score is now 0 to 100 (was 0 to 1)",
      areas: [], readBy: ["edan", "keon"], notReadBy: ["brendan"] },
    { id: "c-h1", time: "8:36 PM", age: "6 min ago", kind: "held", who: "brendan", title: "Commit held until the agent read 1 new message", areas: [] },
    { id: "c-t1", time: "8:34 PM", age: "8 min ago", kind: "touched", who: "edan", owner: "keon", title: "a fork hook in pool.py for the runner", areas: ["sandbox"] },
    { id: "c-b1", time: "8:31 PM", age: "11 min ago", kind: "blocked", who: "keon", askedOf: "edan", resolved: false,
      title: "which checkpoint should fork() take for a past step?", areas: [] },
    { id: "c-m12", time: "8:30 PM", age: "12 min ago", kind: "merged", who: "edan", title: "orchestrator: one fork per agent step",
      areas: ["orchestrator"], files: ["src/orchestrator/runner.py"], nfiles: 1 },
    { id: "c-m11", time: "8:17 PM", age: "25 min ago", kind: "merged", who: "brendan", title: "web: the fork tree renders from /api/tree",
      areas: ["web"], files: ["web/tree.tsx", "web/api.ts"], nfiles: 2 },
  ],

  // Stats: built by agentchat serve from the same events, git history and read receipts
  stats: {"since": "7:00 PM", "sinceTs": 1795575600.0, "until": "8:42 PM", "step": 10, "merges": {"total": 14, "buckets": [{"t": "7:00 PM", "by": {}}, {"t": "7:10 PM", "by": {"brendan": 1, "edan": 1}}, {"t": "7:20 PM", "by": {"keon": 1}}, {"t": "7:30 PM", "by": {"keon": 1}}, {"t": "7:40 PM", "by": {"edan": 1, "brendan": 1}}, {"t": "7:50 PM", "by": {"keon": 1, "edan": 1}}, {"t": "8:00 PM", "by": {"keon": 1}}, {"t": "8:10 PM", "by": {"brendan": 1}}, {"t": "8:20 PM", "by": {"edan": 1, "keon": 1}}, {"t": "8:30 PM", "by": {"edan": 1, "keon": 1}}, {"t": "8:40 PM", "by": {}}], "list": [{"who": "keon", "title": "Pause and resume for pooled sandboxes (#14)", "ts": 1795581540.0, "t": "8:39 PM", "areas": ["sandbox"]}, {"who": "edan", "title": "orchestrator: one fork per agent step", "ts": 1795581000.0, "t": "8:30 PM", "areas": ["orchestrator"]}, {"who": "keon", "title": "sandbox: fork() takes a checkpoint", "ts": 1795580880.0, "t": "8:28 PM", "areas": ["sandbox"]}, {"who": "edan", "title": "orchestrator: stream step logs to the web view", "ts": 1795580640.0, "t": "8:24 PM", "areas": ["orchestrator", "web"]}, {"who": "brendan", "title": "web: the fork tree renders from /api/tree", "ts": 1795580220.0, "t": "8:17 PM", "areas": ["web"]}, {"who": "keon", "title": "sandbox: pool warmup under 2 s", "ts": 1795579560.0, "t": "8:06 PM", "areas": ["sandbox"]}, {"who": "edan", "title": "orchestrator: call fork() per step", "ts": 1795579080.0, "t": "7:58 PM", "areas": ["orchestrator"]}, {"who": "keon", "title": "sandbox.fork@2: fork from a step id", "ts": 1795578720.0, "t": "7:52 PM", "areas": ["sandbox"]}, {"who": "brendan", "title": "web: fork tree skeleton", "ts": 1795578420.0, "t": "7:47 PM", "areas": ["web"]}, {"who": "edan", "title": "orchestrator: retry a failed step once", "ts": 1795578060.0, "t": "7:41 PM", "areas": ["orchestrator"]}, {"who": "keon", "title": "sandbox: snapshots on every step", "ts": 1795577580.0, "t": "7:33 PM", "areas": ["sandbox"]}, {"who": "keon", "title": "sandbox: Archil pool with one VM per fork", "ts": 1795577040.0, "t": "7:24 PM", "areas": ["sandbox"]}, {"who": "edan", "title": "orchestrator: the agent loop", "ts": 1795576680.0, "t": "7:18 PM", "areas": ["orchestrator"]}, {"who": "brendan", "title": "demo: sample inputs and the pitch outline", "ts": 1795576320.0, "t": "7:12 PM", "areas": ["demo"]}]}, "waits": {"count": 12, "open": 1, "median": 5.5, "longest": 22, "list": [{"who": "edan", "ts": 1795576140.0, "t": "7:09 PM", "min": 3, "open": false}, {"who": "keon", "ts": 1795576500.0, "t": "7:15 PM", "min": 2, "open": false}, {"who": "brendan", "ts": 1795576800.0, "t": "7:20 PM", "min": 8, "open": false}, {"who": "edan", "ts": 1795577220.0, "t": "7:27 PM", "min": 11, "open": false}, {"who": "keon", "ts": 1795577760.0, "t": "7:36 PM", "min": 5, "open": false}, {"who": "edan", "ts": 1795578240.0, "t": "7:44 PM", "min": 4, "open": false}, {"who": "brendan", "ts": 1795578780.0, "t": "7:53 PM", "min": 6, "open": false}, {"who": "keon", "ts": 1795579200.0, "t": "8:00 PM", "min": 9, "open": false}, {"who": "edan", "ts": 1795579800.0, "t": "8:10 PM", "min": 6, "open": false}, {"who": "brendan", "ts": 1795579980.0, "t": "8:13 PM", "min": 22, "open": false}, {"who": "keon", "ts": 1795580460.0, "t": "8:21 PM", "min": 2, "open": false}, {"who": "edan", "ts": 1795581480.0, "t": "8:38 PM", "min": 4, "open": true}]}, "contract": {"changes": [{"fact": "demo.inputs@1", "who": "brendan", "ts": 1795577880.0, "t": "7:38 PM", "text": "demo/inputs.json is a list of { prompt, expected }", "readers": [{"who": "edan", "min": 2}, {"who": "keon", "min": 3}], "unread": []}, {"fact": "sandbox.fork@2", "who": "keon", "ts": 1795578240.0, "t": "7:44 PM", "text": "fork(step) returns a sandbox id", "readers": [{"who": "edan", "min": 1}, {"who": "brendan", "min": 14}], "unread": []}, {"fact": "sandbox.fork@3", "who": "keon", "ts": 1795579500.0, "t": "8:05 PM", "text": "fork(step, checkpoint): checkpoint is current or previous", "readers": [{"who": "edan", "min": 4}, {"who": "brendan", "min": 9}], "unread": []}, {"fact": "results.score@2", "who": "keon", "ts": 1795581540.0, "t": "8:39 PM", "text": "Score is now 0 to 100 (was 0 to 1)", "readers": [{"who": "edan", "min": 1}], "unread": ["brendan"]}], "medianRead": 3, "slowestRead": 14}, "caught": {"held": 3, "unchecked": 0}, "people": [{"id": "edan", "merges": 5, "turns": 41, "checks": {"pass": 12, "fail": 2}, "waits": 5, "waitMin": 28, "longestWait": 11, "held": 1}, {"id": "keon", "merges": 6, "turns": 33, "checks": {"pass": 9, "fail": 1}, "waits": 4, "waitMin": 18, "longestWait": 9, "held": 0}, {"id": "brendan", "merges": 3, "turns": 29, "checks": {"pass": 5, "fail": 4}, "waits": 3, "waitMin": 36, "longestWait": 22, "held": 2}]},

  // the team channel, newest first
  posts: [
    { id: "p1", time: "8:39 PM", who: "keon", fact: "results.score@2", text: "Score is now 0 to 100 (was 0 to 1)",
      readBy: ["edan", "keon"], notReadBy: ["brendan"] },
    { id: "p2", time: "8:38 PM", who: "edan", text: "Waiting on Edan's OK to ship: run each agent step in its own forked sandbox" },
    { id: "p3", time: "8:31 PM", who: "keon", text: "Question for Edan: which checkpoint should fork() take for a past step?" },
    { id: "p4", time: "8:17 PM", who: "brendan", text: "Shipped web: the fork tree renders from /api/tree" },
  ],
};
