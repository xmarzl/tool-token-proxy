# Token-Proxy

## Was es ist
- Menüleisten-App für macOS (Swift), Adresse 127.0.0.1:8700.
- Setzt API-Schlüssel aus Bitwarden oder 1Password in Anfragen ein.
- Freigabe je Anwendung per Touch ID.

## Aufbau
| Ordner | Inhalt |
|---|---|
| `quelle/` | Swift, C, Plist, `build.sh` |
| `werkzeuge/` | Installer, Einrichtung Google Search Console |
| `docs/NUTZUNG.md` | Aufruf, Freigabe, Fehlercodes |

## Nicht im Repo
- `config.json` (liegt root-geschützt unter `/Library/Application Support/token-proxy/`)
- Schlüssel, Tokens, Passwörter

## Lizenz
- PolyForm Noncommercial 1.0.0, siehe `LICENSE`.
