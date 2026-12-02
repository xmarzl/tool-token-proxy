#!/usr/bin/env python3
"""Search Console im Token-Proxy einrichten. Alles in einem Lauf. Aufruf im Terminal:
    python3 -I ~/.local/share/token-proxy/gsc-einrichten.py
Voraussetzung: Bitwarden-Eintrag api-googlesearchconsole enthält Client-ID und Client-Secret (egal in welchem Feld).
Schritte: 1 Bitwarden entsperren, ID + Secret lesen  2 Google-Login im Browser  3 Eintrag ordnen, Refresh-Token speichern
          4 Config ergänzen (sudo)  5 Programm aktualisieren (sudo)  6 Test.
Gibt nie ein Geheimnis aus. Der Refresh-Token liegt nur im Speicher und im Tresor, nie in einer Datei."""
import base64, hashlib, http.server, json, os, re, secrets, subprocess, sys, tempfile, threading
import urllib.error, urllib.parse, urllib.request

HOME = os.path.expanduser("~")
CONFIG = "/Library/Application Support/token-proxy/config.json"
AKTUALISIEREN = f"{HOME}/.local/share/token-proxy/programm-aktualisieren.sh"
EINTRAG = "api-googlesearchconsole"
SCOPE = "https://www.googleapis.com/auth/webmasters.readonly"
BW = "/opt/homebrew/bin/bw"

def schritt(n, text): print(f"\n[{n}/6] {text}")
def abbruch(text): sys.exit(f"🔴 {text}")

# 1 Bitwarden lesen -------------------------------------------------------------------------------
schritt(1, f"Bitwarden entsperren und Client-ID + Secret aus {EINTRAG} lesen")
print("Master-Passwort wird einmal abgefragt (geht nur an bw).")
p = subprocess.run([BW, "unlock", "--raw"], stdout=subprocess.PIPE, text=True)
sitzung = p.stdout.strip()
if p.returncode != 0 or not sitzung:
    abbruch("Bitwarden entsperren fehlgeschlagen (nicht angemeldet? Dann zuerst: bw login).")
env = {**os.environ, "BW_SESSION": sitzung}
def bw(args, eingabe=None):
    r = subprocess.run([BW, *args], input=eingabe, capture_output=True, text=True, env=env)
    if r.returncode != 0: abbruch(f"bw {' '.join(args[:2])} fehlgeschlagen: {r.stderr.strip()[:200]}")
    return r.stdout
subprocess.run([BW, "sync"], capture_output=True, env=env)
treffer = [i for i in json.loads(bw(["list", "items", "--search", EINTRAG])) if i.get("name") == EINTRAG]
if not treffer: abbruch(f"Kein Eintrag namens {EINTRAG} im Tresor.")
if len(treffer) > 1: abbruch(f"{len(treffer)} Einträge heißen {EINTRAG}. Doppelte zuerst löschen.")
item = treffer[0]
# Felder egal: Client-ID und Secret werden am Muster erkannt, nicht am Feldnamen.
texte = [(item.get("login") or {}).get("username") or "", (item.get("login") or {}).get("password") or "", item.get("notes") or ""]
texte += [f.get("value") or "" for f in item.get("fields") or []]
alles = "\n".join(texte)
m_id = re.search(r"[0-9]+-[a-z0-9]+\.apps\.googleusercontent\.com", alles)
m_sec = re.search(r"GOCSPX-[A-Za-z0-9_\-]+", alles)
if not (m_id and m_sec):
    abbruch("Client-ID (…apps.googleusercontent.com) und/oder Secret (GOCSPX-…) nicht im Eintrag gefunden.\n"
            f"   Fehlt: {'Client-ID ' if not m_id else ''}{'Secret' if not m_sec else ''}")
client_id, client_secret = m_id.group(0), m_sec.group(0)
print("✅ Client-ID und Secret gefunden (werden nicht angezeigt)")
m_rt = re.search(r"1//[0-9A-Za-z_\-]+", item.get("notes") or "")
vorhanden = m_rt.group(0) if m_rt else None
if vorhanden: print("✅ Refresh-Token liegt schon im Eintrag: Google-Login wird übersprungen")

# 2 Google-Login ----------------------------------------------------------------------------------
if vorhanden:
    refresh = vorhanden
