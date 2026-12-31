#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
XCODEBUILD_BIN="${XCODEBUILD_BIN:-xcodebuild}"
DEFAULT_TEAM_ID="${APPLE_TEAM_ID:-JM3HNWA799}"

die() {
  echo "[ERROR] $*" >&2
  exit 1
}

cmd_write_auth_key() {
  local out_path="${1:-}"
  [[ -n "${out_path}" ]] || die "Usage: $0 write-auth-key <out-path>"

  local raw="${APP_STORE_CONNECT_API_PRIVATE_KEY:-}"
  [[ -n "${raw}" ]] || die "APP_STORE_CONNECT_API_PRIVATE_KEY is not set"

  mkdir -p "$(dirname "${out_path}")"
  umask 077
  if [[ "${raw}" == *"-----BEGIN PRIVATE KEY-----"* ]]; then
    printf '%s\n' "${raw}" > "${out_path}"
  else
    printf '%s' "${raw}" | tr -d '[:space:]' | openssl base64 -d -A > "${out_path}" 2>/dev/null \
      || die "Failed to base64-decode APP_STORE_CONNECT_API_PRIVATE_KEY"
  fi

  if ! grep -q -- "-----BEGIN PRIVATE KEY-----" "${out_path}" \
    || ! grep -q -- "-----END PRIVATE KEY-----" "${out_path}"; then
    rm -f "${out_path}"
    die "Decoded key is not a valid PEM .p8 PRIVATE KEY"
  fi
  chmod 600 "${out_path}"
}

cmd_export_options() {
  local plist_path="${1:-}"
  local destination="${2:-upload}"
  local team_id="${3:-${DEFAULT_TEAM_ID}}"

  [[ -n "${plist_path}" ]] || die "Usage: $0 export-options <plist-path> <upload|export> [team-id]"
  case "${destination}" in
    upload|export) ;;
    *) die "Invalid destination: '${destination}' (expected upload or export)" ;;
  esac

  mkdir -p "$(dirname "${plist_path}")"
  cat > "${plist_path}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key>
	<string>${destination}</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>method</key>
	<string>app-store-connect</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>${team_id}</string>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
EOF
}

cmd_archive() {
  local archive_path="${1:-}"
  local derived_data="${2:-}"
  local build_number="${3:-}"
  local marketing_version="${4:-}"

  [[ -n "${archive_path}" && -n "${derived_data}" ]] \
    || die "Usage: $0 archive <archive-path> <derived-data-path> [build-number] [marketing-version]"

  local -a version_args=()
  if [[ -n "${build_number}" ]]; then
    [[ "${build_number}" =~ ^[0-9]+$ ]] || die "build_number must be digits: '${build_number}'"
    version_args+=("CURRENT_PROJECT_VERSION=${build_number}")
  fi
  if [[ -n "${marketing_version}" ]]; then
    [[ "${marketing_version}" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || die "marketing_version must be X.Y or X.Y.Z"
    version_args+=("MARKETING_VERSION=${marketing_version}")
  fi

  rm -rf "${archive_path}"
  mkdir -p "$(dirname "${archive_path}")" "${derived_data}"

  local -a cmd=(
    "${XCODEBUILD_BIN}"
    -project "${ROOT_DIR}/TinyScribe.xcodeproj"
    -scheme TinyScribe
    -configuration Release
    -sdk iphoneos
    -destination "generic/platform=iOS"
    -derivedDataPath "${derived_data}"
    -archivePath "${archive_path}"
    CODE_SIGN_IDENTITY=""
    CODE_SIGNING_REQUIRED=NO
    CODE_SIGNING_ALLOWED=NO
  )
  if [[ "${#version_args[@]}" -gt 0 ]]; then
    cmd+=("${version_args[@]}")
  fi
  cmd+=(archive)

  "${cmd[@]}"
}

cmd_audit() {
  local archive_path="${1:-}"
  [[ -n "${archive_path}" ]] || die "Usage: $0 audit <archive-path>"

  local app_path="${archive_path}/Products/Applications/TinyScribe.app"
  local info_plist="${app_path}/Info.plist"
  local privacy_path="${app_path}/PrivacyInfo.xcprivacy"
  local bin_path="${app_path}/TinyScribe"

  [[ -f "${privacy_path}" ]] || die "Missing PrivacyInfo.xcprivacy: ${privacy_path}"
  [[ -f "${info_plist}" ]] || die "Missing Info.plist: ${info_plist}"
  [[ -f "${bin_path}" ]] || die "Missing executable binary: ${bin_path}"

  local encrypt version build bundle_id
  encrypt="$(/usr/libexec/PlistBuddy -c "Print :ITSAppUsesNonExemptEncryption" "${info_plist}" 2>/dev/null || echo "MISSING")"
  version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${info_plist}" 2>/dev/null || echo "MISSING")"
  build="$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "${info_plist}" 2>/dev/null || echo "MISSING")"
  bundle_id="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "${info_plist}" 2>/dev/null || echo "MISSING")"

  [[ "${encrypt}" == "false" ]] || die "ITSAppUsesNonExemptEncryption must be false (got ${encrypt})"
  python3 - "$info_plist" <<'PY' || die "UIBackgroundModes must include audio for background recording"
import plistlib
import sys

with open(sys.argv[1], "rb") as f:
    info = plistlib.load(f)
modes = info.get("UIBackgroundModes")
sys.exit(0 if isinstance(modes, list) and "audio" in modes else 1)
PY
  python3 - "$app_path" <<'PY' || die "Live Activity extension or archive metadata is invalid"
import pathlib
import plistlib
import sys

app = pathlib.Path(sys.argv[1])
ext = app / "PlugIns" / "TinyScribeLiveActivityExtension.appex"

def load(path):
    with open(path, "rb") as f:
        return plistlib.load(f)

main = load(app / "Info.plist")
widget = load(ext / "Info.plist")
assert main.get("CFBundleIdentifier") == "com.doctoroyy.tinyscribe", "Unexpected app bundle ID"
assert main.get("NSSupportsLiveActivities") is True, "NSSupportsLiveActivities must be true"
assert widget.get("CFBundleIdentifier") == "com.doctoroyy.tinyscribe.widgets", "Unexpected extension bundle ID"
assert widget.get("NSExtension", {}).get("NSExtensionPointIdentifier") == "com.apple.widgetkit-extension"
for key in ("CFBundleShortVersionString", "CFBundleVersion"):
    assert main.get(key) == widget.get(key), f"Extension {key} does not match app"
assert (ext / widget["CFBundleExecutable"]).is_file(), "Missing extension executable"
assert (app / "zh_correction_benchmark.json").is_file(), "Missing correction benchmark resource"
schemes = [s for entry in main.get("CFBundleURLTypes", []) for s in entry.get("CFBundleURLSchemes", [])]
assert "tinyscribe" in schemes, "Missing Live Activity return URL scheme"
PY
  echo "[Audit OK] ${bundle_id} v${version} (${build}), PrivacyInfo present, ITSAppUsesNonExemptEncryption=false, UIBackgroundModes=audio"
}

cmd_export() {
  local archive_path="${1:-}"
  local export_path="${2:-}"
  local export_options="${3:-}"
  [[ -n "${archive_path}" && -n "${export_path}" && -n "${export_options}" ]] \
    || die "Usage: $0 export <archive-path> <export-path> <export-options-plist>"

  local key_path="${APP_STORE_CONNECT_API_KEY_PATH:-}"
  local key_id="${APP_STORE_CONNECT_API_KEY_ID:-}"
  local issuer_id="${APP_STORE_CONNECT_API_ISSUER_ID:-}"

  local -a auth_args=()
  if [[ -n "${key_path}" || -n "${key_id}" || -n "${issuer_id}" ]]; then
    [[ -n "${key_path}" && -n "${key_id}" && -n "${issuer_id}" ]] \
      || die "Incomplete App Store Connect API credentials"
    [[ -f "${key_path}" ]] || die "Auth key file not found: ${key_path}"
    auth_args=(
      -authenticationKeyPath "${key_path}"
      -authenticationKeyID "${key_id}"
      -authenticationKeyIssuerID "${issuer_id}"
    )
  fi

  rm -rf "${export_path}"
  mkdir -p "${export_path}"

  local -a cmd=(
    "${XCODEBUILD_BIN}"
    -exportArchive
    -archivePath "${archive_path}"
    -exportPath "${export_path}"
    -exportOptionsPlist "${export_options}"
    -allowProvisioningUpdates
  )
  if [[ "${#auth_args[@]}" -gt 0 ]]; then
    cmd+=("${auth_args[@]}")
  fi
  "${cmd[@]}"
}

cmd_provision() {
  local method="${1:-}"
  local key_path="${2:-${APP_STORE_CONNECT_API_KEY_PATH:-}}"
  case "$method" in
    adhoc|app-store|register) ;;
    *) die "Usage: $0 provision <adhoc|app-store|register> [api-key-path]" ;;
  esac
  python3 "$ROOT_DIR/scripts/provision_live_activity.py" "$method" --key "$key_path"
}

