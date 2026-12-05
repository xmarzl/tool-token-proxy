// Bild-Renderer für die README. Wird nur von werkzeuge/bilder-rendern.sh an eine Kopie von main.swift angehängt.
// Zeichnet die echten SwiftUI-Ansichten des Einstellungsfensters mit erfundenen Beispieldaten in PNG-Dateien.
// Kein Fenster auf dem Bildschirm, keine Aktivierung, keine Config, kein Passwortmanager.
// Aufruf: <Binary> <Ausgabeordner> <Version>

import SwiftUI

// MARK: - Fensterrahmen im macOS-Stil (Titelleiste durchsichtig wie im echten Fenster)

struct Rahmen<Inhalt: View>: View {
    let dunkel: Bool
    let inhalt: Inhalt

    var body: some View {
        ZStack(alignment: .topLeading) {
            inhalt
            HStack(spacing: 8) {
                Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 12, height: 12)
            }
            .padding(.leading, 14).padding(.top, 9)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.gray.opacity(dunkel ? 0.45 : 0.35), lineWidth: 1))
        .shadow(color: .black.opacity(dunkel ? 0.6 : 0.28), radius: 14, x: 0, y: 8)
        .padding(28)
    }
}

// MARK: - README-Hero und Trennstreifen

struct HeroBild: View {
    var body: some View {
        ZStack {
            Hintergrund()
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Marke()
                        Text("TOKEN-PROXY").font(.system(size: 13, weight: .semibold)).tracking(3).foregroundStyle(Farbe.text2)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Deine KI nutzt API-Schlüssel.").font(.system(size: 40, weight: .semibold)).foregroundStyle(Farbe.text)
                        Text("Sie sieht sie nie.").font(.system(size: 60, weight: .heavy))
                            .foregroundStyle(LinearGradient(colors: [Farbe.cyan, Farbe.violett], startPoint: .leading, endPoint: .trailing))
                    }
                    Text("Die Schlüssel bleiben in 1Password oder Bitwarden.\nDer Proxy setzt sie ein. Du gibst per Touch ID frei.")
                        .font(.system(size: 17)).foregroundStyle(Farbe.text2).lineSpacing(4)
                    HStack(spacing: 10) {
                        Chip(text: "nicht im Prompt", farbe: Farbe.gruen)
                        Chip(text: "nicht in .env", farbe: Farbe.gruen)
                        Chip(text: "nicht im Log", farbe: Farbe.gruen)
                    }
                    .padding(.top, 4)
                }
                .padding(.leading, 64)
                Spacer(minLength: 20)
                Illustration(u: 1.05).padding(.trailing, 56)
            }
        }
        .frame(width: 1280, height: 470)
        .foregroundStyle(Farbe.text)
        .environment(\.colorScheme, .dark)
    }
}

struct TrennerBild: View {
    var body: some View {
        ZStack {
            Farbe.grund
            HStack(spacing: 0) {
                Rectangle().fill(LinearGradient(colors: [.clear, Farbe.cyan.opacity(0.8)], startPoint: .leading, endPoint: .trailing)).frame(height: 1.5)
                Rectangle().fill(Farbe.cyan).frame(width: 9, height: 9).rotationEffect(.degrees(45)).shadow(color: Farbe.cyan, radius: 6).padding(.horizontal, 10)
                Rectangle().fill(Farbe.violett).frame(width: 5, height: 5).rotationEffect(.degrees(45)).shadow(color: Farbe.violett, radius: 5).padding(.trailing, 10)
                Rectangle().fill(LinearGradient(colors: [Farbe.violett.opacity(0.8), .clear], startPoint: .leading, endPoint: .trailing)).frame(height: 1.5)
            }
        }
        .frame(width: 1280, height: 36)
    }
}

// MARK: - Ablauf einer Anfrage

struct SpurKopf: View {
    let symbol: String
    let titel: String
    var stark = false
    var chip: String? = nil

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(stark ? Farbe.grund : Farbe.cyan)
                Text(titel).font(.system(size: 14, weight: .semibold)).foregroundStyle(stark ? Farbe.grund : Farbe.text)
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(Abschraegung(ecke: 9).fill(stark ? Farbe.cyan : Farbe.flaeche))
            .overlay(Abschraegung(ecke: 9).stroke(stark ? Color.clear : Farbe.cyan.opacity(0.55), lineWidth: 1))
            .shadow(color: Farbe.cyan.opacity(stark ? 0.55 : 0.18), radius: stark ? 12 : 6)
            if let c = chip { Chip(text: c, farbe: Farbe.gruen) } else { Color.clear.frame(height: 22) }
        }
    }
}

struct Schritt: View {
    let nr: Int
    let von: CGFloat
    let nach: CGFloat
    let y: CGFloat
    let text: String
    var sub: String? = nil
    var farbe: Color = Farbe.cyan
    var antwort = false

