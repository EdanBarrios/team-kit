#!/usr/bin/env bash
# Wire the team kit into a project repo. Everything is linked from the kit and excluded from the
# project's git, so a `git pull` of the kit updates every teammate and nothing pre-written lands in
# the public repo. The one exception is CONTRACT.md, a blank template the team fills in at the event.
# Safe to re-run.
set -euo pipefail

KIT="$(cd "$(dirname "$0")" && pwd)"
PROJ="${1:?usage: install.sh /path/to/project}"
PROJ="$(cd "$PROJ" && pwd)"

git -C "$PROJ" rev-parse --git-dir >/dev/null 2>&1 || { echo "install: $PROJ is not a git repo"; exit 1; }
ENVF="${AGENTCHAT_ENV_FILE:-$KIT/.env}"
[ -f "$ENVF" ] || { echo "install: create $ENVF first (cp .env.example .env)"; exit 1; }
grep -q '^AGENTCHAT_NAME=..*' "$ENVF" || { echo "install: set AGENTCHAT_NAME in $ENVF"; exit 1; }

chmod +x "$KIT/bin/agentchat"
EXCLUDED=()

# 1. agentchat on PATH so agents can call it by name
if [[ ":$PATH:" == *":$HOME/.local/bin:"* ]]; then
  mkdir -p "$HOME/.local/bin"
  ln -sf "$KIT/bin/agentchat" "$HOME/.local/bin/agentchat"
  echo "linked agentchat -> ~/.local/bin/agentchat"
else
  echo "NOTE: put $KIT/bin on your PATH so agents can run 'agentchat'"
fi

mkdir -p "$PROJ/.claude/commands" "$PROJ/.claude/skills"

# 2. team rules + event knowledge: .claude/CLAUDE.md is a symlink to the kit's team.md.
#    (One file on purpose: @imports that resolve outside the project are skipped silently.)
#    A project that keeps its own rules in a committed .claude/team.md (a long-running product, not an event)
#    gets that file instead, so its rules stay in its own repo and every teammate's clone has them.
rm -f "$PROJ/.claude/CLAUDE.md" "$PROJ/.claude/team-knowledge"
if [ -f "$PROJ/.claude/team.md" ] && [ ! -L "$PROJ/.claude/team.md" ]; then
  ln -sfn "team.md" "$PROJ/.claude/CLAUDE.md"
  echo "team rules: the project's own .claude/team.md"
else
  ln -sfn "$KIT/claude/team.md" "$PROJ/.claude/CLAUDE.md"
fi
EXCLUDED+=(.claude/CLAUDE.md)

# 2b. who this agent works for: the only per-person line. CLAUDE.local.md is personal and
#     git-excluded; we manage one marked line in it and leave anything else the person wrote.
NAME="$(grep '^AGENTCHAT_NAME=' "$ENVF" | head -1 | cut -d= -f2- | tr -d "\"' " | tr '[:upper:]' '[:lower:]')"
LOCAL="$PROJ/CLAUDE.local.md"
LINE="You work for **$NAME** (team-kit). Your human's area is the row for $NAME in the Owners table of CONTRACT.md. Everyone else's areas are theirs to explain, but you may make small edits there (see team rules)."
touch "$LOCAL"
grep -v '(team-kit)' "$LOCAL" > "$LOCAL.tmp" || true
{ echo "$LINE"; cat "$LOCAL.tmp"; } > "$LOCAL" && rm -f "$LOCAL.tmp"
echo "CLAUDE.local.md: you work for $NAME"

# 3. slash commands and skills, symlinked
for f in "$KIT"/commands/*.md; do
  ln -sfn "$f" "$PROJ/.claude/commands/$(basename "$f")"
  EXCLUDED+=(".claude/commands/$(basename "$f")")
done
for d in "$KIT"/skills/*/; do
  [ -d "$d" ] || continue   # no sponsor skills for this event
  name="$(basename "$d")"
  ln -sfn "${d%/}" "$PROJ/.claude/skills/$name"
  EXCLUDED+=(".claude/skills/$name")
done

# 4. hooks in .claude/settings.local.json, merged with whatever is there
python3 -I - "$PROJ/.claude/settings.local.json" "$KIT/bin/agentchat" <<'PY'
import json, sys
from pathlib import Path
path, bin_ = Path(sys.argv[1]), sys.argv[2]
s = json.loads(path.read_text()) if path.exists() else {}
hooks = s.setdefault("hooks", {})
for event in list(hooks):  # drop every earlier agentchat entry, then add the current ones
    hooks[event] = [e for e in hooks[event] if "agentchat" not in json.dumps(e)]
    if not hooks[event]:
        del hooks[event]
hooks.setdefault("UserPromptSubmit", []).append(
    {"hooks": [{"type": "command", "command": f"'{bin_}' hook-inbox", "timeout": 10}]})
hooks.setdefault("PreToolUse", []).append(
    {"matcher": "Edit|Write|MultiEdit|NotebookEdit|Bash",
     "hooks": [{"type": "command", "command": f"'{bin_}' hook-guard", "timeout": 8}]})
