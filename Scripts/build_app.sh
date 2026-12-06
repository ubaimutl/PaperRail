#!/bin/zsh
set -euo pipefail

PD="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
LUA_SRC="${PAPERRAIL_LUA_SOURCE:-$PD/Vendor/Lua}"
BUILD="$PD/build"
MODULE_CACHE="${PAPERRAIL_MODULE_CACHE:-$BUILD/module-cache}"
DIST="$PD/dist"
APP="$DIST/PaperRail.app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$PD/Resources/Info.plist")
DMG="$DIST/PaperRail-$version-universal.dmg"

if [[ ! -f "$LUA_SRC/lua.h" || ! -f "$LUA_SRC/lobjectivec_exceptions.m" ]]; then
    print -u2 "Lua sources are missing. Restore Vendor/Lua or set PAPERRAIL_LUA_SOURCE."
    exit 1
fi

OBJC_FILES=(
    "$PD/Core/PDTypes.m"
    "$PD/Core/PDSkyLight.m"
    "$PD/Core/PDConflictDetector.m"
    "$PD/Core/PDConfigStore.m"
    "$PD/Core/PDAXWorker.m"
    "$PD/Engine/PDStripSpace.m"
    "$PD/Engine/PDDisplayLinkDriver.m"
    "$PD/Engine/PDWindowWatcher.m"
    "$PD/Engine/PDTilingEngine.m"
    "$PD/Input/PDInputManager.m"
    "$PD/Overlay/PDFocusIndicator.m"
    "$PD/LuaBridge/PDLuaBridge.m"
)

mkdir -p "$DIST"
for architecture in x86_64 arm64; do
    arch_build="$BUILD/$architecture"
    mkdir -p "$arch_build/lua" "$arch_build/core"

    echo "==> Building bundled Lua 5.4.7 ($architecture)..."
    for f in lapi lauxlib lbaselib lcode lcorolib lctype ldblib ldebug ldo ldump lfunc lgc linit liolib llex lmathlib lmem loadlib lobject lopcodes loslib lparser lstate lstring lstrlib ltable ltablib ltm lundump lutf8lib lvm lzio; do
        clang -O2 -arch "$architecture" -mmacosx-version-min=14.0 -DLUA_USE_MACOSX -I"$LUA_SRC" -c "$LUA_SRC/$f.c" -o "$arch_build/lua/$f.o"
    done
    clang -O2 -arch "$architecture" -mmacosx-version-min=14.0 -I"$LUA_SRC" -c "$LUA_SRC/lobjectivec_exceptions.m" -o "$arch_build/lua/lobjectivec_exceptions.o"
    ar rcs "$arch_build/liblua54.a" "$arch_build/lua/"*.o

    echo "==> Building PaperRailCore ($architecture)..."
    OBJ_LIST=()
    for src in "${OBJC_FILES[@]}"; do
        base=$(basename "$src" .m)
        obj="$arch_build/core/$base.o"
        clang -O3 -arch "$architecture" -mmacosx-version-min=14.0 -fobjc-arc -Wall -Wextra -Wno-unused-parameter \
            -I"$PD/Core" -I"$PD/Engine" -I"$PD/Input" -I"$PD/Overlay" -I"$PD/LuaBridge" -I"$LUA_SRC" \
            -c "$src" -o "$obj"
        OBJ_LIST+=("$obj")
    done
    libtool -static -o "$arch_build/libpaperrail_core.a" "${OBJ_LIST[@]}"

    echo "==> Building SwiftUI + AppKit application binary ($architecture)..."
    swiftc -module-cache-path "$MODULE_CACHE" -O -whole-module-optimization -target ${architecture}-apple-macosx14.0 \
        -Xlinker -dead_strip \
        -import-objc-header "$PD/UI/PaperRail-Bridging-Header.h" \
        -I "$PD/Core" -I "$PD/Engine" -I "$PD/Input" -I "$PD/Overlay" -I "$PD/LuaBridge" -I "$LUA_SRC" \
        "$PD/UI/PaperRailModel.swift" \
        "$PD/UI/AppearancePreviewView.swift" \
        "$PD/UI/ShortcutRecorderView.swift" \
        "$PD/UI/SettingsView.swift" \
        "$PD/UI/AppDelegate.swift" \
        "$PD/UI/main.swift" \
        "$arch_build/libpaperrail_core.a" \
        "$arch_build/liblua54.a" \
        -framework Cocoa -framework SwiftUI -framework Carbon -framework CoreGraphics \
        -framework CoreVideo -framework QuartzCore -framework ApplicationServices \
        -framework ServiceManagement -lm \
        -o "$arch_build/PaperRail"
    strip -x "$arch_build/PaperRail"
