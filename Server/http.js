import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';
import { validWeight } from './pace.js';

const page = readFileSync(new URL('./index.html', import.meta.url));
const script = readFileSync(new URL('./dashboard.js', import.meta.url));
const pace = readFileSync(new URL('./pace.js', import.meta.url));
const css = readFileSync(new URL('./style.css', import.meta.url));

export function makeServer(config, db) {
  return createServer(async (req, res) => {
    res.setHeader('Cache-Control', 'private, no-store');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Content-Security-Policy', "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'");
    res.setHeader('Referrer-Policy', 'no-referrer');
    function send(code, value, type) {
      res.writeHead(code, { 'Content-Type': (type || 'application/json') + '; charset=utf-8' });
      res.end(type ? value : JSON.stringify(value));
    }
    try {
      const edit = req.method === 'PUT' && req.url === '/v1/weights';
      if (!edit && req.method !== 'GET' && req.method !== 'HEAD') return send(405, { error: 'method_not_allowed' });
      if (req.url === '/healthz') return send(200, { status: 'ok' });
      // Only trust this header behind Tailscale Serve on the loopback interface.
      if (req.headers['tailscale-user-login'] !== config.tailscaleUser) {
        return send(403, { error: 'access_denied' });
      }
      if (edit) {
        // Only a same-origin dashboard can send this non-simple request. Never enable CORS.
        const site = req.headers['sec-fetch-site'];
        if ((site && site !== 'same-origin') || req.headers['x-ritmo-action'] !== 'weights' ||
            req.headers['content-type'] !== 'application/json') return send(403, { error: 'access_denied' });
        const chunks = [];
        let size = 0;
        for await (const chunk of req) {
          size += chunk.length;
          if (size > 65536) return send(413, { error: 'too_large' });
          chunks.push(chunk);
        }
        let changes;
        try { changes = JSON.parse(Buffer.concat(chunks).toString()); }
        catch { return send(400, { error: 'invalid_json' }); }
        const ids = new Set(config.accounts.map(a => a.id));
        if (!Array.isArray(changes) || !changes.length || changes.some(change =>
          !ids.delete(change?.id) || !(change.weight === null || validWeight(change.weight)))) {
          return send(400, { error: 'invalid_weights' });
        }
        db.updateWeights(changes);
        return send(200, db.snapshot(config, Date.now()));
      }
      const url = new URL(req.url, 'http://localhost');
      switch (url.pathname) {
        case '/': return send(200, page, 'text/html');
        case '/dashboard.js': return send(200, script, 'text/javascript');
        case '/pace.js': return send(200, pace, 'text/javascript');
        case '/style.css': return send(200, css, 'text/css');
        case '/v1/quotas': return send(200, db.snapshot(config, Date.now()));
        case '/v1/history': {
          const id = url.searchParams.get('account');
          const days = Number(url.searchParams.get('days') ?? '7');
          if (!Number.isInteger(days) || days < 1 || days > 90 ||
              !config.accounts.some(a => a.id === id)) return send(400, { error: 'invalid_query' });
          return send(200, { version: 1, account: id, samples: db.history(id, days, Date.now()) });
        }
        default: return send(404, { error: 'not_found' });
      }
    } catch { send(500, { error: 'unavailable' }); }
  });
}
