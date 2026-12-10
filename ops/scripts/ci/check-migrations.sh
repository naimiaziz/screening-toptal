#!/usr/bin/env bash
# Guard rail for rolling deployments: during a deploy old and new application
# versions run side by side against the SAME schema, so migrations must be
# backward compatible (expand -> deploy -> contract in a later release).
#
#   ops/scripts/ci/check-migrations.sh <base-ref>        # e.g. origin/main
#
# Fails when a *new or changed* migration contains a destructive / breaking
# statement, unless the commit range carries the marker  [destructive-migration-ok]
# (a conscious, reviewed decision: e.g. the contract step of expand/contract).
set -Eeuo pipefail
base="${1:-origin/main}"
dir="apps/backend/src/prisma/migrations"

changed="$(git diff --name-only --diff-filter=AM "$base"...HEAD -- "$dir" | grep '\.sql$' || true)"
if [ -z "$changed" ]; then
  echo "no new migrations"
  exit 0
fi

pattern='DROP[[:space:]]+(TABLE|COLUMN|SCHEMA|INDEX)|RENAME[[:space:]]+(TO|COLUMN)|ALTER[[:space:]]+COLUMN.*(TYPE|SET[[:space:]]+NOT[[:space:]]+NULL)|TRUNCATE'
bad=0
while read -r f; do
  [ -n "$f" ] || continue
  if hits="$(grep -n -i -E "$pattern" "$f")"; then
    echo "::warning file=$f::potentially breaking statement(s):"
    echo "$hits"
    bad=1
  fi
done <<<"$changed"

if [ "$bad" = 1 ]; then
  if grep -q '\[destructive-migration-ok\]' <<<"$(git log --format=%B "$base"..HEAD)"; then
    echo "breaking statements found but acknowledged with [destructive-migration-ok]"
    exit 0
  fi
  echo "ERROR: breaking migration without [destructive-migration-ok] in a commit message of this change." >&2
  echo "Split it into expand (this release) and contract (next release), or acknowledge explicitly." >&2
  exit 1
fi
echo "migrations are additive"