    var body: some View {
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: von, y: y)); p.addLine(to: CGPoint(x: nach, y: y))
            }
            .stroke(farbe, style: StrokeStyle(lineWidth: 2, dash: antwort ? [6, 5] : []))
            .shadow(color: farbe.opacity(0.6), radius: 3)
            Path { p in
                let r: CGFloat = nach > von ? 1 : -1
                p.move(to: CGPoint(x: nach, y: y))
                p.addLine(to: CGPoint(x: nach - 11 * r, y: y - 6)); p.addLine(to: CGPoint(x: nach - 11 * r, y: y + 6))
                p.closeSubpath()
            }
            .fill(farbe)
            VStack(spacing: 3) {
                HStack(spacing: 9) {
                    Text("\(nr)").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(Farbe.grund)
                        .frame(width: 22, height: 22).background(Circle().fill(farbe)).shadow(color: farbe.opacity(0.7), radius: 4)
                    Text(text).font(.system(size: 14, weight: .semibold)).foregroundStyle(Farbe.text)
                }
                if let sub { Text(sub).font(.system(size: 12, design: .monospaced)).foregroundStyle(Farbe.text2) }
            }
            .position(x: (von + nach) / 2, y: y - (sub == nil ? 24 : 32))
        }
    }
}

struct AblaufBild: View {
    let ki: CGFloat = 130, du: CGFloat = 345, px: CGFloat = 650, pm: CGFloat = 925, api: CGFloat = 1150
    let zeile: CGFloat = 70
    let start: CGFloat = 215

