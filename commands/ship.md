---
description: Check, explain the change, wait for your human's OK, push to main, tell the team
---

Ship the current work to `main`. Do these in order and stop at the first failure.

1. Run `./check` (or the command under "Check" in `CONTRACT.md`). If it fails, fix it or stop and report. Never ship red.
2. Look at what's going out: `git fetch origin`, then `git diff origin/main --stat` and the diff itself.
3. Write the explain-back for your human. Keep it short:
   - **What changed:** at most two sentences, in plain words.
   - **Interfaces:** which `CONTRACT.md` facts this change relies on, by id and version (for example `results.score@1`). If it changes one, bump that fact's version in `CONTRACT.md` in this push.
   - **Outside my area:** any files changed in another owner's area, and why.
   - **How I know it works:** the check output, plus what you ran and what you saw.
   - **Not sure about:** anything you guessed, stubbed or hardcoded.
4. **Stop and wait.** Continue only after your human replies OK. If they can't follow the explain-back, it doesn't ship yet: explain it until they can.
5. Commit. End the commit message with a trailer line naming the facts from step 3: `Assumes: results.score@1, sandbox.fork@3`, or `Assumes: none`. If this change bumps a fact, name its new version: your code now implements it. If the commit is held because there are team messages you haven't read, read them, re-check the change against them (and tell your human if one affects it), then retry. If the assumption tracker holds it (no `Assumes:` line, an old version, or a fact edited without a version bump), do what the message says, then retry. A push it holds has commits built on an old version: update those files and commit them with the current version.
6. `git pull --rebase origin main`, then run `agentchat stale`. Report anything stale in your human's area (see the Owners table) and fix it or flag it before pushing. Run `./check` again, then `git push origin HEAD:main`.
7. Post to the team:
   - `agentchat merged "<area>: <what changed, one sentence>"`
   - for each other owner whose area you touched: `agentchat touched <owner> "<what and why>"`
   - if an interface changed: `agentchat contract "<fact>@<new version>: <the change>"`
