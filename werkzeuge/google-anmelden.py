#!/usr/bin/env python3
"""Einmalige Google-Anmeldung für den Token-Proxy (Dienst googlesearchconsole).
Aufruf im Terminal:  python3 -I ~/.local/share/token-proxy/google-anmelden.py <client_secret.json>
Liest client_id und client_secret aus der JSON-Datei (Desktop-Client). Gibt sie nie aus.
Öffnet den Browser, fängt die Rückgabe auf 127.0.0.1 ab, tauscht den Code gegen den Refresh-Token.
Schreibt den Refresh-Token nach ~/.config/gsc/refresh_token.txt (chmod 600). Nichts erscheint im Terminal.
Danach: Inhalt in Bitwarden (Eintrag api-googlesearchconsole, Feld Notizen) kopieren, Datei löschen.
Scope: nur lesen."""
import base64, hashlib, http.server, json, os, secrets, stat, subprocess, sys, threading, urllib.parse, urllib.request

SCOPE = "https://www.googleapis.com/auth/webmasters.readonly"
AUTH = "https://accounts.google.com/o/oauth2/v2/auth"
TOKEN = "https://oauth2.googleapis.com/token"
ZIEL = os.path.expanduser("~/.config/gsc/refresh_token.txt")

if len(sys.argv) != 2:
    sys.exit("Aufruf: google-anmelden.py <client_secret.json>")
roh = json.load(open(os.path.expanduser(sys.argv[1])))
c = roh.get("installed") or sys.exit("Kein Desktop-Client in der Datei (Schlüssel 'installed' fehlt).")
client_id, client_secret = c["client_id"], c["client_secret"]

verifier = base64.urlsafe_b64encode(secrets.token_bytes(48)).rstrip(b"=").decode()
challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
state = secrets.token_urlsafe(16)
ergebnis = {}

class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        if q.get("state", [""])[0] == state and "code" in q:
            ergebnis["code"] = q["code"][0]
            text = "Fertig. Du kannst das Fenster schließen."
        else:
            ergebnis["fehler"] = q.get("error", ["unbekannt"])[0]
            text = "Anmeldung fehlgeschlagen."
        self.send_response(200); self.send_header("Content-Type", "text/plain; charset=utf-8"); self.end_headers()
        self.wfile.write(text.encode())
        threading.Thread(target=self.server.shutdown, daemon=True).start()
    def log_message(self, *a): pass

srv = http.server.HTTPServer(("127.0.0.1", 0), H)
redirect = f"http://127.0.0.1:{srv.server_port}"
url = AUTH + "?" + urllib.parse.urlencode({
    "client_id": client_id, "redirect_uri": redirect, "response_type": "code", "scope": SCOPE,
    "code_challenge": challenge, "code_challenge_method": "S256", "state": state,
    "access_type": "offline", "prompt": "consent"})
print("Browser öffnet sich. Mit dem Google-Konto des Projekts anmelden und zustimmen.")
print("Öffnet sich nichts, diese Adresse im Browser aufrufen:\n" + url)
subprocess.run(["open", url], check=False)
srv.serve_forever()

if "code" not in ergebnis:
    sys.exit("Abbruch: " + ergebnis.get("fehler", "kein Code"))
daten = urllib.parse.urlencode({
    "client_id": client_id, "client_secret": client_secret, "code": ergebnis["code"],
    "code_verifier": verifier, "grant_type": "authorization_code", "redirect_uri": redirect}).encode()
try:
    antwort = json.load(urllib.request.urlopen(urllib.request.Request(TOKEN, data=daten), timeout=30))
except urllib.error.HTTPError as e:
    sys.exit("Google lehnt ab: " + json.load(e).get("error", str(e.code)))
rt = antwort.get("refresh_token")
if not rt:
    sys.exit("Kein Refresh-Token erhalten. Zugriff unter myaccount.google.com/permissions entfernen, dann erneut.")
os.makedirs(os.path.dirname(ZIEL), mode=0o700, exist_ok=True)
fd = os.open(ZIEL, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
with os.fdopen(fd, "w") as f:
    f.write(rt)
print(f"✅ Refresh-Token liegt in {ZIEL} (nur du darf lesen).")
print("Nächster Schritt: Inhalt der Datei in Bitwarden kopieren, danach die Datei löschen.")
