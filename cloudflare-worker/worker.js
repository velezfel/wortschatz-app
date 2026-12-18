// Wortschatz progress backup Worker. Bindings: DB (D1), RL (rate limiter, keyed per device), RL_IP (per IP),
// APP_TOKEN (secret: every request must send it in the X-App-Token header).
const MAX_BODY = 1_000_000;        // bytes per request
const MAX_ITEMS = 1000;            // progress + conjugation items per PUT
const MAX_CONJ_BYTES = 16_000;     // per conjugation entry
const MAX_KEY_LEN = 200;
const STATUSES = new Set(["neu", "lernend", "gemeistert"]);
const FUTURE_SKEW = 24 * 3600 * 1000;

const json = (obj, status = 200, extra = {}) =>
  new Response(JSON.stringify(obj), { status, headers: { "content-type": "application/json; charset=utf-8", ...extra } });
const err = (status, code, message) => json({ error: { code, message } }, status);

async function sha256Hex(s) {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(buf)].map(b => b.toString(16).padStart(2, "0")).join("");
}

// Constant-time check of the X-App-Token header. Hashing both sides gives equal-length buffers.
async function appTokenOk(request, env) {
  const expected = env.APP_TOKEN;
  if (typeof expected !== "string" || expected.length === 0) return null; // not configured: fail closed
  const got = request.headers.get("x-app-token") || "";
  const enc = new TextEncoder();
  const [a, b] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(got)),
    crypto.subtle.digest("SHA-256", enc.encode(expected)),
  ]);
  return crypto.subtle.timingSafeEqual(a, b);
}

async function auth(request, env) {
  const h = request.headers.get("authorization") || "";
  const m = h.match(/^Bearer ([A-Za-z0-9_-]{43,128})$/);
  if (!m) return null;
  return sha256Hex("wortschatz-v1:" + m[1]);
}

const int = (v, min = 0, max = 1e9) => Number.isInteger(v) && v >= min && v <= max;

function validProgress(p, now) {
  return p && typeof p.key === "string" && p.key.length > 0 && p.key.length <= MAX_KEY_LEN &&
    int(p.correctCount) && int(p.wrongCount) && int(p.streak) && STATUSES.has(p.status) &&
    (p.lastSeen === null || p.lastSeen === undefined || int(p.lastSeen, 0, now + FUTURE_SKEW)) &&
    int(p.updatedAt, 0, now + FUTURE_SKEW);
}
function validConj(c, now) {
  if (!c || typeof c.key !== "string" || !c.key || c.key.length > MAX_KEY_LEN || !int(c.updatedAt, 0, now + FUTURE_SKEW)) return false;
  if (!Array.isArray(c.entries) || c.entries.length > 200) return false;
  if (!c.entries.every(e => e && typeof e.label === "string" && typeof e.value === "string")) return false;
  return JSON.stringify(c.entries).length <= MAX_CONJ_BYTES;
}

async function getProgress(env, uid, url) {
  const since = Number(url.searchParams.get("since") || 0);
  if (!Number.isFinite(since) || since < 0) return err(400, "bad_since", "since must be ms since epoch");
  const serverTime = Date.now();
  const [p, c] = await env.DB.batch([
    env.DB.prepare(`SELECT word_key AS key, correct_count AS correctCount, wrong_count AS wrongCount, streak, status,
      last_seen AS lastSeen, updated_at AS updatedAt FROM progress WHERE user_id = ?1 AND server_updated_at > ?2`).bind(uid, since),
    env.DB.prepare(`SELECT word_key AS key, data, updated_at AS updatedAt FROM conjugations
      WHERE user_id = ?1 AND server_updated_at > ?2`).bind(uid, since),
  ]);
  return json({
    serverTime,
    progress: p.results,
    conjugations: c.results.map(r => ({ key: r.key, entries: JSON.parse(r.data), updatedAt: r.updatedAt })),
  });
}

