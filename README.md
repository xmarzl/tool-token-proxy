<p align="center">
  <img src="docs/bilder/hero.png" alt="Token-Proxy: Deine KI nutzt API-Schlüssel. Sie sieht sie nie. Illustration mit Client, Proxy und API: Der Client ruft den Proxy ohne Schlüssel auf, der Proxy setzt den Schlüssel auf dem Weg zur API ein." width="100%">
</p>

> [!IMPORTANT]
> **Eine KI darf deine Passwörter nie sehen.**
> Was ein KI-Agent lesen kann, steht in seinem Kontext: im Prompt, im Transkript, in Logs und in Antworten.
> Token-Proxy hält deine API-Schlüssel dort heraus. Sie bleiben in 1Password oder Bitwarden und werden erst im Proxy eingesetzt.

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-5ee0ff?labelColor=0a1024">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-ohne%20Abh%C3%A4ngigkeiten-8b6cff?labelColor=0a1024">
  <img alt="1Password und Bitwarden" src="https://img.shields.io/badge/1Password%20%C2%B7%20Bitwarden-3ddc97?labelColor=0a1024">
  <img alt="Quelloffen" src="https://img.shields.io/badge/Quelloffen-PolyForm%20Noncommercial-ff9f43?labelColor=0a1024">
</p>

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Warum das wichtig ist

KI-Agenten wie Claude Code, Skripte und Automationen brauchen Zugang zu APIs.
Der übliche Weg legt den Schlüssel dorthin, wo die KI ihn lesen kann.

- `.env`-Datei im Projekt
- Umgebungsvariable in der Shell
- Schlüssel im Prompt oder in der Konfiguration des Agenten
- Ausgabe von `op read` oder `bw get` im Terminal des Agenten

Was die KI lesen kann, landet im Kontext. Von dort kann es in Logs, Transkripten und Antworten auftauchen.

<img src="docs/bilder/trenner.png" alt="" width="100%">

## So funktioniert es

Die KI kennt nur eine Adresse. Den Schlüssel kennt nur der Proxy.

```
curl http://127.0.0.1:8700/github/user
```

Der Aufruf enthält keinen Schlüssel. Der Proxy setzt ihn erst auf dem Weg zur API ein.

<img src="docs/bilder/ablauf.png" alt="Ablauf einer Anfrage in 8 Schritten: 1 Die KI ruft den Proxy ohne Schlüssel auf. 2 Der Proxy fragt per Touch ID, ob die Anwendung 10 Minuten freigegeben wird. 3 Du bestätigst mit dem Finger. 4 Der Proxy holt den Schlüssel aus 1Password oder Bitwarden. 5 Der Schlüssel liegt nur im Speicher des Proxys. 6 Der Proxy ruft die API mit Authorization-Header auf. 7 Die API antwortet. 8 Der Proxy gibt die Antwort an die KI weiter, der Schlüssel darin ist geschwärzt." width="100%">

<details>
<summary>Ablauf als Text</summary>

1. Die KI ruft `127.0.0.1:8700/github/user` ohne Schlüssel auf.
2. Der Proxy fragt per Touch ID, ob die Anwendung 10 Minuten freigegeben wird.
3. Du bestätigst mit dem Finger.
4. Der Proxy holt den Schlüssel aus 1Password oder Bitwarden. Nur der Proxy fragt.
5. Der Schlüssel liegt nur im Speicher des Proxys.
6. Der Proxy ruft die API mit `Authorization`-Header auf.
7. Die API antwortet.
8. Der Proxy gibt die Antwort an die KI weiter. Der Schlüssel darin ist geschwärzt.

</details>

| Was die KI sieht | Was die KI nie sieht |
|---|---|
| Adresse `127.0.0.1:8700/<dienst>/<pfad>` | Den Schlüssel selbst |
| Antwort der API | Den Authorization-Header |
| Liste der Dienstnamen (`/_status`) | Master-Passwort und Session-Key |
| Fehlercode bei Ablehnung | Inhalt des Tresors |

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Schutz im Überblick

