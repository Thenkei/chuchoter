#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT_PATH="${ROOT_DIR}/Chuchoter.xcodeproj"
SCHEME="${SCHEME:-Chuchoter}"
CONFIGURATION="${CONFIGURATION:-Release}"
APP_NAME="${APP_NAME:-Chuchoter}"
OUTPUT_DIR="${OUTPUT_DIR:-${ROOT_DIR}/dist}"
DERIVED_DATA_PATH="${DERIVED_DATA_PATH:-${ROOT_DIR}/.build/package/DerivedData}"
BUILD_APP_PATH="${DERIVED_DATA_PATH}/Build/Products/${CONFIGURATION}/${APP_NAME}.app"
PACKAGED_APP_PATH="${OUTPUT_DIR}/${APP_NAME}.app"
WHISPER_XCFRAMEWORK_PATH="${ROOT_DIR}/Packages/whisper.cpp/build-apple/whisper.xcframework"
SIGNING_MODE="${SIGNING_MODE:-adhoc}"
DEVELOPER_ID_APPLICATION="${DEVELOPER_ID_APPLICATION:-}"
NOTARYTOOL_PROFILE="${NOTARYTOOL_PROFILE:-}"

require_command() {
  local command_name="$1"

  if ! command -v "${command_name}" >/dev/null 2>&1; then
    echo "Missing required command: ${command_name}" >&2
    exit 1
  fi
}

require_file() {
  local file_path="$1"

  if [[ ! -e "${file_path}" ]]; then
    echo "Missing required file: ${file_path}" >&2
    exit 1
  fi
}

resolve_build_setting() {
  local setting_name="$1"

  xcodebuild \
    -project "${PROJECT_PATH}" \
    -scheme "${SCHEME}" \
    -configuration "${CONFIGURATION}" \
    -showBuildSettings |
    awk -F ' = ' -v key="${setting_name}" '$1 ~ key"$" { print $2; exit }'
}

clean_output() {
  rm -rf "${PACKAGED_APP_PATH}"
  mkdir -p "${OUTPUT_DIR}"
}

build_release_app() {
  echo "Building ${APP_NAME}.app (${CONFIGURATION})..."
  xcodebuild \
    -project "${PROJECT_PATH}" \
    -scheme "${SCHEME}" \
    -configuration "${CONFIGURATION}" \
    -derivedDataPath "${DERIVED_DATA_PATH}" \
    CODE_SIGNING_ALLOWED=NO \
    build

  require_file "${BUILD_APP_PATH}"
}

copy_app_bundle() {
  echo "Copying app bundle to ${PACKAGED_APP_PATH}..."
  ditto "${BUILD_APP_PATH}" "${PACKAGED_APP_PATH}"
}

sign_code_object() {
  local code_path="$1"
  local identity="$2"
  shift 2

  local command=(codesign --force --sign "${identity}")
  if [[ "$#" -gt 0 ]]; then
    command+=("$@")
  fi
  command+=("${code_path}")

  "${command[@]}"
}

sign_app_bundle() {
  local identity="$1"
  local app_extra_flags=("${@:2}")

  echo "Signing app bundle (${SIGNING_MODE})..."

  if [[ -d "${PACKAGED_APP_PATH}/Contents/Frameworks" ]]; then
    while IFS= read -r framework_path; do
      sign_code_object "${framework_path}" "${identity}"
    done < <(find "${PACKAGED_APP_PATH}/Contents/Frameworks" -type d -name "*.framework" | sort)

    while IFS= read -r dylib_path; do
      sign_code_object "${dylib_path}" "${identity}"
    done < <(
      find "${PACKAGED_APP_PATH}/Contents/Frameworks" \
        -type f \
        \( -name "*.dylib" -o -perm -111 \) \
        -not -path "*.framework/*" |
        sort
    )
  fi

  local final_flags=()
  if [[ "${#app_extra_flags[@]}" -gt 0 ]]; then
    final_flags+=("${app_extra_flags[@]}")
  fi
  final_flags+=(--entitlements "${ROOT_DIR}/Config/Chuchoter.entitlements")

  sign_code_object \
    "${PACKAGED_APP_PATH}" \
    "${identity}" \
    "${final_flags[@]}"
}

package_zip() {
  local zip_path="$1"

  rm -f "${zip_path}"
  ditto -c -k --sequesterRsrc --keepParent "${PACKAGED_APP_PATH}" "${zip_path}"
}

notarize_zip() {
  local zip_path="$1"

  if [[ -z "${NOTARYTOOL_PROFILE}" ]]; then
    return
  fi

  if [[ "${SIGNING_MODE}" != "developer-id" ]]; then
    echo "Notarization requires SIGNING_MODE=developer-id." >&2
    exit 1
  fi

  echo "Submitting zip for notarization..."
  xcrun notarytool submit "${zip_path}" --keychain-profile "${NOTARYTOOL_PROFILE}" --wait
  echo "Stapling notarization ticket..."
  xcrun stapler staple "${PACKAGED_APP_PATH}"
}

main() {
  require_command xcodebuild
  require_command codesign
  require_command ditto
  require_file "${PROJECT_PATH}"
  require_file "${WHISPER_XCFRAMEWORK_PATH}"

  case "${SIGNING_MODE}" in
    adhoc|developer-id|unsigned)
      ;;
    *)
      echo "Unsupported SIGNING_MODE=${SIGNING_MODE}. Use adhoc, developer-id, or unsigned." >&2
      exit 1
      ;;
  esac

  clean_output
  build_release_app
  copy_app_bundle

  case "${SIGNING_MODE}" in
    adhoc)
      sign_app_bundle "-"
      ;;
    developer-id)
      if [[ -z "${DEVELOPER_ID_APPLICATION}" ]]; then
        echo "DEVELOPER_ID_APPLICATION is required for SIGNING_MODE=developer-id." >&2
        exit 1
      fi

      sign_app_bundle "${DEVELOPER_ID_APPLICATION}" --options runtime
      ;;
    unsigned)
      echo "Leaving app bundle unsigned."
      ;;
  esac

  local marketing_version
  local build_number
  local artifact_stem
  local zip_path

  marketing_version="$(resolve_build_setting MARKETING_VERSION)"
  build_number="$(resolve_build_setting CURRENT_PROJECT_VERSION)"
  artifact_stem="${APP_NAME}-${marketing_version}-${build_number}-macos"
  zip_path="${OUTPUT_DIR}/${artifact_stem}.zip"

  package_zip "${zip_path}"
  notarize_zip "${zip_path}"

  if [[ -n "${NOTARYTOOL_PROFILE}" ]]; then
    package_zip "${zip_path}"
  fi

  echo
  echo "Artifact ready:"
  echo "  App: ${PACKAGED_APP_PATH}"
  echo "  Zip: ${zip_path}"

  if [[ "${SIGNING_MODE}" != "developer-id" ]]; then
    echo
    echo "This build is not Developer ID signed and notarized."
    echo "Recipients may need to right-click the app and choose Open."
  fi
}

main "$@"
