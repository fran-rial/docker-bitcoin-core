#!/bin/bash
set -euo pipefail

build_args=(--platform "$PLATFORM" --progress=plain
  --build-arg "BUILD_DATE=$BUILD_DATE"
  --build-arg "VCS_REF=${GITHUB_SHA:0:8}")
if [ "$BUILD_CONTEXT" = "32/alpine" ]; then
  build_args+=(--build-arg "USE_DEV_URANDOM=$USE_DEV_URANDOM")
fi

if [ "$PUSH_ENABLED" != "true" ]; then
  docker buildx build --pull --no-cache "${build_args[@]}" --output type=image,push=false "$BUILD_CONTEXT/"
  exit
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

fresh_args=(--pull --no-cache)
for repo in "${repos[@]}"; do
  case "$repo" in
    ghcr.io/*) registry=ghcr ;;
    quay.io/*) registry=quay ;;
    *) registry=dockerhub ;;
  esac
  docker buildx build "${fresh_args[@]+"${fresh_args[@]}"}" "${build_args[@]}" \
    --output "type=image,name=$repo,push-by-digest=true,name-canonical=true,push=true" \
    --metadata-file "$metadata" "$BUILD_CONTEXT/"
  digest="$(jq -er '."containerimage.digest" | select(test("^sha256:[0-9a-f]{64}$"))' "$metadata")"
  printf '%s\n' "$digest" > "$DIGEST_DIR/$registry"
  fresh_args=()
done