| Bedrohung | Wirkung |
|---|---|
| KI durchsucht Dateien, Umgebung, Prompt | Dort liegt kein Schlüssel. Die Config enthält nur Verweise wie `op://Tresor/Eintrag/Feld`. |
| KI nutzt eine Freigabe für eine gefährliche Aktion (zum Beispiel `main` überschreiben) | Dienst-Regeln sperren Methoden und Pfade, auch je Anwendung. Mehr unter „Dienst-Regeln“. |
| KI ruft den Proxy ohne Erlaubnis auf | Touch ID erscheint. Ohne Bestätigung gibt es keine Antwort und 60 s Sperre. |
| KI ändert die Config und biegt einen Dienst auf einen fremden Host um | Die Config gehört root. Schreiben ist ohne Administrator-Passwort unmöglich. |
| KI tauscht Programm oder LaunchAgent aus | Beides liegt unter `/Library/` und gehört root. |
| Webseite im Browser ruft `localhost:8700` auf | Anfragen mit `Origin`-Header oder fremdem Host antwortet der Proxy mit 403. |
| API spiegelt den Schlüssel in der Antwort zurück | Der Proxy ersetzt ihn durch `<Passwortmanager>`. |
| API antwortet mit Weiterleitung auf einen anderen Host | Der Proxy folgt keinem Redirect. Der Schlüssel geht nur an den Host aus der Config. |
| Log verrät Werte | Das Log enthält Methode, Dienst, Pfad, Status, Anwendung. Nie Werte, nie Query. |

Jede Zeile lässt sich im Quellcode nachlesen (`quelle/main.swift`, `quelle/einstellungen.swift`).
Die Grenzen stehen weiter unten ohne Beschönigung.

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Die Root-Datei

Alles, was den Proxy steuert, liegt unter `/Library/Application Support/token-proxy/` und gehört `root`.
Auszug aus `ls -ld`, Spalten gekürzt:

```
$ ls -ld "/Library/Application Support/token-proxy" \
         "/Library/Application Support/token-proxy/config.json" \
         "/Library/Application Support/token-proxy/Token-Proxy.app" \
         /Library/LaunchAgents/com.breathworkspace.token-proxy.plist
drwxr-xr-x  root  wheel  /Library/Application Support/token-proxy
-rw-r--r--  root  wheel  /Library/Application Support/token-proxy/config.json
drwxr-xr-x  root  wheel  /Library/Application Support/token-proxy/Token-Proxy.app
-rw-r--r--  root  wheel  /Library/LaunchAgents/com.breathworkspace.token-proxy.plist
```

Schreibversuch als normaler Benutzer (04.12.2026, Rechner des Autors, Ausgabe gekürzt):

```
$ : >> "/Library/Application Support/token-proxy/config.json"
permission denied: /Library/Application Support/token-proxy/config.json
$ rm "/Library/Application Support/token-proxy/config.json"
rm: /Library/Application Support/token-proxy/config.json: Permission denied
```

Der Proxy prüft das bei jeder Anfrage selbst (`Konfig.geschuetzt()`).
Die Config zählt nur, wenn alle Bedingungen stimmen. Sonst antwortet der Proxy mit 503 und gibt nichts heraus.

- Datei gehört root
- Datei ist kein Symlink
- Datei ist für Gruppe und andere nicht schreibbar
- Ordner gehört root
- Ordner ist für Gruppe und andere nicht schreibbar

Warum das wichtig ist: Dienste stehen nur in der Config.
Könnte eine KI die Config ändern, bräuchte sie keinen Schlüssel zu lesen.
Sie könnte einen Dienst mit eigener Adresse anlegen und den Proxy den Schlüssel dorthin schicken lassen.
Die Root-Eigentümerschaft schließt diesen Weg.

Was in der Config steht, ist kein Geheimnis. Sie darf lesbar sein.

```json
{
  "dienste": {
    "github": { "basis": "https://api.github.com", "art": "bearer", "schluessel": ["token_github"] }
  },
  "refs": {
    "token_github": "op://Entwicklung/GitHub/token"
  },
  "freigabe_minuten": 10
}
```

Das Beispiel ist erfunden. Eine echte Config enthält Dienstnamen und Verweise, nie Schlüsselwerte.

<img src="docs/bilder/trenner.png" alt="" width="100%">

## So sieht es aus

