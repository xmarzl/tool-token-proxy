# Token-Proxy: Nutzung

Stand: 2026-11-22, Privatrechner, Bitwarden (Vaultwarden auf eigenem Server), Weg A: `bw` + Master-Passwort im Dialog des Proxys.
Quelle: `~/.local/share/token-proxy/quelle/`. App: `~/Applications/Token-Proxy.app`.

## Aufruf

- Adresse: `http://127.0.0.1:8700/<dienst>/<pfad>?<query>`
- Ohne Anmeldung. Der Proxy setzt sie ein.
- Weiterleitung an `<basis-url des Dienstes>/<pfad>?<query>`
- Methode, Body und Header gehen durch.
- Entfernt aus der Anfrage: Host, Authorization, PRIVATE-TOKEN, X-N8N-API-KEY, Accept-Encoding, Verbindungs-Header
- `/_status`: Dienste und erkannte Anwendung. Braucht auch eine Freigabe.

curl:

```
curl -s --max-time 150 http://127.0.0.1:8700/<dienst>/<pfad>
curl -s --max-time 150 -X POST -H 'Content-Type: application/json' -d '{"a":1}' http://127.0.0.1:8700/<dienst>/<pfad>
```

Python:

```python
import json, urllib.request

req = urllib.request.Request("http://127.0.0.1:8700/<dienst>/<pfad>", headers={"Accept": "application/json"})
with urllib.request.urlopen(req, timeout=150) as r:
    daten = json.load(r)
```

## Freigabe

- Erste Anfrage einer Anwendung: Touch-ID-Dialog „<Anwendung> für 10 min freizugeben (<Aufrufer>, <Dienst>)“
- Anwendung = nächste Claude-Session (claude-Prozess)
  - sonst oberster Prozess eines App-Bundles
  - sonst oberster Prozess unter launchd
- Jede Claude-Session braucht eine eigene Freigabe.
- Freigabe gilt 10 min ab Bestätigung (`freigabe_minuten`)
- `freigabe_gleitend: true` verlängert bei jeder Anfrage
- Ablehnen: Anwendung 60 s gesperrt
- Keine Antwort in 120 s: abgelehnt
- Parallele Anfragen derselben Anwendung warten auf denselben Dialog.

Menüleiste (Icon PX):
- Freigaben mit Restzeit und Diensten
- Widerrufen je Anwendung
- Alle Freigaben widerrufen
- Log öffnen
- Token-Proxy beenden (bleibt aus bis zum nächsten Login)

## Bitwarden
- Nur die Proxy-App ruft `bw` auf. Claude und Skripte nie.
- Einmal einrichten (Marcell, im Terminal): `bw config server <Vaultwarden-URL>`, dann `bw login`.
- Entsperren: Dialog „Bitwarden entsperren“ bei der ersten Anfrage. Master-Passwort geht nur per stdin an `bw`.
- Session-Key liegt nur im Speicher des Proxys. Verfall nach `sitzung_minuten` (30) ohne Nutzung, bei „Bitwarden sperren“ und beim Beenden.
- Während eines Abrufs steht der Session-Key in der Umgebung des `bw`-Prozesses. Prozesse desselben Benutzers können ihn lesen.
- Verweis: `bw://<Eintrag>/<Feld>`. Feld = password, username, notes, uri, totp. Eintrag = Name oder ID in Bitwarden.
- Standard: Eintragsname = `token-<dienst>`, Feld password.
- Eintrag fehlt lokal: der Proxy führt einmal `bw sync` aus.
- Touch-ID-Entsperren der CLI: Flag `biometrics-sdk-ipc` in `bw` 2026.11.0 aus. Wechsel auf Weg B ohne Umbau, sobald Bitwarden es freigibt.

## 1Password (Add-on, ab 2.2)
- Verweis `op://<Tresor>/<Eintrag>/<Feld>` statt `bw://`. Beide Arten in einer Config möglich.
- Der Proxy holt alle `op://`-Werte einer Anfrage mit einem `op inject`.
- Freigabe per Touch ID in 1Password. Kein Master-Passwort-Dialog im Proxy.
- Pfad der CLI: `"op"` in `config.json`. Standard `/opt/homebrew/bin/op`.
- `op` startet über `tp_spawn` eigenverantwortlich (disclaim). Sonst verweigert macOS-TCC den Zugriff ohne Dialog.
- Einmal einrichten: 1Password-App, Einstellungen, Entwickler, CLI-Integration an.

