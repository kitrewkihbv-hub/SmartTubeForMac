#!/usr/bin/env bash
# Builds a native Universal macOS SmartTube.app bundle and packages BOTH:
#   1. releases/SmartTube-macOS.app.zip  (BoringNotch-style: unzip -> drag to /Applications)
#   2. releases/SmartTube-macOS.dmg      (Drag-and-drop DMG with /Applications shortcut)
#
# Works on both Xcode 16 (macOS Sonoma/Sequoia) and Xcode 26+ with no Apple Developer
# certificate required (clean ad-hoc signature ready for /Applications).

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${SMARTTUBE_RELEASE_DIR:-$ROOT_DIR/releases}"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/smarttube-macos-build.XXXXXX")"
DERIVED_DATA="${SMARTTUBE_DERIVED_DATA:-$WORK_DIR/DerivedData}"

cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "error: macOS (.app / .dmg) compilation requires macOS with Xcode installed." >&2
    exit 1
fi

if ! command -v xcodegen >/dev/null 2>&1; then
    if command -v brew >/dev/null 2>&1; then
        echo "==> Installing xcodegen via Homebrew..."
        brew install xcodegen
    else
        echo "error: xcodegen is required (install via 'brew install xcodegen')." >&2
        exit 1
    fi
fi

# Detect Xcode major version: upstream InnerTubeAPI+VideoRenderers relies on Xcode 26's
# Swift 6.2 region-based isolation; on Xcode 16 (Swift 6.0/6.1), stage a clean copy of
# SmartTubeIOS in Swift 5 language mode so strict-concurrency false positives don't abort.
XCODE_MAJOR="$(xcodebuild -version | awk '/Xcode/ { split($2, v, "."); print v[1]; exit }')"
PACKAGE_DIR="$ROOT_DIR/SmartTubeIOS"
HOST_SWIFT_VERSION="6.0"

if [[ "${XCODE_MAJOR:-16}" -lt 26 ]]; then
    echo "==> Xcode ${XCODE_MAJOR} detected (< 26); staging SmartTubeIOS with Swift 5 concurrency compatibility..."
    PACKAGE_DIR="$WORK_DIR/SmartTubeIOS"
    rsync -a --exclude '.build' "$ROOT_DIR/SmartTubeIOS/" "$PACKAGE_DIR/"
    python3 - <<PY
p = "$PACKAGE_DIR/Package.swift"
with open(p, "r") as f:
    s = f.read()
s = s.replace(".swiftLanguageMode(.v6)", ".swiftLanguageMode(.v5)")
with open(p, "w") as f:
    f.write(s)
PY
    HOST_SWIFT_VERSION="5.0"
fi

echo "==> Generating dedicated macOS application project (SmartTube.app)..."
MAC_STAGE="$WORK_DIR/MacApp"
mkdir -p "$MAC_STAGE/Sources"
cp "$ROOT_DIR/SmartTubeApp/Sources/AppEntry.swift" "$MAC_STAGE/Sources/AppEntry.swift"
cp "$ROOT_DIR/SmartTubeApp/SmartTubeApp/Info-macOS.plist" "$MAC_STAGE/Info.plist"
cp -R "$ROOT_DIR/SmartTubeApp/SmartTubeApp/Assets.xcassets" "$MAC_STAGE/Assets.xcassets"

# Register AppIcon in Info.plist so Finder and /Applications display the macOS icon
/usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" "$MAC_STAGE/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$MAC_STAGE/Info.plist" 2>/dev/null || true

cat > "$MAC_STAGE/project.yml" <<EOF
name: SmartTubeMacBuild
options:
  deploymentTarget:
    macOS: "14.0"
packages:
  SmartTubeIOS:
    path: "$PACKAGE_DIR"
  Firebase:
    url: https://github.com/firebase/firebase-ios-sdk
    from: 12.0.0
targets:
  SmartTube:
    type: application
    platform: macOS
    sources:
      - path: Sources
      - path: Assets.xcassets
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.void.smarttube.app
        PRODUCT_NAME: SmartTube
        MARKETING_VERSION: "5.1"
        CURRENT_PROJECT_VERSION: "24"
        GENERATE_INFOPLIST_FILE: NO
        INFOPLIST_FILE: Info.plist
        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon
        ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME: AccentColor
        SWIFT_VERSION: "$HOST_SWIFT_VERSION"
        ENABLE_HARDENED_RUNTIME: NO
    dependencies:
      - package: SmartTubeIOS
        product: SmartTubeIOS
      - package: SmartTubeIOS
        product: SmartTubeIOSCore
      - package: Firebase
        product: FirebaseCore
      - package: Firebase
        product: FirebaseCrashlytics
