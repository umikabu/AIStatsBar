#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="AIStatsBar"
EXECUTABLE_NAME="AIStatsBarApp"
CLI_EXECUTABLE_NAME="aistatsbar-cli"
VERSION_FILE="${PROJECT_ROOT}/VERSION"
if [[ -f "${VERSION_FILE}" ]]; then
    APP_VERSION="$(tr -d '[:space:]' < "${VERSION_FILE}")"
fi
APP_VERSION="${APP_VERSION:-1.0.0}"
BUNDLE_SHORT_VERSION="${APP_VERSION%%-*}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git -C "${PROJECT_ROOT}" rev-list --count HEAD 2>/dev/null || echo 100)}"
GITHUB_REPO="${GITHUB_REPO:-umikabu/AIStatsBar}"
REPOSITORY_URL="${AI_STATS_BAR_REPOSITORY_URL:-https://github.com/${GITHUB_REPO}}"
CATALOG_URL="${AI_STATS_BAR_CATALOG_URL:-https://raw.githubusercontent.com/${GITHUB_REPO}/main/Sources/AIStatsBarCore/Resources/catalog.json}"
RELEASES_API_URL="${AI_STATS_BAR_RELEASES_API_URL:-https://api.github.com/repos/${GITHUB_REPO}/releases/latest}"
# macOS ties permissions to the signature. An ad-hoc one changes with every build, so each new build would
# ask for everything again; use the certificate on this Mac when there is one.
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | awk '/Developer ID Application|Apple Development/ && !found { print $2; found = 1 }')"
fi
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
BUNDLE_IDENTIFIER="${BUNDLE_IDENTIFIER:-com.umikabu.aistatsbar}"
FOLDER_USAGE="AIStatsBar reads the branches and commits of your AI projects in this folder."
ENTITLEMENTS_FILE="${ENTITLEMENTS_FILE:-}"
DIST_DIR="${DIST_DIR:-${PROJECT_ROOT}/dist}"
APP_DIR="${DIST_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"
TMP_ICONSET="$(mktemp -d "${TMPDIR:-/tmp}/AIStatsBarIcon.XXXXXX")/AppIcon.iconset"

cleanup() {
    rm -rf "$(dirname "${TMP_ICONSET}")"
}
trap cleanup EXIT

cd "${PROJECT_ROOT}"

echo "Building ${EXECUTABLE_NAME} & ${CLI_EXECUTABLE_NAME} (release)..."
# Swift 6.4 swiftbuild invokes clang without SDKROOT/isysroot, stamping LC_BUILD_VERSION.sdk as 14.0
# instead of the active macOS SDK and disabling macOS 26+ Liquid Glass and native popover resizing.
MACOS_SDK_PATH="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
SDK_LINK_FLAGS=()
if [[ -n "${MACOS_SDK_PATH}" ]]; then
    SDK_LINK_FLAGS=(-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "${MACOS_SDK_PATH}")
fi
swift build -c release -Xswiftc -Osize -Xlinker -dead_strip ${SDK_LINK_FLAGS[@]+"${SDK_LINK_FLAGS[@]}"} --product "${EXECUTABLE_NAME}"
swift build -c release -Xswiftc -Osize -Xlinker -dead_strip ${SDK_LINK_FLAGS[@]+"${SDK_LINK_FLAGS[@]}"} --product "${CLI_EXECUTABLE_NAME}"

BIN_DIR="$(swift build -c release ${SDK_LINK_FLAGS[@]+"${SDK_LINK_FLAGS[@]}"} --show-bin-path)"
BUILT_BINARY="${BIN_DIR}/${EXECUTABLE_NAME}"
BUILT_CLI="${BIN_DIR}/${CLI_EXECUTABLE_NAME}"

if [[ ! -x "${BUILT_BINARY}" ]]; then
    echo "Error: Built binary not found at ${BUILT_BINARY}" >&2
    exit 1
fi
if [[ ! -x "${BUILT_CLI}" ]]; then
    echo "Error: Built CLI binary not found at ${BUILT_CLI}" >&2
    exit 1
fi

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BUILT_BINARY}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
chmod +x "${MACOS_DIR}/${EXECUTABLE_NAME}"

cp "${BUILT_CLI}" "${MACOS_DIR}/${CLI_EXECUTABLE_NAME}"
chmod +x "${MACOS_DIR}/${CLI_EXECUTABLE_NAME}"

