#!/usr/bin/env bash
# Publish the Angular build to the SPA bucket and invalidate CloudFront.
#
#   ops/scripts/ci/deploy-frontend.sh <env> <dist-dir>
#
# Ordering matters for zero-downtime:
#   1. fingerprinted assets first (long immutable cache) - the old index.html keeps working
#   2. index.html last (no-cache) - the switch-over moment
#   3. prune assets older than 14 days that are no longer referenced (lazy chunks of
#      sessions still open on the previous release must keep working for a while)
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws jq

env="${1:?usage: deploy-frontend.sh <env> <dist-dir>}"
dist="${2:?usage: deploy-frontend.sh <env> <dist-dir>}"
require_env "$env"
[ -f "$dist/index.html" ] || die "$dist/index.html not found"

bucket="conduit-$env-spa-$(account_id)"
dist_id="$(aws cloudfront list-distributions \
  --query "DistributionList.Items[?Comment=='conduit-$env SPA + API'].Id | [0]" --output text)"
[ -n "$dist_id" ] && [ "$dist_id" != "None" ] || die "CloudFront distribution for conduit-$env not found"

log "uploading fingerprinted assets to s3://$bucket"
aws s3 sync "$dist" "s3://$bucket/" --only-show-errors --exclude "index.html" \
  --cache-control "public,max-age=31536000,immutable"

log "switching index.html"
aws s3 cp "$dist/index.html" "s3://$bucket/index.html" --only-show-errors \
  --cache-control "no-cache, no-store, must-revalidate" --content-type "text/html; charset=utf-8"

log "invalidating CloudFront ($dist_id)"
aws cloudfront create-invalidation --distribution-id "$dist_id" --paths "/index.html" "/" >/dev/null

# prune stale assets: not in this build AND older than 14 days
cutoff="$(date -u -d '14 days ago' +%Y-%m-%dT%H:%M:%S)"
(cd "$dist" && find . -type f | sed 's|^\./||' | sort) >/tmp/current-files.$$
aws s3api list-objects-v2 --bucket "$bucket" \
  --query "Contents[?LastModified<'$cutoff'].Key" --output json | jq -r '.[]? // empty' | sort >/tmp/old-files.$$ || true
stale="$(comm -13 /tmp/current-files.$$ /tmp/old-files.$$ || true)"
if [ -n "$stale" ]; then
  log "pruning $(wc -l <<<"$stale") stale objects"
  while read -r key; do
    aws s3api delete-object --bucket "$bucket" --key "$key" >/dev/null
  done <<<"$stale"
fi
rm -f /tmp/current-files.$$ /tmp/old-files.$$
log "frontend deployed to conduit-$env"
