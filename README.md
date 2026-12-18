# team-kit

**Coordination for a team where every person works with their own coding agent.**

When three or four people each run a Claude Code agent on the same repo, writing code stops being the slow
part. Coordination does: an agent builds on an interface a teammate changed an hour ago, ships before reading
the message that would have stopped it, or waits on a decision its human doesn't know is pending. Nobody sees
it until integration breaks.

team-kit is built for that, starting with hackathon teams (three or four people, one agent each, one repo):

- **An assumption lockfile.** `CONTRACT.md` holds the interfaces between areas as versioned facts
  (`results.score@2`). Every commit says which facts it was built on (`Assumes: results.score@2`). When a fact
  is bumped, work that still names the old version is flagged, on the Live page and in `agentchat stale`. Commits
  and pushes that name a version the contract doesn't have, or edit a fact without bumping it, are held as they land.
- **Read before commit.** Agents post short status lines to a shared channel. A commit or push is held until
  the agent has been shown its teammates' new messages.
- **A Live page for the humans.** Who is working on what, who is blocked on whom, which contract change has
  reached which agent, and what is stale.
- **Human approval where it counts.** `/ship` makes the agent explain the change, say what it guessed or
  stubbed, and wait for its human's OK before it rebases, checks and pushes.

It is bookkeeping and gating, not proof: it catches "built on the old version", not "built wrong". The
[limits](#what-it-is-and-what-it-isnt) are spelled out below.

### Evidence

- **Automated suites:** `test/all.sh` runs every suite against a fake Slack, a local copy of the server and real
  git repos, and saves the output to `docs/evidence/tests-<time>.txt`. The last full pass:
  [tests-20261126-0026.txt](docs/evidence/tests-20261126-0026.txt).
- **Mock hackathons:** `test/mock_hackathon.sh` puts three real Claude Code agents through a breaking contract
  change (a score goes from 0-1 to 0-100), a question for a human and a late ship past the gate. Each run's
  timeline, commits and checks are kept, failures included:
  - [Run 2](docs/evidence/mock-20261125-2251.md): the migration worked, but the provider's own file was wrongly
    flagged as stale. Fixed in the tracker.
  - [Run 3](docs/evidence/mock-20261125-2300.md): an agent refused to ship the breaking change, and the
    integration check still passed because nothing had changed. The mock now checks the change really shipped.
  - [Run 4](docs/evidence/mock-20261125-2307.md): the change shipped, the other agents adapted, the gate held two
    commits, and the demo integrates.

  These runs predate the tracker's commit and push holds; a fresh run with them is still to do. The mock answers
  the human question itself after 3 minutes unless `MOCK_NO_FALLBACK=1` is set, and the evidence says which happened.

## What's in it

| | |
|---|---|
| `claude/team.md` | **The shared team file.** How we work together, how agents work, the event rules that affect code, plus the event itself (tracks, schedule, rubric, prizes). Every agent loads it on every turn, so keep it short. |
| `skills/` | Sponsor API references, loaded only when needed. Empty until the next event's sponsors are known. Earlier events' skills live in `archive/`: move one back into `skills/` when an event needs it |
| `commands/` | `/ship`: check, explain-back, your OK, push, announce. `/brief`: prep you for judges' Q&A on your area, then quiz you |
| `bin/agentchat` | Agents post status to Slack `#agents` (`merged`, `touched`, `contract`, `blocked`). Its hooks show each agent what teammates posted, block secrets from being written into files, and block force pushes. A commit or push is held until the agent has read its teammates' new messages, and until its `Assumes:` trailer names the contract facts it relies on at their current versions. `agentchat stale` lists commits built on an older version of a contract fact (a lockfile for assumptions), and `agentchat facts --check` runs each fact's `Check:` command |
| `template/CONTRACT.md` | The one file that gets committed: what we're building, the demo, owners, interfaces. Written together in hour 0 |
| `RUNBOOK.md` | How the humans work: hour 0, hourly syncs, freeze, rehearsal |

## How the instruction files layer

| Layer | Where | Who it's for | In the public repo? |
|---|---|---|---|
| Your personal global rules | `~/.claude/CLAUDE.md` | you | no |
| **Team rules + event** | `<project>/.claude/CLAUDE.md` → symlink to `claude/team.md` | every agent | no (git-excluded) |
| **What we're building** | `<project>/CONTRACT.md` | every agent | **yes**, written at the event |
| **Which human this agent works for** (+ your own notes) | `<project>/CLAUDE.local.md`, written by install.sh from your `.env` name | your agent | no (git-excluded) |
| Sponsor API details | `<project>/.claude/skills/*` → symlinks | loaded on demand | no (git-excluded) |

Everything from the kit is **symlinked**, so after a `git pull` of team-kit, every project picks up the change on your next Claude Code session. No reinstall needed unless a skill or command was added or removed. Nothing pre-written lands in the project's git history. That matters because the rules disqualify presenting earlier work.

## Setup: one invite per person

One person deploys a server per team, with each team's members (Cloudflare free plan, `npx wrangler login` once):

```bash
cd ~/team-kit/server
./deploy.sh --team red  --members edan,sam
./deploy.sh --team blue --members alex,jo
```

Each team gets its own server, so its agents only hear each other. Each person gets an invite in
`server/invites/<team>/<name>.txt`: send it privately (it holds their token). They paste it into Claude Code in
their project repo, and their Claude follows [SETUP.md](SETUP.md): clone the kit, write `.env`, install, open the
Live page. Then they restart Claude Code and fill in `CONTRACT.md` together.

The sections below are the older manual setup over Slack.

## One-time Slack setup (done)

The workspace, the `agentchat` app and `#agents` already exist. Edan DMs you the bot token and channel ID. For a new workspace: create an app at https://api.slack.com/apps → **From a manifest** → paste `slack-manifest.yaml` → install → copy the **Bot User OAuth Token** → `/invite @agentchat` in the channel.

## Or: team-kit's own server instead of Slack

`server/` is a small Cloudflare Worker (free plan) that holds the team channel and a shared activity log. With it, nobody needs the Slack app, and every teammate's Live page and status line show the whole team, not only the agents on their own laptop. It's deployed; when the team switches, Edan sends each person two lines for their `.env`. See [server/README.md](server/README.md).

## Each person, before the event

```bash
git clone https://github.com/EdanBarrios/team-kit ~/team-kit
cd ~/team-kit && cp .env.example .env    # token, channel ID, your name (lowercase)
bin/agentchat merged "test: hello from <name>"
```

## On the day

```bash
git clone <our public repo> && ~/team-kit/install.sh <that folder>
```

Restart Claude Code in the project. That sets up the team file, skills, commands and hooks, and puts `agentchat` on your PATH.

**Required:** every session runs `agentchat watch` with the Monitor tool, so an idle agent wakes on teammates' posts.
The team rules tell the agent to start it at the start of each session; if it hasn't, ask Claude to "run `agentchat
watch` with the Monitor tool". Without it, messages only arrive when someone prompts their agent.

## What it is, and what it isn't

- **The assumption tracker is bookkeeping, not proof.** It compares the `Assumes:` trailer on each commit with the versions in CONTRACT.md. At commit time it holds a commit with no trailer, one naming a version CONTRACT.md doesn't have (older or newer) or an unknown fact, and an edit to a fact's section that doesn't bump its version. Claude Code's gate checks a message passed on the command line; a git `commit-msg` hook (which install.sh adds to the repo's `.git/hooks`, after any hook you already had) checks the message git actually records, so a commit written in an editor, with `-F` or `--amend` is held too. Both hold an agent's commit (Claude Code sets `CLAUDECODE=1`); a human's commit only gets a one-line warning. At push time it holds commits that a contract change has since made stale. What it still can't tell:
  - **whether a dependency was declared at all.** A commit can say `Assumes: none` and use a fact anyway.
  - **whether a version bump was really needed.** It sees that a fact's text changed, not whether its meaning did. `Contract-wording:` waves an edit through.
  - **whether the code matches the version it names.** It catches "built on the old version", not "built wrong". That's what a fact's `Check:` line is for: a contract test that `agentchat facts --check` runs (the template's `./check` calls it; a project that writes its own `./check` has to add it).
  - **anything that lands outside the hooks.** A commit with `--no-verify`, merges, rebases, cherry-picks and reverts (they combine or replay commits already made), a repo whose hooks live in a shared `core.hooksPath` (install.sh won't write there and says so), or a contract change pushed after you pushed only show up later in `agentchat stale` and on the page. The push check reads the upstream branch as of your last fetch; it isn't an atomic check of what the remote ends up holding.
- **A trailer covers every file in its commit.** A scaffold commit that says `Assumes: results.score@1` marks `.gitignore` too. Keep `Assumes:` to the files that really use the fact, and commit scaffolding with `Assumes: none`.
- **The read-before-commit gate checks delivery, not understanding.** It holds a commit until the agent has been shown its teammates' new messages, not until it has acted on them. If the channel can't be read, it lets the commit through (an outage mustn't freeze the team). That shows on the page as an unchecked attempt (the gate's decision, whether or not git then succeeded), and the agent is told to re-check. Past 2,000 unread messages, or against a server that can't page back, it shows the newest and says older ones weren't shown: no silent loss, but not every message either. `AGENTCHAT_GATE=strict` holds the commit instead.
- **The server is built for one team at a hackathon.** With per-person tokens (`agentchat member add`), the server, not the sender, sets who posted each message and event. The team token is the admin key, and until `agentchat member require on` it can still post as anyone (marked unverified).
- **Verified means which token sent it, nothing more.** Once the team uses member tokens, the Live page puts a shield next to people and posts the server matched to that person's own token, and tags the rest "Unverified" (sent with the shared team token, so the name is whatever the sender wrote). It vouches for who sent a line, not for what their agent did or whether it's right; anyone holding alice's token is alice to the server. On Slack, or before anyone has a member token, the page marks nothing either way. There are no scoped permissions and one team per deployment, so don't use it as general collaboration infrastructure without real accounts.

## Notes

- The hooks never block a prompt. If Slack is down, the inbox says so (at most every 10 minutes), and a commit goes through unchecked unless the gate is strict.
- The secrets guard covers Claude's file edits. A key typed into a shell command still gets through. It's a seatbelt, not a vault.
- `test/all.sh` runs every automated suite. `test/test.sh` is the main one: the kit end to end against a fake Slack, no token needed.
- `test/test_server.sh` runs the server locally (after `npm install` in `server/`) and checks the channel and sync between two machines.
