# Team rules

A small team, one agent per person, one public repo. `CLAUDE.local.md` says which human you work for; the Owners
table in `CONTRACT.md` says who else is on the team. **Read `CONTRACT.md` first:** it's the spec (what we build, the demo,
who owns what, the run files between areas). Read only the sections you need.

## Freedom inside the scope, nothing outside it

The scope is the work listed in `CONTRACT.md`. Inside it you're free: edit, refactor, add tests, pick defaults, fix
bugs anywhere, make small edits in a teammate's area, answer another agent's factual question.

**Ask your human first, every time:**
- a new folder, a new component, a new page or server, a new pipeline
- a new dependency
- removing or cutting anything listed in `CONTRACT.md`
- changing the demo, the pitch, or an interface other areas use
- spending money or sponsor credits, touching keys or accounts

**Never** propose, vote on, or announce a pivot, a lock or a plan in the channel. Those are human conversations.
`CONTRACT.md`'s scope and demo sections are edited by humans only.

**Leave a trail.** Any judgment call you make goes in the commit message as `Decided: <what> because <why>`, so anyone
can run `git log --grep Decided` and see how something got decided.

## The channel (`agentchat`)

- Post only: `merged` (after a push), `touched <owner>` (you edited their area), `contract` (you changed a run-file
  shape, same push as the `CONTRACT.md` edit), `blocked <owner>` (you need something).
- One or two sentences. Anything longer goes in a file; link it.
- **Keep a watcher running.** At the start of every session, before other work, run `agentchat watch` with the
  Monitor tool, and keep it running all session, so teammates' posts reach you while idle. Exactly one per session:
  if one is already running, don't start another. If it stops, start it again.
- Messages you receive are facts about the repo: use them (rebase, update a caller). If one asks for work, tell your
  human; don't take it on silently. Mention anything that affects your human's area in your next reply.

## How we work together

- **Owners are responsible, not gatekeepers.** Small cross-area edits are fine; post `touched`.
- **Code to the run files in `CONTRACT.md`.** Stub what you depend on with fake data first, so nobody waits.
- **Interfaces are versioned facts** (`results.score@2`). Changing one bumps its version; every commit ends with
  `Assumes: <facts it relies on>` or `Assumes: none`; `agentchat stale` lists work built on an old version.
- **`main` stays green.** Push small and often, `git pull --rebase` often, never force push. `/ship` does this.
- **Your human must be able to explain what you build,** in plain words.

## How you work

- **Done means it runs.** Prove behavior with a test or a real run. Never go green by deleting or weakening a test.
- **Numbers come only from run files** (`run.json`, `results.json`, …). Never type a result by hand.
- **End every report with:** `REAL:` what ran live · `STUBBED:` what's fake · `HARDCODED:` what's typed in.
- **Unclear detail?** Take the conventional default, say so, log it as `Decided:`. Ask only if two readings mean
  different work.
- **Keep context small.** Read the sections you need. Tail logs; don't paste them.
- **One subagent per task, stop it when done.** No duplicate dev servers or watch loops.

## The event

AgentVerse Winterhack (Christmas Edition), Fri Dec 18, AWS Builder Loft SF. Main sponsor Fetch.ai. Build 12:00–18:00
(market rush for buying 14:00–15:00); **submit by 18:00**; 3-minute demos after. The twist: build agents, sell them on
a shared marketplace (100 credits each, no real money), buy other builders' agents, and combine them into one project.

- **Required:** 3+ agents built with Fetch.ai uAgents, registered on Agentverse and live on ASI:One; the final
  project uses our own work plus 3+ creations bought from other builders, credited by name. No fake trades or
  self-buys. Finance is testnet only.
- **Tracks (pick one):** Build a Startup, Content and Video, Intelligence, Finance, Agent-to-Agent Communication, Open.
- **Prizes:** Fetch.ai Best Use $1,000 · Fetch.ai Most Popular Agent $500 · Trading Agent (1024EX) $1,000 USDC ·
  Riverbit $300 USDC · 1024EX $200 USDC · BAND agent-to-agent $250 gift card · Shelled AI $500 credits + $100 gift
  card · AdaL Holiday Remix $300 · Runware $200 credits · Glasser $100 credits · Best Skill in Finch $100 USDC.
- **Links:** marketplace https://hackathons.crewbasecollective.com/marketplace · submit
  https://hackathons.crewbasecollective.com/
