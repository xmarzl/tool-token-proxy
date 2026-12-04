// Bild-Renderer für die README. Wird nur von werkzeuge/bilder-rendern.sh an eine Kopie von main.swift angehängt.
// Zeichnet die echten SwiftUI-Ansichten des Einstellungsfensters mit erfundenen Beispieldaten in PNG-Dateien.
// Kein Fenster auf dem Bildschirm, keine Aktivierung, keine Config, kein Passwortmanager.
// Aufruf: <Binary> <Ausgabeordner> <Version>

import SwiftUI

// MARK: - Fensterrahmen im macOS-Stil

struct Rahmen<Inhalt: View>: View {
    let titel: String
    let dunkel: Bool
    let inhalt: Inhalt

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                    Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 12, height: 12)
                    Spacer()
                }
                .padding(.leading, 14)
                Text(titel).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            }
            .frame(height: 38)
            .background(Color(nsColor: dunkel ? NSColor(white: 0.19, alpha: 1) : NSColor(white: 0.92, alpha: 1)))
            Divider()
            inhalt.background(Color(nsColor: .windowBackgroundColor))
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(Color.gray.opacity(dunkel ? 0.45 : 0.35), lineWidth: 1))
        .shadow(color: .black.opacity(dunkel ? 0.6 : 0.28), radius: 14, x: 0, y: 8)
        .padding(28)
    }
}

// MARK: - Menü der Menüleiste (nachgebaut, Texte wie in menuNeedsUpdate)

struct MenuZeile: View {
    let text: String
    var taste = ""
    var grau = false
    var aktiv = false
    var pfeil = false

    var body: some View {
        HStack(spacing: 0) {
            Text(text).foregroundStyle(aktiv ? Color.white : (grau ? Color.secondary : Color.primary))
            Spacer(minLength: 24)
            if !taste.isEmpty { Text(taste).foregroundStyle(aktiv ? Color.white.opacity(0.85) : Color.secondary) }
            if pfeil { Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(aktiv ? Color.white : Color.secondary) }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10).padding(.vertical, 3)
        .background(RoundedRectangle(cornerRadius: 5).fill(aktiv ? Color.accentColor : Color.clear))
        .padding(.horizontal, 5)
    }
}

struct MenuFlaeche<Inhalt: View>: View {
    let dunkel: Bool
    let inhalt: Inhalt
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { inhalt }
            .padding(.vertical, 6)
            .background(Color(nsColor: dunkel ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.96, alpha: 1)))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.gray.opacity(dunkel ? 0.5 : 0.3), lineWidth: 1))
            .shadow(color: .black.opacity(dunkel ? 0.6 : 0.25), radius: 12, x: 0, y: 6)
    }
}

struct Trenner: View {
    var body: some View { Divider().padding(.vertical, 4).padding(.horizontal, 10) }
}

struct MenuBild: View {
    let version: String
    let dunkel: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            MenuFlaeche(dunkel: dunkel, inhalt: Group {
                MenuZeile(text: "Token-Proxy · 127.0.0.1:8700", grau: true)
                Trenner()
                MenuZeile(text: "Claude Code · projekte/webshop · noch 8 min", aktiv: true, pfeil: true)
                MenuZeile(text: "Python-Skript · noch 3 min", pfeil: true)
                Trenner()
                MenuZeile(text: "Alle Freigaben widerrufen")
                MenuZeile(text: "Bitwarden sperren")
                MenuZeile(text: "Einstellungen …", taste: "⌘,")
                MenuZeile(text: "Log öffnen")
                Trenner()
                MenuZeile(text: "Version \(version) · aktuell", grau: true)
                MenuZeile(text: "Nach Updates suchen …")
                Trenner()
                MenuZeile(text: "Token-Proxy beenden", taste: "⌘Q")
            })
            .frame(width: 350)
            MenuFlaeche(dunkel: dunkel, inhalt: Group {
                MenuZeile(text: "PID 41873 · github, notion", grau: true)
                MenuZeile(text: "Widerrufen")
            })
            .frame(width: 230)
            .padding(.top, 28)
        }
        .padding(30)
        .background(Color.clear)
    }
}

// MARK: - Beispieldaten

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
    m.port = "8700"
    m.freigabeMinuten = "10"
    m.freigabeGleitend = false
    m.updatePruefung = true
    m.opPfad = "/opt/homebrew/bin/op"
    m.bwPfad = "/opt/homebrew/bin/bw"
    m.sitzungMinuten = "30"
    m.guiPasswort = "pbkdf2-sha256$300000$demo$demo"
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
    for dunkel in [false, true] {
        let s = dunkel ? "dunkel" : "hell"
        let fensterGroesse = CGSize(width: 820, height: 560)
        let gesamt = CGSize(width: 820 + 56, height: 560 + 38 + 1 + 56)
        png(Rahmen(titel: "Token-Proxy Einstellungen", dunkel: dunkel,
                   inhalt: EinstellungsAnsicht(m: demoModell(reiter: 0, gesperrt: false)).frame(width: fensterGroesse.width, height: fensterGroesse.height)),
            groesse: gesamt, dunkel: dunkel, datei: "\(AUS)/einstellungen-dienste-\(s).png")
        png(Rahmen(titel: "Token-Proxy Einstellungen", dunkel: dunkel,
                   inhalt: EinstellungsAnsicht(m: demoModell(reiter: 1, gesperrt: false)).frame(width: fensterGroesse.width, height: 700)),
            groesse: CGSize(width: gesamt.width, height: 700 + 38 + 1 + 56), dunkel: dunkel, datei: "\(AUS)/einstellungen-allgemein-\(s).png")
        png(Rahmen(titel: "Token-Proxy Einstellungen", dunkel: dunkel,
                   inhalt: EinstellungsAnsicht(m: demoModell(reiter: 0, gesperrt: true)).frame(width: 520, height: 320)),
            groesse: CGSize(width: 520 + 56, height: 320 + 38 + 1 + 56), dunkel: dunkel, datei: "\(AUS)/einstellungen-gesperrt-\(s).png")
        png(MenuBild(version: VERS, dunkel: dunkel), groesse: CGSize(width: 350 + 6 + 230 + 60, height: 330), dunkel: dunkel,
            datei: "\(AUS)/menueleiste-\(s).png")
    }
}
