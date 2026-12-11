import { defineConfig } from '@playwright/test';
import { baseConfig } from '../../specs/e2e/playwright.base';

/**
 * Playwright configuration for the shared RealWorld e2e suite (specs/e2e).
 *
 * - Local:    `bun run test:e2e` starts `ng serve` on :4200 (needs the API on :3000).
 * - Pipeline: set E2E_BASE_URL=https://<staging-domain> to run the same suite
 *             against the deployed environment (no local web server).
 */
const remote = process.env.E2E_BASE_URL;

export default defineConfig({
  ...baseConfig,
  testDir: '../../specs/e2e',
  // Against a deployed environment the spec files run in parallel (each test registers its
  // own users/articles), one retry: ~4x faster than the serial local default.
  workers: remote ? 4 : baseConfig.workers,
  retries: remote ? 1 : baseConfig.retries,
  reporter: process.env.CI ? [['list'], ['html', { open: 'never' }], ['junit', { outputFile: 'e2e-results.xml' }]] : 'html',
  use: {
    ...baseConfig.use,
    baseURL: remote ?? 'http://localhost:4200',
  },
  webServer: remote
    ? undefined
    : {
        command: 'npm run start',
        url: 'http://localhost:4200',
        reuseExistingServer: !process.env.CI,
        timeout: 120_000,
      },
});
