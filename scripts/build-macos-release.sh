#!/usr/bin/env bash
# Builds a ready-to-install macOS SmartTube.app bundle and packages BOTH:
#   1. releases/SmartTube-macOS.app.zip  (BoringNotch-style: unzip -> drag to /Applications)
#   2. releases/SmartTube-macOS.dmg      (Drag-and-drop DMG with /Applications shortcut)
#
# Works on fresh clones and CI with no Apple Developer certificate required (ad-hoc signed).

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${SMARTTUBE_RELEASE_DIR:-$ROOT_DIR/releases}"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/smarttube-macos-build.XXXXXX")"
DERIVED_DATA="$WORK_DIR/DerivedData"

CREATED_SECRETS=0
CREATED_PLIST=0

cleanup() {
    if [[ "$CREATED_SECRETS" -eq 1 ]]; then
        rm -f "$ROOT_DIR/SmartTubeApp/Config/Secrets.xcconfig"
    fi
    if [[ "$CREATED_PLIST" -eq 1 ]]; then
        rm -f "$ROOT_DIR/SmartTubeApp/SmartTubeApp/GoogleService-Info.plist"
    fi
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "error: macOS (.app / .dmg) compilation requires macOS with Xcode installed." >&2
    exit 1
fi

echo "==> Preparing build configuration..."
if [[ ! -f "$ROOT_DIR/SmartTubeApp/Config/Secrets.xcconfig" ]]; then
    cp "$ROOT_DIR/SmartTubeApp/Config/Secrets.xcconfig.example" \
       "$ROOT_DIR/SmartTubeApp/Config/Secrets.xcconfig"
    CREATED_SECRETS=1
fi

if [[ ! -f "$ROOT_DIR/SmartTubeApp/SmartTubeApp/GoogleService-Info.plist" ]]; then
    # Syntactically valid placeholder IDs so build-time scripts succeed;
    # AppEntry.swift automatically skips FirebaseApp.configure() when API_KEY starts with YOUR_.
    sed \
        -e 's|com.your.bundle.id|com.void.smarttube.app|g' \
        -e 's|1:YOUR_SENDER_ID:ios:YOUR_GOOGLE_APP_ID|1:000000000000:ios:0000000000000000|g' \
        "$ROOT_DIR/SmartTubeApp/SmartTubeApp/GoogleService-Info.plist.example" \
        > "$ROOT_DIR/SmartTubeApp/SmartTubeApp/GoogleService-Info.plist"
    CREATED_PLIST=1
fi

APP_BUNDLE=""

echo "==> Attempting primary Xcode workspace macOS Release build..."
if xcodebuild build \
    -workspace "$ROOT_DIR/SmartTube.xcworkspace" \
    -scheme SmartTube \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -derivedDataPath "$DERIVED_DATA" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    DEVELOPMENT_TEAM="" \
    > "$WORK_DIR/xcodebuild-workspace.log" 2>&1; then
    CANDIDATE="$DERIVED_DATA/Build/Products/Release/SmartTube.app"
    if [[ -d "$CANDIDATE" ]]; then
        APP_BUNDLE="$CANDIDATE"
        echo "==> Workspace build succeeded: $APP_BUNDLE"
    fi
fi

# Fallback: if the shared SmartTube.xcscheme's iOS-only widget BuildActionEntry prevents
# a generic/platform=macOS scheme build, compile SmartTube for macOS cleanly via XCBuild
# against a temporary macOS host package wrapping SmartTubeApp/Sources/AppEntry.swift.
if [[ -z "$APP_BUNDLE" ]]; then
    echo "==> Shared scheme includes iOS widget target; building standalone macOS host via XCBuild..."
    HOST_PKG="$WORK_DIR/SmartTubeMacHost"
    mkdir -p "$HOST_PKG/Sources"
    cp "$ROOT_DIR/SmartTubeApp/Sources/AppEntry.swift" "$HOST_PKG/Sources/AppEntry.swift"

    cat > "$HOST_PKG/Package.swift" <<EOF
// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SmartTubeMacHost",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "$ROOT_DIR/SmartTubeIOS"),
        .package(url: "https://github.com/firebase/firebase-ios-sdk", from: "12.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "SmartTube",
            dependencies: [
                .product(name: "SmartTubeIOS", package: "SmartTubeIOS"),
                .product(name: "SmartTubeIOSCore", package: "SmartTubeIOSCore"),
                .product(name: "FirebaseCore", package: "firebase-ios-sdk"),
                .product(name: "FirebaseCrashlytics", package: "firebase-ios-sdk"),
            ],
            path: "Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
EOF

    # Fix package name reference for SmartTubeIOSCore (both products live in package "SmartTubeIOS")
    python3 - <<PY
p = "$HOST_PKG/Package.swift"
with open(p, "r") as f:
    s = f.read()
s = s.replace('package: "SmartTubeIOSCore"', 'package: "SmartTubeIOS"')
with open(p, "w") as f:
    f.write(s)
PY

    HOST_DERIVED="$WORK_DIR/HostDerivedData"
    if ! (
        cd "$HOST_PKG"
        xcodebuild build \
            -scheme SmartTube \
            -configuration Release \
            -destination "generic/platform=macOS" \
            -derivedDataPath "$HOST_DERIVED" \
            CODE_SIGNING_ALLOWED=NO \
            CODE_SIGNING_REQUIRED=NO \
            > "$WORK_DIR/xcodebuild-host.log" 2>&1
    ); then
        echo "==> Primary workspace log errors (if any):"
        grep -E "error:" "$WORK_DIR/xcodebuild-workspace.log" | head -30 || true
        echo "==> Host macOS build log errors:"
        grep -E "error:" "$WORK_DIR/xcodebuild-host.log" | head -40 || true
        if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
            grep -E "error:" "$WORK_DIR/xcodebuild-host.log" | head -20 | while IFS= read -r line; do
                echo "::error::$line"
            done
        fi
        tail -80 "$WORK_DIR/xcodebuild-host.log"
        exit 65
    fi

    PRODUCTS_DIR="$HOST_DERIVED/Build/Products/Release"
    BIN_PATH="$PRODUCTS_DIR/SmartTube"
    if [[ ! -f "$BIN_PATH" ]]; then
        echo "error: compiled SmartTube binary not found at $BIN_PATH" >&2
        exit 1
    fi

    ASSEMBLED_APP="$WORK_DIR/Assembled/SmartTube.app"
    mkdir -p "$ASSEMBLED_APP/Contents/MacOS" "$ASSEMBLED_APP/Contents/Resources"
    cp "$BIN_PATH" "$ASSEMBLED_APP/Contents/MacOS/SmartTube"
    chmod +x "$ASSEMBLED_APP/Contents/MacOS/SmartTube"

    # Copy all SwiftPM resource bundles (e.g. SmartTubeIOS_SmartTubeIOS.bundle)
    for bundle in "$PRODUCTS_DIR"/*.bundle; do
        if [[ -d "$bundle" ]]; then
            cp -R "$bundle" "$ASSEMBLED_APP/Contents/Resources/"
        fi
    done

    # Copy any dynamically linked frameworks if produced
    if [[ -d "$PRODUCTS_DIR/PackageFrameworks" ]]; then
        mkdir -p "$ASSEMBLED_APP/Contents/Frameworks"
        for fw in "$PRODUCTS_DIR/PackageFrameworks"/*.framework; do
            if [[ -d "$fw" ]]; then
                cp -R "$fw" "$ASSEMBLED_APP/Contents/Frameworks/"
            fi
        done
        install_name_tool -add_rpath "@executable_path/../Frameworks" \
            "$ASSEMBLED_APP/Contents/MacOS/SmartTube" 2>/dev/null || true
    fi

    # Compile Assets.xcassets (AppIcon.icns + Assets.car) for macOS
    ASSETS_PATH="$ROOT_DIR/SmartTubeApp/SmartTubeApp/Assets.xcassets"
    if [[ -d "$ASSETS_PATH" ]]; then
        xcrun actool "$ASSETS_PATH" \
            --compile "$ASSEMBLED_APP/Contents/Resources" \
            --platform macosx \
            --minimum-deployment-target 14.0 \
            --app-icon AppIcon \
            --output-partial-info-plist "$WORK_DIR/assetcatalog-info.plist" \
            > /dev/null || true
    fi

    # Render Info.plist from Info-macOS.plist with concrete bundle values
    sed \
        -e 's|\$(DEVELOPMENT_LANGUAGE)|en|g' \
        -e 's|\$(EXECUTABLE_NAME)|SmartTube|g' \
        -e 's|\$(PRODUCT_BUNDLE_IDENTIFIER)|com.void.smarttube.app|g' \
        -e 's|\$(PRODUCT_NAME)|SmartTube|g' \
        -e 's|\$(MARKETING_VERSION)|5.1|g' \
        -e 's|\$(CURRENT_PROJECT_VERSION)|24|g' \
        "$ROOT_DIR/SmartTubeApp/SmartTubeApp/Info-macOS.plist" \
        > "$ASSEMBLED_APP/Contents/Info.plist"

    # Ensure AppIcon is registered in Info.plist
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" \
        "$ASSEMBLED_APP/Contents/Info.plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string AppIcon" \
        "$ASSEMBLED_APP/Contents/Info.plist" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Add :LSMinimumSystemVersion string 14.0" \
        "$ASSEMBLED_APP/Contents/Info.plist" 2>/dev/null || true

    printf "APPL????" > "$ASSEMBLED_APP/Contents/PkgInfo"
    APP_BUNDLE="$ASSEMBLED_APP"
fi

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
