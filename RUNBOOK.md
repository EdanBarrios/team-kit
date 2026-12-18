# Runbook: how we work

Agents write most of the code. Each human owns one area well enough to explain it, debug it and defend it in Q&A. Everyone understands the full demo path.

## Before the event

- Everyone pastes their invite into Claude Code (README, "Setup: one invite per person"), and their Claude sets the kit up.
- Everyone has Claude Code working, with the sponsor API keys we plan to use.

## Hour 0: the first 45 minutes, humans only

- One person creates the **public** repo and invites their teammate, who clones it. Each person pastes their invite into Claude Code in the repo (a few minutes), then restarts Claude Code.
- **Everyone's agent runs the watcher** (`agentchat watch` under the Monitor tool) in every session; check each
  other's before building. Without it, posts only land when someone happens to prompt their agent.
- Write `CONTRACT.md` together: the pitch, the demo steps, owners and interfaces. Keep it short.
- **Test:** each of us can explain every area and every arrow between them. If someone can't, the contract isn't done.
- Stub every interface with fake data before writing real logic, so every area can build in parallel.
- Name one person as demo owner. They own the demo script, sample inputs and pitch, and they call the feature freeze.

## Building

- **You own your area.** You don't have to read every line. You do read the diffs where it touches other areas, run it, and can explain how it works.
- **Merge with `/ship`.** If the owner can't explain the change in two sentences, it doesn't merge.
- **Owners are responsible, not gatekeepers.** Anyone's agent can edit anywhere. Small cross-area edits are posted as `touched`, and the owner glances at them. No relaying through each other just to get things in sync: that's what sank us at Argon 4.
- **Interfaces can change without a meeting.** The agent updates `CONTRACT.md` in the same push and posts `contract`, and the inbox hook tells everyone else's agent on their next prompt. If the change is big (it changes the demo or someone's whole area), talk first.
- **Every hour, on the hour: a 5-minute sync.** Each person demos their piece live, from `main`. A demo, not a description. That's how we all keep up.

## Endgame

Times count back from the submission deadline. Squeeze them for a short event.

| When | |
|---|---|
| deadline − 1:20 | Full demo path runs end to end on `main`, even if it's ugly |
| deadline − 0:50 | **Feature freeze.** After this, only fixes to the demo path |
| deadline − 0:35 | Everyone runs `/brief` on their area and gets quizzed |
| deadline − 0:20 | Two full rehearsals, timed at 3 minutes, with someone asking judge questions |
| deadline − 0:10 | Submit. Public repo, README says what was built today |

## In Q&A

Judges ask about design choices, how we verified it, how we'd extend it, and how much we drove the agents. The owner of the area in question answers.
