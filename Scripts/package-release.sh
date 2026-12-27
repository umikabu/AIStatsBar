#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
VERSION_FILE="${PROJECT_ROOT}/VERSION"

if [[ -f "${VERSION_FILE}" ]]; then
    APP_VERSION="$(tr -d '[:space:]' < "${VERSION_FILE}")"
fi
APP_VERSION="${APP_VERSION:-1.0.0}"
ARCH="arm64"
# Exported so build-app.sh never picks a personal development certificate for a public build.
export SIGN_IDENTITY="${SIGN_IDENTITY:--}"
NOTARIZE="${NOTARIZE:-0}"

export DIST_DIR="${DIST_DIR:-${PROJECT_ROOT}/dist}"
APP_DIR="${DIST_DIR}/AIStatsBar.app"
RELEASE_DIR="${DIST_DIR}/release"
ZIP_NAME="AIStatsBar-${APP_VERSION}-${ARCH}.zip"
DMG_NAME="AIStatsBar-${APP_VERSION}-${ARCH}.dmg"
ZIP_PATH="${RELEASE_DIR}/${ZIP_NAME}"
DMG_PATH="${RELEASE_DIR}/${DMG_NAME}"
CHECKSUM_PATH="${RELEASE_DIR}/SHA256SUMS.txt"

TMP_DMG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/AIStatsBarDMG.XXXXXX")"
cleanup() {
    rm -rf "${TMP_DMG_DIR}"
}
trap cleanup EXIT

cd "${PROJECT_ROOT}"

echo "Validating parametric catalog..."
python3 "${SCRIPT_DIR}/validate-catalog.py"

echo "Building app bundle..."
"${SCRIPT_DIR}/build-app.sh"

if [[ ! -d "${APP_DIR}" ]]; then
    echo "Error: Expected app bundle at ${APP_DIR}" >&2
    exit 1
fi

rm -rf "${RELEASE_DIR}"
mkdir -p "${RELEASE_DIR}"

echo "Creating release ZIP (${ZIP_NAME})..."
ditto -c -k --keepParent "${APP_DIR}" "${ZIP_PATH}"

echo "Creating release DMG (${DMG_NAME})..."
DMG_STAGE="${TMP_DMG_DIR}/stage"
mkdir -p "${DMG_STAGE}"
ditto "${APP_DIR}" "${DMG_STAGE}/AIStatsBar.app"
ln -s /Applications "${DMG_STAGE}/Applications"
hdiutil create \
    -volname "AIStatsBar" \
    -srcfolder "${DMG_STAGE}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}" >/dev/null

if [[ "${SIGN_IDENTITY}" != "-" ]] && command -v codesign >/dev/null 2>&1; then
    codesign --force --timestamp --sign "${SIGN_IDENTITY}" "${DMG_PATH}"
fi

if [[ "${NOTARIZE}" == "1" ]]; then
    if [[ "${SIGN_IDENTITY}" == "-" ]]; then
        echo "Error: NOTARIZE=1 requires a Developer ID SIGN_IDENTITY (not ad-hoc '-')." >&2
        exit 1
    fi
    echo "Submitting ${DMG_NAME} for Apple Notarization..."
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        xcrun notarytool submit "${DMG_PATH}" --keychain-profile "${NOTARY_PROFILE}" --wait
    elif [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APPLE_APP_PASSWORD:-}" ]]; then
        xcrun notarytool submit "${DMG_PATH}" \
            --apple-id "${APPLE_ID}" \
            --team-id "${APPLE_TEAM_ID}" \
            --password "${APPLE_APP_PASSWORD}" \
            --wait
    else
        echo "Error: Set NOTARY_PROFILE or APPLE_ID + APPLE_TEAM_ID + APPLE_APP_PASSWORD when NOTARIZE=1." >&2
        exit 1
    fi

    echo "Stapling notarization ticket to .app and .dmg..."
    xcrun stapler staple "${APP_DIR}"
    xcrun stapler staple "${DMG_PATH}"

    echo "Rebuilding ZIP with stapled .app..."
    rm -f "${ZIP_PATH}"
    ditto -c -k --keepParent "${APP_DIR}" "${ZIP_PATH}"

    echo "Verifying Gatekeeper assessment..."
    spctl --assess --type execute -vv "${APP_DIR}"
fi

(
    cd "${RELEASE_DIR}"
    shasum -a 256 "${DMG_NAME}" "${ZIP_NAME}" > "$(basename "${CHECKSUM_PATH}")"
)

DMG_SHA256="$(awk -v name="${DMG_NAME}" '$2 == name { print $1 }' "${CHECKSUM_PATH}")"
echo "Release artifacts created in ${RELEASE_DIR}:"
cat "${CHECKSUM_PATH}"
echo "DMG_SHA256=${DMG_SHA256}"