hooks.setdefault("PostToolUse", []).append(
    {"hooks": [{"type": "command", "command": f"'{bin_}' hook-midturn", "timeout": 5}]})
# what the agent is doing, for the Live page (`agentchat serve`): a local log line, no network
for event in ("Notification", "Stop", "SessionEnd", "PostToolUseFailure"):
    hooks.setdefault(event, []).append(
        {"hooks": [{"type": "command", "command": f"'{bin_}' hook-event", "timeout": 5}]})
# the team status line: your own status line keeps running first, the team row goes under it
import os, shlex
status_bin = str(Path(bin_).with_name("team-status"))
prev = s.get("statusLine", {}).get("command", "")
if "team-status" in prev:  # already ours: keep the command it wraps
    m = __import__("re").search(r"TEAMKIT_STATUSLINE_NEXT=('(?:[^']|'\\'')*'|\S+)", prev)
    prev = shlex.split(m.group(1))[0] if m else ""
if not prev:
    try:
        user = json.loads((Path.home() / ".claude" / "settings.json").read_text())
        prev = user.get("statusLine", {}).get("command", "")
    except (OSError, ValueError):
        prev = ""
s["statusLine"] = {"type": "command", "padding": 0, "refreshInterval": 5,
                   "command": f"TEAMKIT_STATUSLINE_NEXT={shlex.quote(prev)} '{status_bin}' line"}
path.write_text(json.dumps(s, indent=2) + "\n")
print(f"hooks and team status line -> {path}")
PY
EXCLUDED+=(.claude/settings.local.json CLAUDE.local.md)

# 5. keep all of it out of git (common dir, so worktrees share one exclude file)
GITCOMMON="$(cd "$PROJ" && cd "$(git rev-parse --git-common-dir)" && pwd)"
mkdir -p "$GITCOMMON/info"
EXCL="$GITCOMMON/info/exclude"
for p in "${EXCLUDED[@]}"; do
  grep -qxF "$p" "$EXCL" 2>/dev/null || echo "$p" >> "$EXCL"
done
echo "excluded ${#EXCLUDED[@]} kit paths from git"

# 5b. the commit-msg backstop: the PreToolUse gate reads a commit message off the shell line, so a message
#     written in an editor or a file it can't see goes unchecked there. git's commit-msg hook sees the message
#     git will record. Only in this repo's own hooks dir: never a tracked dir (husky's .husky/ would put it in
#     the repo) or a shared core.hooksPath (it would reach every repo). An existing hook keeps running first.
HOOKS="$(cd "$PROJ" && git rev-parse --git-path hooks)"; case "$HOOKS" in /*) ;; *) HOOKS="$PROJ/$HOOKS" ;; esac
# physical paths on both sides (macOS: /var is /private/var), and nothing created before we know it's ours
HOOKS="$(cd "$(dirname "$HOOKS")" 2>/dev/null && pwd -P)/$(basename "$HOOKS")"
GITCOMMON_P="$(cd "$GITCOMMON" && pwd -P)"
HF="$HOOKS/commit-msg"; MARK="team-kit: agentchat hook-commit-msg"
if [ "${HOOKS#"$GITCOMMON_P"/}" = "$HOOKS" ]; then
  echo "NOTE: git hooks live in $HOOKS (core.hooksPath), outside this repo's .git, so no commit-msg hook was added."
  echo "      To check commits written in an editor too, add this line to that commit-msg hook:"
  echo "      '$KIT/bin/agentchat' hook-commit-msg \"\$1\" || exit 1"
else
  mkdir -p "$HOOKS"
  if [ -e "$HF" ] && ! grep -qF "$MARK" "$HF"; then
    if [ -e "$HF.pre-team-kit" ]; then
      echo "NOTE: $HF isn't team-kit's and $HF.pre-team-kit already exists, so the commit-msg hook was left alone"
      HF=""
    else
      mv "$HF" "$HF.pre-team-kit"
      echo "commit-msg: your existing hook still runs first (moved to commit-msg.pre-team-kit)"
    fi
  fi
  if [ -n "$HF" ]; then
    cat > "$HF" <<EOF
#!/bin/sh
# $MARK (installed by $KIT/install.sh; re-running it rewrites this file)
# The hook this repo had before team-kit runs first, and its verdict stands.
if [ -x "\$0.pre-team-kit" ]; then "\$0.pre-team-kit" "\$@" || exit \$?; fi
# Checks the commit's Assumes: line against CONTRACT.md. Holds an agent's commit, warns a human. A missing kit never blocks.
[ -x '$KIT/bin/agentchat' ] || exit 0
exec '$KIT/bin/agentchat' hook-commit-msg "\$1"
EOF
    chmod +x "$HF"
    echo "commit-msg hook -> $HF"
  fi
fi
if [ -e "$PROJ/CONTRACT.md" ]; then
  echo "kept existing CONTRACT.md"
else
  cp "$KIT/template/CONTRACT.md" "$PROJ/CONTRACT.md"
  echo "added CONTRACT.md: fill it in together, then commit it"
fi

echo "done. Restart Claude Code in $PROJ so it picks up the rules, skills and hooks."
