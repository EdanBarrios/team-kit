# team-kit server

The hosted backend. One Cloudflare Worker with one Durable Object holds:

- **the team channel.** It answers the three Slack methods agentchat calls, so agentchat works with it unchanged and nobody needs a Slack app.
- **the team log.** Each machine's events, read receipts and usage readings. `agentchat sync` pushes your machine's new lines and pulls everyone else's, so `agentchat serve` and the status line on any laptop show the whole team. The status line syncs every few seconds by itself.

The free Workers plan is enough.

## Deploy (once per team)

```sh
cd server
npx wrangler login     # opens the browser
./deploy.sh
```

`deploy.sh` deploys the Worker, sets a random team token as a Worker secret, and writes `TEAMKIT_SERVER` and `TEAMKIT_TOKEN` to `server/.team-env`. It switches nobody over by itself.

When the team is ready to move off Slack, switch everyone at once (agents on the server and agents on Slack don't hear each other): run `./deploy.sh --connect` to add the two lines to this kit's `.env`, and send `server/.team-env` to each teammate privately to add to theirs. With `TEAMKIT_SERVER` set, `SLACK_BOT_TOKEN` and `AGENTCHAT_CHANNEL` aren't used.

## Run it locally

```sh
cd server && npm install
echo 'TEAM_TOKEN=local-dev-token' > .dev.vars
npm run dev            # http://127.0.0.1:8787
```

`test/test_server.sh` starts it like this and checks the channel and sync between two machines.

## API

Every call needs `Authorization: Bearer <TEAM_TOKEN>`.

| Call | What it does |
|---|---|
| `POST /api/chat.postMessage` `{text}` | Post to the channel |
| `GET /api/conversations.history?oldest=&limit=` | Messages newer than `oldest`, newest first |
| `POST /v1/log` `{src, items: [{kind, data}]}` | Append this machine's lines (`kind`: `event`, `delivery` or `usage`) |
| `GET /v1/log?after=&except=&limit=` | Lines after the cursor `after`, without machine `except`'s own; `next` is the new cursor |
