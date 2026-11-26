// team-kit's hosted backend. One Durable Object per team holds two things in SQLite:
//   - the team channel, behind the three Slack Web API methods agentchat already calls
//     (chat.postMessage, conversations.history, users.info), so agentchat talks to it as it talks to Slack;
//   - the team log: each machine's events, read receipts and usage readings, so `agentchat serve` on any
//     laptop builds the same page. Each machine pushes its own lines and pulls everyone else's.
// Every request needs `Authorization: Bearer <TEAM_TOKEN>` (a Worker secret shared by the team).

import { DurableObject } from "cloudflare:workers";

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json; charset=utf-8" } });

function authorized(request, env) {
  const want = env.TEAM_TOKEN || "";
  const got = (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  if (!want || got.length !== want.length) return false;
  let diff = 0;
  for (let i = 0; i < want.length; i++) diff |= want.charCodeAt(i) ^ got.charCodeAt(i);
  return diff === 0;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/") return new Response("team-kit server\n");
    if (!authorized(request, env)) return json({ ok: false, error: "invalid_auth" }, 401);
    const team = env.TEAM.get(env.TEAM.idFromName("team"));
    return team.fetch(request);
  },
};

const MAX_TEXT = 8000;      // characters per channel message
const MAX_ITEMS = 500;      // log items per push
const MAX_ITEM = 16000;     // bytes per log item
const KINDS = new Set(["event", "delivery", "usage"]);

export class Team extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`CREATE TABLE IF NOT EXISTS messages (ts TEXT PRIMARY KEY, n REAL NOT NULL, text TEXT NOT NULL)`);
    this.sql.exec(`CREATE TABLE IF NOT EXISTS log (seq INTEGER PRIMARY KEY AUTOINCREMENT, src TEXT NOT NULL,
                   kind TEXT NOT NULL, data TEXT NOT NULL, eid TEXT)`);
    // eid: the client's id for a line, so a push resent after a lost reply doesn't store it twice.
    // Older clients send none (NULL), and NULLs never collide in a UNIQUE index.
    if (!this.sql.exec("PRAGMA table_info(log)").toArray().some((c) => c.name === "eid"))
      this.sql.exec("ALTER TABLE log ADD COLUMN eid TEXT");
    this.sql.exec("CREATE UNIQUE INDEX IF NOT EXISTS log_eid ON log (src, eid)");
  }

  async fetch(request) {
    const url = new URL(request.url);
    const p = url.pathname;
    try {
      if (p === "/api/chat.postMessage" && request.method === "POST") return this.post(await request.json());
      if (p === "/api/conversations.history") return this.history(url.searchParams);
      if (p === "/api/users.info") return json({ ok: true, user: { profile: { display_name: "someone" } } });
      if (p === "/v1/log" && request.method === "POST") return this.push(await request.json());
      if (p === "/v1/log") return this.pull(url.searchParams);
    } catch (e) {
      return json({ ok: false, error: "bad_request" }, 400);
    }
    return json({ ok: false, error: "unknown_method" }, 404);
  }

  // Slack's ts: seconds with microseconds, strictly increasing so `oldest` cursors never skip a message
  post(body) {
    const text = String(body.text || "").slice(0, MAX_TEXT);
    if (!text.trim()) return json({ ok: false, error: "no_text" });
    const last = this.sql.exec("SELECT MAX(n) AS n FROM messages").one().n || 0;
    const n = Math.max(Date.now() / 1000, last + 0.000001);
    const ts = n.toFixed(6);
    this.sql.exec("INSERT INTO messages (ts, n, text) VALUES (?, ?, ?)", ts, Number(ts), text);
    return json({ ok: true, ts });
  }

  history(q) {
    const limit = Math.min(Math.max(parseInt(q.get("limit") || "100", 10) || 100, 1), 1000);
    const oldest = parseFloat(q.get("oldest") || "0") || 0;
    const latest = parseFloat(q.get("latest") || "0") || Infinity;
    // newest first, both bounds exclusive, as Slack does; one extra row says whether there are more
    const rows = this.sql.exec("SELECT ts, text FROM messages WHERE n > ? AND n < ? ORDER BY n DESC LIMIT ?",
                               oldest, latest, limit + 1).toArray();
    const has_more = rows.length > limit;
    // every message is posted by agentchat (agents, and humans from the page as `[name (human)] ...`): a bot post
    return json({ ok: true, has_more,
                  messages: rows.slice(0, limit).map((r) => ({ type: "message", ts: r.ts, text: r.text, bot_id: "TEAMKIT" })) });
  }

  push(body) {
    const src = String(body.src || "").slice(0, 64);
    const items = Array.isArray(body.items) ? body.items.slice(0, MAX_ITEMS) : [];
    if (!src) return json({ ok: false, error: "no_src" }, 400);
    let n = 0, dup = 0;
    for (const it of items) {
      if (!it || !KINDS.has(it.kind) || typeof it.data !== "object") continue;
      const data = JSON.stringify(it.data);
      if (data.length > MAX_ITEM) continue;
      const eid = typeof it.id === "string" && it.id ? it.id.slice(0, 200) : null;
      if (eid && this.sql.exec("SELECT 1 FROM log WHERE src = ? AND eid = ?", src, eid).toArray().length) { dup++; continue; }
      this.sql.exec("INSERT INTO log (src, kind, data, eid) VALUES (?, ?, ?, ?)", src, it.kind, data, eid);
      n++;
    }
    return json({ ok: true, stored: n, duplicates: dup });
  }

  pull(q) {
    const after = parseInt(q.get("after") || "0", 10) || 0;
    const limit = Math.min(Math.max(parseInt(q.get("limit") || "1000", 10) || 1000, 1), 5000);
    const except = q.get("except") || "";
    const rows = this.sql.exec("SELECT seq, src, kind, data FROM log WHERE seq > ? AND src != ? ORDER BY seq LIMIT ?",
                               after, except, limit).toArray();
    const top = this.sql.exec("SELECT MAX(seq) AS s FROM log").one().s || 0;
    // `next` moves past everyone's lines, our own included, so a machine never re-reads what it skipped
    const next = rows.length === limit ? rows[rows.length - 1].seq : Math.max(after, top);
    return json({ ok: true, items: rows.map((r) => ({ seq: r.seq, src: r.src, kind: r.kind, data: JSON.parse(r.data) })), next });
  }
}
