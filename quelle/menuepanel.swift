// Token-Proxy: Menüleisten-Panel im Proxy-Design.
//
// Ersetzt beim Linksklick das native Menü. Das Panel ist ein eigenes Fenster mit fester Ebene (.popUpMenu),
// liegt also immer über Programmfenstern. Rechtsklick oder Optionstaste öffnen weiter das native Menü.
// Die Ansicht bekommt nur Daten und Aktionen. Sie liest weder Config noch Passwortmanager.

import AppKit
import SwiftUI

// MARK: - Daten

struct FreigabeZeile: Identifiable, Equatable {
    let id: String          // Schlüssel der Anwendung (PID + Startzeit)
    let name: String        // „Claude Code · projekte/webshop“
    let dienste: [String]
    let restMinuten: Int
    let anteil: Double      // Restzeit / Freigabedauer, 0 bis 1
    let pid: Int32
}

struct MenuDaten: Equatable {
    var adresse: String = "127.0.0.1:8700"
    var portFehler: Bool = false
    var freigaben: [FreigabeZeile] = []
    var version: String = ""
    var aktuell: Bool = false
    var updateTitel: String? = nil
    var updateLaeuft: Bool = false
    var bitwardenAktiv: Bool = false
    var notfallAktiv: Bool = false
}

struct MenuAktionen {
    var widerrufen: (String) -> Void = { _ in }
    var alleWiderrufen: () -> Void = {}
    var bitwardenSperren: () -> Void = {}
    var einstellungen: () -> Void = {}
    var logOeffnen: () -> Void = {}
    var notfall: () -> Void = {}
    var notfallAufheben: () -> Void = {}
    var sessions: () -> Void = {}
    var update: () -> Void = {}
    var suchen: () -> Void = {}
    var beenden: () -> Void = {}
}

final class MenuModell: ObservableObject {
    @Published var daten: MenuDaten
    var aktionen: MenuAktionen
    var schliessen: () -> Void = {}

    init(daten: MenuDaten, aktionen: MenuAktionen = MenuAktionen()) {
        self.daten = daten
        self.aktionen = aktionen
    }

    /// Erst Panel schließen, dann Aktion. So liegt kein Panel über einem Dialog.
    func tun(_ aktion: @escaping () -> Void) {
        schliessen()
        DispatchQueue.main.async { aktion() }
    }
}

// MARK: - Ansicht

struct PanelZeile: View {
    let symbol: String
    let titel: String
    var taste = ""
    var gefahr = false
    let aktion: () -> Void
    @StateObject private var ueber = Ueber()
    @Environment(\.isEnabled) private var aktiv

    var body: some View {
        Button(action: aktion) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 18)
                    .foregroundStyle(gefahr ? Farbe.rot : Farbe.cyan)
                Text(titel).font(.system(size: 13)).foregroundStyle(gefahr ? Farbe.rot : Farbe.text)
                Spacer(minLength: 8)
                if !taste.isEmpty { Text(taste).font(.system(size: 11, design: .monospaced)).foregroundStyle(Farbe.text2) }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Abschraegung(ecke: 7).fill((gefahr ? Farbe.rot : Farbe.cyan).opacity(ueber.an && aktiv ? 0.14 : 0)))
            .overlay(Abschraegung(ecke: 7).stroke((gefahr ? Farbe.rot : Farbe.cyan).opacity(ueber.an && aktiv ? 0.45 : 0), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)           // kein Tastaturfokus: Leertaste und Return lösen im Panel nie etwas aus
        .focusEffectDisabled()
        .onHover { ueber.an = $0 }
        .opacity(aktiv ? 1 : 0.35)
    }
}

