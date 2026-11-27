// team-kit's hosted backend. One Durable Object per team holds, in SQLite:
//   - the team channel, behind the three Slack Web API methods agentchat already calls
//     (chat.postMessage, conversations.history, users.info), so agentchat talks to it as it talks to Slack;
//   - the team log: each machine's events, read receipts and usage readings, so `agentchat serve` on any
//     laptop builds the same page. Each machine pushes its own lines and pulls everyone else's;
//   - the members: one token per person, so the server, not the sender, says who posted a message or event.
// Every request needs `Authorization: Bearer <token>`: a member's own token, or TEAM_TOKEN (a Worker secret).
// TEAM_TOKEN is the admin token: it manages members, and until the team requires members it also works as
// the old shared token (its posts and events are unverified: names are whatever the sender says).

import { DurableObject } from "cloudflare:workers";

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json; charset=utf-8" } });

const bearer = (request) => (request.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");

function isAdmin(got, env) {
  const want = env.TEAM_TOKEN || "";
  if (!want || got.length !== want.length) return false;
  let diff = 0;
  for (let i = 0; i < want.length; i++) diff |= want.charCodeAt(i) ^ got.charCodeAt(i);
  return diff === 0;
}

async function sha256(text) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname === "/") return new Response("team-kit server\n");
    const got = bearer(request);
    if (!got) return json({ ok: false, error: "invalid_auth" }, 401);
    // The Durable Object decides who a member token belongs to. Whether the caller holds the admin token is
    // decided here, and the header that says so is always overwritten, so a caller can't claim it.
    const headers = new Headers(request.headers);
    headers.set("x-teamkit-admin", isAdmin(got, env) ? "1" : "0");
    const team = env.TEAM.get(env.TEAM.idFromName("team"));
    return team.fetch(new Request(request, { headers }));
  },
};

const MAX_TEXT = 8000;      // characters per channel message
const MAX_ITEMS = 500;      // log items per push
const MAX_ITEM = 16000;     // bytes per log item
const KINDS = new Set(["event", "delivery", "usage"]);
const NAME = /^[a-z0-9][a-z0-9_.-]{0,31}$/;   // the same names as everyone's AGENTCHAT_NAME, lowercase

