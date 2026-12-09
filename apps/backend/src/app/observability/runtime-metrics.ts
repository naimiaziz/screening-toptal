import { monitorEventLoopDelay } from 'perf_hooks';
import { log } from './logger';

/**
 * Emits one `runtime` log line per interval with event-loop lag and memory.
 * These become CloudWatch metrics (metric filters) and answer the question
 * "is the Node process itself the bottleneck?" without an APM agent.
 */
export const startRuntimeMetrics = (intervalMs: number): NodeJS.Timeout => {
  const histogram = monitorEventLoopDelay({ resolution: 20 });
  histogram.enable();

  const timer = setInterval(() => {
    const mem = process.memoryUsage();
    log.info('runtime', {
      type: 'runtime',
      event_loop_lag_p99_ms: Math.round((histogram.percentile(99) / 1e6) * 100) / 100,
      event_loop_lag_max_ms: Math.round((histogram.max / 1e6) * 100) / 100,
      rss_mb: Math.round(mem.rss / 1048576),
      heap_used_mb: Math.round(mem.heapUsed / 1048576),
      uptime_s: Math.round(process.uptime()),
    });
    histogram.reset();
  }, intervalMs);
  timer.unref();
  return timer;
};
