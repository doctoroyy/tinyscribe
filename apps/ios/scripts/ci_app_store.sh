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

subcmd="${1:-}"
shift || true
case "${subcmd}" in
  write-auth-key) cmd_write_auth_key "$@" ;;
  export-options) cmd_export_options "$@" ;;
  archive)        cmd_archive "$@" ;;
  audit)          cmd_audit "$@" ;;
  export)         cmd_export "$@" ;;
  *)              die "Unknown subcommand: '${subcmd}'" ;;
esac
