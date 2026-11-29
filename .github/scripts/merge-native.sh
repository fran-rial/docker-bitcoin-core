#!/bin/bash
set -euo pipefail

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
  for arch in amd64 arm64 armv7; do
    path="$DIGEST_DIR/native-$VERSION_SLUG-$arch/$registry"
    [ -f "$path" ] || { echo "Missing $registry digest for $arch" >&2; exit 1; }
    digest="$(cat "$path")"
    [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "Invalid $registry digest for $arch" >&2; exit 1; }
  done
done

for repo in "${repos[@]}"; do
  case "$repo" in
    ghcr.io/*) registry=ghcr ;;
    quay.io/*) registry=quay ;;
    *) registry=dockerhub ;;
  esac
  sources=()
  for arch in amd64 arm64 armv7; do
    digest="$(cat "$DIGEST_DIR/native-$VERSION_SLUG-$arch/$registry")"
    sources+=("$repo@$digest")
  done
  tag_args=()
  for tag in "${tags[@]}"; do
    if [ "${tag%:*}" = "$repo" ]; then
      tag_args+=(--tag "$tag")
    fi
  done
  docker buildx imagetools create "${tag_args[@]}" "${sources[@]}"
  for tag in "${tags[@]}"; do
    if [ "${tag%:*}" = "$repo" ]; then
      docker buildx imagetools inspect --raw "$tag" | jq -e '
        [.manifests[] | select(.platform.os == "linux") |
         if .platform.architecture == "arm" then .platform.architecture + "/" + .platform.variant
         else .platform.architecture end] |
        (index("amd64") != null and index("arm64") != null and index("arm/v7") != null)
      ' >/dev/null
    fi
  done
done