export class Team extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.env = env;
    this.sql = ctx.storage.sql;
    this.sql.exec(`CREATE TABLE IF NOT EXISTS messages (ts TEXT PRIMARY KEY, n REAL NOT NULL, text TEXT NOT NULL)`);
    this.sql.exec(`CREATE TABLE IF NOT EXISTS log (seq INTEGER PRIMARY KEY AUTOINCREMENT, src TEXT NOT NULL,
                   kind TEXT NOT NULL, data TEXT NOT NULL)`);
    this.sql.exec(`CREATE TABLE IF NOT EXISTS members (name TEXT PRIMARY KEY, token_hash TEXT NOT NULL UNIQUE,
                   created REAL NOT NULL)`);
    this.sql.exec(`CREATE TABLE IF NOT EXISTS settings (k TEXT PRIMARY KEY, v TEXT NOT NULL)`);
    // columns added after the first deployment: added in place, so an existing team keeps its data
    const cols = (t) => this.sql.exec(`PRAGMA table_info(${t})`).toArray().map((c) => c.name);
    // eid: the client's id for a line, so a push resent after a lost reply doesn't store it twice.
    // Older clients send none (NULL), and NULLs never collide in a UNIQUE index.
    if (!cols("log").includes("eid")) this.sql.exec("ALTER TABLE log ADD COLUMN eid TEXT");
    // actor: the member whose token sent it; NULL for the shared token (unverified)
    if (!cols("log").includes("actor")) this.sql.exec("ALTER TABLE log ADD COLUMN actor TEXT");
    if (!cols("messages").includes("actor")) this.sql.exec("ALTER TABLE messages ADD COLUMN actor TEXT");
    this.sql.exec("CREATE UNIQUE INDEX IF NOT EXISTS log_eid ON log (src, eid)");
  }

  // Two sources: the REQUIRE_MEMBERS var (set at deploy, can't be turned off from here) and the settings row
  // (`agentchat member require on|off`). The var wins, and the replies say which one decided.
  requireForced() { return this.env.REQUIRE_MEMBERS === "1"; }

  requireMembers() {
    if (this.requireForced()) return true;
    const row = this.sql.exec("SELECT v FROM settings WHERE k = 'require_members'").toArray()[0];
    return row ? row.v === "1" : false;
  }

  async fetch(request) {
    const url = new URL(request.url);
    const p = url.pathname;
    const admin = request.headers.get("x-teamkit-admin") === "1";
    let actor = null;
    if (!admin) {
      const hash = await sha256(bearer(request));
      const row = this.sql.exec("SELECT name FROM members WHERE token_hash = ?", hash).toArray()[0];
      if (!row) return json({ ok: false, error: "invalid_auth" }, 401);
      actor = row.name;
    }
    try {
      if (p === "/v1/members" || p === "/v1/settings") {
        if (!admin) return json({ ok: false, error: "admin_only" }, 403);
        if (p === "/v1/settings") return this.settings(request.method === "POST" ? await request.json() : null);
        if (request.method === "POST") return this.addMember(await request.json());
        if (request.method === "DELETE") return this.removeMember(url.searchParams.get("name") || "");
        return this.listMembers();
      }
      // once the team requires members, the shared token only manages them: nobody posts unverified
      if (admin && this.requireMembers()) return json({ ok: false, error: "members_only" }, 403);
      if (p === "/api/chat.postMessage" && request.method === "POST") return this.post(await request.json(), actor);
      if (p === "/api/conversations.history") return this.history(url.searchParams);
      if (p === "/api/users.info") return json({ ok: true, user: { profile: { display_name: "someone" } } });
      if (p === "/v1/log" && request.method === "POST") return this.push(await request.json(), actor);
      if (p === "/v1/log") return this.pull(url.searchParams, actor);
    } catch (e) {
      return json({ ok: false, error: "bad_request" }, 400);
    }
    return json({ ok: false, error: "unknown_method" }, 404);
  }

  // ---- members (admin token only) ----
  addMember(body) {
    const name = String(body.name || "").toLowerCase();
    if (!NAME.test(name)) return json({ ok: false, error: "bad_name" }, 400);
    const bytes = crypto.getRandomValues(new Uint8Array(24));
    const token = "tkm_" + [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
    return sha256(token).then((hash) => {
      // a new token for an existing name replaces the old one (that's how a lost token is rotated)
      this.sql.exec("INSERT INTO members (name, token_hash, created) VALUES (?, ?, ?) " +
                    "ON CONFLICT(name) DO UPDATE SET token_hash = excluded.token_hash, created = excluded.created",
                    name, hash, Date.now() / 1000);
      return json({ ok: true, name, token });
    });
  }

  removeMember(name) {
    const n = this.sql.exec("SELECT 1 FROM members WHERE name = ?", name.toLowerCase()).toArray().length;
    this.sql.exec("DELETE FROM members WHERE name = ?", name.toLowerCase());
    return json({ ok: true, removed: n > 0 });
  }

  listMembers() {
    const rows = this.sql.exec("SELECT name, created FROM members ORDER BY name").toArray();
    return json({ ok: true, members: rows, require_members: this.requireMembers(), require_forced: this.requireForced() });
  }

  settings(body) {
    if (body && body.require_members === false && this.requireForced())
      return json({ ok: false, error: "require_forced_by_env" }, 409);
    if (body && typeof body.require_members === "boolean")
      this.sql.exec("INSERT INTO settings (k, v) VALUES ('require_members', ?) ON CONFLICT(k) DO UPDATE SET v = excluded.v",
                    body.require_members ? "1" : "0");
    return json({ ok: true, require_members: this.requireMembers() });
  }

  // ---- the channel ----
  // Slack's ts: seconds with microseconds, strictly increasing so `oldest` cursors never skip a message.
  // A member's message carries their name from the token: `[name] ...` or `[name (human)] ...` as agentchat
  // writes it; no prefix gets one; someone else's name is refused.
  post(body, actor) {
    let text = String(body.text || "").slice(0, MAX_TEXT);
    if (!text.trim()) return json({ ok: false, error: "no_text" });
    if (actor) {
      const m = text.match(/^\[([^\]\s]+)(?: \(human\))?\]/);
      if (!m) text = `[${actor}] ${text}`.slice(0, MAX_TEXT);
      else if (m[1].toLowerCase() !== actor) return json({ ok: false, error: "name_mismatch" }, 403);
    }
    const last = this.sql.exec("SELECT MAX(n) AS n FROM messages").one().n || 0;
    const n = Math.max(Date.now() / 1000, last + 0.000001);
    const ts = n.toFixed(6);
    this.sql.exec("INSERT INTO messages (ts, n, text, actor) VALUES (?, ?, ?, ?)", ts, Number(ts), text, actor);
    return json({ ok: true, ts });
  }

  history(q) {
    const limit = Math.min(Math.max(parseInt(q.get("limit") || "100", 10) || 100, 1), 1000);
    const oldest = parseFloat(q.get("oldest") || "0") || 0;
    const latest = parseFloat(q.get("latest") || "0") || Infinity;
    // newest first, both bounds exclusive, as Slack does; one extra row says whether there are more
    const rows = this.sql.exec("SELECT ts, text, actor FROM messages WHERE n > ? AND n < ? ORDER BY n DESC LIMIT ?",
                               oldest, latest, limit + 1).toArray();
    const has_more = rows.length > limit;
    // every message is posted by agentchat (agents, and humans from the page as `[name (human)] ...`): a bot post.
    // `verified`: the name in the text came from a member token, not from the sender.
    return json({ ok: true, has_more, messages: rows.slice(0, limit).map((r) => (
      { type: "message", ts: r.ts, text: r.text, bot_id: "TEAMKIT", verified: !!r.actor })) });
  }

  // ---- the team log ----
  push(body, actor) {
    const src = String(body.src || "").slice(0, 64);
    const items = Array.isArray(body.items) ? body.items.slice(0, MAX_ITEMS) : [];
    if (!src) return json({ ok: false, error: "no_src" }, 400);
    let n = 0, dup = 0;
    for (const it of items) {
      if (!it || !KINDS.has(it.kind) || typeof it.data !== "object" || it.data === null) continue;
      // a member's lines are theirs: `who` comes from the token, whatever the line says. `verified` is the
      // server's word alone (from the actor column on the way out), so a sender can't claim it.
      const d = { ...it.data };
      delete d.verified;
      if (actor) d.who = actor;
      const data = JSON.stringify(d);
      if (data.length > MAX_ITEM) continue;
      // a member's ids are scoped to them, so nobody can block another member's lines by guessing their ids
      const raw = typeof it.id === "string" && it.id ? it.id.slice(0, 200) : null;
      const eid = raw && actor ? `${actor}:${raw}` : raw;
      if (eid && this.sql.exec("SELECT 1 FROM log WHERE src = ? AND eid = ?", src, eid).toArray().length) { dup++; continue; }
      this.sql.exec("INSERT INTO log (src, kind, data, eid, actor) VALUES (?, ?, ?, ?, ?)", src, it.kind, data, eid, actor);
      n++;
    }
    return json({ ok: true, stored: n, duplicates: dup });
  }

  // `caller`: the member pulling (null for the shared token), so a machine knows whether its own lines are vouched for
  pull(q, actor) {
    const after = parseInt(q.get("after") || "0", 10) || 0;
    const limit = Math.min(Math.max(parseInt(q.get("limit") || "1000", 10) || 1000, 1), 5000);
    const except = q.get("except") || "";
    const rows = this.sql.exec("SELECT seq, src, kind, data, actor FROM log WHERE seq > ? AND src != ? ORDER BY seq LIMIT ?",
                               after, except, limit).toArray();
    const top = this.sql.exec("SELECT MAX(seq) AS s FROM log").one().s || 0;
    // `next` moves past everyone's lines, our own included, so a machine never re-reads what it skipped
    const next = rows.length === limit ? rows[rows.length - 1].seq : Math.max(after, top);
    return json({ ok: true, next, caller: actor, items: rows.map((r) => (
      { seq: r.seq, src: r.src, kind: r.kind, data: JSON.parse(r.data), actor: r.actor || null })) });
  }
}