async function putProgress(env, uid, request) {
  const len = Number(request.headers.get("content-length") || 0);
  if (len > MAX_BODY) return err(413, "too_large", `body over ${MAX_BODY} bytes`);
  const text = await request.text();
  if (text.length > MAX_BODY) return err(413, "too_large", `body over ${MAX_BODY} bytes`);
  let body;
  try { body = JSON.parse(text); } catch { return err(400, "bad_json", "body is not JSON"); }
  const progress = Array.isArray(body.progress) ? body.progress : [];
  const conj = Array.isArray(body.conjugations) ? body.conjugations : [];
  if (progress.length + conj.length > MAX_ITEMS) return err(413, "too_many_items", `at most ${MAX_ITEMS} items per request`);
  const now = Date.now();
  const badP = progress.findIndex(p => !validProgress(p, now));
  if (badP >= 0) return err(400, "bad_progress", `progress[${badP}] is invalid`);
  const badC = conj.findIndex(c => !validConj(c, now));
  if (badC >= 0) return err(400, "bad_conjugation", `conjugations[${badC}] is invalid`);

  const pRows = progress.map(p => [p.key, p.correctCount, p.wrongCount, p.streak, p.status, p.lastSeen ?? null, p.updatedAt]);
  const cRows = conj.map(c => [c.key, JSON.stringify(c.entries), c.updatedAt]);
  const stmts = [
    env.DB.prepare(`INSERT INTO users (id, created_at, last_sync_at) VALUES (?1, ?2, ?2)
      ON CONFLICT(id) DO UPDATE SET last_sync_at = excluded.last_sync_at`).bind(uid, now),
  ];
  if (pRows.length) stmts.push(env.DB.prepare(`
    INSERT INTO progress (user_id, word_key, correct_count, wrong_count, streak, status, last_seen, updated_at, server_updated_at)
    SELECT ?1, j.value->>0, j.value->>1, j.value->>2, j.value->>3, j.value->>4, j.value->>5, j.value->>6, ?2
    FROM json_each(?3) AS j WHERE true
    ON CONFLICT(user_id, word_key) DO UPDATE SET
      correct_count = excluded.correct_count, wrong_count = excluded.wrong_count, streak = excluded.streak,
      status = excluded.status, last_seen = excluded.last_seen, updated_at = excluded.updated_at,
      server_updated_at = excluded.server_updated_at
    WHERE excluded.updated_at > progress.updated_at`).bind(uid, now, JSON.stringify(pRows)));
  if (cRows.length) stmts.push(env.DB.prepare(`
    INSERT INTO conjugations (user_id, word_key, data, updated_at, server_updated_at)
    SELECT ?1, j.value->>0, j.value->>1, j.value->>2, ?2 FROM json_each(?3) AS j WHERE true
    ON CONFLICT(user_id, word_key) DO UPDATE SET
      data = excluded.data, updated_at = excluded.updated_at, server_updated_at = excluded.server_updated_at
    WHERE excluded.updated_at > conjugations.updated_at`).bind(uid, now, JSON.stringify(cRows)));
  const res = await env.DB.batch(stmts);
  return json({
    serverTime: now,
    progressApplied: pRows.length ? res[1].meta.changes : 0,
    conjugationsApplied: cRows.length ? res[res.length - 1].meta.changes : 0,
    received: { progress: pRows.length, conjugations: cRows.length },
  });
}

async function deleteAll(env, uid) {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM progress WHERE user_id = ?1").bind(uid),
    env.DB.prepare("DELETE FROM conjugations WHERE user_id = ?1").bind(uid),
    env.DB.prepare("DELETE FROM users WHERE id = ?1").bind(uid),
  ]);
  return json({ deleted: true });
}

export default {
  async fetch(request, env) {
    const ok = await appTokenOk(request, env);
    if (ok === null) return err(500, "server_misconfigured", "app token not configured");
    if (!ok) return err(401, "unauthorized", "missing or invalid app token");

    const url = new URL(request.url);
    if (url.pathname === "/v1/health") return json({ ok: true });
    if (url.pathname !== "/v1/progress") return err(404, "not_found", "unknown path");

    const ip = request.headers.get("cf-connecting-ip") || "unknown";
    if (!(await env.RL_IP.limit({ key: ip })).success) return err(429, "rate_limited", "too many requests");
    const uid = await auth(request, env);
    if (!uid) return err(401, "unauthorized", "missing or malformed device key");
    if (!(await env.RL.limit({ key: uid })).success) return err(429, "rate_limited", "too many requests");

    try {
      switch (request.method) {
        case "GET": return await getProgress(env, uid, url);
        case "PUT": return await putProgress(env, uid, request);
        case "DELETE": return await deleteAll(env, uid);
        default: return err(405, "method_not_allowed", "use GET, PUT or DELETE");
      }
    } catch (e) {
      console.error(e);
      return err(500, "server_error", "internal error");
    }
  },
};
