export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const first = url.pathname === "/first";
    if (!first && url.pathname !== "/weekly") return new Response(null, {status: 404});
    if (request.method !== "POST") return new Response(null, {status: 405});
    if (url.search || request.headers.get("User-Agent") !== "Typo")
      return new Response(null, {status: 400});

    // A zero-length POST can arrive with an empty stream on Cloudflare.
    if (request.body && !(await request.body.getReader().read()).done)
      return new Response(null, {status: 400});

    // SQLite uses UTC. The first report contributes to both totals.
    await env.DB.prepare(`
      INSERT INTO weekly VALUES (date('now', '-6 days', 'weekday 1'), ?, 1)
      ON CONFLICT(monday) DO UPDATE SET
        installs = installs + excluded.installs, active = active + 1
    `).bind(first ? 1 : 0).run();
    return new Response(null, {status: 204});
  }
};
