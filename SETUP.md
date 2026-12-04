# Setting up team-kit (for Claude Code)

You're setting up team-kit for your human in the project repo you're running in. They pasted an invite with
three `.env` lines: `TEAMKIT_SERVER`, `TEAMKIT_TOKEN`, `AGENTCHAT_NAME`. The token is a secret: never print it,
echo it back, commit it, or put it in a URL. Do the steps in order and stop at the first one that fails, saying
what failed in one line.

1. **Check the machine.** `git`, `python3` (3.9 or newer) and Claude Code. Nothing else is needed (no Node, no
   Slack).
2. **The kit.** It lives at `~/team-kit`. Clone it there if it's missing, or `git -C ~/team-kit pull --ff-only`
   if it's there. A clone that fails with "not found" or "permission denied" means your human doesn't have access
   to the kit repo yet: tell them to ask whoever sent the invite.
3. **The `.env`.** Write `~/team-kit/.env` with exactly the three invite lines, mode 600 (`umask 077` first). If
   the file exists, replace only those three keys and keep the rest. Check that `AGENTCHAT_NAME` is lowercase.
4. **Reach the server.** Run `~/team-kit/bin/agentchat sync`. It should finish without an error. A 401 or 403
   means the token is wrong or was re-issued: ask for a new invite.
5. **The project repo.** You're in it. It must be a git repo with a remote the team pushes to (`git remote -v`).
   If it has no commits yet, that's fine.
6. **Install.** Run `~/team-kit/install.sh "$(git rev-parse --show-toplevel)"`. It links the team rules, hooks,
   `/ship` and the status line into `.claude/`, keeps all of it out of git, and adds `CONTRACT.md` if the repo
   has none. If it prints `NOTE: put ... on your PATH`, add `~/.local/bin` to the PATH in your human's shell
   profile (ask first) or tell them to.
7. **The Live page.** Start `~/team-kit/bin/agentchat serve` in the background (it stays running) and open
   http://127.0.0.1:8766/ for your human (`open` on a Mac).
8. **Tell your human,** in a few lines:
   - Setup is done. Restart Claude Code in this repo (`/exit`, then `claude`) so the rules and hooks load.
   - If `install.sh` added `CONTRACT.md`: fill it in **together with your teammate** before anyone codes. The
     Owners table should name 2 to 6 areas, one row each, with each person's `AGENTCHAT_NAME` as the owner; that
     is what the Codebase Map shows. One of you commits and pushes it; the other pulls.
   - Read `~/team-kit/RUNBOOK.md` for how the humans run the event (it's short).

Don't change anything else in the project, and don't commit anything during setup.
