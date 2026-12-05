// Token-Proxy: Aktive Sessions und Log-Fenster im Proxy-Design.
//
// Sessions: alle Freigaben mit Restzeit, Diensten und dem Log der jeweiligen Session.
// Log: nur das Ende der Logdatei (nie die ganze Datei), farbig nach Status.
// Beides liest nur Daten, die der Proxy ohnehin hat. Keine Schlüssel, keine Config.

import AppKit
import SwiftUI

// MARK: - Fenster-Modus

/// Zählt offene Fenster. Der Proxy ist ein Menüleisten-Programm (.accessory) und wird nur mit offenem Fenster .regular.
final class FensterModus {
    private(set) var offen = 0

    func an() {
        offen += 1
        if offen == 1 { NSApp.setActivationPolicy(.regular) }
        NSApp.activate(ignoringOtherApps: true)
    }

    func aus() {
        offen = max(0, offen - 1)
        if offen == 0 { NSApp.setActivationPolicy(.accessory) }
    }
}

let MODUS = FensterModus()

// MARK: - Daten

enum LogArt { case ok, warnung, fehler, info }

struct LogZeile: Identifiable {
    let id: Int
    let zeit: String
    let tag: String?     // Kurzname der Anwendung, z. B. „Claude“
    let text: String
    let art: LogArt
}

/// „Claude Code · projekte/webshop“ wird „Claude“, „python3 export.py“ bleibt, „FancyBar“ bleibt.
func kurzName(_ voll: String) -> String {
    if voll.hasPrefix("Claude Code") { return "Claude" }
    return voll.components(separatedBy: " · ").first ?? voll
}

/// Neues Format: „[Anwendung] Text“. Altes Format nur bei Statuszeilen: „Text -> 200 (Anwendung)“.
func logTag(_ text: String) -> (tag: String?, rest: String) {
    if text.hasPrefix("["), let ende = text.firstIndex(of: "]") {
        let voll = String(text[text.index(after: text.startIndex)..<ende])
        let rest = String(text[text.index(after: ende)...]).trimmingCharacters(in: .whitespaces)
        return (kurzName(voll), rest)
    }
    if text.contains(" -> "), text.hasSuffix(")"), let auf = text.lastIndex(of: "(") {
        let voll = String(text[text.index(after: auf)..<text.index(before: text.endIndex)])
        let rest = String(text[..<auf]).trimmingCharacters(in: .whitespaces)
        return (kurzName(voll), rest)
    }
    return (nil, text)
}

func tagFarbe(_ tag: String) -> Color {
    let palette = [Farbe.cyan, Farbe.violett, Farbe.gruen, Farbe.orange]
    return palette[tag.unicodeScalars.reduce(0) { $0 &+ Int($1.value) } % palette.count]
}

let SESSION_ALLE = "*"

func freigabeZeilen() -> [FreigabeZeile] {
    let gesamt = max(1, ((try? Konfig.laden())?.freigabeMinuten ?? 10) * 60)
    return FREIGABEN.liste().map { e in
        let rest = e.bis.timeIntervalSinceNow
        return FreigabeZeile(id: e.app.schluessel, name: e.app.name, dienste: e.dienste.sorted(),
                             restMinuten: max(1, Int((rest / 60).rounded(.up))), anteil: rest / gesamt, pid: e.app.pid)
    }
}

/// Liest nur das Ende der Logdatei. Die volle Datei kann dutzende MB groß werden.
func logEndeLesen(_ maxBytes: Int = LOG_ENDE_BYTES) -> [String] {
    guard let h = FileHandle(forReadingAtPath: LOG_PFAD) else { return [] }
    defer { try? h.close() }
    let groesse = h.seekToEndOfFile()
    let start = groesse > UInt64(maxBytes) ? groesse - UInt64(maxBytes) : 0
    h.seek(toFileOffset: start)
    var text = String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
    if start > 0, let nl = text.firstIndex(of: "\n") { text = String(text[text.index(after: nl)...]) }
    return text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
}

func logArt(_ t: String) -> LogArt {
    if let r = t.range(of: "-> "), let code = Int(t[r.upperBound...].prefix(3)) {
        if code >= 500 { return .fehler }
        if code >= 400 { return .warnung }
        return .ok
    }
    let k = t.lowercased()
    if k.contains("abgelehnt") || k.contains("fehlgeschlagen") || k.contains("gesperrt") || k.contains("nicht erreichbar") { return .warnung }
    if k.contains("fehler") { return .fehler }
    if k.hasPrefix("freigabe") || k.contains("entsperrt") { return .ok }
    return .info
}

