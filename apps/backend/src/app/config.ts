/**
 * Central runtime configuration.
 *
 * Delivery-pipeline patch: the upstream app silently fell back to a well-known
 * JWT secret. In production we refuse to start without one (fail fast), so a
 * mis-provisioned instance never serves traffic signed with a public secret.
 */
export const getJwtSecret = (): string => {
  const secret = process.env.JWT_SECRET;
  if (secret) {
    return secret;
  }
  if (process.env.NODE_ENV === 'production') {
    throw new Error('JWT_SECRET must be set when NODE_ENV=production');
  }
  return 'superSecret';
};

export const config = {
  port: Number(process.env.PORT || 3000),
  host: process.env.HOST || '0.0.0.0',
  // Comma separated list of allowed browser origins. Empty = allow all (local dev only).
  corsOrigins: (process.env.CORS_ORIGIN || '')
    .split(',')
    .map((o) => o.trim())
    .filter(Boolean),
  slowQueryMs: Number(process.env.SLOW_QUERY_MS || 200),
  runtimeMetricsIntervalMs: Number(process.env.RUNTIME_METRICS_INTERVAL_MS || 60000),
  shutdownGraceMs: Number(process.env.SHUTDOWN_GRACE_MS || 25000),
  // Upstream public-demo anti-spam: anonymous lists (articles, tags, comments) only show
  // content of users flagged `demo` (plus the caller's own). Off by default so a fresh
  // deployment behaves like the RealWorld spec; set DEMO_CONTENT_ONLY=true to restore.
  demoContentOnly: process.env.DEMO_CONTENT_ONLY === 'true',
};
