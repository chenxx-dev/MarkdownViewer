#!/bin/bash
# Copyright © 2026  CHENXX & CHENXX.ORG. All rights reserved.
# CHENXX.ORG 版权所有，全球范围内保留所有权利。
# 项目名称：MarkdownViewer（墨阅）
# 开发人员：Chen Xinxing（陈新兴）
# 创建日期：2026
#
# Licensed under the MIT License.
# See the LICENSE file in the project root for full license text.


set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$PROJECT_DIR"
APP_NAME="MarkdownViewer.app"
APP_DIR="${PROJECT_DIR}/${APP_NAME}"
STAGING_ROOT="${PROJECT_DIR}/.build/package-staging"
STAGING_APP="${STAGING_ROOT}/${APP_NAME}"
CONTENTS_DIR="${STAGING_APP}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

cleanup() {
    rm -rf "${STAGING_ROOT}"
}
trap cleanup EXIT

rm -rf "${STAGING_ROOT}"
mkdir -p "${STAGING_ROOT}"

echo "🔨 Compiling in release mode..."
BUILD_ARGS=(-c release --disable-sandbox -j 1)
SDK_PATH="${MARKDOWNVIEWER_SDK_PATH:-}"
if [ -z "${SDK_PATH}" ] &&
   [ "$(xcode-select -p)" = "/Library/Developer/CommandLineTools" ] &&
   [ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]; then
    SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi
if [ -n "${SDK_PATH}" ]; then
    if [ ! -d "${SDK_PATH}" ]; then
        echo "❌ SDK not found: ${SDK_PATH}" >&2
        exit 1
    fi
    BUILD_ARGS+=(--sdk "${SDK_PATH}")
fi
swift build "${BUILD_ARGS[@]}"
BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"

mkdir -p "${MACOS_DIR}"
mkdir -p "${RESOURCES_DIR}"

cp "${BIN_DIR}/MarkdownViewer" "${MACOS_DIR}/MarkdownViewer"

cp "${PROJECT_DIR}/Info.plist" "${CONTENTS_DIR}/Info.plist"
plutil -lint "${CONTENTS_DIR}/Info.plist"

cp "${PROJECT_DIR}/MarkdownViewer.entitlements" "${CONTENTS_DIR}/MarkdownViewer.entitlements"

if [ -f "${PROJECT_DIR}/AppIcon.icns" ]; then
    cp "${PROJECT_DIR}/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi

BUNDLE_RESOURCES="${BIN_DIR}/MarkdownViewer_MarkdownViewer.bundle"
if [ -d "${BUNDLE_RESOURCES}" ]; then
    echo "📦 Copying SPM resource bundle..."
    cp -R "${BUNDLE_RESOURCES}" "${RESOURCES_DIR}/"
else
    echo "⚠️ Warning: Resource bundle not found at ${BUNDLE_RESOURCES}"
fi

echo "📦 Syncing localizations to root Resources..."
cp -R "${PROJECT_DIR}/Sources/Resources/"*.lproj "${RESOURCES_DIR}/"

echo -n "APPL????" > "${CONTENTS_DIR}/PkgInfo"

cat > "${MACOS_DIR}/mdview" << 'EOF'
DIR="$(cd "$(dirname "$0")" && pwd)"
"${DIR}/MarkdownViewer" "$@"
EOF
chmod +x "${MACOS_DIR}/mdview"

CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:--}"
echo "🔐 Signing app with entitlements..."
codesign --force --deep --sign "${CODE_SIGN_IDENTITY}" \
    --entitlements "${PROJECT_DIR}/MarkdownViewer.entitlements" \
    "${STAGING_APP}"

echo "🔍 Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "${STAGING_APP}"
codesign -d --entitlements - "${STAGING_APP}" >/dev/null

rm -rf "${APP_DIR}"
mv "${STAGING_APP}" "${APP_DIR}"

echo "✅ Successfully packaged: ${APP_DIR}"
echo ""
echo "To install:"
echo "  1. Double-click ${APP_NAME} in Finder to run"
echo "  2. Or drag it to /Applications"
echo ""
echo "CLI usage:"
echo "  open -a '${APP_DIR}' /path/to/file.md"
echo "  # Or create a symlink:"
echo "  ln -sf '${APP_DIR}/Contents/MacOS/mdview' /usr/local/bin/mdview"
echo ""
ls -la "${APP_DIR}"