## Antworten des Proxys

| Code | Meldung | Abhilfe |
|---|---|---|
| 403 | nur lokale Skripte | Kein Browser. Host 127.0.0.1 oder localhost. |
| 403 | Anwendung nicht erkennbar | Aufruf aus eigenem Benutzerkonto |
| 403 | Touch ID abgelehnt | Erneut aufrufen und bestätigen |
| 403 | gesperrt nach Ablehnung | 60 s warten |
| 404 | unbekannter Dienst | Liste steht im Body |
| 503 | Config fehlt oder ungültig | `~/.config/token-proxy/config.json` prüfen |
| 503 | nicht eingerichtet | Verweis fehlt in `refs` |
| 503 | Bitwarden gesperrt, nicht angemeldet oder Entsperren abgebrochen | Dialog bestätigen; sonst `bw login` im Terminal |
| 502 | Anmeldung fehlgeschlagen | Wert im Passwortmanager prüfen |
| 502 | nicht erreichbar | Netz oder Dienst down |

Alle anderen Codes kommen vom Dienst selbst.

## Timeouts

- Client-Timeout mindestens 150 s
  - Grund: erste Anfrage wartet auf Touch ID
- Abruf beim Passwortmanager läuft seriell, eine Anfrage zur Zeit.
- Viele parallele Sessions: Warteschlange
  - Erfahrung 19.11.2026: 40–100 s je Aufruf
- Bei Timeout 2 min warten. Max 3 Versuche.

## Schutz

- Lauscht nur auf 127.0.0.1
- Browser-Anfragen (`Origin`, `Sec-Fetch-Mode`) und fremder Host: 403
- Folgt keinen Redirects
  - Grund: Schlüssel ginge an fremden Host
- Werte, die ein Dienst zurückspiegelt, ersetzt der Proxy durch `<Passwortmanager>` (nur exakte Werte ab 6 Byte)
- Werte nur für eine Anfrage im Speicher, danach verworfen
- Log `~/Library/Logs/token-proxy.log`: Methode, Dienst, Pfad (80 Zeichen), Status, Anwendung. Nie Werte. Nie Query.

## Einstellungsfenster (ab 2.3)
- Menüleiste, Einstellungen … (Cmd+,)
- Oder App öffnen: `/Applications/Token-Proxy.app` (Finder, Spotlight, gibby)
  - Verknüpfung auf das root-geschützte Programm, legt der Installer an
  - Ein zweiter Start öffnet die Einstellungen der laufenden Instanz.
- Öffnen per Touch ID.
- Ohne Touch ID: GUI-Passwort, einmal angelegt.
- Das GUI-Passwort liegt als PBKDF2-Hash in `config.json` (`gui_passwort`).
- Reiter Dienste: Name, Basis, Art, Schlüssel mit Verweis.
- Reiter Allgemein: Port, Freigabe, CLI-Pfade, GUI-Passwort.
- Speichern schreibt die Config als root. macOS fragt das Administrator-Passwort.
- Fenster schließen sperrt wieder.
- Selbsttest ohne GUI: `Token-Proxy --einstellungen-test`

## Dienst hinzufügen

1. `dienste` in `config.json`: Name, `basis` (https), `art`, `schluessel`
   - Arten: `bearer`, `basic` (2 Schlüssel: Login + Passwort), `header:<Name>`, `query:<Name>`, `google-oauth` (3 Schlüssel), `helpscout` (2 Schlüssel: App-ID + App-Secret)
2. `refs` in `config.json`: Schlüsselname -> `bw://<Eintrag>/<Feld>` oder `op://<Tresor>/<Eintrag>/<Feld>`
3. Kein Neubau, kein Neustart nötig.

- `config.json` liest der Proxy bei jeder Anfrage neu.
- Port nur beim Start.
- Neuer Quellcode: `./build.sh --install`, dann `launchctl kickstart -k gui/$UID/com.breathworkspace.token-proxy`

## Betrieb

- Start per LaunchAgent beim Login (`RunAtLoad`)
- Neustart nur nach Absturz (`KeepAlive` mit `SuccessfulExit = false`)
- Testinstanz auf anderem Port, läuft neben der Hauptinstanz:

```
TOKEN_PROXY_PORT=8701 ~/Applications/Token-Proxy.app/Contents/MacOS/Token-Proxy
```

- Nach Neustart ist der Port bis ~30 s belegt (TIME_WAIT). Die App versucht es alle 5 s.

## Fallen

- macOS-TCC: `bw` startet über `tp_spawn` mit `responsibility_spawnattrs_setdisclaim` (`peer.c`). Bei Bitwarden ungeprüft.
- `bw` ist ein Node-Programm: 1–3 s je Abruf. Ein Dienst mit zwei Schlüsseln braucht zwei Abrufe.
- `bw` startet mit minimaler Umgebung (PATH, HOME, USER, TMPDIR, BW_NOINTERACTION, BW_SESSION).
- Ändert ein Tresoreintrag, greift `bw get` auf die lokale Kopie. Bei „nicht gefunden“ synchronisiert der Proxy einmal.
- AutoDNS fehlt: die API verlangt 2FA-Token. Später als Dienst mit `totp` prüfen.

## Dienst googlesearchconsole (Art `google-oauth`, 22.11.2026)
- Aufruf: `http://127.0.0.1:8700/googlesearchconsole/<pfad>`. Basis `https://searchconsole.googleapis.com`.
- Beispiel (Test, 200 = ok): `curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8700/googlesearchconsole/webmasters/v3/sites`
- Bitwarden-Eintrag `api-googlesearchconsole`: Benutzername = client_id, Passwort = client_secret, Notizen = refresh_token.
- Ablauf: Proxy nutzt das gemerkte Access-Token. Antwortet Google 401, holt er ein neues per Refresh-Token und wiederholt einmal. Kein Timer. Token nur im Speicher.
- `invalid_grant` = Refresh-Token ungültig (widerrufen, 6 Monate ungenutzt, oder Zustimmungsbildschirm noch im Test nach 7 Tagen). Dann neu anmelden:
  `python3 -I ~/.local/share/token-proxy/google-anmelden.py ~/.config/gsc/client_secret.json`
- Config-Block (Dienste) für `sudo nano "/Library/Application Support/token-proxy/config.json"`:
```
    "googlesearchconsole": {
      "basis": "https://searchconsole.googleapis.com",
      "art": "google-oauth",
      "schluessel": ["api_gsc_client_id", "api_gsc_client_secret", "api_gsc_refresh_token"]
    },
```
- Config-Block (refs):
```
    "api_gsc_client_id": "bw://api-googlesearchconsole/username",
    "api_gsc_client_secret": "bw://api-googlesearchconsole/password",
    "api_gsc_refresh_token": "bw://api-googlesearchconsole/notes"
```
- Neue Programmversion: `cd ~/Documents/Projects/tmp/token-proxy && ./build.sh`, danach `zsh ~/.local/share/token-proxy/programm-aktualisieren.sh`. Config bleibt. (`installieren-geschuetzt.sh` nicht mehr nutzen: es braucht `~/.config/token-proxy/config.json`, die nicht mehr existiert, und würde die Config überschreiben.)
- Alles in einem Lauf (Bitwarden lesen, Login, Eintrag ordnen, Config, Programm, Test): `python3 -I ~/.local/share/token-proxy/gsc-einrichten.py`. Liest ID und Secret aus `api-googlesearchconsole` am Muster, keine JSON nötig.

