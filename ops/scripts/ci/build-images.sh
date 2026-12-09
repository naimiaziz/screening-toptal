#!/usr/bin/env bash
# Build the two container images of one commit and (optionally) push them to ECR.
#
#   ops/scripts/ci/build-images.sh <git-sha> [--push]
#
#   api    conduit/api:<sha>    the API service
#   tools  conduit/tools:<sha>  migrations, backups, restore verification
#
# Built once; the same digests are promoted through staging to production. The ECR
# repositories have immutable tags, so an image that already exists for <sha> is
# kept as it is (re-running the pipeline for a commit never rebuilds it).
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

for target in api tools; do
  ref="$registry/conduit/$target:$sha"
  tags=(--tag "$ref")
  # short tag for humans (git's 7-char form); only for real commit shas, not ad-hoc tags
  [ "${#sha}" -ge 40 ] && tags+=(--tag "$registry/conduit/$target:${sha:0:7}")
  if [ "$push" = 1 ] && aws ecr describe-images --repository-name "conduit/$target" --image-ids "imageTag=$sha" >/dev/null 2>&1; then
    log "$ref already exists - keeping it (immutable tag)"
    short="${sha:0:7}"
    if [ "${#sha}" -ge 40 ] && ! aws ecr describe-images --repository-name "conduit/$target" \
      --image-ids "imageTag=$short" >/dev/null 2>&1; then
      # add the missing short tag to the existing image (same manifest, no rebuild)
      manifest="$(aws ecr batch-get-image --repository-name "conduit/$target" --image-ids "imageTag=$sha" \
        --query 'images[0].imageManifest' --output text)"
      aws ecr put-image --repository-name "conduit/$target" --image-tag "$short" \
        --image-manifest "$manifest" >/dev/null
      log "tagged it $short as well"
    fi
    continue
  fi
  log "building $ref ($platform)"
  args=(build --platform "$platform" --target "$target" --build-arg "APP_VERSION=$sha"
    --file "$REPO_ROOT/ops/docker/Dockerfile" "${tags[@]}" --provenance=false)
  if [ "$push" = 1 ]; then args+=(--push); else args+=(--load); fi
  docker buildx "${args[@]}" "$REPO_ROOT"
done

if [ "$push" = 1 ]; then
  for target in api tools; do
    log "$target: $(image_for_release "$target" "$sha")"
  done
fi
