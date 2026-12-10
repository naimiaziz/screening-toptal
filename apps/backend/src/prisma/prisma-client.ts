import { PrismaClient } from '@prisma/client';
import { config } from '../app/config';
import { log } from '../app/observability/logger';

declare global {
  namespace NodeJS {
    interface Global {}
  }
}

// add prisma to the NodeJS global type
interface CustomNodeJsGlobal extends NodeJS.Global {
  prisma: PrismaClient;
}

// Prevent multiple instances of Prisma Client in development
declare const global: CustomNodeJsGlobal;

/**
 * Delivery-pipeline patch: surface slow queries as structured log lines
 * (type=slow_query, no bind parameters => no PII) so they can be graphed and
 * alarmed on in CloudWatch next to RDS Performance Insights.
 */
const createClient = (): PrismaClient => {
  const client = new PrismaClient({
    log: [
      { emit: 'event', level: 'query' },
      { emit: 'stdout', level: 'error' },
    ],
  });
  client.$on('query', (event) => {
    if (event.duration >= config.slowQueryMs) {
      log.warn('slow query', {
        type: 'slow_query',
        duration_ms: event.duration,
        query: event.query.slice(0, 400),
      });
    }
  });
  return client as unknown as PrismaClient;
};

const prisma = global.prisma || createClient();

if (process.env.NODE_ENV === 'development') {
  global.prisma = prisma;
}

export default prisma;
