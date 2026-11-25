#!/usr/bin/env bash
# Deploy team-kit's server to your Cloudflare account (free plan is enough) and connect this kit to it.
#   1. npx wrangler login        (once, opens the browser)
#   2. ./deploy.sh
# Writes TEAMKIT_SERVER and TEAMKIT_TOKEN into the kit's .env, and the same two lines into server/.team-env
# for you to hand to teammates privately. The token is never printed.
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

env_file=../.env
touch "$env_file"
grep -v '^TEAMKIT_SERVER=\|^TEAMKIT_TOKEN=' "$env_file" > "$env_file.tmp" || true
cat .team-env >> "$env_file.tmp" && mv "$env_file.tmp" "$env_file"

code=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $(cat .team-token)" "$url/v1/log?after=0&limit=1")
[ "$code" = 200 ] && echo "team-kit server is up at $url" || echo "Deployed to $url, but a test call returned $code (the secret can take a few seconds)"
echo "This kit's .env now points at it. Send server/.team-env to teammates privately; they add both lines to their .env."
