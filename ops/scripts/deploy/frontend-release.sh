#!/usr/bin/env bash
# Publish the frontend build of a given release to an environment.
# The bytes come from the release bucket (built once by package-release.sh), so staging
# and production serve exactly what was tested - and a rollback is "publish the old sha".
#
#   ops/scripts/deploy/frontend-release.sh <env> <git-sha>
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws tar

env="${1:?usage: frontend-release.sh <env> <git-sha>}"
sha="${2:?usage: frontend-release.sh <env> <git-sha>}"
require_env "$env"
sha="$(full_sha "$sha")" # accepts the short sha too

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
src="s3://$(artifacts_bucket)/releases/$sha"

aws s3 cp --only-show-errors "$src/frontend.tar.gz" "$work/frontend.tar.gz"
aws s3 cp --only-show-errors "$src/frontend.tar.gz.sha256" "$work/frontend.tar.gz.sha256"
expected="$(awk '{print $1}' "$work/frontend.tar.gz.sha256")"
actual="$(sha256_of "$work/frontend.tar.gz" | awk '{print $1}')"
[ -n "$expected" ] && [ "$expected" = "$actual" ] || die "checksum mismatch for $src/frontend.tar.gz"

mkdir "$work/site"
tar -xzf "$work/frontend.tar.gz" -C "$work/site"
"$HERE/../ci/deploy-frontend.sh" "$env" "$work/site"
