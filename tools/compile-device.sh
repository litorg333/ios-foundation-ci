#!/bin/bash
set -euo pipefail
trap 'echo "Device build failed at line $LINENO" >&2' ERR
source "$GITHUB_WORKSPACE/foundation.lock"
test "$PWD" = "$RUNNER_TEMP/Telegram-iOS"
test "$(git rev-parse HEAD)" = "$UPSTREAM_SHA"
config="$RUNNER_TEMP/device.json"
python3 - "$config" <<'PY'
import json, sys
with open("build-system/template_minimal_development_configuration.json") as source:
    config = json.load(source)
# Compile-only test. No Telegram login credentials or signing identities.
config.update(bundle_id="org.example.DeviceCheck", api_id="0", api_hash="",
              team_id="0000000000", app_specific_url_scheme="devicecheck")
with open(sys.argv[1], "w") as out:
    json.dump(config, out)
PY

# Only in this temporary checkout. Build the main app for later developer signing.
cat >> .bazelrc <<'RC'

build --//Telegram:disableProvisioningProfiles
build --//Telegram:disableExtensions
build --features=disable_legacy_signing
build --define=apple.compress_ipa=true
build --jobs=3
RC
# Pinned rules_apple still tries to package a profile on every device build.
# In ios_application only, omit the embed step for an unsigned output with no
# profile. Leave all signing, entitlement and device validation code intact.
rule=build-system/bazel-rules/rules_apple/apple/internal/ios_rules.bzl
printf '%s  %s\n' b6776b1c10a2c965f01259dd95ebe1b045afc5e22b3446b8ae81d44f11c3a7da "$rule" | shasum -a 256 -c -
python3 - "$rule" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()
start = text.index("def _ios_application_impl(ctx):")
end = text.index("def _ios_app_clip_impl(ctx):", start)
body = text[start:end]
anchor = "    if platform_prerequisites.platform.is_device:\n        processor_partials.append(\n            partials.provisioning_profile_partial("
if body.count(anchor) != 1:
    sys.exit("Unexpected ios_application profile packaging rule")
condition = '    if platform_prerequisites.platform.is_device and (provisioning_profile or "disable_legacy_signing" not in features):'
body = body.replace(anchor, condition + anchor[anchor.index("\n"):])
path.write_text(text[:start] + body + text[end:])
PY
echo "Starting //Telegram:Telegram debug_arm64 (Bazel $BAZEL, jobs=3)"
python3 -u build-system/Make/Make.py \
  --bazelUserRoot="$RUNNER_TEMP/bazel" build \
  --configurationPath="$config" --xcodeManagedCodesigning \
  --configuration=debug_arm64 --buildNumber=1 --lock
printf '%s  %s\n' "$BAZEL_SHA256" "build-input/bazel-$BAZEL-darwin-arm64" | shasum -a 256 -c -

archive=bazel-bin/Telegram/Telegram.ipa
test -s "$archive"
ditto -x -k "$archive" "$RUNNER_TEMP/unpacked"
app="$RUNNER_TEMP/unpacked/Payload/Telegram.app"
exe="$app/Telegram"
test -s "$exe"
test "$(plutil -extract CFBundleSupportedPlatforms.0 raw "$app/Info.plist")" = iPhoneOS
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = org.example.DeviceCheck
test ! -e "$app/_CodeSignature"
test -z "$(find "$app" \( -name '*.mobileprovision' -o -name '*.appex' \) -print)"
xcrun lipo -verify_arch arm64 "$exe"
xcrun vtool -show-build "$exe" | tee "$RUNNER_TEMP/evidence/macho.txt"
grep -Eq 'platform[[:space:]]+IOS[[:space:]]*$' "$RUNNER_TEMP/evidence/macho.txt"
if codesign -dv "$app" 2>"$RUNNER_TEMP/signature.log"; then
    grep -Fxq 'Signature=adhoc' "$RUNNER_TEMP/signature.log"
else
    grep -Fq 'not signed at all' "$RUNNER_TEMP/signature.log"
fi
cat "$RUNNER_TEMP/signature.log"
stat -f 'Device archive size: %z bytes' "$archive"
shasum -a 256 "$archive"
