/**
 * Minimal structured logger: one JSON object per line on stdout.
 *
 * The line format is a contract with the platform:
 *  - systemd -> /var/log/conduit/app.log -> CloudWatch agent -> CloudWatch Logs
 *  - CloudWatch metric filters (infra/terraform/modules/monitoring) key on
 *    `type` (access | runtime | slow_query) and numeric fields below.
 * Never log secrets, tokens or request bodies.
 */
type Level = 'debug' | 'info' | 'warn' | 'error';

const write = (level: Level, msg: string, fields: Record<string, unknown> = {}): void => {
  process.stdout.write(
    JSON.stringify({ ts: new Date().toISOString(), level, msg, ...fields }) + '\n',
  );
};

export const log = {
  debug: (msg: string, fields?: Record<string, unknown>) => write('debug', msg, fields),
  info: (msg: string, fields?: Record<string, unknown>) => write('info', msg, fields),
  warn: (msg: string, fields?: Record<string, unknown>) => write('warn', msg, fields),
  error: (msg: string, fields?: Record<string, unknown>) => write('error', msg, fields),
};
