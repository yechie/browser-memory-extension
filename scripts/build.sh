#!/bin/zsh
# Builds Browser Memory for Safari, Orion, Chrome and/or Firefox using only the
# Command Line Tools (swiftc + ad-hoc codesign). No Xcode project needed.
#
#   ./scripts/build.sh [safari|orion|chrome|firefox|all] [--open]      (default: all)
#
#   safari  → ~/Applications/Browser Memory.app (containing app + Safari web extension)
#   orion   → native host in ~/Library/Application Support/BrowserMemory,
#             its manifest in Orion's NativeMessagingHosts folder, and the
#             extension in ./dist/orion (load unpacked) + ./dist/browser-memory-orion.zip
#   chrome  → the same native host, its manifest in Chrome's NativeMessagingHosts
#             folder, and the extension in ./dist/chrome (Load unpacked)
#   firefox → the same native host, its manifest in Mozilla's NativeMessagingHosts
#             folder, and the extension in ./dist/firefox + ./dist/browser-memory-firefox.xpi
#
# Compiled bundles are built outside this folder because iCloud-synced folders
# (like Desktop) tag bundles with Finder metadata that codesign refuses.
set -euo pipefail

ROOT=${0:A:h:h}
WHAT="all"; OPEN=0
for arg in "$@"; do
    case $arg in
        safari|orion|chrome|firefox|all) WHAT=$arg ;;
        --open) OPEN=1 ;;
        *) echo "usage: $0 [safari|orion|chrome|firefox|all] [--open]" >&2; exit 64 ;;
    esac
done

MIN_OS="13.0"
TARGET="$(uname -m)-apple-macos$MIN_OS"
BUILD="$HOME/Library/Caches/browser-memory-build"
mkdir -p "$BUILD"

[[ -f "$ROOT/extension/images/toolbar-high-32.png" ]] || python3 "$ROOT/scripts/make-icons.py" "$ROOT/extension/images"

# ─────────────────────────────── Safari ───────────────────────────────
build_safari() {
    local APP_NAME="Browser Memory"
    local APP_ID="local.browsermemory.app"
    local EXT_ID="$APP_ID.extension"
    local INSTALL_DIR="$HOME/Applications"
    local APP="$BUILD/$APP_NAME.app"
    local APPEX="$APP/Contents/PlugIns/$APP_NAME Extension.appex"

    echo "━━ Safari"
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APPEX/Contents/MacOS" "$APPEX/Contents/Resources"

    echo "→ Compiling app"
    swiftc -O -target "$TARGET" -parse-as-library -module-name BrowserMemory \
        -framework SafariServices \
        "$ROOT/native/App.swift" -o "$APP/Contents/MacOS/$APP_NAME"

    echo "→ Compiling extension"
    swiftc -O -target "$TARGET" -parse-as-library -module-name BrowserMemoryExtension \
        -application-extension -framework SafariServices \
        -Xlinker -e -Xlinker _NSExtensionMain \
        "$ROOT/native/MemorySampler.swift" "$ROOT/native/SafariWebExtensionHandler.swift" \
        -o "$APPEX/Contents/MacOS/$APP_NAME Extension"

    echo "→ Copying web extension resources"
    cp -R "$ROOT/extension/" "$APPEX/Contents/Resources/"
    cp "$ROOT/platforms/safari/manifest.json" "$APPEX/Contents/Resources/manifest.json"

    cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>$APP_ID</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>BMExtensionBundleIdentifier</key><string>$EXT_ID</string>
</dict></plist>
EOF

    cat > "$APPEX/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>$EXT_ID</string>
    <key>CFBundleName</key><string>$APP_NAME Extension</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleExecutable</key><string>$APP_NAME Extension</string>
    <key>CFBundlePackageType</key><string>XPC!</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>$MIN_OS</string>
    <key>NSHumanReadableDescription</key><string>Shows how much memory Safari is using.</string>
    <key>NSExtension</key><dict>
        <key>NSExtensionPointIdentifier</key><string>com.apple.Safari.web-extension</string>
        <key>NSExtensionPrincipalClass</key><string>SafariWebExtensionHandler</string>
    </dict>
</dict></plist>
EOF

    echo "→ Signing (ad-hoc)"
    xattr -cr "$APP"   # codesign rejects Finder/quarantine attributes
    codesign --force --sign - --entitlements "$ROOT/native/Extension.entitlements" "$APPEX" 2>/dev/null
    codesign --force --sign - --entitlements "$ROOT/native/App.entitlements" "$APP" 2>/dev/null
    codesign --verify --deep --strict "$APP"

    echo "→ Installing to $INSTALL_DIR"
    mkdir -p "$INSTALL_DIR"
    rm -rf "$INSTALL_DIR/$APP_NAME.app"
    ditto "$APP" "$INSTALL_DIR/$APP_NAME.app"
    APP="$INSTALL_DIR/$APP_NAME.app"
    codesign --verify --deep --strict "$APP"

    # Register the extension with the system so Safari can see it.
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R "$APP" || true
    pluginkit -a "$APP/Contents/PlugIns/$APP_NAME Extension.appex" || true

    echo "✓ Safari: $APP"
    (( OPEN )) && open "$APP"
    true
}

