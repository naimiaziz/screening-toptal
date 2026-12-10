#!/usr/bin/env bash
# Build the frontend artifact of one commit (run in CI, runnable locally):
#
#   dist/frontend-<sha>.tar.gz  - Angular production build (served from S3 behind CloudFront)
#   dist/SHA256SUMS
#
#   ops/scripts/ci/package-release.sh <git-sha> [output-dir]
#
# The API and the tools jobs ship as container images instead (ops/scripts/ci/build-images.sh).
# Built once; the very same bytes are promoted through staging to production.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need node npm tar

sha="${1:?usage: package-release.sh <git-sha> [output-dir]}"
out="$(mkdir -p "${2:-$REPO_ROOT/dist}" && cd "${2:-$REPO_ROOT/dist}" && pwd)"

log "building frontend ($sha)"
cd "$REPO_ROOT/apps/frontend"
# The frontend is locked with bun.lock (no package-lock.json): always install with bun,
# from npm when it is not on PATH, so the dependency tree is exactly the locked one.
if command -v bun >/dev/null 2>&1; then
  bun install --frozen-lockfile
else
  npx --yes bun@1 install --frozen-lockfile
fi
npx ng build --configuration production
tar -czf "$out/frontend-$sha.tar.gz" -C dist/angular-conduit/browser .

(
  cd "$out"
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "frontend-$sha.tar.gz"; else shasum -a 256 "frontend-$sha.tar.gz"; fi >SHA256SUMS
  cat SHA256SUMS
)
log "artifacts written to $out"