func logZeilen(_ roh: [String], filter: String?, suche: String) -> [LogZeile] {
    var aus: [LogZeile] = []
    for (i, l) in roh.enumerated() {
        if let f = filter, !f.isEmpty, !l.contains(f) { continue }
        if !suche.isEmpty, !l.localizedCaseInsensitiveContains(suche) { continue }
        let text = l.count > 20 ? String(l.dropFirst(20)) : l
        let t = logTag(text)
        aus.append(LogZeile(id: i, zeit: String(l.prefix(19)), tag: t.tag, text: t.rest, art: logArt(t.rest)))
    }
    return Array(aus.suffix(400))
}

func logFarbe(_ a: LogArt) -> Color {
    switch a {
    case .ok: return Farbe.gruen
    case .warnung: return Farbe.orange
    case .fehler: return Farbe.rot
    case .info: return Farbe.cyan
    }
}

// MARK: - Modelle

final class SessionsModell: ObservableObject {
    @Published var sessions: [FreigabeZeile] = []
    @Published var auswahl: String? = nil
    @Published var log: [LogZeile] = []
    @Published var suche = ""
    let ladeSessions: () -> [FreigabeZeile]
    let ladeLog: () -> [String]
    var widerrufen: (String) -> Void
    private var takt: Timer?

    init(ladeSessions: @escaping () -> [FreigabeZeile], ladeLog: @escaping () -> [String], widerrufen: @escaping (String) -> Void) {
        self.ladeSessions = ladeSessions
        self.ladeLog = ladeLog
        self.widerrufen = widerrufen
    }

    static func echt() -> SessionsModell {
        SessionsModell(ladeSessions: { freigabeZeilen() }, ladeLog: { logEndeLesen() }, widerrufen: { FREIGABEN.widerrufen($0) })
    }

    var gewaehlt: FreigabeZeile? { sessions.first { $0.id == auswahl } }

    func aktualisieren() {
        sessions = ladeSessions()
        if auswahl != SESSION_ALLE, auswahl == nil || !sessions.contains(where: { $0.id == auswahl }) { auswahl = sessions.first?.id ?? SESSION_ALLE }
        log = logZeilen(ladeLog(), filter: gewaehlt?.name, suche: suche)
    }

    func start() {
        aktualisieren()
        takt?.invalidate()
        takt = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.aktualisieren() }
    }

    func stop() {
        takt?.invalidate()
        takt = nil
    }
}

final class LogModell: ObservableObject {
    @Published var log: [LogZeile] = []
    @Published var suche = ""
    let ladeLog: () -> [String]
    private var takt: Timer?

    init(ladeLog: @escaping () -> [String]) { self.ladeLog = ladeLog }

    func aktualisieren() { log = logZeilen(ladeLog(), filter: nil, suche: suche) }

    func start() {
        aktualisieren()
        takt?.invalidate()
        takt = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.aktualisieren() }
    }

    func stop() {
        takt?.invalidate()
        takt = nil
    }
}

// MARK: - Ansichten

struct LogListe: View {
    let zeilen: [LogZeile]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                if zeilen.isEmpty {
                    Text("Keine Einträge").font(MONO).foregroundStyle(Farbe.text2)
                }
                ForEach(zeilen) { z in
                    HStack(alignment: .top, spacing: 10) {
                        Text(String(z.zeit.dropFirst(11))).font(.system(size: 11, design: .monospaced)).foregroundStyle(Farbe.text2)
                        Circle().fill(logFarbe(z.art)).frame(width: 6, height: 6).padding(.top, 4)
                            .shadow(color: logFarbe(z.art).opacity(0.8), radius: 3)
                        if let tag = z.tag {
                            Text("[\(tag)]").font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(tagFarbe(tag))
                        }
                        Text(z.text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Farbe.text)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(10)
        }
        .defaultScrollAnchor(.bottom)
        .background(RoundedRectangle(cornerRadius: 8).fill(Farbe.grund.opacity(0.85)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Farbe.linie, lineWidth: 1))
    }
}

struct SessionEintrag: View {
    let titel: String
    let unter: String
    let symbol: String?
    let aktiv: Bool
    let waehlen: () -> Void

