# Token-Proxy: Backlog

Stand 05.12.2026. Reihenfolge nach Nutzen.

## Beschlossen und gebaut (3.0)
- Dienst-Regeln je Dienst und Anwendung
- Benachrichtigungen, Warnung bei vielen Anfragen
- Verbindung testen
- Notfall-Taste mit Bitwarden- und 1Password-CLI-Sperre

## Backlog
| Idee | Nutzen | Hinweis |
|---|---|---|
| Zweite Touch ID für riskante Anfragen (DELETE, Zahlungs-APIs) | Schutz vor Fehlgriffen | Marcell 05.12.: optional, später |
| Regeln und Freigaben an die Code-Signatur der Anwendung binden statt an den Namen | umbenannte Programme können sich nicht mehr als „FancyBar“ ausgeben | Reviewer-Befund 05.12. |
| Freigabe je Dienst statt je Anwendung, Dialog nennt alle Dienste | weniger Gewöhnung | |
| Hardened Runtime als Standard | Debugger und Code-Einschleusung durch Prozesse desselben Benutzers erschweren | erst testen: Speichern, Update, Touch ID. Bauen mit `--gehaertet` |
| Developer-ID und Notarisierung | Installation für Fremde, Gatekeeper | braucht Apple-Entwicklerkonto |
| Signierte Releases mit festem Schlüssel im Programm | Update-Kette unabhängig vom GitHub-Konto | |
| Schwärzung nur für Passwörter und Token, nicht für Logins | Skripte brechen nicht (Nextcloud-Login im Kalenderpfad) | offene Entscheidung |
| Anfragen-Statistik je Dienst und Anwendung | Überblick | |
| Zahl aktiver Freigaben am Menüsymbol | Überblick | |
| `werkzeuge/veroeffentlichen.sh` | Push, Fast-Forward und Prüfsumme in einem Schritt | |
| `Token-Proxy --doctor` | prüft Rechte, Config, Programmpfade | |
| 1Password-App per Notfall sperren | vollständiger Notfall | 1Password bietet dafür keinen CLI-Weg |
