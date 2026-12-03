#!/bin/zsh
# Token-Proxy: nur das Programm ersetzen. Config und LaunchAgent bleiben unberührt (root-eigen).
# Quelle: gebaute App in quelle/build neben diesem Ordner (vorher zsh quelle/build.sh).
# Ausführen im echten Terminal: zsh <diese Datei>. Fragt einmal nach dem sudo-Passwort.
set -euo pipefail
Q="${0:A:h}/../quelle"
Z="/Library/Application Support/token-proxy"
ID="com.breathworkspace.token-proxy"
[[ -d "$Q/build/Token-Proxy.app" ]] || { echo "Gebaute App fehlt: $Q/build"; exit 1; }
[[ -f "$Z/config.json" ]] || { echo "Config fehlt: $Z/config.json"; exit 1; }

echo "1/4 Proxy stoppen"
launchctl bootout "gui/$UID" "/Library/LaunchAgents/$ID.plist" 2>/dev/null || true
echo "2/4 Programm ersetzen"
sudo rm -rf "$Z/Token-Proxy.app"
sudo ditto "$Q/build/Token-Proxy.app" "$Z/Token-Proxy.app"
echo "3/4 Besitzer root"
sudo chown -R root:wheel "$Z/Token-Proxy.app"
sudo chmod -R go-w "$Z/Token-Proxy.app"
echo "Verknüpfung /Applications/Token-Proxy.app (für Finder, Spotlight, gibby)"
sudo ln -sfn "$Z/Token-Proxy.app" "/Applications/Token-Proxy.app"
echo "4/4 Proxy starten"
launchctl bootstrap "gui/$UID" "/Library/LaunchAgents/$ID.plist"
sleep 6
printf "Proxy antwortet (404 = ok): "
curl -s -o /dev/null -w "%{http_code}\n" --max-time 10 http://127.0.0.1:8700/gibtsnicht/x || echo "keine Antwort"
