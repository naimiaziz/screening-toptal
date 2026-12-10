#!/usr/bin/env bash
# Reuse the artifacts CI already built for the same code instead of rebuilding them.
#
#   ops/scripts/ci/promote-release.sh <git-sha>
#
# CI publishes every tested branch push: images conduit/{api,tools}:<sha> (+ tree-<tree>)
# and s3://conduit-artifacts-<acct>/releases/<sha>/. The merge (or squash) commit on main
# is a new sha with the same git tree, so its release is found by tree hash and given the
# new sha: images get one more tag (same digest), the S3 release folder is copied.
#
# Exit codes: 0 release for <sha> ready, 3 nothing built for this code (build it), 1 error.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need aws git

sha="${1:?usage: promote-release.sh <git-sha>}"
releases="s3://$(artifacts_bucket)/releases"
has_frontend() { aws s3 ls "$releases/$1/frontend.tar.gz" >/dev/null 2>&1; }

if ecr_has_tag conduit/api "$sha" && ecr_has_tag conduit/tools "$sha" && has_frontend "$sha"; then
  log "release ${sha:0:7} already published"
  exit 0
fi

tree="$(tree_of "$sha")" || die "cannot resolve the git tree of $sha (checkout missing?)"
# commit shas tagged on the image built from this tree (40 or 64 hex chars)
# shellcheck disable=SC2016  # the backticks are a JMESPath literal, not shell
candidates="$(aws ecr describe-images --repository-name conduit/api --image-ids "imageTag=tree-$tree" \
  --query 'imageDetails[0].imageTags[?length(@) >= `40` && !starts_with(@, `tree-`)]' \
  --output text 2>/dev/null || true)"

src=""
for c in $candidates; do
  [ "$c" = "$sha" ] && continue
  if ecr_has_tag conduit/tools "$c" && has_frontend "$c"; then src="$c"; break; fi
done
if [ -z "$src" ]; then
  log "no build of tree ${tree:0:12} found (branch not up to date with main, or pushed straight to main)"
  exit 3
fi

log "reusing the release of ${src:0:7} (same code, tree ${tree:0:12}) for ${sha:0:7}"
for target in api tools; do
  ecr_add_tag "conduit/$target" "$src" "$sha"
  ecr_add_tag "conduit/$target" "$src" "${sha:0:7}"
  log "$target: $(image_for_release "$target" "$sha")"
done
aws s3 cp --only-show-errors --recursive "$releases/$src/" "$releases/$sha/"
log "release ${sha:0:7} ready (built from ${src:0:7}, nothing rebuilt)"
