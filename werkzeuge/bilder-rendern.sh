#!/bin/zsh
# Rendert die README-Bilder neu nach docs/bilder/ (PNG, hell und dunkel).
# Baut einen Offscreen-Renderer aus den Quellen (main.swift ohne Start-Teil, einstellungen.swift, peer.c, werkzeuge/bilder-harness.swift).
# Zeichnet die echten SwiftUI-Ansichten mit erfundenen Beispieldaten.
# Startet keinen Proxy, öffnet kein Fenster, hat keinen Zugriff auf Config, Log, 1Password oder Bitwarden.
# Schreibt nur nach docs/bilder/ und in $TMPDIR. Dauer: etwa 1 Minute.
set -euo pipefail
R="${0:A:h:h}"
Q="$R/quelle"
O="$R/docs/bilder"
W="$(mktemp -d "${TMPDIR:-/tmp}/token-proxy-bilder.XXXXXX")"
trap 'rm -rf "$W"' EXIT
mkdir -p "$O"

# main.swift bis vor den Start-Teil, daran der Renderer
grep -q '^// MARK: - Start$' "$Q/main.swift" || { echo "bilder-rendern: main.swift hat keinen Start-Marker mehr" >&2; exit 1; }
sed '/^\/\/ MARK: - Start$/,$d' "$Q/main.swift" > "$W/main.swift"
cat "$R/werkzeuge/bilder-harness.swift" >> "$W/main.swift"

# einstellungen.swift: Touch-ID-Dialog beim Anzeigen abschalten, Änderungsstand von außen setzbar
E="$W/einstellungen.swift"
cp "$Q/einstellungen.swift" "$E"
grep -q '\.onAppear { if biometrie { touchID() } }' "$E" || { echo "bilder-rendern: onAppear-Zeile fehlt" >&2; exit 1; }
grep -q '    private var stand: \[DienstZeile\] = \[\]' "$E" || { echo "bilder-rendern: stand fehlt" >&2; exit 1; }
grep -q '    private var allgemeinStand: \[String\] = \[\]' "$E" || { echo "bilder-rendern: allgemeinStand fehlt" >&2; exit 1; }
grep -q '    private var allgemein: \[String\] {' "$E" || { echo "bilder-rendern: allgemein fehlt" >&2; exit 1; }
sed -i '' \
  -e 's/\.onAppear { if biometrie { touchID() } }//' \
  -e 's/^    private var stand: /    var stand: /' \
  -e 's/^    private var allgemeinStand: /    var allgemeinStand: /' \
  -e 's/^    private var allgemein: /    var allgemein: /' "$E"

clang -c -O2 -o "$W/peer.o" "$Q/peer.c"
swiftc -O -swift-version 5 -suppress-warnings -import-objc-header "$Q/peer.h" "$W/main.swift" "$E" "$Q/design.swift" "$Q/menuepanel.swift" "$Q/sessions.swift" "$Q/regeln.swift" "$Q/hinweise.swift" "$W/peer.o" \
  -o "$W/renderer" -framework AppKit -framework LocalAuthentication
"$W/renderer" "$O" "$(tr -d '[:space:]' < "$R/VERSION")"
