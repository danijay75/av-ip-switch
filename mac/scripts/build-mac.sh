#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_BASENAME="AV IP-Switch"
ARTIFACT_SLUG="av-ip-switch"
EXECUTABLE="EasyIPSwitch"
MIN_MACOS="12.0"
BUILD_DIR="$ROOT/build"
DIST_DIR="$ROOT/dist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Info.plist" 2>/dev/null || echo '1.5')"
APP_NAME="$APP_BASENAME v$VERSION"

UNIVERSAL=0
if [ "${1:-}" = "--universal" ]; then
    UNIVERSAL=1
fi

if [ "$(uname -s)" != "Darwin" ]; then
    echo "Ce script doit etre execute sur macOS." >&2
    exit 1
fi

if ! xcode-select -p >/dev/null 2>&1; then
    echo "Xcode Command Line Tools requis : xcode-select --install" >&2
    exit 1
fi

DEVELOPER_DIR_PATH="$(xcode-select -p)"
if [ -n "${SDKROOT:-}" ] && [ -d "$SDKROOT" ]; then
    SDK="$SDKROOT"
else
    SDK="$(xcrun --show-sdk-path --sdk macosx)"
    REAL_SDK="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$SDK" 2>/dev/null || echo "$SDK")"
    if [[ "$REAL_SDK" == *"/MacOSX27"* ]] \
       && [ ! -f "$DEVELOPER_DIR_PATH/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ] \
       && [ -d "$DEVELOPER_DIR_PATH/SDKs/MacOSX26.sdk" ]; then
        SDK="$DEVELOPER_DIR_PATH/SDKs/MacOSX26.sdk"
        echo "Info : SDK par défaut MacOSX27 sans SwiftUIMacros détecté — utilisation de $SDK"
    fi
fi

# CLT 27.x ne fournit plus les tranches x86_64 des bibliothèques
# libswiftCompatibility*.a ; macOS 14.0+ n'en a plus besoin.
MIN_MACOS_X86_64="$MIN_MACOS"
COMPAT_ARCHS="$(/usr/bin/lipo -archs "$DEVELOPER_DIR_PATH/usr/lib/swift/macosx/libswiftCompatibility56.a" 2>/dev/null || true)"
if [[ "$COMPAT_ARCHS" != *"x86_64"* ]]; then
    MIN_MACOS_X86_64="14.0"
    echo "Info : libswiftCompatibility56.a sans tranche x86_64 — cible Intel fixée à macOS $MIN_MACOS_X86_64+ (Apple Silicon reste macOS $MIN_MACOS+)."
fi

SWIFTC="$(xcrun --find swiftc)"

echo "Compilation de $APP_NAME"
echo "SDK : $SDK"

SOURCES=()
while IFS= read -r file; do
    SOURCES+=("$file")
done < <(find "$ROOT/Sources/EasyIPSwitch" -name '*.swift' | sort)

if [ "${#SOURCES[@]}" -eq 0 ]; then
    echo "Aucune source Swift trouvee." >&2
    exit 1
fi

if [ ! -f "$ROOT/assets/AppIcon.icns" ] && [ -f "$ROOT/assets/AppIcon-1024.png" ]; then
    bash "$ROOT/scripts/make-icns.sh"
fi

mkdir -p "$BUILD_DIR" "$DIST_DIR"

build_arch() {
    local arch="$1"
    local label="$2"
    local slug="$3"
    local output="$BUILD_DIR/$arch/$EXECUTABLE"
    local target_min_macos="$MIN_MACOS"
    if [ "$arch" = "x86_64" ]; then
        target_min_macos="$MIN_MACOS_X86_64"
    fi

    echo ""
    echo "→ Compilation $label ($arch, macOS $target_min_macos+)…"
    mkdir -p "$BUILD_DIR/$arch"

    "$SWIFTC" \
        -swift-version 5 \
        -parse-as-library \
        -emit-executable \
        -module-name EasyIPSwitch \
        -O \
        -whole-module-optimization \
        -sdk "$SDK" \
        -target "$arch-apple-macosx$target_min_macos" \
        -framework SwiftUI \
        -framework AppKit \
        -framework SystemConfiguration \
        "${SOURCES[@]}" \
        -o "$output"

    file "$output"
    assemble_app "$output" "$label" "$slug"
}

assemble_app() {
    local binary="$1"
    local label="$2"
    local slug="$3"
    local app="$DIST_DIR/$APP_NAME ($label).app"

    rm -rf "$app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

    cp "$binary" "$app/Contents/MacOS/$EXECUTABLE"
    chmod +x "$app/Contents/MacOS/$EXECUTABLE"
    cp "$ROOT/Info.plist" "$app/Contents/Info.plist"

    if [ "$slug" = "intel" ] && [ "$MIN_MACOS_X86_64" != "$MIN_MACOS" ]; then
        /usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $MIN_MACOS_X86_64" "$app/Contents/Info.plist"
    fi

    if [ -f "$ROOT/assets/AppIcon.icns" ]; then
        cp "$ROOT/assets/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
    fi

    if [ -f "$ROOT/assets/donation-qr.png" ]; then
        cp "$ROOT/assets/donation-qr.png" "$app/Contents/Resources/donation-qr.png"
    fi

    if [ -d "$ROOT/assets/flags" ]; then
        mkdir -p "$app/Contents/Resources/flags"
        cp "$ROOT/assets/flags/"*.png "$app/Contents/Resources/flags/"
    fi

    # Remove Finder/resource metadata that can make codesign fail, especially
    # when the project is built from a synced or external volume.
    /usr/bin/xattr -cr "$app" 2>/dev/null || true

    /usr/bin/codesign --force --deep --sign - "$app" >/dev/null
    /usr/bin/codesign --verify --deep --strict "$app"

    local zip="$DIST_DIR/${ARTIFACT_SLUG}-${VERSION}-macos-${slug}.zip"
    rm -f "$zip"
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"

    local size
    size="$(du -sh "$app" | cut -f1)"
    echo "   $app ($size)"
    echo "   $zip"

    make_dmg "$label" "$slug"
}

# Builds a drag-and-drop installer: the application and a shortcut to
# /Applications inside a compressed disk image. The volume name stays short
# because HFS+ limits it to 27 characters.
make_dmg() {
    local label="$1"
    local slug="$2"
    local app="$DIST_DIR/$APP_NAME ($label).app"
    local dmg="$DIST_DIR/${ARTIFACT_SLUG}-${VERSION}-macos-${slug}.dmg"
    local dmgAppName="$APP_BASENAME.app"
    local staging="$BUILD_DIR/dmg/$slug"

    rm -rf "$staging"
    mkdir -p "$staging"
    /usr/bin/ditto "$app" "$staging/$dmgAppName"
    ln -s /Applications "$staging/Applications"

    # A Desktop alias cannot be shipped statically: each macOS account has a
    # different home folder. This small helper copies the app to /Applications
    # and creates the Desktop shortcut for the current user.
    local script="$BUILD_DIR/dmg/$slug.applescript"
    cat > "$script" <<EOF
on run
    set helperFolder to do shell script "dirname " & quoted form of (POSIX path of (path to me))
    set sourceApp to helperFolder & "/" & "$dmgAppName"
    set targetApp to "/Applications/$dmgAppName"
    set desktopLink to (POSIX path of (path to desktop folder)) & "$APP_BASENAME"

    try
        do shell script "test -w /Applications"
        do shell script "ditto " & quoted form of sourceApp & " " & quoted form of targetApp
    on error
        do shell script "ditto " & quoted form of sourceApp & " " & quoted form of targetApp with administrator privileges
    end try

    do shell script "ln -sfn " & quoted form of targetApp & " " & quoted form of desktopLink

    display dialog "$APP_BASENAME est installé dans le dossier Applications." & return & return & "Un raccourci a été créé sur le Bureau." buttons {"OK"} default button "OK" with title "$APP_BASENAME"
end run
EOF

    local installer="$staging/Installer sur le Bureau.app"
    local compileLog="$BUILD_DIR/dmg/$slug.osacompile.log"
    if ! /usr/bin/osacompile -o "$installer" "$script" >/dev/null 2>"$compileLog"; then
        cat "$compileLog" >&2
        exit 1
    fi
    rm -f "$script" "$compileLog"
    /usr/bin/xattr -cr "$installer" 2>/dev/null || true
    /usr/bin/codesign --force --deep --sign - "$installer" >/dev/null 2>&1

    local reqLine="macOS $MIN_MACOS ou plus récent."
    if [ "$slug" = "intel" ] && [ "$MIN_MACOS_X86_64" != "$MIN_MACOS" ]; then
        reqLine="macOS $MIN_MACOS_X86_64 ou plus récent."
    elif [ "$slug" = "universal" ] && [ "$MIN_MACOS_X86_64" != "$MIN_MACOS" ]; then
        reqLine="macOS $MIN_MACOS+ (Apple Silicon) / macOS $MIN_MACOS_X86_64+ (Intel)."
    fi

    cat > "$staging/Lisez-moi.txt" <<EOF
$APP_NAME ($label)

Installation
1. Glissez « $dmgAppName » dans le dossier Applications.
2. Éjectez le volume « $APP_BASENAME $VERSION ».
3. Lancez l'application depuis le dossier Applications.

Raccourci Bureau
Vous pouvez aussi cliquer sur « Créer un raccourci » directement dans l'application,
ou double-cliquer sur « Installer sur le Bureau » : l'application est copiée dans
/Applications/$dmgAppName et un raccourci est créé sur le Bureau de la session
ouverte. Le raccourci est recréé pour chaque compte utilisateur, ce qu'un lien
fixe dans le DMG ne peut pas faire.

Si macOS refuse l'ouverture (application téléchargée) :
clic droit sur l'application, puis « Ouvrir ».

Aucune dépendance externe. $reqLine
EOF

    rm -f "$dmg"
    /usr/bin/hdiutil create \
        -quiet \
        -ov \
        -format UDZO \
        -fs HFS+ \
        -volname "$APP_BASENAME $VERSION" \
        -srcfolder "$staging" \
        "$dmg"

    rm -rf "$staging"

    local size
    size="$(du -sh "$dmg" | cut -f1)"
    echo "   $dmg ($size)"
}

build_arch "x86_64" "Intel" "intel"
build_arch "arm64" "Apple Silicon" "apple-silicon"

if [ "$UNIVERSAL" -eq 1 ]; then
    echo ""
    echo "→ Creation de la version universelle…"
    mkdir -p "$BUILD_DIR/universal"
    /usr/bin/lipo -create \
        "$BUILD_DIR/x86_64/$EXECUTABLE" \
        "$BUILD_DIR/arm64/$EXECUTABLE" \
        -output "$BUILD_DIR/universal/$EXECUTABLE"
    /usr/bin/lipo -info "$BUILD_DIR/universal/$EXECUTABLE"
    assemble_app "$BUILD_DIR/universal/$EXECUTABLE" "Universelle" "universal"
fi

(
    cd "$DIST_DIR"
    /usr/bin/shasum -a 256 "${ARTIFACT_SLUG}-${VERSION}-macos-"*.dmg "${ARTIFACT_SLUG}-${VERSION}-macos-"*.zip > "$DIST_DIR/SHA256SUMS.txt"
)

echo ""
echo "Termine."
echo "Les applications sont dans : $DIST_DIR"
echo "Empreintes SHA-256 : $DIST_DIR/SHA256SUMS.txt"