EOF

(
    cd "$MAC_STAGE"
    xcodegen generate
)

ARCHS_VALUE="${SMARTTUBE_ARCHS:-arm64 x86_64}"
echo "==> Building Release SmartTube.app (ARCHS: $ARCHS_VALUE)..."
BUILD_LOG="$WORK_DIR/xcodebuild-macos.log"
if ! xcodebuild build \
    -project "$MAC_STAGE/SmartTubeMacBuild.xcodeproj" \
    -scheme SmartTube \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -derivedDataPath "$DERIVED_DATA" \
    ARCHS="$ARCHS_VALUE" \
    ONLY_ACTIVE_ARCH=NO \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    DEVELOPMENT_TEAM="" \
    > "$BUILD_LOG" 2>&1; then
    echo "==> xcodebuild failed; compiler errors:"
    grep -E "error:" "$BUILD_LOG" | head -40 || true
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
        grep -E "error:" "$BUILD_LOG" | head -25 | while IFS= read -r line; do
            echo "::error::$line"
        done
    fi
    tail -100 "$BUILD_LOG"
    exit 65
fi

APP_BUNDLE="$DERIVED_DATA/Build/Products/Release/SmartTube.app"
if [[ ! -d "$APP_BUNDLE" ]]; then
    APP_BUNDLE="$(find "$DERIVED_DATA/Build/Products" -maxdepth 3 -name "SmartTube.app" -type d | head -1)"
fi

if [[ -z "$APP_BUNDLE" || ! -d "$APP_BUNDLE" ]]; then
    echo "error: SmartTube.app was not found in DerivedData after build." >&2
    if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
        echo "::error::SmartTube.app was not found in DerivedData after build."
    fi
    exit 1
fi

echo "==> Built app bundle: $APP_BUNDLE"

# Stage clean final SmartTube.app and ad-hoc sign WITHOUT provisioning-restricted entitlements
# so macOS AMFI / Gatekeeper never SIGKILLs the app when launched from /Applications.
FINAL_STAGE="$WORK_DIR/FinalStage"
mkdir -p "$FINAL_STAGE"
cp -R "$APP_BUNDLE" "$FINAL_STAGE/SmartTube.app"
xattr -cr "$FINAL_STAGE/SmartTube.app" || true

echo "==> Ad-hoc signing SmartTube.app for direct /Applications installation..."
ADHOC_ENTITLEMENTS="$WORK_DIR/adhoc-entitlements.plist"
cat > "$ADHOC_ENTITLEMENTS" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.network.client</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - --entitlements "$ADHOC_ENTITLEMENTS" "$FINAL_STAGE/SmartTube.app"
codesign --verify --deep --strict "$FINAL_STAGE/SmartTube.app"

mkdir -p "$OUT_DIR"
ZIP_PATH="$OUT_DIR/SmartTube-macOS.app.zip"
DMG_PATH="$OUT_DIR/SmartTube-macOS.dmg"
rm -f "$ZIP_PATH" "$DMG_PATH"

echo "==> Creating BoringNotch-style app archive: $ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$FINAL_STAGE/SmartTube.app" "$ZIP_PATH"

echo "==> Creating drag-to-Applications disk image: $DMG_PATH"
DMG_ROOT="$WORK_DIR/DMGRoot"
mkdir -p "$DMG_ROOT"
cp -R "$FINAL_STAGE/SmartTube.app" "$DMG_ROOT/SmartTube.app"
ln -s /Applications "$DMG_ROOT/Applications"

cat > "$DMG_ROOT/First Launch Note.txt" <<'EOF'
SmartTube for macOS (Morphe Edition)
====================================

1. Drag SmartTube.app into the Applications folder.
2. Because this open-source build is ad-hoc signed (like BoringNotch), on first launch
   macOS may show an "unidentified developer" prompt.
   To open immediately, run in Terminal:

       xattr -cr /Applications/SmartTube.app

   Or go to System Settings -> Privacy & Security -> click "Open Anyway".
EOF

hdiutil create \
    -volname "SmartTube" \
    -srcfolder "$DMG_ROOT" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

(
    cd "$OUT_DIR"
    shasum -a 256 "SmartTube-macOS.app.zip" "SmartTube-macOS.dmg" > SHA256SUMS.txt
)

echo ""
echo "==> Packaging complete!"
ls -lh "$ZIP_PATH" "$DMG_PATH" "$OUT_DIR/SHA256SUMS.txt"