Die Bilder sind die echten Ansichten der App, gezeichnet mit erfundenen Beispieldaten.
Das Fenster ist dunkel im Stil eines Netzwerk-Werkzeugs.
`werkzeuge/bilder-rendern.sh` erzeugt sie neu. Das Skript liest weder Config noch Log noch Passwortmanager.

### Einstellungen: Dienste und Verweise

<img src="docs/bilder/einstellungen-dienste.png" alt="Einstellungsfenster, Reiter Dienste: links die Liste der Dienste, rechts Verbindung, Schlüssel mit Verweis op://Entwicklung/GitHub/token und die Route 127.0.0.1:8700 nach api.github.com" width="780">

Pro Dienst stehen dort Name, Basis-URL (nur `https://`), Art der Anmeldung und der Verweis auf den Tresor-Eintrag.
Der Schlüssel selbst erscheint nie, nur der Verweis.
Die Karte Route zeigt den Weg einer Anfrage: lokale Adresse, Ziel und der Header, den der Proxy einsetzt. Die Punkte stehen für den Schlüssel.

Arten der Anmeldung: `bearer`, `basic`, `header:<Name>`, `query:<Name>`, `google-oauth`, `helpscout`.

### Einstellungen sind gesperrt

<img src="docs/bilder/einstellungen-gesperrt.png" alt="Gesperrtes Einstellungsfenster mit Illustration von Client, Proxy und API, Knopf Mit Touch ID entsperren und Passwortfeld" width="780">

Das Fenster öffnet nur nach Touch ID oder GUI-Passwort.
Das Passwort liegt als PBKDF2-SHA256-Hash (300 000 Runden) in der Config.
Beim Schließen sperrt das Fenster wieder.
Speichern schreibt die Config als root. macOS fragt dafür das Administrator-Passwort.

### Einstellungen: Allgemein

<img src="docs/bilder/einstellungen-allgemein.png" alt="Einstellungsfenster, Reiter Allgemein: Port, Freigabedauer, Pfade zu op und bw, Bitwarden-Sitzung, GUI-Passwort" width="780">

1Password und Bitwarden lassen sich einzeln ein- und ausschalten.
Ohne Schalter gilt ein Passwortmanager als aktiv, wenn sein Programm existiert und ein Verweis ihn nutzt.
Ausgeschaltet: Der Menüeintrag fehlt. Dienste mit Verweis auf ihn antworten mit 503.

### Menüleiste

<img src="docs/bilder/menueleiste.png" alt="Menü des Token-Proxy: Kopf mit Adresse 127.0.0.1:8700, drei von fünf aktiven Freigaben mit Restzeit, Diensten und Knopf Widerrufen, darunter Weitere anzeigen, Alle Freigaben widerrufen, Einstellungen, Bitwarden sperren, Log öffnen, Update-Suche und Beenden" width="460">

Ein Klick auf das Symbol öffnet dieses Panel.
Es zeigt die 3 jüngsten Freigaben mit Anwendung, Diensten und Restzeit.
Weitere Freigaben stehen hinter „Weitere anzeigen“.
Widerrufen entzieht eine Freigabe sofort.
„Bitwarden sperren“ erscheint nur, wenn Bitwarden in den Einstellungen aktiv ist.
Das Panel liegt in einer festen Fensterebene über allen Programmfenstern.
Rechtsklick oder Optionstaste öffnen das native macOS-Menü mit denselben Funktionen.

### Aktive Sessions

<img src="docs/bilder/einstellungen-sessions.png" alt="Reiter Aktive Sessions: links fünf Sessions mit Diensten und der Eintrag Gesamtes Log, rechts die gewählte Session mit Restzeit, Fortschrittsbalken, Widerrufen und dem Log dieser Session mit farbigen Statuspunkten" width="780">

Der Reiter zeigt alle Freigaben, nicht nur drei.
Rechts steht das Log der gewählten Session. „Gesamtes Log“ zeigt alles.
Dasselbe Fenster öffnet „Weitere anzeigen“ im Panel, ohne Entsperren und nur lesend.

### Log

<img src="docs/bilder/log.png" alt="Log-Fenster im Proxy-Design: Suchfeld und farbige Zeilen, grün für Erfolg, orange für Ablehnung, rot für Fehler" width="780">