## Update-Prüfung
- Datei `VERSION` im Repo (Zweig `main`) nennt die aktuelle Version.
- Der Proxy liest sie 30 s nach dem Start und danach alle 24 h.
- Adresse: `https://raw.githubusercontent.com/xmarzl/tool-token-proxy/main/VERSION`
- Vergleich mit `CFBundleShortVersionString` in `Info.plist`, zahlenweise (2.10 > 2.9).
- Neuer: Menüleiste zeigt „Update <Version> installieren …".
- Klick öffnet den Dialog „Version <X> installieren? Ja / Nein".
- Bei Ja: Download, Prüfsumme, macOS-Passwortdialog, Austausch, Neustart.
- „Nach Updates suchen …“ antwortet immer: „aktuell“, „verfügbar“ (dann gleich der Dialog) oder Fehler.
- Ohne Oberfläche: `"/Library/Application Support/token-proxy/Token-Proxy.app/Contents/MacOS/Token-Proxy" --update`. Fragt im Terminal „Installieren? [j/N]“. Das sudo-Passwort fragt das Terminal. Gleicher Download, gleiche Prüfungen.
- Läuft die App nicht im geschützten Ordner `/Library/Application Support/token-proxy/`, öffnet der Klick nur die Projektseite.
- `/_status` zeigt `version` und `update`.
- Installiert wird nie still. Immer erst Dialog „Ja", dann Passwortdialog.
- Quelle: `dist/<Version>/Token-Proxy.zip` und `.sha256` im Repo, Zweig `main` (raw.githubusercontent.com).
- Der Proxy prüft die SHA-256-Summe. Der Helfer prüft sie als root erneut an einer root-eigenen Kopie.
- Der Helfer prüft Bundle-ID, Version und Signatur der entpackten App.
- Der Helfer (`Contents/Resources/update-helfer.sh`) startet nur aus dem root-eigenen Ordner und nur ohne Schreibrecht für andere.
- Ziel ist fest `/Library/Application Support/token-proxy/Token-Proxy.app`. Config bleibt.
- Neustart per `launchctl kickstart -k`. Log: `Selbst-Update …`.
- Grenze: Die Prüfsumme liegt im selben Release. Sie schützt vor kaputten Downloads, nicht vor einem gekaperten GitHub-Konto.
- Handarbeit bleibt möglich: `git pull`, `zsh quelle/build.sh`, `zsh werkzeuge/programm-aktualisieren.sh`.
- Version 2.3 und älter kann das nicht. Einmal von Hand auf 2.5 oder höher. `--update` gibt es ab 2.5.
- Gesendet wird nur die Anfrage (IP, User-Agent `Token-Proxy/<Version>`). Keine Config, keine Schlüssel.
- Abschalten: `"update_pruefung": false` in der Config.
- Neue Version veröffentlichen:
  1. `VERSION` und `CFBundleShortVersionString` gleichzeitig erhöhen, `CFBundleVersion` +1.
  2. `zsh werkzeuge/release-bauen.sh` baut `dist/<Version>/Token-Proxy.zip` und `.sha256`.
  3. Alles in einem Commit. Zweig nach `main`.
  4. Dann sieht der Proxy `VERSION` und `dist/<Version>/` gleichzeitig.

## Art `helpscout` (Add-on, ab 2.2)
- Schlüssel: App-ID und App-Secret der HelpScout-App.
- Der Proxy holt je Anfrage ein Token per `client_credentials` bei `https://api.helpscout.net/v2/oauth2/token`.
- Ruft ein Skript selbst `/<dienst>/v2/oauth2/token` auf, antwortet der Proxy mit dem Platzhalter `token-proxy`.
- Bestehende HelpScout-Skripte laufen damit ohne Umbau.

## Passwortmanager ein- und ausschalten (ab 2.7)
- Schalter `bitwarden_aktiv` und `onepassword_aktiv` in `config.json`, im Reiter Allgemein als „1Password verwenden“ und „Bitwarden verwenden“.
- Ohne Schalter gilt ein Passwortmanager als aktiv, wenn sein Programm existiert und mindestens ein Verweis (`bw://` oder `op://`) ihn nutzt.
- Ausgeschaltet: Der Menüeintrag „Bitwarden sperren“ fehlt. Dienste mit Verweis auf ihn antworten mit 503 „… ist in den Einstellungen von Token-Proxy ausgeschaltet“.

## Aktive Sessions und Log (ab 2.7)
- Menü: Panel zeigt die 3 jüngsten Freigaben. „Weitere anzeigen“ öffnet das Sessions-Fenster. Dasselbe steht in den Einstellungen im Reiter „Aktive Sessions“.
- Das Sessions-Fenster ist nur lesend. Widerrufen geht dort je Session.
- Log je Session: Zeilen, die den Anwendungsnamen enthalten (zwei Sessions im selben Ordner teilen sich den Namen).
- Abrufe beim Passwortmanager stehen je Manager im Log: `1Password: 2 Wert(e) in 1.1 s` und `Bitwarden: 1 Wert(e) in 3.8 s` (ab 2.9, vorher `Passwortmanager:`).
- Widerrufen ist ein Schild-Knopf mit X, in Panel und Sessions-Fenster (ab 2.9).
- Logzeilen beginnen ab 2.8 mit der Anwendung in eckigen Klammern: `[Claude Code · projekte/webshop] GET github/user -> 200`. Das Fenster kürzt auf `[Claude]`. Ältere Zeilen mit der Anwendung am Ende zeigt das Fenster ebenfalls vorn.
- „Log öffnen“ zeigt das Ende der Logdatei im eigenen Fenster (letzte 200 KB). Die volle Datei wird nie geladen.
- Menü-Panel: Kein Tastaturfokus auf Einträgen, Leertaste, Return und Enter werden verschluckt (nur Mausklick löst aus, Esc schließt, ⌘, und ⌘Q gelten). Menü-Panel: Linksklick. Rechtsklick oder Optionstaste öffnen das native Menü.