# ─────────────── Native host (shared by Orion, Chrome and Firefox) ───────────────
HOST_NAME="local.browsermemory.host"
HOST_DIR="$HOME/Library/Application Support/BrowserMemory"
HOST_BIN="$HOST_DIR/browser-memory-host"
HOST_BUILT=0

build_host() {
    (( HOST_BUILT )) && return
    echo "→ Compiling native host"
    swiftc -O -target "$TARGET" -parse-as-library -module-name BrowserMemoryHost \
        "$ROOT/native/MemorySampler.swift" "$ROOT/native/NativeHost.swift" \
        -o "$BUILD/browser-memory-host"
    xattr -c "$BUILD/browser-memory-host"
    codesign --force --sign - "$BUILD/browser-memory-host" 2>/dev/null
    mkdir -p "$HOST_DIR"
    ditto "$BUILD/browser-memory-host" "$HOST_BIN"
    codesign --verify --strict "$HOST_BIN"
    HOST_BUILT=1
}

# Chrome-style extension ID derived from the manifest's "key" (same in Orion and Chrome).
chrome_id() {
    python3 - "$1" <<'PY'
import base64, hashlib, json, sys
key = base64.b64decode(json.load(open(sys.argv[1]))["key"])
print("".join(chr(97 + int(c, 16)) for c in hashlib.sha256(key).hexdigest()[:32]))
PY
}

# write_host_manifest <NativeMessagingHosts dir> <chrome-extension id> [firefox-style id]
write_host_manifest() {
    mkdir -p "$1"
    python3 - "$1/$HOST_NAME.json" "$HOST_NAME" "$HOST_BIN" "$2" "${3:-}" <<'PY'
import json, sys
out, name, path, chrome_id, gecko_id = sys.argv[1:]
manifest = {
    "name": name,
    "description": "Browser Memory: reports the browser's memory usage",
    "path": path,
    "type": "stdio",
    "allowed_origins": [f"chrome-extension://{chrome_id}/"],
}
if gecko_id:
    manifest["allowed_extensions"] = [gecko_id]
json.dump(manifest, open(out, "w"), indent=2)
PY
    echo "   $1/$HOST_NAME.json"
}

# package_extension <platform>: shared files + that platform's manifest into ./dist/<platform>
package_extension() {
    local dist="$ROOT/dist/$1"
    rm -rf "$dist"
    mkdir -p "$dist"
    cp -R "$ROOT/extension/" "$dist/"
    cp "$ROOT/platforms/$1/manifest.json" "$dist/manifest.json"
    xattr -cr "$dist" 2>/dev/null || true
}

