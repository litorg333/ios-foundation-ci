#!/bin/bash
set -euo pipefail
trap 'echo "Foundation failed at line $LINENO" >&2' ERR
root=$(cd "$(dirname "$0")/.." && pwd)
source "$root/foundation.lock"

check_source() {
    test "$(git rev-parse HEAD)" = "$UPSTREAM_SHA"
    python3 - "$XCODE" "$MACOS" "$BAZEL:$BAZEL_SHA256" <<'PY'
import json, sys
with open("versions.json") as f:
    v = json.load(f)
print(v)
if [v["xcode"], v["macos"], v["bazel"]] != sys.argv[1:]:
    sys.exit("Unexpected upstream toolchain")
PY
    shasum -a 256 README.md versions.json MODULE.bazel.lock .gitmodules
}

check_modules() {
    git submodule status --recursive | awk '
      substr($0,1,1) != " " { print "Wrong submodule:", $0 > "/dev/stderr"; exit 1 }
      {print $1, $2}
    ' > "$1"
    diff -u "$root/foundation-submodules.txt" "$1"
    test -z "$(git status --porcelain --ignore-submodules=none)"
    du -sh .
}

if [[ ${1:-} == verify ]]; then
    cd "${2:?Provide the Telegram-iOS checkout path}"
    manifest=$(mktemp)
    trap 'rm -f "$manifest"' EXIT
    check_source
    check_modules "$manifest"
    exit 0
fi

case ${1:-} in
    audit|compile) ;;
    *) exit 2 ;;
esac
test "$(uname -s)" = Darwin
test "$(uname -m)" = arm64
sw_vers
host_os=$(sw_vers -productVersion | cut -d. -f1)
if [[ ${FOUNDATION_HOST:-} == bitrise ]]; then
    # Bitrise's stable Xcode 27.1 image runs macOS 26. This is a separate
    # compatibility test, not the upstream macOS 27 Tart reference image.
    [[ "$host_os" == 26 || "$host_os" == "$MACOS" ]]
    export DEVELOPER_DIR="$(xcode-select -p)"
else
    test "$host_os" = "$MACOS"
    export DEVELOPER_DIR="/Applications/Xcode_${XCODE}.app/Contents/Developer"
fi
echo "CI $GITHUB_SHA / runner ${ImageOS:-unknown} ${ImageVersion:-unknown} / source $UPSTREAM_SHA"
echo "bash $BASH_VERSION"
git --version
python3 --version
sysctl hw.memsize hw.logicalcpu
df -h "$RUNNER_TEMP"
test -d "$DEVELOPER_DIR"
xcode-select -p
xcodebuild -version
xcodebuild -showsdks
test "$(xcodebuild -version)" = "$(printf 'Xcode %s\nBuild version %s' "$XCODE" "$XCODE_BUILD")"
test "$(xcrun --sdk iphonesimulator --show-sdk-version)" = "$SDK"
test "$(xcrun --sdk iphoneos --show-sdk-version)" = "$SDK"
test "$(python3 -c 'import platform;print(platform.processor())')" = arm
xcrun --sdk iphonesimulator --show-sdk-path

export GIT_ALLOW_PROTOCOL=https GIT_TERMINAL_PROMPT=0
src="$RUNNER_TEMP/Telegram-iOS"
mkdir "$src"
cd "$src"
git init -q
git remote add origin https://github.com/TelegramMessenger/Telegram-iOS.git
git fetch --depth=1 origin "$UPSTREAM_SHA"
git checkout -q --detach FETCH_HEAD
check_source
du -sh .
df -h .
if [[ $1 == audit ]]; then
    git ls-tree -r HEAD | awk '$1 == "160000"'
    exit 0
fi

# Leave room for submodules and transient Bazel output. This is a floor,
# not a forecast of peak space on a cold build.
if (( $(df -k . | awk 'NR == 2 {print $4}') < 10 * 1024 * 1024 )); then
    echo "Less than 10 GiB free after checkout" >&2
    exit 1
fi
git submodule update --init --recursive --filter=blob:none --depth=1 --jobs=5
check_modules "$RUNNER_TEMP/evidence/submodules.txt"
df -h .
bash "$root/tools/compile-simulator.sh"