    var body: some View {
        Button(action: waehlen) {
            HStack(spacing: 10) {
                if let s = symbol {
                    Image(systemName: s).font(.system(size: 12, weight: .semibold)).foregroundStyle(Farbe.cyan).frame(width: 14)
                } else {
                    Circle().fill(Farbe.gruen).frame(width: 8, height: 8).shadow(color: Farbe.gruen, radius: 3)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(titel).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(unter).font(.system(size: 11, design: .monospaced)).foregroundStyle(Farbe.text2).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Abschraegung(ecke: 8).fill(aktiv ? Farbe.violett.opacity(0.20) : Color.clear))
            .overlay(Abschraegung(ecke: 8).stroke(aktiv ? Farbe.cyan.opacity(0.65) : Color.clear, lineWidth: 1))
            .overlay(alignment: .leading) {
                Rectangle().fill(aktiv ? Farbe.cyan : Color.clear).frame(width: 3, height: 22).shadow(color: Farbe.cyan.opacity(0.9), radius: 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SessionsAnsicht: View {
    @ObservedObject var m: SessionsModell

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 4) {
                        if m.sessions.isEmpty {
                            Text("Keine aktiven Sessions").font(.system(size: 12, design: .monospaced)).foregroundStyle(Farbe.text2)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
                        }
                        ForEach(m.sessions) { f in
                            SessionEintrag(titel: f.name, unter: f.dienste.joined(separator: " · "), symbol: nil, aktiv: m.auswahl == f.id) {
                                m.auswahl = f.id
                                m.aktualisieren()
                            }
                        }
                    }
                    .padding(12)
                }
                Rectangle().fill(Farbe.linie).frame(height: 1)
                VStack(spacing: 4) {
                    SessionEintrag(titel: "Gesamtes Log", unter: "alle Sessions", symbol: "doc.text.magnifyingglass", aktiv: m.auswahl == SESSION_ALLE) {
                        m.auswahl = SESSION_ALLE
                        m.aktualisieren()
                    }
                }
                .padding(12)
            }
            .frame(width: 290)
            .background(Farbe.flaeche.opacity(0.45))
            Rectangle().fill(Farbe.linie).frame(width: 1)
            VStack(spacing: 14) {
                if let f = m.gewaehlt {
                    Karte(titel: "Session", symbol: "person.2.wave.2.fill") {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(f.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                                Umbruch(abstand: 5) {
                                    ForEach(f.dienste, id: \.self) { d in
                                        Text(d).font(.system(size: 11, design: .monospaced)).foregroundStyle(Farbe.violett)
                                            .lineLimit(1).fixedSize()
                                            .padding(.horizontal, 7).padding(.vertical, 2)
                                            .background(Capsule().fill(Farbe.violett.opacity(0.14)))
                                    }
                                    Text("PID " + String(f.pid)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Farbe.text2)
                                        .lineLimit(1).fixedSize()
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 8) {
                                Text("noch \(f.restMinuten) min").font(.system(size: 12, design: .monospaced)).foregroundStyle(Farbe.text2)
                                Button { m.widerrufen(f.id); m.aktualisieren() } label: { Image(systemName: "xmark.shield.fill") }
                                    .buttonStyle(SchildKnopf()).focusable(false).focusEffectDisabled().help("Freigabe widerrufen")
                            }
                        }
                        Fortschritt(anteil: f.anteil)
                    }
                }
                Karte(titel: m.gewaehlt == nil ? "Gesamtes Log" : "Log dieser Session", symbol: "doc.text.fill", akzent: Farbe.violett, waechst: true) {
                    Eingabe(titel: "", text: $m.suche, prompt: "Im Log suchen", mono: true).onChange(of: m.suche) { _, _ in m.aktualisieren() }
                    LogListe(zeilen: m.log)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { m.start() }
        .onDisappear { m.stop() }
    }
}

struct Fortschritt: View {
    let anteil: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Farbe.erhoeht)
                Capsule().fill(LinearGradient(colors: [Farbe.cyan, Farbe.violett], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(4, g.size.width * min(1, max(0, anteil))))
                    .shadow(color: Farbe.cyan.opacity(0.5), radius: 3)
            }
        }
        .frame(height: 4)
    }
}

/// Eigenes Fenster der Sessions, ohne Entsperren: nur Lesen.
struct SessionsFensterAnsicht: View {
    @ObservedObject var m: SessionsModell
    var version = VERSION_INSTALLIERT

