#!/bin/bash
set -euo pipefail

build_args=(--platform "$PLATFORM" --progress=plain
  --build-arg "BUILD_DATE=$BUILD_DATE"
  --build-arg "VCS_REF=${GITHUB_SHA:0:8}")
if [ "$BUILD_CONTEXT" = "32/alpine" ]; then
  build_args+=(--build-arg "USE_DEV_URANDOM=$USE_DEV_URANDOM")
fi

case "${1:-}" in
  load)
    # Fresh build loaded into Docker for the vulnerability scan; publish reuses its layers.
    docker buildx build --pull --no-cache "${build_args[@]}" --load --tag "$SCAN_TAG" "$BUILD_CONTEXT/"
    exit
    ;;
  publish) ;;
  *) echo "usage: $0 load|publish" >&2; exit 2 ;;
esac

if [ "$PUSH_ENABLED" != "true" ]; then
  exit 0
fi

mkdir -p "$DIGEST_DIR"
metadata="$(mktemp)"
trap 'rm -f "$metadata"' EXIT
IFS=',' read -r -a tags <<< "$RAW_TAGS"
[ -n "$RAW_TAGS" ] || { echo "No registries selected" >&2; exit 1; }
repos=()
for tag in "${tags[@]}"; do
  [[ "$tag" == *:* && -n "${tag%:*}" && -n "${tag##*:}" ]] || { echo "Invalid image tag: $tag" >&2; exit 1; }
  repo="${tag%:*}"
  seen=false
  for existing in "${repos[@]+"${repos[@]}"}"; do
    [ "$existing" != "$repo" ] || seen=true
  done
  if [ "$seen" = false ]; then
    repos+=("$repo")
  fi
done

for repo in "${repos[@]}"; do
  case "$repo" in
    ghcr.io/*) registry=ghcr ;;
    quay.io/*) registry=quay ;;
    *) registry=dockerhub ;;
  esac
  docker buildx build "${build_args[@]}" \
    --output "type=image,name=$repo,push-by-digest=true,name-canonical=true,push=true" \
    --metadata-file "$metadata" "$BUILD_CONTEXT/"
  digest="$(jq -er '."containerimage.digest" | select(test("^sha256:[0-9a-f]{64}$"))' "$metadata")"
  printf '%s\n' "$digest" > "$DIGEST_DIR/$registry"
done
