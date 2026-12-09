import { randomUUID } from 'crypto';
import { NextFunction, Request, Response } from 'express';
import { log } from './logger';

/**
 * Structured access log + request id propagation.
 * `route` is the Express route *pattern* (e.g. /api/articles/:slug) so it is
 * low-cardinality and safe to use as a CloudWatch metric dimension.
 */
export const requestLogger = (req: Request, res: Response, next: NextFunction): void => {
  // Load balancer health checks would drown the signal.
  if (req.path.startsWith('/health')) {
    return next();
  }

  // Lets smoke tests prove which release answered (rollout completeness).
  res.setHeader('x-app-version', process.env.APP_VERSION || 'dev');

  const start = process.hrtime.bigint();
  const requestId = req.header('x-request-id') || randomUUID();
  res.setHeader('x-request-id', requestId);

  res.on('finish', () => {
    const durationMs = Number(process.hrtime.bigint() - start) / 1e6;
    const route = req.route ? `${req.baseUrl}${req.route.path}` : 'unmatched';
    log.info('request', {
      type: 'access',
      request_id: requestId,
      method: req.method,
      route,
      path: req.originalUrl.split('?')[0],
      status: res.statusCode,
      duration_ms: Math.round(durationMs * 100) / 100,
      bytes: Number(res.getHeader('content-length') || 0),
    });
  });

  next();
};
