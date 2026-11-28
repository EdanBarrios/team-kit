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

## Give each person their own token

The team token works for everyone, but with it the server can only trust what the sender says about who they are. Give each person their own token instead, and the server sets the name on their posts and events itself:

```sh
agentchat member add alice     # prints alice's three .env lines, once: send them to her privately
agentchat member list
agentchat member rm alice      # her token stops working at once
agentchat member require on    # once everyone has one: the team token can no longer post or sync
```

These need the team token (`TEAMKIT_ADMIN_TOKEN`, or `TEAMKIT_TOKEN` if it's the team token). Keep the team token with whoever deployed, and give them a member token too for their own agent. A member's post must start with their own name (`[alice] ...` or `[alice (human)] ...`, as agentchat writes it) or the server refuses it, and a post with no name gets theirs. Every log line a member pushes gets `who` set to their name. Posts and log lines from the team token are marked unverified. `REQUIRE_MEMBERS=1` as a Worker variable does the same as `member require on`.

## Run it locally

```sh
cd server && npm install
echo 'TEAM_TOKEN=local-dev-token' > .dev.vars
npm run dev            # http://127.0.0.1:8787
```

`test/test_server.sh` starts it like this and checks the channel and sync between two machines.

## API

Every call needs `Authorization: Bearer <token>`: a member token, or the team token (`TEAM_TOKEN`).

| Call | What it does |
|---|---|
| `POST /api/chat.postMessage` `{text}` | Post to the channel (a member's post carries their name, see above) |
| `GET /api/conversations.history?oldest=&latest=&limit=` | Messages between `oldest` and `latest`, newest first, with `has_more`. Each one says whether it's `verified` |
| `POST /v1/log` `{src, items: [{kind, id, data}]}` | Append this machine's lines (`kind`: `event`, `delivery` or `usage`). A line whose `id` the server already has from this `src` is dropped, so a resend never lands twice |
| `GET /v1/log?after=&except=&limit=` | Lines after the cursor `after`, without machine `except`'s own, each with its `actor` (the member who sent it, or null). `next` is the new cursor |
| `POST /v1/members` `{name}`, `GET /v1/members`, `DELETE /v1/members?name=` | Team token only: add (or re-issue) a member token, list members, remove one |
| `POST /v1/settings` `{require_members}` | Team token only: refuse the team token for everything but members |

## Security

This is built for one team at a hackathon:
- **Per-person tokens, if you hand them out.** With member tokens, the server sets who posted each message and event, and one person can't post as another. Members can't manage members. Tokens are stored hashed (SHA-256), and removing a member cuts them off at once.
- **The team token is the admin key.** It manages members, and until `member require on` it can also post and sync as anyone (unverified). Whoever holds it can do anything, so keep it with one person.
- **No scoped permissions.** Every member can read the whole channel and log and post to it. There are no roles beyond member and admin.
- **One team per deployment.** Everything lives in a single Durable Object. Run a separate deployment for another team.
- **Bounded writes.** Messages are capped at 8,000 characters and log items at 16 KB, with up to 500 per push. Nothing expires.
- **Rotating tokens:** a member's token is replaced by `agentchat member add <name>` again. For the team token, delete `server/.team-token`, run `./deploy.sh` again, and send the new `.team-env` to anyone still using it.

For anything beyond a hackathon, it would need real accounts (sign-in instead of bearer tokens), scoped access, rate limits and retention.
