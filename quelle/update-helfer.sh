#!/bin/zsh
# Token-Proxy: Selbst-Update. Läuft als root (macOS-Passwortdialog), gestartet vom Proxy.
# Aufruf: update-helfer.sh <zip> <sha256-soll> <ziel-app> <version>
# Prüft Prüfsumme, Bundle-ID, Version und Signatur. Ersetzt nur die App. Config bleibt.
# Neustart macht der Proxy danach selbst (launchctl kickstart).
set -euo pipefail
Z="/Library/Application Support/token-proxy"
ID="com.breathworkspace.token-proxy"

# Schritt 0: Nur aus root-geschütztem Pfad laufen, dann als Kopie weiter (die App wird ersetzt).
if [[ -z "${TP_KOPIE:-}" ]]; then
  SELBST="${0:A}"
  [[ "$SELBST" == "$Z/"* ]] || { echo "Helfer liegt nicht im geschützten Ordner"; exit 1; }
  [[ "$(stat -f %u "$SELBST")" == "0" ]] || { echo "Helfer gehört nicht root"; exit 1; }
  (( ( 8#$(stat -f %Lp "$SELBST") & 8#022 ) == 0 )) ||{ echo "Helfer ist für andere beschreibbar"; exit 1; }
  K="$(mktemp -d /private/tmp/tp-helfer.XXXXXX)"
  cp "$SELBST" "$K/h.sh"
  chmod 700 "$K/h.sh"
  TP_KOPIE="$K" exec /bin/zsh "$K/h.sh" "$@"
fi
trap 'rm -rf "$TP_KOPIE" "${T:-}"' EXIT

(( $# == 4 )) || { echo "Aufruf: zip sha256 ziel version"; exit 1; }
ZIP="$1"; SOLL="$2"; ZIEL="$3"; VER="$4"
[[ "$ZIEL" == "$Z/Token-Proxy.app" ]] || { echo "Ziel nicht erlaubt: $ZIEL"; exit 1; }
[[ "$SOLL" =~ '^[0-9a-f]{64}$' ]] || { echo "Prüfsumme ungültig"; exit 1; }
[[ "$VER" =~ '^[0-9]+(\.[0-9]+){0,3}$' ]] || { echo "Version ungültig"; exit 1; }
[[ -d "$ZIEL" && -f "$Z/config.json" ]] || { echo "Installation unvollständig"; exit 1; }

echo "1/5 Kopie als root, Prüfsumme"
T="$(mktemp -d /private/tmp/tp-update.XXXXXX)"
cp "$ZIP" "$T/app.zip"
IST="$(shasum -a 256 "$T/app.zip" | awk '{print $1}')"
[[ "$IST" == "$SOLL" ]] || { echo "Prüfsumme stimmt nicht"; exit 1; }

echo "2/5 Entpacken und prüfen"
ditto -x -k "$T/app.zip" "$T/x"
N="$T/x/Token-Proxy.app"
[[ -d "$N" ]] || { echo "App fehlt im Archiv"; exit 1; }
[[ "$(plutil -extract CFBundleIdentifier raw "$N/Contents/Info.plist")" == "$ID" ]] || { echo "Bundle-ID falsch"; exit 1; }
[[ "$(plutil -extract CFBundleShortVersionString raw "$N/Contents/Info.plist")" == "$VER" ]] || { echo "Version falsch"; exit 1; }
codesign --verify --deep --strict "$N" || { echo "Signatur beschädigt"; exit 1; }

echo "3/5 Besitzer root"
xattr -cr "$N"
chown -R root:wheel "$N"
chmod -R go-w "$N"

echo "4/5 Neue Fassung bereitstellen"
rm -rf "$ZIEL.neu"
ditto "$N" "$ZIEL.neu"
chown -R root:wheel "$ZIEL.neu"

echo "5/5 Austauschen"
rm -rf "$ZIEL.alt"
mv "$ZIEL" "$ZIEL.alt"
mv "$ZIEL.neu" "$ZIEL"
rm -rf "$ZIEL.alt"
# Verknüpfung für Finder, Spotlight und gibby
ln -sfn "$ZIEL" "/Applications/Token-Proxy.app"
echo "ok $VER"