cmd_audit_ipa() {
  local ipa="${1:-}"
  [[ -f "$ipa" ]] || die "Usage: $0 audit-ipa <ipa-path>"
  local temp
  temp="$(mktemp -d)"
  if ! unzip -q "$ipa" -d "$temp"; then
    rm -rf "$temp"
    die "Failed to unzip IPA"
  fi
  local result=0
  local app="$temp/Payload/TinyScribe.app"
  local ext="$app/PlugIns/TinyScribeLiveActivityExtension.appex"
  if [[ ! -d "$ext" ]]; then
    echo "[ERROR] Exported IPA is missing the Live Activity extension" >&2
    result=1
  elif ! codesign --verify --deep --strict "$app"; then
    echo "[ERROR] Exported IPA signature verification failed" >&2
    result=1
  else
    local bundle expected profile application_id team
    for bundle in "$app" "$ext"; do
      if [[ "$bundle" == "$app" ]]; then
        expected="com.doctoroyy.tinyscribe"
      else
        expected="com.doctoroyy.tinyscribe.widgets"
      fi
      profile="$temp/profile.plist"
      if ! security cms -D -i "$bundle/embedded.mobileprovision" > "$profile"; then
        echo "[ERROR] Missing provisioning profile for $expected" >&2
        result=1
        continue
      fi
      application_id="$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:application-identifier' "$profile" 2>/dev/null || true)"
      team="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationIdentifierPrefix:0' "$profile" 2>/dev/null || true)"
      if [[ "$application_id" != "$team.$expected" ]]; then
        echo "[ERROR] Provisioning profile does not match $expected" >&2
        result=1
      else
        echo "[Signed OK] $expected"
      fi
    done
  fi
  rm -rf "$temp"
  return "$result"
}

subcmd="${1:-}"
shift || true
case "${subcmd}" in
  write-auth-key) cmd_write_auth_key "$@" ;;
  export-options) cmd_export_options "$@" ;;
  archive)        cmd_archive "$@" ;;
  audit)          cmd_audit "$@" ;;
  export)         cmd_export "$@" ;;
  provision)      cmd_provision "$@" ;;
  audit-ipa)      cmd_audit_ipa "$@" ;;
  *)              die "Unknown subcommand: '${subcmd}'" ;;
esac
