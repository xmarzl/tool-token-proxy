#!/bin/zsh
# Token-Proxy geschützt installieren. Programm, Config und LaunchAgent gehören danach root.
# Benutzer mdi (und damit Claude) kann sie nicht mehr ändern. Ausführen im echten Terminal: zsh <diese Datei>
# Enthält keine Werte. Fragt einmal nach dem sudo-Passwort.
set -euo pipefail

Q="${0:A:h}/../quelle"
Z="/Library/Application Support/token-proxy"
ID="com.breathworkspace.token-proxy"
ALT_CONFIG="$HOME/.config/token-proxy/config.json"

[[ -d "$Q/build/Token-Proxy.app" ]] || { echo "Gebaute App fehlt: $Q/build"; exit 1; }
[[ -f "$ALT_CONFIG" ]] || { echo "Config fehlt: $ALT_CONFIG"; exit 1; }

echo "1/6 alte Instanz stoppen"
launchctl bootout "gui/$UID" "$HOME/Library/LaunchAgents/$ID.plist" 2>/dev/null || true

echo "2/6 Ordner anlegen (root)"
sudo mkdir -p "$Z"
sudo rm -rf "$Z/Token-Proxy.app"

echo "3/6 Programm und Config kopieren"
sudo ditto "$Q/build/Token-Proxy.app" "$Z/Token-Proxy.app"
sudo cp "$ALT_CONFIG" "$Z/config.json"

echo "4/6 LaunchAgent schreiben (System-Ebene)"
sed -e "s|__APP__|$Z/Token-Proxy.app|" -e "s|__HOME__|$HOME|" "$Q/$ID.plist" | sudo tee "/Library/LaunchAgents/$ID.plist" >/dev/null

echo "5/6 Besitzer root, für andere nicht schreibbar"
sudo chown -R root:wheel "$Z" "/Library/LaunchAgents/$ID.plist"
sudo chmod -R go-w "$Z"
sudo chmod 755 "$Z"
sudo chmod 644 "$Z/config.json" "/Library/LaunchAgents/$ID.plist"

echo "Verknüpfung /Applications/Token-Proxy.app (für Finder, Spotlight, gibby)"
sudo ln -sfn "$Z/Token-Proxy.app" "/Applications/Token-Proxy.app"
echo "6/6 alte Kopien entfernen, neu starten"
rm -f "$HOME/Library/LaunchAgents/$ID.plist"
rm -rf "$HOME/Applications/Token-Proxy.app"
rm -f "$ALT_CONFIG"
launchctl bootstrap "gui/$UID" "/Library/LaunchAgents/$ID.plist"
sleep 6

echo
echo "Besitzer:"
ls -ld "$Z" "$Z/config.json" "/Library/LaunchAgents/$ID.plist" | awk '{print $1, $3, $4, $9, $10, $11}'
echo
printf "Proxy antwortet (404 = ok): "
curl -s -o /dev/null -w "%{http_code}\n" --max-time 10 http://127.0.0.1:8700/gibtsnicht/x || echo "keine Antwort"
echo
echo "Config ändern später:  sudo nano \"$Z/config.json\""
