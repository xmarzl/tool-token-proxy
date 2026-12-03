#!/bin/zsh
# Baut die App und packt sie als Release-Dateien für das Selbst-Update.
# Ergebnis: dist/<VERSION>/Token-Proxy.zip und Token-Proxy.zip.sha256 (liegen im Repo, der Proxy lädt sie von main).
# Danach: committen, Zweig nach main. VERSION und dist/<VERSION>/ kommen so gleichzeitig auf main.
set -euo pipefail
R="${0:A:h:h}"
zsh "$R/quelle/build.sh"
V="$(tr -d '[:space:]' < "$R/VERSION")"
P="$(plutil -extract CFBundleShortVersionString raw "$R/quelle/Info.plist")"
[[ "$V" == "$P" ]] || { echo "VERSION ($V) und Info.plist ($P) weichen ab"; exit 1; }
O="$R/dist/$V"
rm -rf "$O"
mkdir -p "$O"
ditto -c -k --keepParent "$R/quelle/build/Token-Proxy.app" "$O/Token-Proxy.zip"
( cd "$O" && shasum -a 256 Token-Proxy.zip > Token-Proxy.zip.sha256 )
echo "Release $V:"
ls -l "$O"
cat "$O/Token-Proxy.zip.sha256"