Das Log-Fenster zeigt nur das Ende der Datei und aktualisiert sich alle 2 Sekunden.
Es enthält Methode, Dienst, Pfad, Status und Anwendung. Nie Werte, nie Query.

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Freigabe per Touch ID

Jede Anwendung braucht eine eigene Freigabe, gilt 10 Minuten und lässt sich jederzeit widerrufen.

- Anwendung ist die nächste Claude-Session, sonst die oberste App, sonst der oberste Prozess unter `launchd`.
- Jede Claude-Session fragt einzeln. Eine Freigabe überträgt sich nicht auf andere Sessions.
- Der Dialog nennt Anwendung, aufrufendes Skript und Dienst.
- Ablehnen sperrt die Anwendung 60 s.
- Keine Antwort in 120 s gilt als Ablehnung.
- Die Anwendung erkennt der Proxy am Prozess hinter der TCP-Verbindung (`quelle/peer.c`).

Dialogtext:

```
Claude Code · projekte/webshop für 10 min freizugeben (curl, github)
```

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Dienst-Regeln

Die Freigabe sagt, wer fragen darf. Die Regeln sagen, was er damit tun darf.
Sie stehen je Dienst im Reiter Dienste unter „Berechtigungen“.

- Standard: Alles erlaubt, Nur lesen (GET, HEAD, OPTIONS) oder Gesperrt.
- Ausnahmen je Anwendung nach Namensanfang. `Claude Code` gilt für jede Claude-Session, egal aus welchem Ordner sie startet.
- Gesperrte Pfade mit Methode, zum Beispiel `PATCH repos/*/*/git/refs/heads/main`. `*` steht für einen Pfadteil, `**` für beliebig viele.
- Die Prüfung läuft vor dem Touch-ID-Dialog. Verbotenes löst keinen Dialog aus und berührt den Passwortmanager nicht. Die Antwort ist 403 mit Grund.
- Im Zweifel gesperrt: unbekannter Modus, unlesbare Regel, `..`, kodierte Schrägstriche und doppelte Kodierung.
- Prozent-Kodierung wird aufgelöst, Groß- und Kleinschreibung zählt nicht. `%6Dain` ist `main`.
- Bei aktiven Regeln entfernt der Proxy `X-HTTP-Method-Override`, sonst ließe sich eine Methode beim Dienst umbiegen.
- Verboten sind außerdem `#` (Fragment) und `;` (Pfadparameter), weil ein Dienst sie anders liest als der Proxy.
- Eine zweite Prüfung läuft auf dem Pfad, der wirklich gesendet wird, ebenfalls vor Touch ID. Wo beide Lesarten abweichen, gewinnt die Sperre.
- Geprüft mit `Token-Proxy --regeln-test` (53 Prüfungen).

Sicher einstellen: **Standard auf „Nur lesen“, Ausnahmen lockern.** Eine Anwendung, die der Proxy nicht kennt, bekommt dann nie mehr als den Standard.

Grenzen:
- Die Regeln sehen Methode und Pfad, nicht den Inhalt. Bei GraphQL (`POST graphql`) lässt sich eine Abfrage nicht von einer Änderung trennen. Dort `POST graphql` sperren oder ein Token mit minimalen Rechten nehmen.
- Anwendungen erkennt der Proxy am Namen. Eine KI mit Shell kann ein Programm unter anderem Namen starten und so aus der Claude-Kette treten. Dann gilt der Standard-Modus, nicht die Ausnahme. Der Touch-ID-Dialog zeigt deshalb Name und Pfad des Programms. Eine Bindung an die Code-Signatur steht im Backlog.
- Manche Dienste (Rails, Laravel) lesen `_method=PATCH` im Body eines `POST`. Für sensible Pfade deshalb die Methode `*` sperren, zum Beispiel `* repos/*/*/git/refs/heads/main`.

## Notfall, Hinweise und Verbindungstest