    var body: some View {
        ZStack {
            Hintergrund()
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Marke()
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Aktive Sessions").font(.system(size: 20, weight: .semibold))
                        Text("FREIGABEN UND LOG").font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(Farbe.text2)
                    }
                    Spacer()
                    Chip(text: "\(m.sessions.count) aktiv", farbe: m.sessions.isEmpty ? Farbe.text2 : Farbe.gruen)
                }
                .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 14)
                Rectangle().fill(Farbe.linie).frame(height: 1)
                SessionsAnsicht(m: m)
                Fussleiste(version: version)
            }
        }
        .foregroundStyle(Farbe.text)
        .tint(Farbe.cyan)
        .environment(\.colorScheme, .dark)
    }
}

struct LogFensterAnsicht: View {
    @ObservedObject var m: LogModell
    var version = VERSION_INSTALLIERT
    var dateiZeigen: () -> Void = {}

    var body: some View {
        ZStack {
            Hintergrund()
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    Marke()
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Log").font(.system(size: 20, weight: .semibold))
                        Text("ENDE DER LOGDATEI").font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(Farbe.text2)
                    }
                    Spacer()
                    Chip(text: "\(m.log.count) Zeilen", farbe: Farbe.cyan)
                    Button { dateiZeigen() } label: { Label("Datei im Finder", systemImage: "folder") }.buttonStyle(KnopfStil(klein: true))
                }
                .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 14)
                Rectangle().fill(Farbe.linie).frame(height: 1)
                VStack(spacing: 12) {
                    Eingabe(titel: "", text: $m.suche, prompt: "Im Log suchen", mono: true).onChange(of: m.suche) { _, _ in m.aktualisieren() }
                    LogListe(zeilen: m.log)
                }
                .padding(18)
                Fussleiste(version: version)
            }
        }
        .foregroundStyle(Farbe.text)
        .tint(Farbe.cyan)
        .environment(\.colorScheme, .dark)
        .onAppear { m.start() }
        .onDisappear { m.stop() }
    }
}

// MARK: - Fenster

final class DesignFenster: NSObject, NSWindowDelegate {
    private var fenster: NSWindow?
    private let titel: String
    private let groesse: NSSize
    private let mini: NSSize
    private let name: String
    private let inhalt: () -> AnyView
    private let beimOeffnen: () -> Void
    private let beimSchliessen: () -> Void

    init(titel: String, name: String, groesse: NSSize, mini: NSSize, inhalt: @escaping () -> AnyView,
         beimOeffnen: @escaping () -> Void = {}, beimSchliessen: @escaping () -> Void = {}) {
        self.titel = titel
        self.name = name
        self.groesse = groesse
        self.mini = mini
        self.inhalt = inhalt
        self.beimOeffnen = beimOeffnen
        self.beimSchliessen = beimSchliessen
    }

    func zeigen() {
        if let f = fenster {
            NSApp.activate(ignoringOtherApps: true)
            f.makeKeyAndOrderFront(nil)
            return
        }
        MODUS.an()
        let f = NSWindow(contentRect: NSRect(origin: .zero, size: groesse),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        f.title = titel
        f.titlebarAppearsTransparent = true
        f.titleVisibility = .hidden
        f.appearance = NSAppearance(named: .darkAqua)
        f.backgroundColor = Farbe.grundNS
        f.minSize = mini
        f.contentView = NSHostingView(rootView: inhalt())
        f.isReleasedWhenClosed = false
        f.delegate = self
        f.center()
        f.setFrameAutosaveName(name)
        f.makeKeyAndOrderFront(nil)
        fenster = f
        beimOeffnen()
    }

    func windowWillClose(_ notification: Notification) {
        beimSchliessen()
        fenster = nil
        MODUS.aus()
    }
}

let SESSIONSMODELL = SessionsModell.echt()
let LOGMODELL = LogModell(ladeLog: { logEndeLesen() })

let SESSIONSFENSTER = DesignFenster(
    titel: "Token-Proxy Sessions", name: "Sessions", groesse: NSSize(width: 920, height: 680), mini: NSSize(width: 760, height: 520),
    inhalt: { AnyView(SessionsFensterAnsicht(m: SESSIONSMODELL)) },
    beimOeffnen: { SESSIONSMODELL.start() }, beimSchliessen: { SESSIONSMODELL.stop() })

let LOGFENSTER = DesignFenster(
    titel: "Token-Proxy Log", name: "Log", groesse: NSSize(width: 920, height: 640), mini: NSSize(width: 700, height: 460),
    inhalt: { AnyView(LogFensterAnsicht(m: LOGMODELL, dateiZeigen: {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: LOG_PFAD)])
    })) },
    beimOeffnen: { LOGMODELL.start() }, beimSchliessen: { LOGMODELL.stop() })
