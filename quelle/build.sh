#!/bin/zsh
# Baut Token-Proxy.app nach ./build. Mit --install zusätzlich nach ~/Applications.
# Danach neu starten: launchctl kickstart -k gui/$UID/com.breathworkspace.token-proxy
set -euo pipefail
cd "${0:A:h}"
BUILD="$PWD/build"
APP="$BUILD/Token-Proxy.app"

rm -rf "$BUILD"
mkdir -p "$BUILD"
clang -c -O2 -Wall -o "$BUILD/peer.o" peer.c
swiftc -O -swift-version 5 -import-objc-header peer.h main.swift einstellungen.swift design.swift menuepanel.swift sessions.swift regeln.swift hinweise.swift "$BUILD/peer.o" \
  -o "$BUILD/Token-Proxy" -framework AppKit -framework LocalAuthentication
"$BUILD/Token-Proxy" --iconset "$BUILD/AppIcon.iconset"
iconutil -c icns -o "$BUILD/AppIcon.icns" "$BUILD/AppIcon.iconset"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/Token-Proxy" "$APP/Contents/MacOS/Token-Proxy"
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp Info.plist "$APP/Contents/Info.plist"
cp update-helfer.sh "$APP/Contents/Resources/update-helfer.sh"
chmod 755 "$APP/Contents/Resources/update-helfer.sh"
# Option --gehaertet: Hardened Runtime. Verhindert, dass Prozesse desselben Benutzers sich per Debugger an den Proxy hängen
# oder Code einschleusen. Noch nicht Standard: vorher Speichern, Update und Touch ID testen.
HAERTEN=()
INSTALLIEREN=0
for a in "$@"; do
  case "$a" in
    --gehaertet) HAERTEN=(--options runtime) ;;
    --install) INSTALLIEREN=1 ;;
  esac
done
codesign --force --sign - "${HAERTEN[@]}" --identifier com.breathworkspace.token-proxy "$APP"
echo "gebaut: $APP"

if (( INSTALLIEREN )); then
  ZIEL="$HOME/Applications/Token-Proxy.app"
  rm -rf "$ZIEL.neu"
  cp -R "$APP" "$ZIEL.neu"
  rm -rf "$ZIEL"
  mv "$ZIEL.neu" "$ZIEL"
  echo "installiert: $ZIEL"
fi
