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

Santa's Agenthon (1Password x Grok Bot), Sat Dec 12, Humanmade SF. Building starts **11:45**; live finalist demos
and awards by 19:00 (ask your human for the exact submission time). The brief: **"Build an agent that helps save
Christmas. Give it access to what it needs. Keep the rest locked down."** Format: "A live demo. One agent. One job."
No public rubric. Judges are mostly credential-security and agent people (1Password DevRel, Salesforce AI eng,
Grok Bot, Microsoft): 1Password must be load-bearing, Grok must make real decisions, and claims must be measured.

- **Sponsors:** 1Password (SDKs, service accounts, vaults, Environments, `op run`) and Grok via the xAI API
  (`https://api.x.ai/v1`, OpenAI-compatible, function calling). Use the model your human names; don't swap models.
- **Credentials:** never in code, prompts, logs, fixtures or the repo. The server reads `XAI_API_KEY` and
  `OP_SERVICE_ACCOUNT_TOKEN` from the environment (`op run --environment <id> -- ...`). Only the presenting
  machine needs live credentials; everyone else runs with explicit fixture providers.
- **1Password service accounts** (individual plan): about 1,000 requests a day for the whole account and 100
  writes an hour per token, and only for a custom vault, never Personal. Tests and dev loops use the fixture vault;
  hit the live vault only for smoke tests and rehearsals.
- **Built today only.** No code from before 11:45. Synthetic data only; never a real person's secret.
