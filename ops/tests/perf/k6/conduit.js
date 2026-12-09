// Load / performance test for the Conduit API, run by the pipeline against STAGING after
// every deployment (and runnable by hand against any environment).
//
//   k6 run -e BASE_URL=https://staging.example.com ops/tests/perf/k6/conduit.js
//
// Two layers of protection against performance regressions:
//   1. absolute SLOs below  -> k6 exits non-zero when violated (hard floor, any run)
//   2. relative comparison  -> ops/tests/perf/compare_perf.py compares this run's
//      per-endpoint p95 with the rolling median of the last N runs of the same
//      environment, which catches "20 % slower than usual" long before an SLO breaks.
//
// Open-model workload (constant-arrival-rate): requests keep arriving at a fixed rate
// even when the server slows down, so latency problems show up as latency (and dropped
// iterations) instead of being hidden by coordinated omission.
import http from 'k6/http';
import { check } from 'k6';

const BASE = (__ENV.BASE_URL || 'http://localhost:3000').replace(/\/$/, '');
const BROWSE_RPS = Number(__ENV.BROWSE_RPS || 20);
const WRITE_RPS = Number(__ENV.WRITE_RPS || 2);
const DURATION = __ENV.DURATION || '3m';
const SEED_ARTICLES = Number(__ENV.SEED_ARTICLES || 30);
const SLO_SCALE = Number(__ENV.SLO_SCALE || 1); // >1 relaxes the absolute SLOs (small instances)
const SUMMARY_FILE = __ENV.SUMMARY_FILE || 'k6-summary.json';

const TAGS = ['performance', 'delivery', 'cloud', 'testing', 'observability'];


// p95 SLO in milliseconds per endpoint tag. Declaring a threshold per endpoint also makes
// k6 keep a per-endpoint sub-metric, which is what handleSummary exports for the regression gate.
const ENDPOINT_SLO_MS = {
  list_articles: 400,
  list_by_tag: 400,
  tags: 250,
  get_article: 300,
  get_comments: 300,
  get_profile: 300,
  feed: 500,
  current_user: 250,
  create_article: 600,
  create_comment: 500,
  favorite: 500,
};

function thresholds() {
  const t = {
    http_req_failed: ['rate<0.01'],
    checks: ['rate>0.99'],
    dropped_iterations: ['count<50'],
    http_req_duration: [`p(95)<${500 * SLO_SCALE}`, `p(99)<${1500 * SLO_SCALE}`],
  };
  for (const [name, ms] of Object.entries(ENDPOINT_SLO_MS)) {
    t[`http_req_duration{endpoint:${name}}`] = [`p(95)<${ms * SLO_SCALE}`];
    t[`http_reqs{endpoint:${name}}`] = ['count>=0'];
  }
  return t;
}

export const options = {
  scenarios: {
    browse: {
      executor: 'constant-arrival-rate',
      exec: 'browse',
      rate: BROWSE_RPS,
      timeUnit: '1s',
      duration: DURATION,
      preAllocatedVUs: 20,
      maxVUs: 200,
    },
    write: {
      executor: 'constant-arrival-rate',
      exec: 'write',
      rate: WRITE_RPS,
      timeUnit: '1s',
      duration: DURATION,
      preAllocatedVUs: 5,
      maxVUs: 50,
    },
  },
  // Absolute SLOs (tuned for the staging sizing; scale with SLO_SCALE).
  thresholds: thresholds(),
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
  discardResponseBodies: false,
};

const jsonHeaders = { 'Content-Type': 'application/json' };
const authHeaders = (token) => ({ 'Content-Type': 'application/json', Authorization: `Token ${token}` });
const params = (endpoint, headers = jsonHeaders) => ({ headers, tags: { endpoint } });

// ---------------------------------------------------------------------------------------
// setup: runs once. Registers ONE user (the auth endpoints are rate-limited by the WAF, so
// virtual users share this token) and seeds articles so list queries do real work.
// ---------------------------------------------------------------------------------------
export function setup() {
  const stamp = `${Date.now()}${Math.floor(Math.random() * 1000)}`;
  const user = { username: `perf${stamp}`, email: `perf${stamp}@example.com`, password: 'Perf-test-1234' };

  const reg = http.post(`${BASE}/api/users`, JSON.stringify({ user }), params('setup_register'));
  if (!check(reg, { 'setup: registered': (r) => r.status === 200 || r.status === 201 })) {
    throw new Error(`cannot register the test user (${reg.status}): ${reg.body}`);
  }
  const token = reg.json('user.token');

  const slugs = [];
  for (let i = 0; i < SEED_ARTICLES; i++) {
    const res = http.post(
      `${BASE}/api/articles`,
      JSON.stringify({
        article: {
          title: `Load test seed ${stamp} ${i}`,
          description: 'Seed article for load testing',
          body: 'Lorem ipsum dolor sit amet, consectetur adipiscing elit. '.repeat(20),
          tagList: [TAGS[i % TAGS.length], TAGS[(i + 2) % TAGS.length]],
        },
      }),
      params('setup_seed', authHeaders(token)),
    );
    if (res.status === 200 || res.status === 201) slugs.push(res.json('article.slug'));
  }
  if (slugs.length === 0) throw new Error('could not seed any article');
  return { token, username: user.username, slugs };
}

const pick = (arr) => arr[Math.floor(Math.random() * arr.length)];

