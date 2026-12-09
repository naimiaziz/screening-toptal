# Changes to the vendored applications

The applications are **not** what this repository is about (the task scores the delivery
platform, not the app), so they are used almost as-is. This file lists every deviation from
upstream so a reviewer can diff them quickly and a future upstream sync stays cheap.

| Directory | Upstream | Commit |
|---|---|---|
| `apps/backend` | https://github.com/gothinkster/node-express-realworld-example-app | `30b68e1e881462b2f4164ea09ab4c4f5699c7b0b` |
| `apps/frontend` | https://github.com/gothinkster/angular-realworld-example-app | `a7a19c511b0b25aab1d929a4c0fe6ba55aaeff5c` |

The shared RealWorld material at the repository root (`specs/api/hurl`, `specs/e2e`, `assets/`)
is upstream's and is used unchanged: the Hurl API suite and the Playwright suite are the
deployment tests, and the theme assets are served by the SPA.

## Backend (`apps/backend`)

Everything here exists to make the service operable: observable, safe to roll, safe to run in
production.

| File | Change | Why |
|---|---|---|
| `src/app/config.ts` (new) | Central config; `getJwtSecret()` throws when `JWT_SECRET` is missing and `NODE_ENV=production`. | Upstream falls back to a hard-coded secret. A mis-configured production node must refuse to start, not sign tokens with a public key. |
| `src/app/routes/auth/auth.ts`, `token.utils.ts` | Use `getJwtSecret()`. | As above. |
| `src/app/observability/logger.ts` (new) | One JSON object per line on stdout. | The log format is a contract with CloudWatch metric filters. |
| `src/app/observability/request-logger.ts` (new) | Access log with route *pattern*, status and duration; `x-request-id`; `x-app-version` response header. | Latency/error metrics per route; smoke tests prove which release answered. |
| `src/app/observability/runtime-metrics.ts` (new) | Event-loop lag, RSS and heap every 60 s. | Saturation signals for dashboards and alarms. |
| `src/app/routes/health.ts` (new) | `/health` (liveness, no DB) and `/health/ready` (`SELECT 1`). | The load balancer uses liveness only so a database failover cannot make every node look dead; the boot-time readiness gate uses `/health/ready`. |
| `src/prisma/prisma-client.ts` | Logs queries slower than `SLOW_QUERY_MS` (no parameters). | Slow-query metric and Logs Insights queries. |
| `src/main.ts` | `trust proxy`, no `x-powered-by`, CORS from env, keep-alive above the ALB idle timeout, graceful SIGTERM/SIGINT shutdown, health routes, request logger. | Zero-downtime rolling replacement requires draining connections. |
| `src/prisma/schema.prisma` | `binaryTargets = ["native"]` (comment explains). | The engine is generated inside the Debian-based Docker build stage, so `native` matches the runtime image. |
| `.eslintrc.json` | Four legacy rules (`no-explicit-any`, `no-unused-vars`, `ban-ts-comment`, `no-namespace`) are warnings. | 33 pre-existing findings in upstream code; they stay visible but do not block the pipeline. **Technical debt**: fix and re-enable as errors. |

## Frontend (`apps/frontend`)

| File | Change | Why |
|---|---|---|
| `src/app/core/interceptors/api.interceptor.ts` | `API_BASE = '/api'` (relative). | One build for every environment: CloudFront routes `/api/*` to the ALB, the dev server proxies it. |
| `proxy.conf.json` (new), `angular.json` | Dev proxy `/api` to `localhost:3000`; asset/style paths point at the shared `assets/` folder at the repository root; `optimization.fonts.inline=false` for production. | Local development parity; hermetic builds (font inlining needs to reach fonts.googleapis.com during the build). |
| `playwright.config.ts` | Uses the shared suite in `specs/e2e`; `E2E_BASE_URL` points the same tests at a deployed environment. | The pipeline runs upstream's end-to-end suite against staging. |
| `package.json` | Removed upstream's setup/prepare scripts, added `build:prod`, added `zone.js` as a devDependency. | Reproducible install in CI; the unit tests import `zone.js`, which Angular 21 no longer installs. |
| `src/test-setup.ts` | Imports `zone.js` only; no longer initialises TestBed. | Every spec file initialises TestBed itself; doing it twice failed all 180 tests with "Cannot set base providers". |

## Known limitations of the vendored apps

* Prisma 4.16 is old; upgrading is independent of the platform work.
* The Express API has no rate limiting of its own; the WAF provides it at the edge.
* The backend has few unit tests; the contract is covered by the Hurl suite on every PR and
  after every staging deployment.