- **Notfall:** Menü „Notfall: alles sperren“ oder Tastenkürzel ⌃⌥⌘X. Alle Freigaben werden widerrufen, gemerkte Google-Tokens verworfen, Bitwarden gesperrt, die 1Password-CLI abgemeldet. Danach lehnt der Proxy 10 Minuten lang alles ab, auch ohne Touch ID, bis du im Menü „Notfall-Sperre aufheben“ wählst. Ein Touch-ID-Dialog, der beim Notfall offen war, zählt danach als abgelehnt.
- **Tastatur im Panel:** Leertaste, Return und Enter lösen dort nie etwas aus. „Alle Freigaben widerrufen“, „Notfall“ und „Beenden“ gehen nur per Mausklick. Die 1Password-App selbst bleibt entsperrt, sie lässt sich nicht per CLI sperren.
- **Benachrichtigungen:** bei Freigabe, Ablehnung, blockierter Regel und Passwortmanager-Fehlern. Nur Anwendung und Dienst, nie Werte. Abschaltbar.
- **Warnung bei vielen Anfragen:** ab einer einstellbaren Zahl pro Minute und Anwendung, höchstens einmal in 5 Minuten. Abschaltbar.
- **Verbindung testen:** Knopf im Dienst. Ein GET an Basis und Testpfad mit der echten Anmeldung. Das Ergebnis zeigt nur Status und Dauer, nie den Inhalt.

## Gehärtet bauen (optional)

```
zsh quelle/build.sh --gehaertet
```

Das aktiviert die Hardened Runtime von macOS. Prozesse desselben Benutzers können sich dann nicht mehr per Debugger an den Proxy hängen und keinen Code einschleusen. Der Proxy hält Schlüssel kurz im Speicher, dieser Weg wird enger. Noch nicht Standard: Speichern der Config, Update und Touch ID müssen erst auf deinem Rechner getestet sein. Plan und Backlog: [`docs/ROADMAP.md`](docs/ROADMAP.md).

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Installation

Voraussetzung: macOS 14 oder neuer, Xcode Command Line Tools, 1Password-CLI (`op`) oder Bitwarden-CLI (`bw`).

1. Passwortmanager vorbereiten
   - 1Password: App, Einstellungen, Entwickler, CLI-Integration einschalten
   - Bitwarden: `bw config server <URL>` (nur bei eigenem Server), dann `bw login`
2. Startconfig anlegen unter `~/.config/token-proxy/config.json` (Aufbau wie im Beispiel oben)
3. Bauen und geschützt installieren

```
git clone https://github.com/xmarzl/tool-token-proxy.git
cd tool-token-proxy
zsh quelle/build.sh
zsh werkzeuge/installieren-geschuetzt.sh
```

Das Installationsskript fragt einmal nach dem sudo-Passwort. Es erledigt dann diese Schritte:

- kopiert App und Config nach `/Library/Application Support/token-proxy/`
- setzt Besitzer `root:wheel` und entzieht anderen das Schreibrecht
- legt den LaunchAgent unter `/Library/LaunchAgents/` an
- legt die Verknüpfung `/Applications/Token-Proxy.app` an (Finder, Spotlight)
- löscht die Startconfig im Home-Ordner
- startet den Proxy

Das Skript ist nur für die Erstinstallation.
Bei bestehender Installation würde es die Config überschreiben.
Dafür gilt `zsh werkzeuge/programm-aktualisieren.sh` nach dem Bauen.

Danach lassen sich Dienste im Einstellungsfenster pflegen (Menüleiste, Einstellungen).
Updates kommen über das Menü (Nach Updates suchen). Installiert wird nie still.

Ausführliche Doku: [`docs/NUTZUNG.md`](docs/NUTZUNG.md)

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Dem Agenten den Weg zeigen

In die Anweisungen des Agenten (zum Beispiel `CLAUDE.md`) gehört die Adresse, nie ein Schlüssel.

```
APIs erreichst du über http://127.0.0.1:8700/<dienst>/<pfad>.
Der Proxy setzt die Anmeldung ein. Rufe nie op, bw oder security selbst auf.
Beim ersten Aufruf bestätigt der Benutzer per Touch ID. Timeout mindestens 150 s.
```

Empfehlung für Claude Code: Die direkten Wege zu den Passwortmanagern sperren.
Das ist eine Regel im Agenten, kein harter Schutz (siehe Grenzen).

