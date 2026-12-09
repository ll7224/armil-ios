#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "error: xcodegen not found. Install via: brew install xcodegen" >&2
  exit 1
fi

if [ ! -f LocalSigning.xcconfig ]; then
  echo "error: LocalSigning.xcconfig missing. Copy LocalSigning.xcconfig.example and fill DEVELOPMENT_TEAM." >&2
  exit 1
fi

echo "==> Generating Armil.xcodeproj via XcodeGen..."
xcodegen generate

DEVICE_ID="${1:-}"
if [ -z "$DEVICE_ID" ]; then
  DEVICE_ID="$(xcrun devicectl list devices --json-output /tmp/armil-devices.json >/dev/null 2>&1 && python3 - <<'PY'
import json
try:
    data = json.load(open('/tmp/armil-devices.json'))
    for d in data.get('result', {}).get('devices', []):
        hw = d.get('hardwareProperties', {})
        conn = d.get('connectionProperties', {})
        if hw.get('platform') == 'iOS' and conn.get('tunnelState') in ('connected', 'available', 'unavailable'):
            udid = hw.get('udid') or d.get('identifier')
            if udid:
                print(udid)
                break
except Exception:
    pass
PY
)"
fi

if [ -n "$DEVICE_ID" ]; then
  echo "==> Building Armil for connected iPhone ($DEVICE_ID)..."
  xcodebuild \
    -project Armil.xcodeproj \
    -scheme Armil \
    -configuration Debug \
    -destination "id=$DEVICE_ID" \
    -allowProvisioningUpdates \
    -allowProvisioningDeviceRegistration \
    build

  APP_PATH="$(xcodebuild -project Armil.xcodeproj -scheme Armil -configuration Debug -destination "id=$DEVICE_ID" -showBuildSettings 2>/dev/null | awk -F' = ' '/TARGET_BUILD_DIR/{dir=$2} /FULL_PRODUCT_NAME/{name=$2} END{if(dir && name) print dir "/" name}')"
  if [ -n "$APP_PATH" ] && [ -d "$APP_PATH" ]; then
    echo "==> Installing $APP_PATH onto iPhone ($DEVICE_ID)..."
    xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH"
    BUNDLE_ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP_PATH/Info.plist")"
    echo "==> Launching $BUNDLE_ID..."
    xcrun devicectl device process launch --device "$DEVICE_ID" "$BUNDLE_ID"
  fi
else
  echo "==> No physical iPhone detected. Running generic iOS device signed build verification..."
  xcodebuild \
    -project Armil.xcodeproj \
    -scheme Armil \
    -configuration Debug \
    -destination "generic/platform=iOS" \
    -allowProvisioningUpdates \
    build
  echo "==> Build succeeded! Plug in your iPhone (unlock & Trust This Computer), then re-run ./scripts/build-device.sh to install."
fi
