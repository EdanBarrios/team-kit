#!/usr/bin/env bash
# Deploy team-kit's server to your Cloudflare account (free plan is enough) and connect this kit to it.
#   1. npx wrangler login        (once, opens the browser)
#   2. ./deploy.sh              deploys, and writes server/.team-env (the two .env lines) for the team
#      ./deploy.sh --connect    also switches this kit's .env to the server (off Slack)
#
# One server holds one team. For several teams at one event, give each a name and its members:
#      ./deploy.sh --team red --members edan,sam
# deploys the Worker teamkit-red with its own token (.team-token.red, .team-env.red), gives each member their
# own token, and writes each one's setup message to invites/red/<name>.txt: paste it into Claude Code in their
# project repo and their Claude sets team-kit up (see SETUP.md). Send each file privately; it holds a token.
# Re-running is safe; --members re-issues those members' tokens, so resend their invites.
#
# Switch the whole team at once: agents on the server and agents on Slack don't hear each other.
# The token is never printed.
set -euo pipefail
cd "$(dirname "$0")"
TEAM="" MEMBERS="" CONNECT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --team) TEAM="${2:?--team needs a name}"; shift 2 ;;
    --members) MEMBERS="${2:?--members needs names, comma-separated}"; shift 2 ;;
    --connect) CONNECT=1; shift ;;
    *) echo "usage: ./deploy.sh [--team NAME] [--members a,b] [--connect]"; exit 1 ;;
  esac
done
[[ -z "$TEAM" || "$TEAM" =~ ^[a-z0-9][a-z0-9-]{0,30}$ ]] || { echo "deploy.sh: a team name is lowercase letters, digits and dashes"; exit 1; }
WORKER="teamkit${TEAM:+-$TEAM}" SUF="${TEAM:+.$TEAM}"
TOKEN_F=".team-token$SUF" ENV_F=".team-env$SUF"

[ -d node_modules ] || npm install --no-fund --no-audit
npx wrangler whoami 2>/dev/null | grep -qi "logged in" || { echo "Log in to Cloudflare first: npx wrangler login"; exit 1; }

out=$(npx wrangler deploy --name "$WORKER" 2>&1) || { echo "$out"; exit 1; }
url=$(echo "$out" | grep -Eo 'https://[A-Za-z0-9.-]+\.workers\.dev' | head -1)
[ -n "$url" ] || { echo "$out"; echo "deploy.sh: couldn't find the workers.dev URL above"; exit 1; }

umask 077
[ -s "$TOKEN_F" ] || openssl rand -hex 24 > "$TOKEN_F"
tr -d '\n' < "$TOKEN_F" | npx wrangler secret put TEAM_TOKEN --name "$WORKER" >/dev/null
printf 'TEAMKIT_SERVER=%s\nTEAMKIT_TOKEN=%s\n' "$url" "$(cat "$TOKEN_F")" > "$ENV_F"

if [ -n "$CONNECT" ]; then
  env_file=../.env
  touch "$env_file"
  grep -v '^TEAMKIT_SERVER=\|^TEAMKIT_TOKEN=' "$env_file" > "$env_file.tmp" || true
  cat "$ENV_F" >> "$env_file.tmp" && mv "$env_file.tmp" "$env_file"
fi

code=000
for _ in 1 2 3 4 5 6; do   # the secret can take a few seconds to reach the Worker
  code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $(cat "$TOKEN_F")" "$url/v1/members")
  [ "$code" = 200 ] && break; sleep 3
done
[ "$code" = 200 ] && echo "team-kit server is up at $url" || { echo "Deployed to $url, but a test call returned $code"; [ -z "$MEMBERS" ] || exit 1; }

if [ -n "$MEMBERS" ]; then
  KIT_URL="$(git -C .. remote get-url origin 2>/dev/null || echo "<the team-kit repo>")"
  mkdir -p "invites/${TEAM:-team}"
  for m in ${MEMBERS//,/ }; do
    m="$(echo "$m" | tr '[:upper:]' '[:lower:]')"
    lines=$(TEAMKIT_SERVER="$url" TEAMKIT_ADMIN_TOKEN="$(cat "$TOKEN_F")" AGENTCHAT_ENV_FILE=/nonexistent \
            ../bin/agentchat member add "$m" 2>/dev/null) || { echo "deploy.sh: couldn't add member $m"; exit 1; }
    cat > "invites/${TEAM:-team}/$m.txt" <<EOF
Set up team-kit for me in this repo. Clone $KIT_URL to ~/team-kit if it isn't there (git pull it if it is),
then read ~/team-kit/SETUP.md and do what it says. My lines for ~/team-kit/.env (keep the token secret, never commit it or print it back):

$lines
EOF
    echo "invite for $m -> server/invites/${TEAM:-team}/$m.txt"
  done
  echo "Send each invite privately (it holds that person's token). They paste it into Claude Code in their project repo."
elif [ -n "$CONNECT" ]; then echo "This kit's .env now points at it."
else echo "Nothing switched yet. When the team is ready: ./deploy.sh --connect here, and each teammate adds server/$ENV_F's two lines to their .env."
     echo "Or give each person their own token and a setup message: ./deploy.sh${TEAM:+ --team $TEAM} --members a,b"; fi
