#!/usr/bin/env bash
# Build the two container images of one commit and (optionally) push them to ECR.
#
#   ops/scripts/ci/build-images.sh <git-sha> [--push]
#
#   api    conduit/api:<sha>    the API service
#   tools  conduit/tools:<sha>  migrations, backups, restore verification
#
# Built once (CI, on the branch push); the same digests are promoted through staging to
# production. Tags: <sha>, <short-sha>, tree-<git tree hash>, later vX.Y.Z. The tree tag lets main.yml
# workflow reuse the build for the merge commit on main (promote-release.sh). The ECR
# repositories have immutable tags, so an image that already exists for <sha> is kept.
#
# IMAGE_PLATFORM (default linux/arm64, Graviton) must match cpu_architecture in
# infra/terraform/cluster/config/*.yaml (ARM64 -> linux/arm64, X86_64 -> linux/amd64).
# Build on a machine of the same architecture (Apple Silicon, ubuntu-24.04-arm runners);
# a foreign architecture works under emulation but is much slower.
set -Eeuo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=ops/scripts/common.sh
. "$HERE/../common.sh"
need docker

sha="${1:?usage: build-images.sh <git-sha> [--push]}"
push=0
[ "${2:-}" = "--push" ] && push=1
platform="${IMAGE_PLATFORM:-linux/arm64}"

if [ "$push" = 1 ]; then
  need aws
  registry="$(ecr_registry)"
  log "logging in to $registry"
  aws ecr get-login-password | docker login --username AWS --password-stdin "$registry" >/dev/null
else
  registry="local"
fi

tree="$(tree_of "$sha" || true)"
for target in api tools; do
  repo="conduit/$target"
  ref="$registry/$repo:$sha"
  if [ "$push" = 1 ] && ecr_has_tag "$repo" "$sha"; then
    log "$ref already exists - keeping it (immutable tag)"
  else
    log "building $ref ($platform)"
    args=(build --platform "$platform" --target "$target" --build-arg "APP_VERSION=$sha"
      --file "$REPO_ROOT/ops/docker/Dockerfile" --tag "$ref" --provenance=false)
    if [ "$push" = 1 ]; then args+=(--push); else args+=(--load); fi
    # BUILD_CACHE=gha (CI): reuse unchanged layers (npm ci, base image) across runs
    if [ "${BUILD_CACHE:-}" = gha ]; then
      args+=(--cache-from "type=gha,scope=$target-$platform" --cache-to "type=gha,mode=max,scope=$target-$platform")
    fi
    docker buildx "${args[@]}" "$REPO_ROOT"
  fi
  [ "$push" = 1 ] || continue
  # extra tags on the same image: short sha for humans, tree hash so main reuses the build
  if [ "${#sha}" -ge 40 ]; then
    ecr_add_tag "$repo" "$sha" "${sha:0:7}"
    [ -n "$tree" ] && ecr_add_tag "$repo" "$sha" "tree-$tree"
  fi
done

if [ "$push" = 1 ]; then
  for target in api tools; do
    log "$target: $(image_for_release "$target" "$sha")"
  done
fi