else:
    schritt(2, "Google-Login im Browser (breathworkspace@gmail.com)")
    verifier = base64.urlsafe_b64encode(secrets.token_bytes(48)).rstrip(b"=").decode()
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    state = secrets.token_urlsafe(16)
    ergebnis = {}

    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
            if q.get("state", [""])[0] == state and "code" in q:
                ergebnis["code"] = q["code"][0]; text = "Fertig. Du kannst das Fenster schließen."
            else:
                ergebnis["fehler"] = q.get("error", ["unbekannt"])[0]; text = "Anmeldung fehlgeschlagen."
            self.send_response(200); self.send_header("Content-Type", "text/plain; charset=utf-8"); self.end_headers()
            self.wfile.write(text.encode())
            threading.Thread(target=self.server.shutdown, daemon=True).start()
        def log_message(self, *a): pass

    srv = http.server.HTTPServer(("127.0.0.1", 0), H)
    redirect = f"http://127.0.0.1:{srv.server_port}"
    url = "https://accounts.google.com/o/oauth2/v2/auth?" + urllib.parse.urlencode({
        "client_id": client_id, "redirect_uri": redirect, "response_type": "code", "scope": SCOPE,
        "code_challenge": challenge, "code_challenge_method": "S256", "state": state,
        "access_type": "offline", "prompt": "consent"})
    print("Browser öffnet sich. Anmelden, 'Erweitert' → 'Weiter' bei der Warnung 'nicht verifiziert', Zugriff erlauben.")
    print("Öffnet sich nichts, diese Adresse im Browser aufrufen:\n" + url)
    subprocess.run(["open", url], check=False)
    srv.serve_forever()
    if "code" not in ergebnis:
        abbruch("Anmeldung abgebrochen: " + ergebnis.get("fehler", "kein Code") +
                ("\n   'access_denied' = deine Adresse fehlt unter Zielgruppe → Testnutzer." if ergebnis.get("fehler") == "access_denied" else ""))
    daten = urllib.parse.urlencode({"client_id": client_id, "client_secret": client_secret, "code": ergebnis["code"],
        "code_verifier": verifier, "grant_type": "authorization_code", "redirect_uri": redirect}).encode()
    try:
        antwort = json.load(urllib.request.urlopen(urllib.request.Request("https://oauth2.googleapis.com/token", data=daten), timeout=30))
    except urllib.error.HTTPError as e:
        abbruch("Google lehnt ab: " + json.load(e).get("error", str(e.code)) + "\n   Client-Typ muss 'Desktopanwendung' sein.")
    refresh = antwort.get("refresh_token") or abbruch("Kein Refresh-Token. Zugriff unter myaccount.google.com/permissions entfernen, neu starten.")
    print("✅ Refresh-Token erhalten (wird nicht angezeigt)")

# 3 Bitwarden schreiben ---------------------------------------------------------------------------
schritt(3, f"Eintrag {EINTRAG} ordnen: Benutzername = ID, Passwort = Secret, Notizen = Refresh-Token")
item["login"] = {**(item.get("login") or {}), "username": client_id, "password": client_secret}
item["notes"] = refresh
item["fields"] = []
ausgabe = bw(["encode"], json.dumps(item)).strip()
bw(["edit", "item", item["id"]], ausgabe)
print("✅ Eintrag aktualisiert")
refresh = client_secret = ""  # aus dem Speicher nehmen

# 4 Config ----------------------------------------------------------------------------------------
schritt(4, "Proxy-Config ergänzen (sudo)")
cfg = json.load(open(CONFIG))
if "googlesearchconsole" in cfg["dienste"]:
    print("✅ Dienst steht schon in der Config")
else:
    cfg["dienste"]["googlesearchconsole"] = {"basis": "https://searchconsole.googleapis.com", "art": "google-oauth",
        "schluessel": ["api_gsc_client_id", "api_gsc_client_secret", "api_gsc_refresh_token"]}
    cfg["refs"].update({"api_gsc_client_id": f"bw://{EINTRAG}/username", "api_gsc_client_secret": f"bw://{EINTRAG}/password",
                        "api_gsc_refresh_token": f"bw://{EINTRAG}/notes"})
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as t:
        json.dump(cfg, t, indent=2); t.write("\n")
    subprocess.run(["sudo", "cp", CONFIG, CONFIG + ".vor-gsc"], check=True)
    with open(t.name) as f:  # tee behält Besitzer root und Rechte der bestehenden Datei
        subprocess.run(["sudo", "tee", CONFIG], stdin=f, stdout=subprocess.DEVNULL, check=True)
    os.unlink(t.name)
    print("✅ Config ergänzt (Sicherung: config.json.vor-gsc)")

# 5 Programm --------------------------------------------------------------------------------------
schritt(5, "Proxy-Programm aktualisieren (sudo)")
subprocess.run(["zsh", AKTUALISIEREN], check=True)

# 6 Test ------------------------------------------------------------------------------------------
schritt(6, "Test gegen Google (Touch-ID-Dialog und Bitwarden-Passwort des Proxys können erscheinen)")
try:
    r = urllib.request.urlopen("http://127.0.0.1:8700/googlesearchconsole/webmasters/v3/sites", timeout=180)
    sites = json.load(r).get("siteEntry", [])
    print("✅ 200. Properties:")
    for s in sites: print("   ", s["siteUrl"], "·", s["permissionLevel"])
    if not sites: print("   (keine: Konto hat keine Properties)")
except urllib.error.HTTPError as e:
    abbruch(f"Proxy antwortet {e.code}: {e.read().decode()[:300]}")
