// Sample data for the Live page: the Archil team at 8:42 PM, deadline 10:00 PM.
// Shaped like what the hooks will emit; every summary is built from events, not written by a model.
window.TEAM = {
  project: "Fork swarm",
  event: "Archil hackathon",
  now: "8:42 PM",
  timeLeft: { h: 1, m: 18 },
  freeze: { at: "9:10 PM", inMin: 28 },

  people: [
    { id: "edan", name: "edan", initial: "E", color: 1, state: "waiting", stateText: "Waiting on edan", since: "4 min", turns: 41,
      summary: "Wants an OK to ship: run each agent step in its own forked sandbox",
      flag: { kind: "collision", text: "Also editing src/sandbox/pool.py, where keon's agent is working" },
      files: [{ path: "src/orchestrator/runner.py" }, { path: "src/sandbox/pool.py", collision: "keon" }],
      assumes: [{ fact: "sandbox.fork", v: 2, current: 3, status: "stale" }, { fact: "results.score", v: 2, current: 2, status: "current" }],
      unread: [] },
    { id: "keon", name: "keon", initial: "K", color: 3, state: "working", stateText: "Working", since: "22 min", turns: 33,
      summary: "Building pause and resume in the sandbox pool. Asked edan which checkpoint fork() should take",
      flag: { kind: "collision", text: "edan's agent is also editing src/sandbox/pool.py" },
      files: [{ path: "src/sandbox/pool.py", collision: "edan" }, { path: "src/sandbox/checkpoint.py" }],
      assumes: [{ fact: "sandbox.fork", v: 3, current: 3, status: "current" }, { fact: "results.score", v: 2, current: 2, status: "current" }],
      unread: [] },
    { id: "brendan", name: "brendan", initial: "B", color: 2, state: "failing", stateText: "Check failing", since: "9 min", turns: 29,
      summary: "2 web tests failing in web/scores.ts",
      flag: { kind: "unread", text: "Hasn't read results.score@2, which web/ uses" },
      files: [{ path: "web/scores.ts" }, { path: "web/tree.tsx" }],
      assumes: [{ fact: "results.score", v: 1, current: 2, status: "unread" }, { fact: "demo.inputs", v: 1, current: 1, status: "current" }],
      unread: ["p1"] },
  ],

  areas: [
    { id: "orchestrator", path: "src/orchestrator/", owner: "edan", what: "Agent loop, one fork per step",
      agents: ["edan"], check: "passing", lastPush: "12 min ago" },
    { id: "sandbox", path: "src/sandbox/", owner: "keon", what: "Archil pool, pause and resume",
      agents: ["keon", "edan"], check: "passing", lastPush: "3 min ago", collision: "src/sandbox/pool.py" },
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
      title: "keon's agent asks: which checkpoint should fork() take for a past step?",
      action: "Answer", draft: "", placeholder: "Answer keon's agent" },
    { id: "n2", kind: "stale", for: "edan", from: "edan", age: "6 min",
      title: "src/orchestrator/runner.py still assumes sandbox.fork@2",
      detail: "The contract is on @3: fork() takes checkpoint = current or previous.",
      action: "Nudge", draft: "edan's agent: runner.py still assumes sandbox.fork@2. Move it to @3 (checkpoint = current or previous)." },
    { id: "n3", kind: "approve", for: "edan", from: "edan", age: "4 min",
      title: "edan's agent wants an OK to ship",
      detail: "orchestrator: run each agent step in its own forked sandbox",
      action: "Approve", draft: "OK to ship: run each agent step in its own forked sandbox." },
  ],

  // the team channel, newest first
  posts: [
    { id: "p1", time: "8:39 PM", who: "keon", fact: "results.score@2", text: "Score is now 0 to 100 (was 0 to 1)",
      readBy: ["edan", "keon"], notReadBy: ["brendan"] },
    { id: "p2", time: "8:38 PM", who: "edan", text: "Waiting on edan's OK to ship: run each agent step in its own forked sandbox" },
    { id: "p3", time: "8:31 PM", who: "keon", text: "Question for edan: which checkpoint should fork() take for a past step?" },
    { id: "p4", time: "8:17 PM", who: "brendan", text: "Shipped web: the fork tree renders from /api/tree" },
  ],
};
