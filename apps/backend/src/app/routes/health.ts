import { Request, Response, Router } from 'express';
import prisma from '../../prisma/prisma-client';
import { log } from '../observability/logger';

const router = Router();

/**
 * Liveness: the process is up and the event loop is responsive.
 * Used by the ALB target group and the ECS container health check (must NOT depend
 * on the DB, otherwise a DB failover would make ECS replace every healthy task).
 */
router.get('/health', (_req: Request, res: Response) => {
  res.status(200).json({ status: 'ok' });
});

/**
 * Readiness: can this node actually serve requests (DB reachable)?
 * Used by the instance bootstrap gate, deployment smoke tests and synthetic checks.
 */
router.get('/health/ready', async (_req: Request, res: Response) => {
  try {
    await prisma.$queryRaw`SELECT 1`;
    res.status(200).json({ status: 'ready', version: process.env.APP_VERSION || 'dev' });
  } catch (error) {
    log.error('readiness check failed', { error: (error as Error).message });
    res.status(503).json({ status: 'unavailable' });
  }
});

export default router;