# Bundle official provider PNG icons for direct Bundle.main loading (downsampled to 96px max)
if [[ -d "${PROJECT_ROOT}/Sources/AIStatsBarApp/Resources/Icons" ]]; then
    cp -R "${PROJECT_ROOT}/Sources/AIStatsBarApp/Resources/Icons" "${RESOURCES_DIR}/Icons"
    /usr/bin/sips -Z 96 "${RESOURCES_DIR}/Icons/"*.png >/dev/null
fi

# Bundle Apple Privacy Manifest
if [[ -f "${PROJECT_ROOT}/Sources/AIStatsBarApp/Resources/PrivacyInfo.xcprivacy" ]]; then
    cp "${PROJECT_ROOT}/Sources/AIStatsBarApp/Resources/PrivacyInfo.xcprivacy" "${RESOURCES_DIR}/PrivacyInfo.xcprivacy"
fi

# Bundle Parametric Catalog JSON for offline startup and Bundle.main loading
if [[ -f "${PROJECT_ROOT}/Sources/AIStatsBarCore/Resources/catalog.json" ]]; then
    cp "${PROJECT_ROOT}/Sources/AIStatsBarCore/Resources/catalog.json" "${RESOURCES_DIR}/catalog.json"
else
    echo "Error: Missing Sources/AIStatsBarCore/Resources/catalog.json" >&2
    exit 1
fi

# Generate AppIcon.icns from Assets/AppIcon.svg via WebKit renderer
echo "Generating AppIcon.icns..."
swift "${SCRIPT_DIR}/generate-app-icon.swift" "${PROJECT_ROOT}/Assets/AppIcon.svg" "${TMP_ICONSET}"
iconutil -c icns "${TMP_ICONSET}" -o "${RESOURCES_DIR}/AppIcon.icns"

cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>AIStatsBarCatalogURL</key>
    <string>${CATALOG_URL}</string>
    <key>AIStatsBarReleaseTag</key>
    <string>${APP_VERSION}</string>
    <key>AIStatsBarReleasesAPIURL</key>
    <string>${RELEASES_API_URL}</string>
    <key>AIStatsBarRepositoryURL</key>
    <string>${REPOSITORY_URL}</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>AIStatsBar</string>
    <key>CFBundleExecutable</key>
    <string>AIStatsBarApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_IDENTIFIER}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>AIStatsBar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${BUNDLE_SHORT_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>ITSAppUsesNonExemptEncryption</key>
    <false/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSDesktopFolderUsageDescription</key>
    <string>${FOLDER_USAGE}</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>${FOLDER_USAGE}</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>${FOLDER_USAGE}</string>
    <key>NSFileProviderDomainUsageDescription</key>
    <string>${FOLDER_USAGE}</string>
    <key>NSNetworkVolumesUsageDescription</key>
    <string>${FOLDER_USAGE}</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>${FOLDER_USAGE}</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 umikabu. All rights reserved.</string>
</dict>
</plist>
PLIST

plutil -lint "${CONTENTS_DIR}/Info.plist" >/dev/null

if [[ -x /usr/bin/strip ]]; then
    echo "Stripping debug symbols..."
    /usr/bin/strip -x "${MACOS_DIR}/${EXECUTABLE_NAME}"
    /usr/bin/strip -x "${MACOS_DIR}/${CLI_EXECUTABLE_NAME}"
fi

if command -v codesign >/dev/null 2>&1; then
    if [[ "${SIGN_IDENTITY}" == "-" ]]; then
        codesign --force --sign - "${MACOS_DIR}/${CLI_EXECUTABLE_NAME}"
        if ! codesign --force --sign - "${APP_DIR}"; then
            echo "Warning: ad-hoc codesign failed; continuing with unsigned bundle." >&2
        fi
    else
        CLI_CODESIGN_ARGS=(--force --options runtime --timestamp --sign "${SIGN_IDENTITY}")
        APP_CODESIGN_ARGS=(--force --options runtime --timestamp --sign "${SIGN_IDENTITY}")
        if [[ -n "${ENTITLEMENTS_FILE}" && -f "${ENTITLEMENTS_FILE}" ]]; then
            CLI_CODESIGN_ARGS+=(--entitlements "${ENTITLEMENTS_FILE}")
            APP_CODESIGN_ARGS+=(--entitlements "${ENTITLEMENTS_FILE}")
        fi
        codesign "${CLI_CODESIGN_ARGS[@]}" "${MACOS_DIR}/${CLI_EXECUTABLE_NAME}"
        codesign "${APP_CODESIGN_ARGS[@]}" "${APP_DIR}"
    fi
    codesign --verify --strict "${APP_DIR}"
else
    echo "Warning: codesign not found; skipping signing." >&2
fi

echo "Packaged app bundle at: ${APP_DIR} (v${APP_VERSION}, build ${BUILD_NUMBER})"
