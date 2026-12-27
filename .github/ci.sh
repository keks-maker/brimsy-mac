#!/bin/bash
# Build and test steps shared by the CI workflows. No certificate, no secrets.
# Usage: .github/ci.sh prepare|project|bridge-test|app-test|release
# With UPSTREAM_TAG set, "prepare" first replaces upstream/ with that release.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
logs="$root/build/logs"
tools="$root/build/tools"
xcodegen="${XCODEGEN:-$tools/xcodegen/bin/xcodegen}"
mkdir -p "$logs" "$root/build/test-home"
# rustup puts cargo here; GitHub's macOS images have it elsewhere in the PATH.
cargo="$HOME/.cargo/bin/cargo"
[ -x "$cargo" ] || cargo="$(command -v cargo)" || { echo "cargo not found" >&2; exit 1; }

if [ -n "${GITHUB_ACTIONS:-}" ] && [ -d /Applications/Xcode_27.3.app ]; then
  export DEVELOPER_DIR=/Applications/Xcode_27.3.app
fi
# Tests must never touch a real home folder.
export BRIMSY_HOME="$root/build/test-home/brimsy" CLAUDE_CONFIG_DIR="$root/build/test-home/claude"
export TEST_RUNNER_BRIMSY_HOME="$BRIMSY_HOME" TEST_RUNNER_CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR"

xcode() {
  nice -n 15 xcodebuild -project "$root/app/Brimsy.xcodeproj" -scheme Brimsy \
    -derivedDataPath "$root/build/DerivedData" -jobs 4 \
    CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= "$@"
}

prepare() {
  if [ -n "${UPSTREAM_TAG:-}" ]; then
    [[ "$UPSTREAM_TAG" =~ ^v[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$ ]] || { echo "Invalid tag" >&2; exit 1; }
    rm -rf "$root/upstream"
    git clone --quiet --depth 1 --branch "$UPSTREAM_TAG" https://github.com/LucasDelcloo/brimsy "$root/upstream"
  fi
  if [ ! -x "$xcodegen" ]; then
    mkdir -p "$tools"
    curl -fsSL --retry 3 -o "$tools/xcodegen.zip" \
      https://github.com/yonaskolb/XcodeGen/releases/download/2.46.0/xcodegen.zip
    echo "4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806  $tools/xcodegen.zip" | shasum -a 256 -c -
    unzip -q -o "$tools/xcodegen.zip" -d "$tools"
  fi
  resolve
}

# Errors that say nothing about the release: network, server, full disk.
network_error='spurious network|network failure|failed to download|resolve host|(connect|connection).*(refused|reset|failed|timed out)|timeout was reached|timed out|successful HTTP response|SSL|TLS|No space left|^ *\[[0-9]+\] '

# Downloads the crates. A new upstream release changes the path crate versions in
# Cargo.lock: let cargo adjust the lock file then. All other runs must match it
# exactly. A release whose manifests no longer fit (crate moved or renamed) is a
# result, not an infrastructure problem: it is noted for "project" to report.
# When in doubt (network error, or the crates index unreachable) the step fails
# and the next run tries again.
resolve() {
  local locked=--locked out="$logs/fetch.log"
  rm -f "$logs/incompatible"
  [ -z "${UPSTREAM_TAG:-}" ] || locked=
  if CARGO_NET_RETRY=5 "$cargo" fetch --manifest-path "$root/bridge/Cargo.toml" $locked 2>&1 | tee "$out"; then
    return 0
  fi
  [ -n "${UPSTREAM_TAG:-}" ] || return 1
  if grep -qiE "$network_error" "$out" ||
    ! curl -fsS --retry 3 --max-time 30 -o /dev/null https://index.crates.io/config.json; then
    return 1
  fi
  cp "$out" "$logs/incompatible"
  echo "Upstream $UPSTREAM_TAG does not fit the bridge any more."
}

# Separate from "prepare": a release that no longer fits the project is a result.
project() {
  if [ -f "$logs/incompatible" ]; then
    cat "$logs/incompatible"
    return 1
  fi
  (cd "$root/app" && "$xcodegen" generate)
}

bridge_test() {
  cd "$root/bridge"
  CARGO_TARGET_DIR="$root/build/target" nice -n 15 "$cargo" test -j4 --locked
}

# Runs one checked step. "<step>.done" appears only if the step came to its own
# end, passing or failing. A step stopped by a time limit or a cancelled run
# leaves no such file, and its release does not count as checked.
checked() {
  local name="$1" status=0
  shift
  rm -f "$logs/$name.done"
  trap 'exit 143' INT TERM
  "$@" 2>&1 | tee "$logs/$name.log" || status=$?
  [ "$status" -ge 128 ] || echo "$status" > "$logs/$name.done"
  return "$status"
}

case "${1:-}" in
  prepare) prepare 2>&1 | tee "$logs/prepare.log" ;;
  project) checked project project ;;
  bridge-test) checked bridge-test bridge_test ;;
  app-test) checked app-test xcode test ;;
  release) checked release xcode -configuration Release build ;;
  *) echo "Usage: $0 prepare|project|bridge-test|app-test|release" >&2; exit 2 ;;
esac
