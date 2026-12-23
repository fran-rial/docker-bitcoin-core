#!/bin/bash
set -euo pipefail

root="$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)"
cd "$root"
tmp="$(mktemp -d)"
trap 'rm -rf -- "$tmp"' EXIT

mkdir -p "$tmp/fixtures/31/alpine" "$tmp/fixtures/32/alpine" "$tmp/fixtures/33/alpine"
touch "$tmp/fixtures/31/Dockerfile" "$tmp/fixtures/31/alpine/Dockerfile" \
  "$tmp/fixtures/32/Dockerfile" "$tmp/fixtures/32/alpine/Dockerfile" \
  "$tmp/fixtures/33/alpine/Dockerfile"
(
  cd "$tmp/fixtures"
  GITHUB_OUTPUT="$tmp/matrix" bash "$root/.github/scripts/native-matrix.sh"
)
sed -n 's/^versions=//p' "$tmp/matrix" | jq -e '
  map(.version) == ["32", "32/alpine", "33/alpine"]
' >/dev/null
sed -n 's/^builds=//p' "$tmp/matrix" | jq -e '
  length == 9 and all(.[];
    (.slug == (.version | gsub("/"; "-"))) and
    (if .arch == "amd64" then .platform == "linux/amd64" and .runner == "ubuntu-latest"
     elif .arch == "arm64" then .platform == "linux/arm64" and .runner == "ubuntu-24.04-arm"
     elif .arch == "armv7" then .platform == "linux/arm/v7" and .runner == "ubuntu-24.04-arm"
     else false end)) and
  ([group_by(.version)[] | length] == [3, 3, 3])
' >/dev/null

mkdir -p "$tmp/bin"
cat > "$tmp/bin/docker" <<'EOF'
#!/bin/bash
set -euo pipefail
printf '%s\n' CALL "$@" >> "$DOCKER_LOG"
if [ "$1 $2 $3" = "buildx imagetools inspect" ]; then
  if [ "${BAD_MANIFEST:-false}" = true ]; then
    echo '{"manifests":[{"platform":{"os":"linux","architecture":"amd64"}}]}'
  else
    echo '{"manifests":[{"platform":{"os":"linux","architecture":"amd64"}},{"platform":{"os":"linux","architecture":"arm64"}},{"platform":{"os":"linux","architecture":"arm","variant":"v7"}}]}'
  fi
fi
while [ "$#" -gt 0 ]; do
  if [ "$1" = "--metadata-file" ]; then
    printf '{"containerimage.digest":"sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}\n' > "$2"
    break
  fi
  shift
done
EOF
chmod +x "$tmp/bin/docker"
export PATH="$tmp/bin:$PATH" DOCKER_LOG="$tmp/docker-log"
export PLATFORM=linux/arm64 BUILD_CONTEXT=32/alpine USE_DEV_URANDOM=0
export BUILD_DATE=test-date GITHUB_SHA=1234567890
export RAW_TAGS="ghcr.io/owner/repo:32,ghcr.io/owner/repo:latest,owner/repo:32,quay.io/owner/repo:32"
export DIGEST_DIR="$tmp/build-digests"
: > "$DOCKER_LOG"
SCAN_TAG=scan-target:test bash .github/scripts/build-native.sh load
test "$(grep -c '^CALL$' "$DOCKER_LOG")" -eq 1
for arg in --pull --no-cache --load scan-target:test; do
  grep -Fx -- "$arg" "$DOCKER_LOG" >/dev/null
done
if grep -E 'push=true|push-by-digest|--metadata-file' "$DOCKER_LOG" >/dev/null || [ -e "$DIGEST_DIR" ]; then
  echo "Scan build unexpectedly published an image" >&2
  exit 1
fi

: > "$DOCKER_LOG"
PUSH_ENABLED=false bash .github/scripts/build-native.sh publish
if [ -s "$DOCKER_LOG" ] || [ -e "$DIGEST_DIR" ]; then
  echo "Pull request build unexpectedly published an image" >&2
  exit 1
fi
if bash .github/scripts/build-native.sh 2>/dev/null; then
  echo "Missing build phase was accepted" >&2
  exit 1
fi

: > "$DOCKER_LOG"
PUSH_ENABLED=true bash .github/scripts/build-native.sh publish
test "$(grep -c '^CALL$' "$DOCKER_LOG")" -eq 3
if grep -Ex -- '--pull|--no-cache' "$DOCKER_LOG" >/dev/null; then
  echo "Publish builds must reuse the scanned layers" >&2
  exit 1
fi
for repo in ghcr.io/owner/repo owner/repo quay.io/owner/repo; do
  grep -Fx "type=image,name=$repo,push-by-digest=true,name-canonical=true,push=true" "$DOCKER_LOG" >/dev/null
done
for registry in ghcr dockerhub quay; do
  grep -Ex 'sha256:[0-9a-f]{64}' "$DIGEST_DIR/$registry" >/dev/null
done
test "$(find "$DIGEST_DIR" -type f | wc -l | tr -d ' ')" -eq 3

export DIGEST_DIR="$tmp/merge-digests" VERSION_SLUG=32-alpine
for arch in amd64 arm64 armv7; do
  mkdir -p "$DIGEST_DIR/native-$VERSION_SLUG-$arch"
  cp "$tmp/build-digests/"* "$DIGEST_DIR/native-$VERSION_SLUG-$arch/"
done
: > "$DOCKER_LOG"
bash .github/scripts/merge-native.sh
test "$(grep -c '^create$' "$DOCKER_LOG")" -eq 3
test "$(grep -c '^inspect$' "$DOCKER_LOG")" -eq 4
for tag in ghcr.io/owner/repo:32 ghcr.io/owner/repo:latest owner/repo:32 quay.io/owner/repo:32; do
  grep -Fx "$tag" "$DOCKER_LOG" >/dev/null
done
test "$(grep -c '@sha256:' "$DOCKER_LOG")" -eq 9

rm "$DIGEST_DIR/native-$VERSION_SLUG-armv7/quay"
: > "$DOCKER_LOG"
if bash .github/scripts/merge-native.sh; then
  echo "Missing digest was accepted" >&2
  exit 1
fi
test ! -s "$DOCKER_LOG"
echo invalid > "$DIGEST_DIR/native-$VERSION_SLUG-armv7/quay"
if bash .github/scripts/merge-native.sh; then
  echo "Invalid digest was accepted" >&2
  exit 1
fi
test ! -s "$DOCKER_LOG"
cp "$tmp/build-digests/quay" "$DIGEST_DIR/native-$VERSION_SLUG-armv7/quay"
if BAD_MANIFEST=true bash .github/scripts/merge-native.sh; then
  echo "Incomplete published manifest was accepted" >&2
  exit 1
fi

echo "Native build and manifest checks passed"
