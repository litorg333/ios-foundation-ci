#!/bin/bash
set -euo pipefail
trap 'echo "Simulator build failed at line $LINENO" >&2' ERR
source "$GITHUB_WORKSPACE/foundation.lock"
test "$PWD" = "$RUNNER_TEMP/Telegram-iOS"
test "$(git rev-parse HEAD)" = "$UPSTREAM_SHA"
out="$RUNNER_TEMP/evidence"
config="$RUNNER_TEMP/simulator.json"
python3 - "$config" <<'PY'
import json, sys
with open("build-system/template_minimal_development_configuration.json") as source:
    config = json.load(source)
# Intentionally unusable for login or signing. The binary is compile-only.
config.update(bundle_id="org.example.SimulatorCheck", api_id="0", api_hash="",
              team_id="0000000000", app_specific_url_scheme="simulatorcheck")
with open(sys.argv[1], "w") as out:
    json.dump(config, out)
PY

# Make.py only accepts --disableProvisioningProfiles with generateProject.
# Enable the same upstream Bazel setting in this disposable simulator checkout.
jobs=3
if [[ ${FOUNDATION_HOST:-} == bitrise ]]; then
    # Keep about 2 GiB per action on small machines. Limit parallel Swift workers.
    jobs=$(python3 - "$(sysctl -n hw.logicalcpu)" "$(sysctl -n hw.memsize)" <<'PYTHON'
import sys
print(max(1, min(6, int(sys.argv[1]), int(sys.argv[2]) // (2 * 1024**3))))
PYTHON
)
fi
printf '\nbuild --//Telegram:disableProvisioningProfiles\nbuild --jobs=%s\n' "$jobs" >> .bazelrc
git diff -- .bazelrc > "$out/simulator.patch"
echo "Starting //Telegram:Telegram debug_sim_arm64 (Bazel $BAZEL, jobs=$jobs)"
python3 -u build-system/Make/Make.py \
  --bazelUserRoot="$RUNNER_TEMP/bazel" build \
  --configurationPath="$config" --xcodeManagedCodesigning \
  --configuration=debug_sim_arm64 --buildNumber=1 --lock
printf '%s  %s\n' "$BAZEL_SHA256" "build-input/bazel-$BAZEL-darwin-arm64" | shasum -a 256 -c -

# rules_apple packages simulator products in an archive as well.
archive=bazel-bin/Telegram/Telegram.ipa
test -s "$archive"
ditto -x -k "$archive" "$RUNNER_TEMP/unpacked"
app="$RUNNER_TEMP/unpacked/Payload/Telegram.app"
exe="$app/Telegram"
test -s "$exe"
test "$(plutil -extract CFBundleSupportedPlatforms.0 raw "$app/Info.plist")" = iPhoneSimulator
xcrun lipo -verify_arch arm64 "$exe"
xcrun vtool -show-build "$exe" | tee "$out/macho.txt"
grep -Eq 'platform[[:space:]]+IOSSIMULATOR' "$out/macho.txt"
ditto -c -k --keepParent "$app" "$RUNNER_TEMP/Telegram-simulator.zip"
cd "$RUNNER_TEMP"
shasum -a 256 Telegram-simulator.zip > SHA256SUMS
python3 "$GITHUB_WORKSPACE/tools/verify_simulator.py" "$RUNNER_TEMP"
shasum -a 256 -c SHA256SUMS
# Only the checksums leave this temporary runner.
mv SHA256SUMS "$out/"
stat -f 'Simulator archive size: %z bytes' Telegram-simulator.zip
cat "$out/SHA256SUMS"
