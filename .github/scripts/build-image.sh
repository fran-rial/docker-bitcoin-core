#!/bin/bash
# Multi-platform build for the "build" job.
#   load:    fresh single-platform build loaded into Docker for the vulnerability scan
#   publish: build (and push, if enabled) all platforms, reusing the scanned layers
set -euo pipefail

build_args=(--progress=plain
  --build-arg "BUILD_DATE=$BUILD_DATE"
  --build-arg "VCS_REF=${GITHUB_SHA:0:8}")
if [ "$BUILD_CONTEXT" = "32/alpine" ]; then
  build_args+=(--build-arg "USE_DEV_URANDOM=$USE_DEV_URANDOM")
  if [ -n "${BUILD_JOBS:-}" ]; then
    build_args+=(--build-arg "BUILD_JOBS=$BUILD_JOBS")
  fi
fi

case "${1:-}" in
  load)
    docker buildx build --pull --no-cache --platform "${SCAN_PLATFORM:-linux/amd64}" \
      "${build_args[@]}" --load --tag "$SCAN_TAG" "$BUILD_CONTEXT/"
    ;;
  publish)
    IFS=',' read -r -a tags <<< "$RAW_TAGS"
    tag_args=()
    for t in "${tags[@]}"; do
      [ -z "$t" ] || tag_args+=(--tag "$t")
    done
    echo "Docker platform: $PLATFORMS"
    echo "Push: $PUSH_ENABLED"
    echo "Tags: $RAW_TAGS"
    docker buildx build --pull --platform "$PLATFORMS" \
      --output "type=image,push=$PUSH_ENABLED" \
      "${build_args[@]}" "${tag_args[@]+"${tag_args[@]}"}" "$BUILD_CONTEXT/"
    ;;
  *)
    echo "usage: $0 load|publish" >&2
    exit 2
    ;;
esac
