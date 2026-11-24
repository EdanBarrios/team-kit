// Shared sample data for every style study: the Archil team, 8:42 PM, deadline 10:00 PM.
// Every study renders this same content, so the studies differ only in style.
window.TEAM = {
  project: "Fork swarm",
  event: "Archil hackathon",
  now: "8:42 PM",
  timeLeft: { h: 1, m: 18 },
  freezeIn: "28 min",
  stats: {
    ships: 23, shipsPerHour: [2, 3, 5, 4, 6, 3],          // 7 PM .. now
    contractVersion: 7,
    needHuman: 3,
    tokens: "2.1M", tokensPerHour: [180, 260, 410, 390, 520, 340], // thousands
    checks: { passing: 3, failing: 1 },
  },
  people: [
    { id: "edan", name: "edan", initial: "E", color: 1, state: "waiting", stateText: "Waiting on edan",
      doing: "Paused at the /ship explain-back", file: "src/orchestrator/runner.py", minutes: 4, turns: 41, unread: 0 },
    { id: "keon", name: "keon", initial: "K", color: 3, state: "working", stateText: "Working",
      doing: "Editing the sandbox pool", file: "src/sandbox/pool.py", minutes: 0, turns: 33, unread: 1 },
    { id: "brendan", name: "brendan", initial: "B", color: 2, state: "failing", stateText: "Check failing",
      doing: "Running ./check, 2 web tests failing", file: "web/scores.ts", minutes: 0, turns: 29, unread: 1 },
  ],
  areas: [
    { id: "orchestrator", path: "src/orchestrator/", owner: "edan", what: "Agent loop, one fork per step",
      agents: ["edan"], check: "passing", lastPush: "12 min ago", activity: 1 },
    { id: "sandbox", path: "src/sandbox/", owner: "keon", what: "Archil pool, pause and resume",
      agents: ["keon", "edan"], check: "passing", lastPush: "3 min ago", activity: 2, collision: "src/sandbox/pool.py" },
    { id: "web", path: "web/", owner: "brendan", what: "Live tree of forks for the demo",
      agents: ["brendan"], check: "failing", lastPush: "25 min ago", activity: 1 },
    { id: "demo", path: "demo/", owner: "brendan", what: "Script, sample inputs, pitch",
      agents: [], check: "none", lastPush: "1 h ago", activity: 0 },
  ],
  // interfaces between areas: the contract facts
  edges: [
    { from: "orchestrator", to: "sandbox", fact: "sandbox.fork", version: 3, stale: true,
      staleNote: "src/orchestrator/runner.py still assumes @2" },
    { from: "sandbox", to: "web", fact: "results.score", version: 2, inFlight: true,
      readBy: ["edan", "keon"], notReadBy: ["brendan"] },
    { from: "web", to: "demo", fact: "demo.inputs", version: 1 },
  ],
  needs: [
    { kind: "blocked", title: "Keon's agent is waiting on edan", detail: "Which checkpoint should fork() take for a past step?",
      who: "edan", age: "11 min" },
    { kind: "stale", title: "src/orchestrator/runner.py assumes sandbox.fork@2", detail: "The contract is on @3. Edan's agent hasn't updated it.",
      who: "edan", age: "6 min" },
    { kind: "approve", title: "Ship waiting for edan's OK", detail: "orchestrator: run each agent step in its own forked sandbox",
      who: "edan", age: "4 min" },
  ],
  contract: [
    { time: "8:39 PM", who: "keon's agent", fact: "results.score@2", text: "Score is now 0 to 100 (was 0 to 1)", read: "2 of 3 read" },
    { time: "8:05 PM", who: "keon's agent", fact: "sandbox.fork@3", text: "fork() takes checkpoint = current or previous", read: "3 of 3 read" },
    { time: "7:31 PM", who: "all three", fact: "contract v1", text: "Written together: 4 areas, 3 interfaces, the demo in 5 steps", read: "" },
  ],
  activity: [ // ships per person per hour, 7 PM .. now
    { person: "edan", values: [1, 1, 2, 1, 3, 1] },
    { person: "keon", values: [1, 1, 2, 2, 2, 1] },
    { person: "brendan", values: [0, 1, 1, 1, 1, 1] },
  ],
};
