#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DEVELOPER_DIR_PATH="$(xcode-select -p)"

# Avec Xcode complet, SwiftPM trouve XCTest et Swift Testing tout seul.
if [[ "$DEVELOPER_DIR_PATH" == *"Xcode.app"* ]]; then
    exec swift test --enable-swift-testing "$@"
fi

# Avec les Command Line Tools seuls, Swift Testing.framework est présent mais
# son chemin n'est pas ajouté automatiquement par SwiftPM.
# Sous CLT 27.x sans Xcode, libSwiftUIMacros.dylib est absent : basculer
# automatiquement sur le SDK 26 s'il est installé.
if [ -z "${SDKROOT:-}" ]; then
    DEFAULT_SDK="$(xcrun --show-sdk-path --sdk macosx 2>/dev/null || true)"
    REAL_SDK="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$DEFAULT_SDK" 2>/dev/null || echo "$DEFAULT_SDK")"
    if [[ "$REAL_SDK" == *"/MacOSX27"* ]] \
       && [ ! -f "$DEVELOPER_DIR_PATH/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ] \
       && [ -d "$DEVELOPER_DIR_PATH/SDKs/MacOSX26.sdk" ]; then
        export SDKROOT="$DEVELOPER_DIR_PATH/SDKs/MacOSX26.sdk"
        echo "Info : SDK par défaut MacOSX27 sans SwiftUIMacros détecté — utilisation de $SDKROOT"
    fi
fi

FRAMEWORKS="$DEVELOPER_DIR_PATH/Library/Developer/Frameworks"
INTEROP_LIB="$DEVELOPER_DIR_PATH/Library/Developer/usr/lib"

if [ ! -d "$FRAMEWORKS/Testing.framework" ]; then
    echo "Swift Testing introuvable. Installez Xcode complet ou vérifiez les Command Line Tools." >&2
    exit 1
fi

exec swift test \
    --disable-xctest \
    --enable-swift-testing \
    -Xswiftc -F -Xswiftc "$FRAMEWORKS" \
    -Xlinker -F"$FRAMEWORKS" \
    -Xlinker -rpath -Xlinker "$FRAMEWORKS" \
    -Xlinker -rpath -Xlinker "$INTEROP_LIB" \
    "$@"