    var body: some View {
        ZStack(alignment: .topLeading) {
            Hintergrund()
            // Zone: hier steht der Schlüssel im Klartext
            RoundedRectangle(cornerRadius: 14).fill(Farbe.orange.opacity(0.07))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Farbe.orange.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
                .frame(width: api - px + 100, height: 222)
                .position(x: (px + api) / 2 + 10, y: start + zeile * 3 + 52)
            Chip(text: "Schlüssel nur hier im Speicher", farbe: Farbe.orange)
                .position(x: api - 55, y: start + zeile * 3 - 52)
            // Lebenslinien
            ForEach([ki, du, px, pm, api], id: \.self) { x in
                Path { p in p.move(to: CGPoint(x: x, y: 130)); p.addLine(to: CGPoint(x: x, y: start + zeile * 7.4)) }
                    .stroke(Farbe.linie, style: StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
            }
            SpurKopf(symbol: "desktopcomputer", titel: "KI-Agent oder Skript", chip: "sieht den Schlüssel nie").position(x: ki + 28, y: 80)
            SpurKopf(symbol: "touchid", titel: "Du").position(x: du, y: 80)
            SpurKopf(symbol: "lock.shield.fill", titel: "Token-Proxy", stark: true).position(x: px, y: 80)
            SpurKopf(symbol: "key.horizontal.fill", titel: "1Password / Bitwarden").position(x: pm, y: 80)
            SpurKopf(symbol: "globe", titel: "API (https)").position(x: api, y: 80)

            Schritt(nr: 1, von: ki, nach: px, y: start, text: "GET 127.0.0.1:8700/github/user", sub: "ohne Schlüssel")
            Schritt(nr: 2, von: px, nach: du, y: start + zeile, text: "Touch ID: für 10 min freigeben?", sub: "Claude Code · projekte/webshop", farbe: Farbe.violett)
            Schritt(nr: 3, von: du, nach: px, y: start + zeile * 2, text: "Finger auf dem Sensor", farbe: Farbe.gruen, antwort: true)
            Schritt(nr: 4, von: px, nach: pm, y: start + zeile * 3, text: "Schlüssel holen", sub: "nur der Proxy fragt", farbe: Farbe.violett)
            Schritt(nr: 5, von: pm, nach: px, y: start + zeile * 4, text: "Schlüssel zurück", sub: "nur im Speicher des Proxys", farbe: Farbe.orange, antwort: true)
            Schritt(nr: 6, von: px, nach: api, y: start + zeile * 5, text: "GET /user", sub: "Authorization: Bearer ••••••••", farbe: Farbe.orange)
            Schritt(nr: 7, von: api, nach: px, y: start + zeile * 6, text: "Antwort", farbe: Farbe.cyan, antwort: true)
            Schritt(nr: 8, von: px, nach: ki, y: start + zeile * 7, text: "Antwort an die KI", sub: "Schlüssel darin geschwärzt", antwort: true)
        }
        .frame(width: 1280, height: 790)
        .foregroundStyle(Farbe.text)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Beispieldaten

let DEMO_SESSIONS: [FreigabeZeile] = [
    FreigabeZeile(id: "1", name: "Claude Code · projekte/webshop", dienste: ["gitlab", "grafana", "helpscout", "nextcloud", "stundenzettel"], restMinuten: 8, anteil: 0.78, pid: 41873),
    FreigabeZeile(id: "2", name: "Claude Code · kunden/portal", dienste: ["mailgun"], restMinuten: 6, anteil: 0.58, pid: 43120),
    FreigabeZeile(id: "3", name: "python3 export.py", dienste: ["bing", "github"], restMinuten: 3, anteil: 0.28, pid: 52017),
    FreigabeZeile(id: "4", name: "node sync.js", dienste: ["notion"], restMinuten: 2, anteil: 0.18, pid: 53940),
    FreigabeZeile(id: "5", name: "Terminal", dienste: ["searchconsole"], restMinuten: 1, anteil: 0.08, pid: 54411),
]

let DEMO_LOG: [String] = [
    "2026-12-04 21:58:12 [Claude Code · projekte/webshop] Touch ID angefragt (PID 41873, curl, github)",
    "2026-12-04 21:58:15 [Claude Code · projekte/webshop] Freigabe für 10 min (PID 41873)",
    "2026-12-04 21:58:16 1Password: 1 Wert(e) in 1.2 s",
    "2026-12-04 21:58:17 [Claude Code · projekte/webshop] GET github/user -> 200",
    "2026-12-04 21:58:41 1Password: 1 Wert(e) in 0.9 s",
    "2026-12-04 21:58:42 [Claude Code · projekte/webshop] GET github/repos/demo/shop/issues -> 200",
    "2026-12-04 21:59:03 Bitwarden: 2 Wert(e) in 3.8 s",
    "2026-12-04 21:59:04 [Claude Code · projekte/webshop] GET notion/v1/pages/abc -> 404",
    "2026-12-04 21:59:30 [python3 export.py] Touch ID angefragt (PID 52017, python3, bing)",
    "2026-12-04 21:59:33 [python3 export.py] Freigabe für 10 min (PID 52017)",
    "2026-12-04 21:59:34 [python3 export.py] GET bing/webmaster/api.svc/json/GetQueryStats -> 200",
    "2026-12-04 22:00:08 [Claude Code · projekte/webshop] GET github/repos/demo/shop/pulls -> 200",
    "2026-12-04 22:00:31 [Terminal] GET searchconsole/webmasters/v3/sites -> 200",
    "2026-12-04 22:01:19 [Claude Code · projekte/webshop] GET notion/v1/search -> 502",
    "2026-12-04 22:01:44 [Claude Code · projekte/webshop] GET github/user/emails -> 200",
]

@MainActor func demoSessions() -> SessionsModell {
    let m = SessionsModell(ladeSessions: { DEMO_SESSIONS }, ladeLog: { DEMO_LOG }, widerrufen: { _ in })
    m.aktualisieren()
    return m
}

@MainActor func demoModell(reiter: Int, gesperrt: Bool) -> EinstellungsModell {
    let m = EinstellungsModell()
    func dienst(_ n: String, _ basis: String, _ typ: String, _ wert: String, _ s: [(String, String)]) -> DienstZeile {
        DienstZeile(name: n, basis: basis, artTyp: typ, artWert: wert, schluessel: s.map { SchluesselZeile(name: $0.0, verweis: $0.1) })
    }
    m.dienste = [
        dienst("bing", "https://ssl.bing.com", "query:", "apikey", [("api_bing", "op://Entwicklung/Bing Webmaster/api-key")]),
        dienst("github", "https://api.github.com", "bearer", "", [("token_github", "op://Entwicklung/GitHub/token")]),
        dienst("mailgun", "https://api.eu.mailgun.net", "basic", "", [("mailgun_login", "bw://mailgun/username"), ("mailgun_passwort", "bw://mailgun/password")]),
        dienst("notion", "https://api.notion.com", "bearer", "", [("token_notion", "op://Entwicklung/Notion/token")]),
        dienst("searchconsole", "https://searchconsole.googleapis.com", "google-oauth", "",
               [("gsc_client_id", "bw://google-search-console/username"), ("gsc_client_secret", "bw://google-search-console/password"), ("gsc_refresh_token", "bw://google-search-console/notes")]),
    ]
    m.auswahl = m.dienste.first { $0.name == "github" }?.id
    if let i = m.dienste.firstIndex(where: { $0.name == "github" }) {
        m.dienste[i].testpfad = "user"
        m.dienste[i].anwendungen = [AnwendungsRegel(name: "Claude Code", modus: "lesen"), AnwendungsRegel(name: "python3 export.py", modus: "gesperrt")]
        m.dienste[i].gesperrt = "PATCH repos/*/*/git/refs/heads/main\nDELETE repos/**"
        m.tests[m.dienste[i].id] = TestErgebnis(ok: true, meldung: "Verbindung ok, Anmeldung akzeptiert (HTTP 200)", ms: 184)
    }
    m.port = "8700"
    m.freigabeMinuten = "10"
    m.freigabeGleitend = false
    m.updatePruefung = true
    m.opPfad = "/opt/homebrew/bin/op"
    m.bwPfad = "/opt/homebrew/bin/bw"
    m.sitzungMinuten = "30"
    m.guiPasswort = "pbkdf2-sha256$300000$demo$demo"
    m.version = VERS
    m.bwAktiv = true
    m.opAktiv = true
    m.sessions = demoSessions()
    m.meldung = gesperrt ? "" : "Gespeichert."
    m.stand = m.dienste
    m.allgemeinStand = m.allgemein
    m.entsperrt = !gesperrt
    m.reiter = reiter
    return m
}

// MARK: - Rendern

@MainActor func png<V: View>(_ ansicht: V, groesse: CGSize, dunkel: Bool, datei: String) {
    let host = NSHostingView(rootView: ansicht.environment(\.colorScheme, dunkel ? .dark : .light))
    host.frame = NSRect(origin: .zero, size: groesse)
    host.appearance = NSAppearance(named: dunkel ? .darkAqua : .aqua)
    let fenster = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    fenster.appearance = host.appearance
    fenster.isOpaque = false
    fenster.backgroundColor = .clear
    fenster.contentView = host
    fenster.setFrameOrigin(NSPoint(x: -20000, y: -20000))
    host.layoutSubtreeIfNeeded()
    for _ in 0..<6 {
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()
    }
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { print("keine Bitmap: \(datei)"); exit(1) }
    rep.size = NSSize(width: groesse.width, height: groesse.height)
    host.cacheDisplay(in: host.bounds, to: rep)
    // 2x für scharfe Darstellung: Bitmap in doppelter Auflösung neu zeichnen
    guard let daten = rep.representation(using: .png, properties: [:]) else { print("kein PNG: \(datei)"); exit(1) }
    try? daten.write(to: URL(fileURLWithPath: datei))
    print("geschrieben: \(datei) (\(Int(groesse.width))×\(Int(groesse.height)))")
}

let ARGS = CommandLine.arguments
guard ARGS.count == 3 else { print("Aufruf: <Binary> <Ausgabeordner> <Version>"); exit(64) }
let AUS = ARGS[1]
let VERS = ARGS[2]
_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)

MainActor.assumeIsolated {
    let fenster = CGSize(width: 920, height: 720)
    let gesamt = CGSize(width: fenster.width + 56, height: fenster.height + 56)
    @MainActor func settings(_ reiter: Int, gesperrt: Bool, hoehe: CGFloat = 720) -> some View {
        Rahmen(dunkel: true, inhalt: EinstellungsAnsicht(m: demoModell(reiter: reiter, gesperrt: gesperrt))
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 30) }
            .frame(width: fenster.width, height: hoehe))
    }
    png(settings(0, gesperrt: false, hoehe: 1060), groesse: CGSize(width: gesamt.width, height: 1060 + 56), dunkel: true, datei: "\(AUS)/einstellungen-dienste.png")
    png(settings(1, gesperrt: false), groesse: gesamt, dunkel: true, datei: "\(AUS)/einstellungen-allgemein.png")
    png(settings(0, gesperrt: true), groesse: gesamt, dunkel: true, datei: "\(AUS)/einstellungen-gesperrt.png")
    png(HeroBild(), groesse: CGSize(width: 1280, height: 470), dunkel: true, datei: "\(AUS)/hero.png")
    png(TrennerBild(), groesse: CGSize(width: 1280, height: 36), dunkel: true, datei: "\(AUS)/trenner.png")
    png(AblaufBild(), groesse: CGSize(width: 1280, height: 790), dunkel: true, datei: "\(AUS)/ablauf.png")
    png(settings(2, gesperrt: false), groesse: gesamt, dunkel: true, datei: "\(AUS)/einstellungen-sessions.png")
    let logModell = LogModell(ladeLog: { DEMO_LOG })
    logModell.aktualisieren()
    png(Rahmen(dunkel: true, inhalt: LogFensterAnsicht(m: logModell, version: VERS)
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: 30) }
            .frame(width: 920, height: 640)),
        groesse: CGSize(width: 920 + 56, height: 640 + 56), dunkel: true, datei: "\(AUS)/log.png")
    var d = MenuDaten()
    d.version = VERS
    d.aktuell = true
    d.bitwardenAktiv = true
    d.freigaben = DEMO_SESSIONS
    let panel = MenuModell(daten: d)
    png(MenuPanelAnsicht(m: panel, mitSchatten: true), groesse: CGSize(width: 460, height: 720), dunkel: true, datei: "\(AUS)/menueleiste.png")
}
