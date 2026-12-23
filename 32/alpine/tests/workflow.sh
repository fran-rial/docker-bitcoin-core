#!/bin/bash
set -euo pipefail

root="$(CDPATH= cd -- "$(dirname "$0")/../../.." && pwd)"
cd "$root"
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/prepare" "$tmp/build" "$tmp/docker" "$tmp/args" "$tmp/output" "$tmp/cmake-build" "$tmp/cmake" "$tmp/nproc" "$tmp/rm" "$tmp/cmake-args" "$tmp/stderr"; rmdir "$tmp"' EXIT

awk '
  /id: prepare/ { prepare=1 }
  prepare && /^        run: \|/ { script=1; next }
  script && /^      - / { exit }
  script { sub(/^          /, ""); print }
' .github/workflows/build.yaml > "$tmp/prepare"
test -s "$tmp/prepare"

check() {
  local matrix="$1" ref="$2" event="$3" expected="$4"
  : > "$tmp/output"
  MATRIX_VERSION="$matrix" GITHUB_REF="$ref" GITHUB_EVENT_NAME="$event" \
    GITHUB_REPOSITORY="owner/repo" GITHUB_OUTPUT="$tmp/output" \
    bash "$tmp/prepare"
  grep -Fx "$expected" "$tmp/output" >/dev/null
}

for tag in 32.1 32.1-alpine 32.1-alpine-synology; do
  check 32/alpine-synology "refs/tags/$tag" push "tag_suffixes=32.1-alpine-synology"
  grep -Fx 'use_dev_urandom=1' "$tmp/output" >/dev/null
  grep -Fx 'build_jobs=2' "$tmp/output" >/dev/null
  grep -Fx 'platforms=linux/amd64' "$tmp/output" >/dev/null
  grep -Fx 'build_context=32/alpine' "$tmp/output" >/dev/null
  grep -Fx 'push=true' "$tmp/output" >/dev/null
done
check 32/alpine-synology refs/tags/32.2 push 'build=false'
check 32/alpine-synology refs/heads/main push 'tag_suffixes=32-alpine-synology'
grep -Fx 'push=true' "$tmp/output" >/dev/null
SYNOLOGY_ENABLE_ARM=true check 32/alpine-synology refs/heads/main push 'platforms=linux/amd64,linux/arm/v7,linux/arm64'
if SYNOLOGY_ENABLE_ARM=invalid check 32/alpine-synology refs/heads/main push 'build=true'; then
  echo "Invalid Synology platform setting was accepted" >&2
  exit 1
fi
check 32/alpine-synology refs/pull/1/merge pull_request 'push=false'
check 32/alpine refs/tags/32.1-alpine-synology push 'build=false'
check 32 refs/tags/32.1-alpine-synology push 'build=false'
check 32/alpine refs/tags/32.1 push 'tag_suffixes=32.1-alpine'
grep -Fx 'use_dev_urandom=0' "$tmp/output" >/dev/null
grep -Fx 'build_jobs=' "$tmp/output" >/dev/null
grep -Fx 'platforms=linux/amd64,linux/arm/v7,linux/arm64' "$tmp/output" >/dev/null
check 32 refs/tags/32.1 push 'tag_suffixes=32.1'
check 32/alpine refs/tags/32.1-alpine push 'tag_suffixes=32.1-alpine'
check 32 refs/tags/32.1-alpine push 'build=false'
check 32/alpine refs/tags/33.0 push 'build=false'
check 32/alpine refs/heads/main push 'tag_suffixes=32-alpine alpine'
check 32 refs/heads/master push 'tag_suffixes=32 latest'
check 32/alpine refs/pull/1/merge pull_request 'push=false'

for event in schedule workflow_dispatch; do
  check 32 refs/heads/master "$event" 'tag_suffixes=32 latest 32.1'
  check 32/alpine refs/heads/main "$event" 'tag_suffixes=32-alpine alpine 32.1-alpine'
  check 32/alpine-synology refs/heads/main "$event" 'tag_suffixes=32-alpine-synology 32.1-alpine-synology'
done
check 32/alpine refs/heads/feature workflow_dispatch 'tag_suffixes=32-alpine alpine'
grep -Fx 'push=false' "$tmp/output" >/dev/null

