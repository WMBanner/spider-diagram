// Receives Spider Diagram's opt-in reports and stores them in D1. Only people who chose "System info and
// errors" or "Errors only" in the app send anything. No IP addresses are kept: just the country Cloudflare
// already knows, so it's clear roughly where problems come from.
const KINDS = new Set(['system', 'error']);
const MAX_BODY = 16 * 1024, MAX_ROWS = 50000;
const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Methods': 'POST, OPTIONS', 'Access-Control-Allow-Headers': 'Content-Type' };
const reply = (status, text = '') => new Response(text, { status, headers: cors });
const clip = (v, n) => typeof v === 'string' ? v.slice(0, n) : null;

export default {
  async fetch(req, env, ctx) {
    if (req.method === 'OPTIONS') return reply(204);
    if (req.method !== 'POST' || new URL(req.url).pathname !== '/report') return reply(404);
    const body = await req.text();
    if (body.length > MAX_BODY) return reply(413);
    let r;
    try { r = JSON.parse(body); } catch { return reply(400); }
    const items = Array.isArray(r.items) ? r.items.slice(0, 20) : [];
    const install = clip(r.install, 40), version = clip(r.version, 40), country = req.cf?.country || null;
    const rows = items.filter(i => i && KINDS.has(i.kind)).map(i =>
      env.DB.prepare('INSERT INTO reports (kind, install, version, country, data) VALUES (?, ?, ?, ?, ?)')
        .bind(i.kind, install, version, country, JSON.stringify(i.data ?? null).slice(0, 8000)));
    if (!rows.length) return reply(400);
    await env.DB.batch(rows);
    // Keep the table from growing without end (spam, or one very unlucky device).
    ctx.waitUntil(env.DB.prepare('DELETE FROM reports WHERE id <= (SELECT MAX(id) FROM reports) - ?').bind(MAX_ROWS).run());
    return reply(204);
  },
};