struct FreigabeKarte: View {
    let f: FreigabeZeile
    let widerrufen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(f.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text("noch \(f.restMinuten) min").font(.system(size: 11, design: .monospaced)).foregroundStyle(Farbe.text2)
            }
            HStack(spacing: 4) {
                ForEach(Array(f.dienste.prefix(2)), id: \.self) { d in
                    Text(d).font(.system(size: 10, design: .monospaced)).foregroundStyle(Farbe.violett)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Farbe.violett.opacity(0.14)))
                }
                if f.dienste.count > 2 {
                    Text("+\(f.dienste.count - 2)").font(.system(size: 10, design: .monospaced)).foregroundStyle(Farbe.text2).lineLimit(1).fixedSize()
                }
                Text("PID " + String(f.pid)).font(.system(size: 10, design: .monospaced)).foregroundStyle(Farbe.text2.opacity(0.7))
                    .lineLimit(1).fixedSize()
                Spacer(minLength: 4)
                Button(action: widerrufen) { Image(systemName: "xmark.shield.fill") }
                    .buttonStyle(SchildKnopf()).focusable(false).focusEffectDisabled().help("Freigabe widerrufen")
            }
            Fortschritt(anteil: f.anteil)
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(Abschraegung(ecke: 9).fill(Farbe.flaeche))
        .overlay(Abschraegung(ecke: 9).stroke(Farbe.linie, lineWidth: 1))
    }
}

struct MenuPanelAnsicht: View {
    @ObservedObject var m: MenuModell
    var mitSchatten = false   // nur für Bilder: im echten Panel zeichnet das Fenster den Schatten

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            kopf
            linie
            freigaben
            linie
            VStack(spacing: 1) {
                PanelZeile(symbol: "gearshape.fill", titel: "Einstellungen …", taste: "⌘,") { m.tun(m.aktionen.einstellungen) }
                    .keyboardShortcut(",")
                if m.daten.bitwardenAktiv {
                    PanelZeile(symbol: "key.horizontal.fill", titel: "Bitwarden sperren") { m.tun(m.aktionen.bitwardenSperren) }
                }
                PanelZeile(symbol: "doc.text.magnifyingglass", titel: "Log öffnen") { m.tun(m.aktionen.logOeffnen) }
            }
            .padding(6)
            linie
            VStack(spacing: 1) {
                HStack(spacing: 8) {
                    Circle().fill(m.daten.aktuell ? Farbe.gruen : Farbe.text2).frame(width: 6, height: 6)
                        .shadow(color: m.daten.aktuell ? Farbe.gruen : .clear, radius: 3)
                    Text("Version \(m.daten.version)" + (m.daten.aktuell ? " · aktuell" : ""))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Farbe.text2)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
                if m.daten.updateLaeuft {
                    PanelZeile(symbol: "arrow.triangle.2.circlepath", titel: "Update läuft …") {}.disabled(true)
                } else if let t = m.daten.updateTitel {
                    PanelZeile(symbol: "arrow.down.circle.fill", titel: t) { m.tun(m.aktionen.update) }
                }
                PanelZeile(symbol: "arrow.clockwise", titel: "Nach Updates suchen …") { m.tun(m.aktionen.suchen) }
                if m.daten.notfallAktiv {
                    PanelZeile(symbol: "lock.open.fill", titel: "Notfall-Sperre aufheben") { m.tun(m.aktionen.notfallAufheben) }
                } else {
                    PanelZeile(symbol: "exclamationmark.octagon.fill", titel: "Notfall: alles sperren", taste: "⌃⌥⌘X", gefahr: true) { m.tun(m.aktionen.notfall) }
                }
                PanelZeile(symbol: "power", titel: "Token-Proxy beenden", taste: "⌘Q", gefahr: true) { m.tun(m.aktionen.beenden) }
                    .keyboardShortcut("q")
            }
            .padding(.horizontal, 6).padding(.bottom, 6).padding(.top, 2)
        }
        .frame(width: 380)
        .background(
            ZStack {
                Abschraegung(ecke: 14).fill(Farbe.grund)
                Abschraegung(ecke: 14).fill(LinearGradient(colors: [Farbe.violett.opacity(0.16), .clear], startPoint: .topTrailing, endPoint: .center))
            }
        )
        .clipShape(Abschraegung(ecke: 14))
        .overlay(Abschraegung(ecke: 14).stroke(Farbe.linie, lineWidth: 1))
        .overlay(alignment: .topLeading) { Eckmarke(farbe: Farbe.cyan) }
        .shadow(color: .black.opacity(mitSchatten ? 0.5 : 0), radius: 22, x: 0, y: 10)
        .padding(EdgeInsets(top: 4, leading: mitSchatten ? 40 : 6, bottom: mitSchatten ? 50 : 8, trailing: mitSchatten ? 40 : 6))
        .foregroundStyle(Farbe.text)
        .tint(Farbe.cyan)
        .environment(\.colorScheme, .dark)
    }

    var linie: some View { Rectangle().fill(Farbe.linie).frame(height: 1) }

    var kopf: some View {
        HStack(spacing: 10) {
            Text("PX").font(.system(size: 11, weight: .heavy, design: .rounded))
                .foregroundStyle(LinearGradient(colors: [Farbe.cyan, Farbe.violett], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 28, height: 28)
                .background(Abschraegung(ecke: 7).fill(LinearGradient(colors: [Color(hex: 0x17245B), Farbe.grund], startPoint: .top, endPoint: .bottom)))
                .overlay(Abschraegung(ecke: 7).stroke(Farbe.cyan.opacity(0.6), lineWidth: 1))
                .shadow(color: Farbe.violett.opacity(0.5), radius: 6)
            Text("Token-Proxy").font(.system(size: 15, weight: .semibold))
            Spacer()
            Chip(text: m.daten.adresse, farbe: m.daten.portFehler ? Farbe.rot : Farbe.cyan)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    var freigaben: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("FREIGABEN").font(.system(size: 10, weight: .semibold)).tracking(1.4).foregroundStyle(Farbe.text2)
                Spacer()
                Text("\(m.daten.freigaben.count) aktiv").font(.system(size: 10, design: .monospaced)).foregroundStyle(Farbe.text2)
            }
            if m.daten.freigaben.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Farbe.text2)
                    Text("Keine Freigaben").font(.system(size: 12, design: .monospaced)).foregroundStyle(Farbe.text2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(m.daten.freigaben.prefix(3))) { f in
                        FreigabeKarte(f: f) { m.tun { m.aktionen.widerrufen(f.id) } }
                    }
                }
                PanelZeile(symbol: "list.bullet.rectangle.fill",
                           titel: m.daten.freigaben.count > 3 ? "Weitere anzeigen (+\(m.daten.freigaben.count - 3))" : "Sessions und Log anzeigen") {
                    m.tun(m.aktionen.sessions)
                }
            }
            PanelZeile(symbol: "xmark.shield.fill", titel: "Alle Freigaben widerrufen", gefahr: true) { m.tun(m.aktionen.alleWiderrufen) }
                .disabled(m.daten.freigaben.isEmpty)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }
}