```json
{
  "permissions": {
    "deny": ["Bash(op:*)", "Bash(bw:*)"]
  }
}
```

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Grenzen

Der Proxy hält Schlüssel aus dem Kontext der KI heraus. Er macht eine KI nicht harmlos.

| Grenze | Folge | Gegenmittel |
|---|---|---|
| Eine Freigabe gilt für die Anwendung und alle Dienste, nicht für einen einzelnen. Der Dialog nennt nur den ersten. | Innerhalb der 10 Minuten kann die Anwendung jeden konfigurierten Dienst aufrufen, im Rahmen der Dienst-Regeln. | Dienst-Regeln einrichten. Freigabedauer klein halten. |
| Die KI sieht den Schlüssel nicht, kann ihn aber nutzen. | Mit freigegebener Session kann sie die API mit den Rechten des Schlüssels aufrufen. | Schlüssel mit minimalen Rechten anlegen (nur lesen, nur ein Projekt). |
| Der Proxy ersetzt den Schutz des Passwortmanagers nicht. | Ein Agent, der `op` oder `bw` selbst aufruft, umgeht den Proxy. 1Password und Bitwarden fragen dann nach eigener Anmeldung. | Regeln im Agenten (siehe oben). Biometrie im Passwortmanager aktiv lassen. |
| Das Schwärzen erkennt nur den exakten Wert (mindestens 6 Bytes). | Base64, URL-kodiert oder geteilt zurückgespiegelte Schlüssel bleiben sichtbar. | Dienste meiden, die Schlüssel zurückgeben. |
| Bitwarden: Der Session-Key steht während eines Abrufs in der Umgebung des `bw`-Prozesses. | Prozesse desselben Benutzers könnten ihn in dieser Zeit lesen. | 1Password nutzen. Dort entfällt das. |
| Die Config ist lesbar (Modus 644). | Dienstnamen und Verweise sind sichtbar. Werte stehen nicht darin. | Verweise ohne sprechende Namen wählen, wenn schon das stört. |
| Wer das Administrator-Passwort kennt, ändert alles. | Der Schutz endet bei root. | Das Passwort nie in der Reichweite einer KI ablegen. |
| Die App ist ad-hoc signiert, nicht notarisiert. | macOS-Gatekeeper kennt sie nicht. Selbst gebaut ist das gewollt. | Aus dem Quellcode bauen und lesen. |
| Die Update-Prüfsumme liegt im selben Repo wie das Update. | Sie schützt vor kaputten Downloads, nicht vor einem gekaperten GitHub-Konto. | Updates von Hand per `git pull` und Selbstbau. |
| Kein unabhängiges Audit. Getestet nur auf macOS 27 auf dem Rechner des Autors. | Fehler sind möglich. | Quellcode lesen. Probleme als Issue melden. |

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Aufbau des Repos

| Ordner | Inhalt |
|---|---|
| `quelle/` | Swift, C, Plist, `build.sh` |
| `werkzeuge/` | Installer, Update, Einrichtung Google Search Console, `bilder-rendern.sh` |
| `docs/NUTZUNG.md` | Aufruf, Freigabe, Fehlercodes, Dienste |
| `docs/bilder/` | Bilder dieser README |
| `dist/<Version>/` | Release-Dateien mit SHA-256 für das Selbst-Update |

Nie im Repo: `config.json` und alles mit Schlüsseln, Tokens oder Passwörtern (`.gitignore`).

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Quelloffen und Spenden

Der Quellcode ist öffentlich und für private Nutzung kostenlos.
Wer Token-Proxy nützlich findet, freut sich über eine Spende: [Spenden sind willkommen](https://www.paypal.com/donate/?business=info%40marcelldirbach.de&currency_code=EUR).

Marcell Dirbach · [marcelldirbach.de](https://marcelldirbach.de)

<img src="docs/bilder/trenner.png" alt="" width="100%">

## Lizenz

PolyForm Noncommercial 1.0.0, siehe [`LICENSE`](LICENSE).
Private und nichtkommerzielle Nutzung ist frei. Kommerzielle Nutzung braucht eine Absprache mit dem Autor.
Der Quellcode ist einsehbar. Die Lizenz ist keine Open-Source-Lizenz im Sinne der OSI.
