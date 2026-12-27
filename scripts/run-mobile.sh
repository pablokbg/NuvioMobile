#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

IOS_WORKSPACE="$ROOT_DIR/iosApp/iosApp.xcworkspace"
IOS_SCHEME="iosApp"
IOS_DERIVED_DATA_BASE="$ROOT_DIR/build/ios-derived"
IOS_APP_NAME="Nuvio.app"
IOS_LOCAL_CONFIG="$ROOT_DIR/iosApp/Configuration/Local.xcconfig"
IOS_BUNDLE_ID="com.nuvio.media.fork"
if [[ -f "$IOS_LOCAL_CONFIG" ]]; then
  local_bundle_id="$(sed -nE 's/^[[:space:]]*NUVIO_BUNDLE_ID[[:space:]]*=[[:space:]]*([^[:space:]]+).*$/\1/p' "$IOS_LOCAL_CONFIG" | tail -n 1)"
  IOS_BUNDLE_ID="${local_bundle_id:-$IOS_BUNDLE_ID}"
fi
IOS_PREFERRED_DEVICE_MODEL="iPhone 14 Pro"

usage() {
  cat <<'EOF'
Usage:
  ./scripts/run-mobile.sh ios [s|p] [full|appstore]

Builds the debug app, installs it on a booted iOS simulator or a connected
iOS device, and launches the app.
EOF
}

require_command() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required command: $1" >&2
    exit 1
  fi
}

first_booted_ios_simulator() {
  xcrun simctl list devices booted | awk -F '[()]' '/Booted/ { print $2; exit }'
}

selected_ios_device() {
  xcrun xcdevice list --timeout 5 2>/dev/null | python3 -c '
import json
import sys
import os

try:
    devices = json.load(sys.stdin)
except Exception:
    sys.exit(0)

physical = [
    device for device in devices
    if device.get("platform") == "com.apple.platform.iphoneos"
    and not device.get("simulator", False)
    and device.get("available") is True
]

preferred_model = os.environ["IOS_PREFERRED_DEVICE_MODEL"]
preferred = [
    device for device in physical
    if device.get("modelName") == preferred_model
]

selected = (preferred or physical or [None])[0]
if selected:
    print("\t".join([
        selected.get("identifier", ""),
        selected.get("name", ""),
        selected.get("modelName", ""),
    ]))
'
}

validate_ios_distribution() {
  local distribution="$1"

  case "$distribution" in
    full|appstore)
      ;;
    *)
      echo "Unknown iOS distribution: $distribution" >&2
      echo "Expected one of: full, appstore" >&2
      exit 1
      ;;
  esac
}

ios_derived_data_path() {
  local target="$1"
  local distribution="$2"
  echo "$IOS_DERIVED_DATA_BASE-$distribution-$target"
}

run_ios_simulator() {
  local distribution="${1:-appstore}"

  validate_ios_distribution "$distribution"
  require_command xcodebuild
  require_command xcrun

  local simulator_id
  simulator_id="$(first_booted_ios_simulator)"

  if [[ -z "$simulator_id" ]]; then
    echo "No booted iOS simulator found." >&2
    echo "Boot a simulator first, then rerun: ./scripts/run-mobile.sh ios s" >&2
    exit 1
  fi

  local derived_data_path
  derived_data_path="$(ios_derived_data_path simulator "$distribution")"

  local simulator_app_path
  simulator_app_path="$derived_data_path/Build/Products/Debug-iphonesimulator/$IOS_APP_NAME"

  echo "Building iOS $distribution debug app for simulator $simulator_id..."
  env NUVIO_IOS_DISTRIBUTION="$distribution" xcodebuild \
    -workspace "$IOS_WORKSPACE" \
    -scheme "$IOS_SCHEME" \
    -configuration Debug \
    -destination "id=$simulator_id" \
    -derivedDataPath "$derived_data_path" \
    build

  if [[ ! -d "$simulator_app_path" ]]; then
    echo "Expected iOS simulator app not found at: $simulator_app_path" >&2
    exit 1
  fi

  echo "Installing on simulator $simulator_id..."
  xcrun simctl install "$simulator_id" "$simulator_app_path"

  echo "Launching app..."
  xcrun simctl launch "$simulator_id" "$IOS_BUNDLE_ID"
}

run_ios_physical() {
  local distribution="${1:-appstore}"

  validate_ios_distribution "$distribution"
  require_command xcodebuild
  require_command xcrun

  local physical_device_info
  physical_device_info="$(IOS_PREFERRED_DEVICE_MODEL="$IOS_PREFERRED_DEVICE_MODEL" selected_ios_device)"

  if [[ -n "$physical_device_info" ]]; then
    local physical_device_id=""
    local physical_device_name=""
    local physical_device_model=""
    IFS=$'\t' read -r physical_device_id physical_device_name physical_device_model <<<"$physical_device_info"

    local derived_data_path
    derived_data_path="$(ios_derived_data_path device "$distribution")"

    local device_app_path
    device_app_path="$derived_data_path/Build/Products/Debug-iphoneos/$IOS_APP_NAME"

    if [[ "$physical_device_model" == "$IOS_PREFERRED_DEVICE_MODEL" ]]; then
      echo "Using preferred iOS physical device: ${physical_device_name:-$physical_device_id} ($physical_device_model)"
    else
      echo "Preferred iOS device not available: $IOS_PREFERRED_DEVICE_MODEL"
      echo "Using connected iOS physical device: ${physical_device_name:-$physical_device_id}${physical_device_model:+ ($physical_device_model)}"
    fi

    echo "Building iOS $distribution debug app for physical device $physical_device_id..."
    env NUVIO_IOS_DISTRIBUTION="$distribution" xcodebuild \
      -workspace "$IOS_WORKSPACE" \
      -scheme "$IOS_SCHEME" \
      -configuration Debug \
      -destination "id=$physical_device_id" \
      -derivedDataPath "$derived_data_path" \
      build

    if [[ ! -d "$device_app_path" ]]; then
      echo "Expected iOS app not found at: $device_app_path" >&2
      exit 1
    fi

    echo "Installing on physical device $physical_device_id..."
    xcrun devicectl device install app --device "$physical_device_id" "$device_app_path"

    echo "Launching app..."
    xcrun devicectl device process launch --device "$physical_device_id" "$IOS_BUNDLE_ID"
    return
  fi

  echo "No available iOS physical devices found." >&2
  echo "Connect and unlock a device, then rerun: ./scripts/run-mobile.sh ios p" >&2
  exit 1
}

main() {
  if [[ $# -lt 1 ]]; then
    usage
    exit 1
  fi

  case "$1" in
    ios)
      if [[ $# -lt 2 || $# -gt 3 ]]; then
        usage
        exit 1
      fi

      local ios_distribution="${3:-appstore}"

      case "$2" in
        s)
          run_ios_simulator "$ios_distribution"
          ;;
        p)
          run_ios_physical "$ios_distribution"
          ;;
        *)
          echo "Unknown iOS target: $2" >&2
          usage
          exit 1
          ;;
      esac
      ;;
    -h|--help|help)
      usage
      ;;
    *)
      echo "Unknown platform: $1" >&2
      usage
      exit 1
      ;;
  esac
}

main "$@"