// MARK: - Fenster

final class MenuFenster: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Öffnet und schließt das Panel unter dem Statussymbol. Linksklick = Panel, Rechtsklick oder Optionstaste = natives Menü.
final class MenuPanelSteuerung: NSObject {
    private unowned let app: AppDelegate
    private let modell = MenuModell(daten: MenuDaten())
    private var fenster: MenuFenster?
    private var host: NSHostingView<MenuPanelAnsicht>?
    private var monitore: [Any] = []
    private var beobachter: [NSObjectProtocol] = []
    private var takt: Timer?

    init(app: AppDelegate) {
        self.app = app
        super.init()
        modell.aktionen = MenuAktionen(
            widerrufen: { FREIGABEN.widerrufen($0) },
            alleWiderrufen: { app.alleWiderrufen() },
            bitwardenSperren: { app.tresorSperren() },
            einstellungen: { app.einstellungenOeffnen() },
            logOeffnen: { app.logOeffnen() },
            notfall: { app.notfall() },
            notfallAufheben: { app.notfallAufheben() },
            sessions: { app.sessionsOeffnen() },
            update: { app.updateSeite() },
            suchen: { app.updateSuchen() },
            beenden: { app.beenden() })
        modell.schliessen = { [weak self] in self?.schliessen() }
        if let b = app.statusItem.button {
            b.target = self
            b.action = #selector(klick(_:))
            b.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
    }

    @objc func klick(_ sender: NSStatusBarButton) {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseDown || e?.modifierFlags.contains(.option) == true {
            nativ()
        } else if fenster?.isVisible == true {
            schliessen()
        } else {
            oeffnen()
        }
    }

    private func nativ() {
        schliessen()
        guard let item = app.statusItem, let menu = app.nativesMenu else { return }
        log("Menü geöffnet (nativ)")
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func daten() -> MenuDaten {
        var d = MenuDaten()
        d.adresse = app.portFehler ?? "\(HOST):\(app.server?.port ?? 0)"
        d.portFehler = app.portFehler != nil
        d.freigaben = freigabeZeilen()
        d.version = VERSION_INSTALLIERT
        d.aktuell = UPDATE.zuletzt != nil && UPDATE.neueVersion == nil
        d.updateLaeuft = SELBSTUPDATE.istLaufend
        d.bitwardenAktiv = bitwardenSichtbar()
        d.notfallAktiv = NOTFALL.aktiv
        if let neu = UPDATE.neueVersion {
            d.updateTitel = SelbstUpdate.moeglich ? "Update \(neu) installieren …" : "Update \(neu) verfügbar (installiert \(VERSION_INSTALLIERT)) …"
        }
        return d
    }

    private func oeffnen() {
        schliessen()
        guard let button = app.statusItem.button, let fensterBS = button.window else { return }
        modell.daten = daten()
        let h = NSHostingView(rootView: MenuPanelAnsicht(m: modell))
        h.layoutSubtreeIfNeeded()
        let p = MenuFenster(contentRect: NSRect(origin: .zero, size: h.fittingSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true   // weicher Systemschatten, folgt der Form des Panels
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.contentView = h
        host = h
        fenster = p
        platzieren(p, button: button, fensterBS: fensterBS)
        p.orderFrontRegardless()
        p.makeKey()
        p.makeFirstResponder(nil)
        DispatchQueue.main.async { p.invalidateShadow() }
        log("Menü geöffnet (Panel)")

        monitore.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            DispatchQueue.main.async { self?.schliessen() }
        } as Any)
        monitore.append(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] e in
            guard let self, let p = self.fenster else { return e }
            if e.type == .keyDown {
                if e.keyCode == 53 { self.schliessen(); return nil }  // Esc
                // Leertaste, Return und Enter lösen im Panel nie einen Eintrag aus (Alle Freigaben widerrufen, Notfall, Beenden). Nur Mausklick.
                if e.keyCode == 49 || e.keyCode == 36 || e.keyCode == 76 { return nil }
                return e
            }
            if e.window === p { return e }
            let aufStatusSymbol = e.window === self.app.statusItem.button?.window
            self.schliessen()
            if aufStatusSymbol && (e.type == .rightMouseDown || e.modifierFlags.contains(.option)) {
                DispatchQueue.main.async { self.nativ() }  // Rechtsklick: gleich das native Menü
            }
            return aufStatusSymbol ? nil : e  // Klick auf das Symbol schließt nur, öffnet nicht neu
        } as Any)
        let nc = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            beobachter.append(nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.schliessen() })
        }
        takt = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.aktualisieren() }
    }

    private func platzieren(_ p: NSPanel, button: NSStatusBarButton, fensterBS: NSWindow) {
        let groesse = host?.fittingSize ?? p.frame.size
        let r = fensterBS.convertToScreen(button.convert(button.bounds, to: nil))
        let sichtbar = (fensterBS.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = min(max(r.midX - groesse.width / 2, sichtbar.minX + 2), sichtbar.maxX - groesse.width - 2)
        let y = max(r.minY - groesse.height, sichtbar.minY)
        p.setFrame(NSRect(x: x, y: y, width: groesse.width, height: groesse.height), display: true)
        p.invalidateShadow()
    }

    private func aktualisieren() {
        guard let p = fenster, let h = host, let button = app.statusItem.button, let bs = button.window else { return }
        let neu = daten()
        guard neu != modell.daten else { return }
        modell.daten = neu
        DispatchQueue.main.async {
            h.layoutSubtreeIfNeeded()
            self.platzieren(p, button: button, fensterBS: bs)
        }
    }

    func schliessen() {
        takt?.invalidate(); takt = nil
        for m in monitore { NSEvent.removeMonitor(m) }
        monitore = []
        beobachter.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        beobachter = []
        let altesFenster = fenster, alterHost = host
        fenster = nil
        host = nil
        altesFenster?.orderOut(nil)
        // Panel und Ansicht erst nach dem laufenden Klick freigeben: SwiftUI bearbeitet das Ereignis noch.
        DispatchQueue.main.async { _ = altesFenster; _ = alterHost }
    }
}
