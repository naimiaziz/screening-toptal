#!/usr/bin/env bash
# Publish the artifacts built by package-release.sh to the shared artifact bucket.
#
#   ops/scripts/ci/upload-release.sh <git-sha> [dist-dir]
#
# Layout (consumed by deploy.sh and by conduit-migrate on the ops node):
#   s3://conduit-artifacts-<acct>/releases/<sha>/{api.tar.gz,prisma.tar.gz,frontend.tar.gz}(+ .sha256)
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws sha256sum

sha="${1:?usage: upload-release.sh <git-sha> [dist-dir]}"
dist="${2:-$REPO_ROOT/dist}"
bucket="$(artifacts_bucket)"
prefix="s3://$bucket/releases/$sha"

upload() { # local-name remote-name
  local file="$dist/$1"
  [ -f "$file" ] || die "missing $file (run package-release.sh first)"
  (cd "$dist" && sha256sum "$1" | awk -v n="$2" '{print $1"  "n}') >"$file.sha256"
  aws s3 cp --only-show-errors "$file" "$prefix/$2"
  aws s3 cp --only-show-errors "$file.sha256" "$prefix/$2.sha256"
}

upload "conduit-api-$sha.tar.gz" api.tar.gz
upload "prisma-$sha.tar.gz" prisma.tar.gz
upload "frontend-$sha.tar.gz" frontend.tar.gz
log "release $sha published to $prefix/"