## Dienst-Regeln (ab 3.0)
- Je Dienst in `config.json` unter `regeln`:
```
"github": {
  "basis": "https://api.github.com", "art": "bearer", "schluessel": ["token_github"],
  "testpfad": "user",
  "regeln": {
    "standard": "alles",
    "anwendungen": { "Claude Code": "lesen", "python3 export.py": "gesperrt" },
    "gesperrt": ["PATCH repos/*/*/git/refs/heads/main", "DELETE repos/**"]
  }
}
```
- `standard` und Werte unter `anwendungen`: `alles`, `lesen` (GET, HEAD, OPTIONS), `gesperrt`. Unbekannter Wert gilt als `gesperrt`.
- Anwendungen passen nach Namensanfang, der längste Anfang gewinnt, Groß- und Kleinschreibung egal. `Claude Code` trifft jede Claude-Session.
- `gesperrt`: Zeilen `METHODE muster`, Methode `*` für alle. `*` = ein Pfadteil, `**` = beliebig tief, `?` = ein Zeichen. Ungültige Zeile sperrt den Dienst.
- Der Pfad wird vor dem Vergleich dekodiert. Verboten sind `..`, `%2f`, `%5c`, `%25`, `%00`, Backslash und Steuerzeichen.
- Verboten: 403 mit `Regel: …`, Log `[Anwendung] GET dienst/pfad -> 403 (Regel: …)`. Kein Touch-ID-Dialog.
- Bei aktiven Regeln fehlen `X-HTTP-Method-Override`, `X-Method-Override` und `X-HTTP-Method` in der weitergeleiteten Anfrage.
- `#` und `;` im Pfad sind verboten. Vor Touch ID läuft eine zweite Prüfung auf dem Pfad der gebauten URL.
- Header, deren Name `method` enthält (auch mit Unterstrich), fehlen bei aktiven Regeln.
- Gleich lange Anwendungsanfänge (nur Groß-/Kleinschreibung verschieden): der strengste Modus gilt. Falsche Typen in `regeln` (Text statt Liste, Liste statt Objekt) sperren den Dienst.
- Empfehlung: `standard` auf `lesen`, Ausnahmen lockern. Anwendungen erkennt der Proxy am Namen, ein umbenanntes Programm bekommt den Standard.
- Test: `Token-Proxy --regeln-test` (53 Prüfungen).

## Hinweise, Warnung, Notfall, Verbindungstest (ab 3.0)
- `benachrichtigungen` (Standard an): macOS-Hinweis bei Freigabe, Ablehnung, Regel-Blockade, Passwortmanager-Fehler, Notfall, Warnung.
- `warnung_aktiv` (Standard an) und `warnung_anfragen` (Standard 60): Warnung, wenn eine Anwendung mehr Anfragen pro 60 Sekunden stellt. Höchstens eine Warnung je Anwendung und 5 Minuten. Log `[Anwendung] Warnung: n Anfragen in 60 s`.
- `notfall_taste` (Standard an): ⌃⌥⌘X und Menüpunkt „Notfall: alles sperren“. Widerruft alle Freigaben, verwirft Google-Tokens, `bw lock`, `op signout --all` und sperrt neue Anfragen 10 Minuten (403 „Notfall-Sperre aktiv“). Aufheben: Menüpunkt „Notfall-Sperre aufheben“. Log `NOTFALL (…)`.
- `testpfad` je Dienst und Knopf „Verbindung testen“ im Reiter Dienste. Testet auch ungespeicherte Verweise. Ergebnis: Status und Dauer, nie der Inhalt.
- Gehärtet bauen: `zsh quelle/build.sh --gehaertet` (Hardened Runtime, noch nicht Standard).