cat > "$tmp/docker" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" > "$TEST_DOCKER_ARGS"
EOF
chmod +x "$tmp/docker"
for mode in 0 1; do
  jobs=""
  if [ "$mode" = 1 ]; then jobs=2; fi
  for phase in load publish; do
    PATH="$tmp:$PATH" TEST_DOCKER_ARGS="$tmp/args" \
      RAW_TAGS="example:tag" BUILD_CONTEXT="32/alpine" USE_DEV_URANDOM="$mode" \
      BUILD_JOBS="$jobs" BUILD_DATE=test-date PLATFORMS=linux/amd64 PUSH_ENABLED=false \
      SCAN_TAG=scan-target:test GITHUB_SHA=12345678 bash .github/scripts/build-image.sh "$phase" > /dev/null
    grep -Fx "USE_DEV_URANDOM=$mode" "$tmp/args" >/dev/null
    grep -Fx -- '--pull' "$tmp/args" >/dev/null
    if [ "$phase" = load ]; then
      grep -Fx -- '--no-cache' "$tmp/args" >/dev/null
      grep -Fx -- '--load' "$tmp/args" >/dev/null
      grep -Fx 'scan-target:test' "$tmp/args" >/dev/null
    else
      grep -Fx 'type=image,push=false' "$tmp/args" >/dev/null
      grep -Fx 'example:tag' "$tmp/args" >/dev/null
      if grep -Fx -- '--no-cache' "$tmp/args" >/dev/null; then
        echo "Publish build must reuse the scanned layers" >&2
        exit 1
      fi
    fi
    if [ "$mode" = 1 ]; then
      grep -Fx 'BUILD_JOBS=2' "$tmp/args" >/dev/null
    elif grep -q '^BUILD_JOBS=' "$tmp/args"; then
      echo "Standard build unexpectedly overrides BUILD_JOBS" >&2
      exit 1
    fi
    grep -Fx "32/alpine/" "$tmp/args" >/dev/null
  done
done

awk '
  /^RUN set -eu; \\/ {
    count++
    if (count == 2) { sub(/^RUN /, ""); print; next }
  }
  count == 2 {
    print
    if (/^  && rm -rf /) exit
  }
' 32/alpine/Dockerfile > "$tmp/cmake-build"
test -s "$tmp/cmake-build"
cat > "$tmp/nproc" <<'EOF'
#!/bin/sh
[ "${MOCK_NPROC_FAIL:-0}" = 0 ] || exit 1
printf '%s\n' "$MOCK_NPROC"
EOF
cat > "$tmp/cmake" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$CMAKE_ARGS"
EOF
cat > "$tmp/rm" <<'EOF'
#!/bin/sh
exit 0
EOF
chmod +x "$tmp/nproc" "$tmp/cmake" "$tmp/rm"
default_jobs="$(sed -n 's/^ARG BUILD_JOBS=//p' 32/alpine/Dockerfile | head -n 1)"
run_build() {
  : > "$tmp/cmake-args"
  PATH="$tmp:$PATH" CMAKE_ARGS="$tmp/cmake-args" \
    BUILD_JOBS="$1" MOCK_NPROC="$2" MOCK_NPROC_FAIL="$3" \
    USE_DEV_URANDOM=0 BITCOIN_PREFIX=/test BITCOIN_VERSION=test \
    sh "$tmp/cmake-build" 2> "$tmp/stderr"
}
run_build "$default_jobs" 8 0
grep -Fx -- '--build build --parallel 8' "$tmp/cmake-args" >/dev/null
for bad_count in failed invalid zero; do
  case "$bad_count" in
    failed) run_build "$default_jobs" '' 1 ;;
    invalid) run_build "$default_jobs" invalid 0 ;;
    zero) run_build "$default_jobs" 0 0 ;;
  esac
  grep -Fx -- '--build build --parallel 4' "$tmp/cmake-args" >/dev/null
  grep -F 'using 4 build jobs' "$tmp/stderr" >/dev/null
done
run_build 2 8 0
grep -Fx -- '--build build --parallel 2' "$tmp/cmake-args" >/dev/null
for invalid in 0 -1 invalid; do
  if run_build "$invalid" 8 0; then
    echo "Invalid BUILD_JOBS=$invalid was accepted" >&2
    exit 1
  fi
  grep -F 'BUILD_JOBS must be auto or a positive integer' "$tmp/stderr" >/dev/null
  test ! -s "$tmp/cmake-args"
done

echo "Workflow metadata checks passed"
