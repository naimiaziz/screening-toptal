#!/usr/bin/env bash
# Publish the frontend artifact built by package-release.sh to the shared artifact bucket.
#
#   ops/scripts/ci/upload-release.sh <git-sha> [dist-dir]
#
# Layout (consumed by ops/scripts/deploy/frontend-release.sh):
#   s3://conduit-artifacts-<acct>/releases/<sha>/frontend.tar.gz (+ .sha256)
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws

sha="${1:?usage: upload-release.sh <git-sha> [dist-dir]}"
dist="${2:-$REPO_ROOT/dist}"
prefix="s3://$(artifacts_bucket)/releases/$sha"

file="$dist/frontend-$sha.tar.gz"
[ -f "$file" ] || die "missing $file (run package-release.sh first)"
(cd "$dist" && sha256_of "frontend-$sha.tar.gz" | awk '{print $1"  frontend.tar.gz"}') >"$file.sha256"
aws s3 cp --only-show-errors "$file" "$prefix/frontend.tar.gz"
aws s3 cp --only-show-errors "$file.sha256" "$prefix/frontend.tar.gz.sha256"
log "release $sha frontend published to $prefix/"
