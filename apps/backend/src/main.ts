import express from 'express';
import cors from 'cors';
import * as bodyParser from 'body-parser';
import routes from './app/routes/routes';
import healthRoutes from './app/routes/health';
import HttpException from './app/models/http-exception.model';
import prisma from './prisma/prisma-client';
import { config } from './app/config';
import { log } from './app/observability/logger';
import { requestLogger } from './app/observability/request-logger';
import { startRuntimeMetrics } from './app/observability/runtime-metrics';

const app = express();

/**
 * App Configuration
 */

app.disable('x-powered-by');
// We sit behind CloudFront -> ALB: trust X-Forwarded-* from them.
app.set('trust proxy', true);

app.use(healthRoutes);
app.use(requestLogger);
app.use(
  config.corsOrigins.length > 0
    ? cors({ origin: config.corsOrigins })
    : cors(),
);
app.use(bodyParser.json());
app.use(bodyParser.urlencoded({ extended: true }));
app.use(routes);

// Serves images
app.use(express.static(__dirname + '/assets'));

app.get('/', (req: express.Request, res: express.Response) => {
  res.json({ status: 'API is running on /api' });
});

/* eslint-disable */
app.use(
  (
    err: Error | HttpException,
    req: express.Request,
    res: express.Response,
    next: express.NextFunction,
  ) => {
    // @ts-ignore
    if (err && err.name === 'UnauthorizedError') {
      return res.status(401).json({
        status: 'error',
        message: 'missing authorization credentials',
      });
      // @ts-ignore
    } else if (err && err.errorCode) {
      // @ts-ignore
      res.status(err.errorCode).json(err.message);
    } else if (err) {
      log.error('unhandled error', { error: err.message, stack: err.stack });
      res.status(500).json(err.message);
    }
  },
);

/**
 * Server activation
 */

const server = app.listen(config.port, config.host, () => {
  log.info('server up', { port: config.port, version: process.env.APP_VERSION || 'dev' });
});

// Node's default keep-alive (5s) is shorter than the ALB idle timeout (60s),
// which produces sporadic 502s. Keep ours longer than the load balancer's.
server.keepAliveTimeout = 65_000;
server.headersTimeout = 66_000;

startRuntimeMetrics(config.runtimeMetricsIntervalMs);

/**
 * Graceful shutdown: stop accepting connections, finish in-flight requests,
 * close the DB pool. ECS sends SIGTERM (via tini) when a task is stopped or replaced.
 */
const shutdown = (signal: string) => {
  log.info('shutting down', { signal });
  server.close(async () => {
    await prisma.$disconnect();
    process.exit(0);
  });
  setTimeout(() => process.exit(1), config.shutdownGraceMs).unref();
};
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
