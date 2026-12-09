#!/usr/bin/env bash
# Build the deployable artifacts for one commit (run in CI, runnable locally):
#
#   dist/conduit-api-<sha>.tar.gz  - compiled API + production node_modules + generated Prisma client
#   dist/prisma-<sha>.tar.gz       - schema + SQL migrations (consumed by conduit-migrate on the ops node)
#   dist/frontend-<sha>.tar.gz     - Angular production build (served from S3 behind CloudFront)
#   dist/SHA256SUMS
#
#   ops/scripts/ci/package-release.sh <git-sha> [output-dir]
#
# Built once; the very same bytes are promoted through staging to production.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need node npm tar sha256sum

sha="${1:?usage: package-release.sh <git-sha> [output-dir]}"
out="$(mkdir -p "${2:-$REPO_ROOT/dist}" && cd "${2:-$REPO_ROOT/dist}" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# ---------------------------------------------------------------- backend
log "building backend ($sha)"
cd "$REPO_ROOT/apps/backend"
npm ci --no-audit --no-fund
NX_DAEMON=false npx nx build api --skip-nx-cache

rel="$work/release"
mkdir -p "$rel/api"
cp -a dist/api/. "$rel/api/"
cp -a src/prisma "$rel/api/prisma"
rm -f "$rel/api/prisma/seed.ts" # dev-only seeding script (needs devDependencies)
echo "$sha" >"$rel/VERSION"

log "installing production dependencies and generating the Prisma client for both binary targets"
(
  cd "$rel/api"
  npm ci --omit=dev --no-audit --no-fund
  node "$REPO_ROOT/apps/backend/node_modules/prisma/build/index.js" generate --schema prisma/schema.prisma
)
[ -f "$rel/api/node_modules/.prisma/client/libquery_engine-rhel-openssl-3.0.x.so.node" ] ||
  die "Prisma engine for Amazon Linux 2023 (rhel-openssl-3.0.x) was not generated"

tar -czf "$out/conduit-api-$sha.tar.gz" -C "$rel" .
tar -czf "$out/prisma-$sha.tar.gz" -C "$rel/api" prisma

# ---------------------------------------------------------------- frontend
log "building frontend ($sha)"
cd "$REPO_ROOT/apps/frontend"
if command -v bun >/dev/null 2>&1; then
  bun install --frozen-lockfile
else
  npm install --no-audit --no-fund
fi
npx ng build --configuration production
tar -czf "$out/frontend-$sha.tar.gz" -C dist/angular-conduit/browser .

# ---------------------------------------------------------------- checksums
(
  cd "$out"
  sha256sum "conduit-api-$sha.tar.gz" "prisma-$sha.tar.gz" "frontend-$sha.tar.gz" >SHA256SUMS
  cat SHA256SUMS
)
log "artifacts written to $out"