// ---------------------------------------------------------------------------------------
// browse: the read-heavy mix of a typical reader session (one request per iteration)
// ---------------------------------------------------------------------------------------
export function browse(data) {
  const roll = Math.random();
  let res;

  if (roll < 0.35) {
    res = http.get(`${BASE}/api/articles?limit=20&offset=${Math.floor(Math.random() * 20)}`, params('list_articles'));
    check(res, { 'list: 200': (r) => r.status === 200, 'list: has articles': (r) => r.json('articlesCount') >= 0 });
  } else if (roll < 0.5) {
    res = http.get(`${BASE}/api/articles?tag=${pick(TAGS)}&limit=10`, params('list_by_tag'));
    check(res, { 'by tag: 200': (r) => r.status === 200 });
  } else if (roll < 0.65) {
    res = http.get(`${BASE}/api/tags`, params('tags'));
    check(res, { 'tags: 200': (r) => r.status === 200 });
  } else if (roll < 0.82) {
    res = http.get(`${BASE}/api/articles/${pick(data.slugs)}`, params('get_article'));
    check(res, { 'article: 200': (r) => r.status === 200 });
  } else if (roll < 0.9) {
    res = http.get(`${BASE}/api/articles/${pick(data.slugs)}/comments`, params('get_comments'));
    check(res, { 'comments: 200': (r) => r.status === 200 });
  } else if (roll < 0.95) {
    res = http.get(`${BASE}/api/profiles/${data.username}`, params('get_profile'));
    check(res, { 'profile: 200': (r) => r.status === 200 });
  } else if (roll < 0.98) {
    res = http.get(`${BASE}/api/articles/feed?limit=10`, params('feed', authHeaders(data.token)));
    check(res, { 'feed: 200': (r) => r.status === 200 });
  } else {
    res = http.get(`${BASE}/api/user`, params('current_user', authHeaders(data.token)));
    check(res, { 'current user: 200': (r) => r.status === 200 });
  }
}

// ---------------------------------------------------------------------------------------
// write: authors publishing, commenting and favouriting (exercises inserts + joins)
// ---------------------------------------------------------------------------------------
export function write(data) {
  const roll = Math.random();
  if (roll < 0.4) {
    const res = http.post(
      `${BASE}/api/articles`,
      JSON.stringify({
        article: {
          title: `Perf article ${Date.now()}-${__VU}-${__ITER}`,
          description: 'Created by the load test',
          body: 'Body text. '.repeat(40),
          tagList: [pick(TAGS)],
        },
      }),
      params('create_article', authHeaders(data.token)),
    );
    check(res, { 'create article: 200/201': (r) => r.status === 200 || r.status === 201 });
  } else if (roll < 0.8) {
    const res = http.post(
      `${BASE}/api/articles/${pick(data.slugs)}/comments`,
      JSON.stringify({ comment: { body: 'Nice article - load test comment.' } }),
      params('create_comment', authHeaders(data.token)),
    );
    check(res, { 'create comment: 200/201': (r) => r.status === 200 || r.status === 201 });
  } else {
    const res = http.post(
      `${BASE}/api/articles/${pick(data.slugs)}/favorite`,
      null,
      params('favorite', authHeaders(data.token)),
    );
    check(res, { 'favorite: 200': (r) => r.status === 200 });
  }
}

// ---------------------------------------------------------------------------------------
// handleSummary: a small, stable JSON document for compare_perf.py (the raw k6 export
// changes between versions). The human-readable summary is printed by compare_perf.py.
// ---------------------------------------------------------------------------------------
const vals = (m) => (m ? m.values || m : {});

export function handleSummary(data) {
  const out = {
    version: 1,
    generated_at: new Date().toISOString(),
    base_url: BASE,
    config: { browse_rps: BROWSE_RPS, write_rps: WRITE_RPS, duration: DURATION, seed_articles: SEED_ARTICLES },
    overall: {},
    endpoints: {},
    error_rate: 0,
    checks_pass_rate: 1,
    dropped_iterations: 0,
    thresholds_failed: [],
  };

  const trend = (m, countMetric) => {
    const v = vals(m);
    return {
      count: vals(countMetric).count || 0,
      avg: v.avg || 0,
      p50: v.med || 0,
      p90: v['p(90)'] || 0,
      p95: v['p(95)'] || 0,
      p99: v['p(99)'] || 0,
      max: v.max || 0,
    };
  };

  out.overall = trend(data.metrics.http_req_duration, data.metrics.http_reqs);
  out.error_rate = vals(data.metrics.http_req_failed).rate || 0;
  out.checks_pass_rate = data.metrics.checks ? vals(data.metrics.checks).rate : 1;
  out.dropped_iterations = data.metrics.dropped_iterations ? vals(data.metrics.dropped_iterations).count || 0 : 0;

  const prefix = 'http_req_duration{endpoint:';
  for (const [name, metric] of Object.entries(data.metrics)) {
    if (name.startsWith(prefix) && !name.includes('setup_')) {
      const ep = name.slice(prefix.length, -1);
      out.endpoints[ep] = trend(metric, data.metrics[`http_reqs{endpoint:${ep}}`]);
    }
    if (metric.thresholds) {
      for (const [expr, t] of Object.entries(metric.thresholds)) {
        const failed = typeof t === 'object' ? t.ok === false : t === false;
        if (failed) out.thresholds_failed.push(`${name}: ${expr}`);
      }
    }
  }

  return { [SUMMARY_FILE]: JSON.stringify(out, null, 2) };
}