done

lipo -create "$BUILD/x86_64/PaperRail" "$BUILD/arm64/PaperRail" -output "$BUILD/PaperRail"
lipo "$BUILD/PaperRail" -verify_arch x86_64 arm64

echo "==> Generating PaperRail.icns and assembling PaperRail.app bundle..."
ICONSET="$BUILD/PaperRail.iconset"
MASTER_PNG="$BUILD/PaperRail_1024.png"
rm -rf "$ICONSET" "$APP" "$MASTER_PNG"
mkdir -p "$ICONSET"
swift -module-cache-path "$MODULE_CACHE" "$PD/Scripts/generate_icon.swift" "$MASTER_PNG"
sips -z 16 16     "$MASTER_PNG" --out "$ICONSET/icon_16x16.png" >/dev/null
sips -z 32 32     "$MASTER_PNG" --out "$ICONSET/icon_16x16@2x.png" >/dev/null
sips -z 32 32     "$MASTER_PNG" --out "$ICONSET/icon_32x32.png" >/dev/null
sips -z 64 64     "$MASTER_PNG" --out "$ICONSET/icon_32x32@2x.png" >/dev/null
sips -z 128 128   "$MASTER_PNG" --out "$ICONSET/icon_128x128.png" >/dev/null
sips -z 256 256   "$MASTER_PNG" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
sips -z 256 256   "$MASTER_PNG" --out "$ICONSET/icon_256x256.png" >/dev/null
sips -z 512 512   "$MASTER_PNG" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
sips -z 512 512   "$MASTER_PNG" --out "$ICONSET/icon_512x512.png" >/dev/null
cp "$MASTER_PNG" "$ICONSET/icon_512x512@2x.png"
python3 "$PD/Scripts/make_icns.py" "$ICONSET" "$BUILD/PaperRail.icns"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/PaperRail" "$APP/Contents/MacOS/PaperRail"
chmod +x "$APP/Contents/MacOS/PaperRail"
cp "$PD/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$BUILD/PaperRail.icns" "$APP/Contents/Resources/PaperRail.icns"
cp "$PD/Resources/THIRD_PARTY_LICENSES.txt" "$APP/Contents/Resources/THIRD_PARTY_LICENSES.txt"

bundle_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")
codesign --force --sign - --identifier "$bundle_id" "$APP"
codesign --verify --strict --all-architectures "$APP"

if [ "${1:-}" != "--skip-dmg" ]; then
    echo "==> Staging universal DMG..."
    DMG_STAGE="$BUILD/dmg_stage"
    rm -rf "$DMG_STAGE"
    mkdir -p "$DMG_STAGE"
    ditto "$APP" "$DMG_STAGE/PaperRail.app"
    ln -s /Applications "$DMG_STAGE/Applications"
    hdiutil create -volname "PaperRail" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG"
    ls -lh "$DMG"
fi

echo "==> Build complete!"
file "$APP/Contents/MacOS/PaperRail"
codesign -dvv "$APP" 2>&1 | grep -E 'Identifier=|Format=|Signature='
