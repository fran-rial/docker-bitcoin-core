#!/bin/bash
set -euo pipefail

versions="$(
  for dir in [0-9]*; do
    [[ -d "$dir" && "$dir" =~ ^[0-9]+$ ]] || continue
    [ "$dir" -ge 32 ] || continue
    [ ! -f "$dir/Dockerfile" ] || printf '%s\n' "$dir"
    [ ! -f "$dir/alpine/Dockerfile" ] || printf '%s\n' "$dir/alpine"
  done
)"
if [ -z "$versions" ]; then
  echo "No Bitcoin 32+ Dockerfiles found" >&2
  exit 1
fi

version_matrix="$(printf '%s\n' "$versions" | jq -Rsc '[split("\n")[] | select(length > 0) | {version: ., slug: gsub("/"; "-")}]')"
build_matrix="$(printf '%s\n' "$versions" | jq -Rsc '
  [split("\n")[] | select(length > 0) as $version |
   [{platform:"linux/amd64", arch:"amd64", runner:"ubuntu-latest"},
    {platform:"linux/arm64", arch:"arm64", runner:"ubuntu-24.04-arm"},
    {platform:"linux/arm/v7", arch:"armv7", runner:"ubuntu-24.04-arm"}][] |
   . + {version:$version, slug:($version | gsub("/"; "-"))}]
')"
{
  printf 'versions=%s\n' "$version_matrix"
  printf 'builds=%s\n' "$build_matrix"
} >> "$GITHUB_OUTPUT"
