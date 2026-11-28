#!/usr/bin/env bash
# Deploy team-kit's server to your Cloudflare account (free plan is enough) and connect this kit to it.
#   1. npx wrangler login        (once, opens the browser)
#   2. ./deploy.sh              deploys, and writes server/.team-env (the two .env lines) for the team
#      ./deploy.sh --connect    also switches this kit's .env to the server (off Slack)
# Switch the whole team at once: agents on the server and agents on Slack don't hear each other.
# The token is never printed.
set -euo pipefail
cd "$(dirname "$0")"
[ -d node_modules ] || npm install --no-fund --no-audit
npx wrangler whoami 2>/dev/null | grep -qi "logged in" || { echo "Log in to Cloudflare first: npx wrangler login"; exit 1; }

out=$(npx wrangler deploy 2>&1) || { echo "$out"; exit 1; }
url=$(echo "$out" | grep -Eo 'https://[A-Za-z0-9.-]+\.workers\.dev' | head -1)
[ -n "$url" ] || { echo "$out"; echo "deploy.sh: couldn't find the workers.dev URL above"; exit 1; }

umask 077
[ -s .team-token ] || openssl rand -hex 24 > .team-token
tr -d '\n' < .team-token | npx wrangler secret put TEAM_TOKEN >/dev/null
printf 'TEAMKIT_SERVER=%s\nTEAMKIT_TOKEN=%s\n' "$url" "$(cat .team-token)" > .team-env

if [ "${1:-}" = "--connect" ]; then
  env_file=../.env
  touch "$env_file"
  grep -v '^TEAMKIT_SERVER=\|^TEAMKIT_TOKEN=' "$env_file" > "$env_file.tmp" || true
  cat .team-env >> "$env_file.tmp" && mv "$env_file.tmp" "$env_file"
fi

code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $(cat .team-token)" "$url/v1/members")   # the team token can always reach this one
[ "$code" = 200 ] && echo "team-kit server is up at $url" || echo "Deployed to $url, but a test call returned $code (the secret can take a few seconds)"
if [ "${1:-}" = "--connect" ]; then echo "This kit's .env now points at it."
else echo "Nothing switched yet. When the team is ready: ./deploy.sh --connect here, and each teammate adds server/.team-env's two lines to their .env."; fi
echo "To give each person their own token (the server then vouches for who posted what): agentchat member add <name>. See server/README.md."