# ─────────────────────────────── Orion ────────────────────────────────
build_orion() {
    local MANIFEST="$ROOT/platforms/orion/manifest.json"
    echo "━━ Orion"
    build_host

    # Orion runs both Chrome- and Firefox-style extensions, so allow both IDs.
    local CHROME_ID GECKO_ID
    CHROME_ID=$(chrome_id "$MANIFEST")
    GECKO_ID=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["browser_specific_settings"]["gecko"]["id"])' "$MANIFEST")

    echo "→ Registering native host $HOST_NAME"
    local found=0
    for support in "$HOME/Library/Application Support/Orion" "$HOME/Library/Application Support/Orion RC"; do
        [[ -d "$support" ]] || continue
        found=1
        write_host_manifest "$support/NativeMessagingHosts" "$CHROME_ID" "$GECKO_ID"
    done
    (( found )) || echo "   ! Orion's Application Support folder not found: launch Orion once, then rerun."

    echo "→ Packaging extension"
    package_extension orion
    rm -f "$ROOT/dist/browser-memory-orion.zip"
    (cd "$ROOT/dist/orion" && zip -qrX "../browser-memory-orion.zip" . -x ".*")

    echo "✓ Orion: load $ROOT/dist/orion (or install $ROOT/dist/browser-memory-orion.zip)"
    echo "   extension IDs allowed by the host: $CHROME_ID, $GECKO_ID"
}

# ─────────────────────────────── Chrome ───────────────────────────────
build_chrome() {
    local MANIFEST="$ROOT/platforms/chrome/manifest.json"
    echo "━━ Chrome"
    build_host

    local CHROME_ID
    CHROME_ID=$(chrome_id "$MANIFEST")

    # Chrome only reads host manifests from its own per-user folder (one per channel).
    echo "→ Registering native host $HOST_NAME"
    local found=0
    for channel in "Chrome" "Chrome Beta" "Chrome Dev" "Chrome Canary"; do
        local support="$HOME/Library/Application Support/Google/$channel"
        [[ -d "$support" ]] || continue
        found=1
        write_host_manifest "$support/NativeMessagingHosts" "$CHROME_ID"
    done
    (( found )) || echo "   ! Chrome's Application Support folder not found: launch Chrome once, then rerun."

    echo "→ Packaging extension"
    package_extension chrome

    echo "✓ Chrome: chrome://extensions → Developer mode → Load unpacked → $ROOT/dist/chrome"
    echo "   extension ID (fixed by the manifest key): $CHROME_ID"
}

# ─────────────────────────────── Firefox ──────────────────────────────
build_firefox() {
    local MANIFEST="$ROOT/platforms/firefox/manifest.json"
    echo "━━ Firefox"
    build_host

    local GECKO_ID
    GECKO_ID=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["browser_specific_settings"]["gecko"]["id"])' "$MANIFEST")

    # Firefox (all channels) reads per-user host manifests from one shared folder.
    echo "→ Registering native host $HOST_NAME"
    local dir="$HOME/Library/Application Support/Mozilla/NativeMessagingHosts"
    local staged="$BUILD/firefox-$HOST_NAME.json"
    python3 - "$staged" "$HOST_NAME" "$HOST_BIN" "$GECKO_ID" <<'PY'
import json, sys
out, name, path, gecko_id = sys.argv[1:]
json.dump({
    "name": name,
    "description": "Browser Memory: reports the browser's memory usage",
    "path": path,
    "type": "stdio",
    "allowed_extensions": [gecko_id],
}, open(out, "w"), indent=2)
PY
    mkdir -p "$dir" 2>/dev/null || true
    # A file you own can be updated even when the folder itself belongs to root.
    if [[ -w "$dir" || -w "$dir/$HOST_NAME.json" ]]; then
        cp "$staged" "$dir/$HOST_NAME.json"
        echo "   $dir/$HOST_NAME.json"
    else
        # Some installers (e.g. VPN apps) create this folder owned by root.
        echo "   ! $dir is not writable (owned by $(stat -f %Su "$dir")). Install the host manifest with:"
        echo "     sudo install -m 644 -o $USER \"$staged\" \"$dir/$HOST_NAME.json\""
    fi

    echo "→ Packaging extension"
    package_extension firefox
    rm -f "$ROOT/dist/browser-memory-firefox.xpi"
    (cd "$ROOT/dist/firefox" && zip -qrX "../browser-memory-firefox.xpi" . -x ".*")

    echo "✓ Firefox: about:debugging → This Firefox → Load Temporary Add-on → $ROOT/dist/browser-memory-firefox.xpi"
    echo "   extension ID: $GECKO_ID"
}

case $WHAT in
    safari) build_safari ;;
    orion)  build_orion ;;
    chrome) build_chrome ;;
    firefox) build_firefox ;;
    all)    build_safari; build_orion; build_chrome; build_firefox ;;
esac
