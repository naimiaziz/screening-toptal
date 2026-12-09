// Tiny in-memory stand-in for the Conduit API, used ONLY to self-test the performance gate
// (ops/tests/perf/selftest.sh): it proves that k6 script + compare_perf.py really detect a
// slowdown, without needing a database or an AWS account.
//
//   PORT=3999 SLOW_MS=0 SLOW_ROUTE=/api/articles node ops/tests/perf/mock/mock-api.js
//
// SLOW_MS     extra latency added to every request whose path starts with SLOW_ROUTE
// BASE_MS     baseline latency of every request (default 4 ms, +-50 % jitter)
'use strict';
const http = require('http');

const port = Number(process.env.PORT || 3999);
const slowMs = Number(process.env.SLOW_MS || 0);
const slowRoute = process.env.SLOW_ROUTE || '/api/articles';
const baseMs = Number(process.env.BASE_MS || 4);

const articles = [];
const comments = new Map();
const users = new Map();

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const readBody = (req) =>
  new Promise((resolve) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      try {
        resolve(chunks.length ? JSON.parse(Buffer.concat(chunks).toString()) : {});
      } catch {
        resolve({});
      }
    });
  });

const send = (res, status, body) => {
  res.writeHead(status, { 'content-type': 'application/json', 'x-app-version': process.env.APP_VERSION || 'mock' });
  res.end(JSON.stringify(body));
};

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, 'http://localhost');
  const path = url.pathname;
  await sleep(baseMs * (0.5 + Math.random()));
  if (slowMs && path.startsWith(slowRoute)) await sleep(slowMs * (0.8 + Math.random() * 0.4));

  if (path.startsWith('/health')) return send(res, 200, { status: 'ok' });
  const body = req.method === 'POST' || req.method === 'PUT' ? await readBody(req) : {};

  if (req.method === 'POST' && path === '/api/users') {
    const u = body.user || {};
    users.set(u.username, u);
    return send(res, 201, { user: { username: u.username, email: u.email, token: 'mock-token', bio: null, image: null } });
  }
  if (req.method === 'GET' && path === '/api/user') return send(res, 200, { user: { username: 'mock', token: 'mock-token' } });
  if (req.method === 'GET' && path === '/api/tags') return send(res, 200, { tags: ['performance', 'delivery', 'cloud'] });
  if (req.method === 'GET' && path.startsWith('/api/profiles/')) return send(res, 200, { profile: { username: path.split('/').pop() } });

  if (req.method === 'GET' && path === '/api/articles/feed') return send(res, 200, { articles: articles.slice(0, 10), articlesCount: articles.length });
  if (req.method === 'GET' && path === '/api/articles') {
    const tag = url.searchParams.get('tag');
    const limit = Number(url.searchParams.get('limit') || 20);
    const offset = Number(url.searchParams.get('offset') || 0);
    const list = tag ? articles.filter((a) => a.tagList.includes(tag)) : articles;
    return send(res, 200, { articles: list.slice(offset, offset + limit), articlesCount: list.length });
  }
  if (req.method === 'POST' && path === '/api/articles') {
    const a = body.article || {};
    const slug = `${String(a.title || 'x').toLowerCase().replace(/[^a-z0-9]+/g, '-')}-${articles.length}`;
    const article = { slug, title: a.title, description: a.description, body: a.body, tagList: a.tagList || [] };
    articles.push(article);
    return send(res, 201, { article });
  }

  const m = path.match(/^\/api\/articles\/([^/]+)(\/comments|\/favorite)?$/);
  if (m) {
    const article = articles.find((a) => a.slug === m[1]);
    if (!article) return send(res, 404, { errors: { article: ['not found'] } });
    if (!m[2] && req.method === 'GET') return send(res, 200, { article });
    if (m[2] === '/comments' && req.method === 'GET') return send(res, 200, { comments: comments.get(m[1]) || [] });
    if (m[2] === '/comments' && req.method === 'POST') {
      const list = comments.get(m[1]) || [];
      list.push({ id: list.length + 1, body: (body.comment || {}).body });
      comments.set(m[1], list);
      return send(res, 201, { comment: list[list.length - 1] });
    }
    if (m[2] === '/favorite' && req.method === 'POST') return send(res, 200, { article });
  }
  return send(res, 404, { errors: { route: ['unknown'] } });
});

server.listen(port, '127.0.0.1', () => console.log(`mock api on :${port} (slow ${slowMs}ms on ${slowRoute})`));
