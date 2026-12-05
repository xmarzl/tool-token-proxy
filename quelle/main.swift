// Token-Proxy: Menüleisten-App, setzt API-Schlüssel aus Bitwarden oder 1Password ein.
//
// Skripte rufen http://127.0.0.1:8700/<dienst>/<pfad> ohne Schlüssel auf. Der Proxy erkennt die
// aufrufende Anwendung (Claude-Session, App, launchd-Job) am Prozess hinter der TCP-Verbindung,
// fragt beim ersten Zugriff per Touch ID und merkt sich die Freigabe `freigabe_minuten` lang
// (Standard 10). Werte holt jede Anfrage frisch per `bw get` (Verweis bw://) oder
// `op inject` (Verweis op://, Add-on 1Password), danach verworfen.
// Nur diese App spricht mit der Bitwarden-CLI. Das Master-Passwort fragt sie selbst ab.
// Dienste stehen in config.json, nicht im Code.

import AppKit
import CoreText
import CryptoKit
import Foundation
import LocalAuthentication

// MARK: - Einstellungen

let HOST = "127.0.0.1"
// Config und Programm gehören root. Der Benutzer (und damit Claude) kann beides nicht ändern.
let CONFIG_PFAD = "/Library/Application Support/token-proxy/config.json"
let LOG_PFAD = NSString(string: "~/Library/Logs/token-proxy.log").expandingTildeInPath
let LOG_MAX_BYTES = 5_000_000
let LOG_ENDE_BYTES = 200_000  // „Log öffnen“ zeigt nur diesen Teil vom Ende
let SPERRE_SEKUNDEN = 60.0   // nach Ablehnung kein neuer Dialog für dieselbe Anwendung
let DIALOG_SEKUNDEN = 120.0  // Touch-ID-Dialog schließt danach als abgelehnt

struct Dienst {
    let basis: String
    let art: String
    let schluessel: [String]
    var regeln = Regeln()
    var testpfad = ""
}

let STRIP_REQ: Set<String> = ["host", "authorization", "private-token", "x-n8n-api-key", "content-length",
                              "x-token-proxy-secret", "connection", "keep-alive", "proxy-connection", "te",
                              "upgrade", "accept-encoding", "transfer-encoding", "expect"]
let STRIP_RESP: Set<String> = ["transfer-encoding", "connection", "keep-alive", "content-length", "content-encoding"]

struct Konfig {
    var bw = "/opt/homebrew/bin/bw"
    var op = "/opt/homebrew/bin/op"
    var dienste: [String: Dienst] = [:]
    var sitzungMinuten = 30.0
    var port = 8700
    var refs: [String: String] = [:]
    var freigabeMinuten = 10.0
    var freigabeGleitend = false
    var updatePruefung = true
    var benachrichtigungen = true
    var warnungAktiv = true
    var warnungAnfragen = 60
    var notfallTaste = true
    var bwAktiv = false   // Bitwarden freigeschaltet: Schalter in der Config, sonst installiert und genutzt
    var opAktiv = false   // 1Password freigeschaltet, gleiche Regel

    /// Bei jeder Anfrage neu gelesen: Änderungen gelten ohne Neustart (außer Port).
    /// Nur root darf Datei und Ordner besitzen und schreiben. Kein Symlink. Sonst keine Config.
    static func geschuetzt() -> Bool {
        var f = stat(), d = stat()
        guard lstat(CONFIG_PFAD, &f) == 0, (f.st_mode & S_IFMT) == S_IFREG, f.st_uid == 0, (f.st_mode & 0o022) == 0,
              lstat((CONFIG_PFAD as NSString).deletingLastPathComponent, &d) == 0, (d.st_mode & S_IFMT) == S_IFDIR,
              d.st_uid == 0, (d.st_mode & 0o022) == 0 else { return false }
        return true
    }

    static func laden() throws -> Konfig {
        guard geschuetzt() else { throw CocoaError(.fileReadNoPermission) }
        let daten = try Data(contentsOf: URL(fileURLWithPath: CONFIG_PFAD))
        guard let j = try JSONSerialization.jsonObject(with: daten) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var k = Konfig()
        if let s = j["bw"] as? String { k.bw = s }
        if let s = j["op"] as? String { k.op = s }
        if let m = j["sitzung_minuten"] as? Double, m > 0 { k.sitzungMinuten = m }
        if let d = j["dienste"] as? [String: [String: Any]] {
            for (n, v) in d where !n.hasPrefix("_") {
                guard let b = v["basis"] as? String, b.hasPrefix("https://"),
                      let a = v["art"] as? String, let sk = v["schluessel"] as? [String] else { continue }
                let noetig = (a == "basic" || a == "helpscout") ? 2 : (a == "google-oauth" ? 3 : 1)
                guard sk.count == noetig, a == "bearer" || a == "basic" || a == "google-oauth" || a == "helpscout" || a.hasPrefix("header:") || a.hasPrefix("query:") else { continue }
                var dienst = Dienst(basis: b.hasSuffix("/") ? String(b.dropLast()) : b, art: a, schluessel: sk)
                dienst.regeln = Regeln.aus(v["regeln"])
                dienst.testpfad = (v["testpfad"] as? String) ?? ""
                k.dienste[n] = dienst
            }
        }
        if let p = j["port"] as? Int { k.port = p }
        if let u = j["update_pruefung"] as? Bool { k.updatePruefung = u }
        if let r = j["refs"] as? [String: String] { k.refs = r }
        if let m = j["freigabe_minuten"] as? Double, m > 0 { k.freigabeMinuten = m }
        if let g = j["freigabe_gleitend"] as? Bool { k.freigabeGleitend = g }
        if let b = j["benachrichtigungen"] as? Bool { k.benachrichtigungen = b }
        if let b = j["warnung_aktiv"] as? Bool { k.warnungAktiv = b }
        if let n = j["warnung_anfragen"] as? Int, n > 0 { k.warnungAnfragen = n }
        if let b = j["notfall_taste"] as? Bool { k.notfallTaste = b }
        k.bwAktiv = anbieterAktiv(j["bitwarden_aktiv"], refs: k.refs, praefix: "bw://", programm: k.bw)
        k.opAktiv = anbieterAktiv(j["onepassword_aktiv"], refs: k.refs, praefix: "op://", programm: k.op)
        if let e = ProcessInfo.processInfo.environment["TOKEN_PROXY_PORT"], let p = Int(e) { k.port = p }
        return k
    }
}

/// „Bitwarden sperren“ zeigen: Bitwarden aktiv, oder noch ein Sitzungsschlüssel im Speicher (sonst ließe er sich nicht mehr sperren).
func bitwardenSichtbar() -> Bool {
    guard let k = try? Konfig.laden() else { return false }
    return k.bwAktiv || BWSITZUNG.vorhanden(k.sitzungMinuten)
}

/// Ohne Schalter in der Config gilt ein Passwortmanager als aktiv, wenn sein Programm existiert und ein Verweis ihn nutzt.
func anbieterAktiv(_ schalter: Any?, refs: [String: String], praefix: String, programm: String) -> Bool {
    if let an = schalter as? Bool { return an }
    return refs.values.contains { $0.hasPrefix(praefix) } && FileManager.default.isExecutableFile(atPath: programm)
}

// MARK: - Log

let logLock = NSLock()
let zeitFormat: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "yyyy-MM-dd HH:mm:ss"
    f.locale = Locale(identifier: "de_DE")
    return f
}()

func log(_ text: String) {
    logLock.lock()
    defer { logLock.unlock() }
    let zeile = Data("\(zeitFormat.string(from: Date())) \(text)\n".utf8)
    // Ab 5 MB wird das Log ausgelagert (token-proxy.log.1), sonst hängt jedes Öffnen.
    if let groesse = (try? FileManager.default.attributesOfItem(atPath: LOG_PFAD))?[.size] as? Int, groesse > LOG_MAX_BYTES {
        try? FileManager.default.removeItem(atPath: LOG_PFAD + ".1")
        try? FileManager.default.moveItem(atPath: LOG_PFAD, toPath: LOG_PFAD + ".1")
    }
    if let h = FileHandle(forWritingAtPath: LOG_PFAD) {
        h.seekToEndOfFile()
        h.write(zeile)
        try? h.close()
    } else {
        FileManager.default.createFile(atPath: LOG_PFAD, contents: zeile)
    }
}

// MARK: - Anwendung hinter einer Verbindung

struct Prozess {
    let pid: Int32
    let ppid: Int32
    let start: String
    let pfad: String
    let argv: [String]
    var name: String { (pfad as NSString).lastPathComponent }

    static func lesen(_ pid: Int32) -> Prozess? {
        var ppid: Int32 = 0, s: UInt64 = 0, us: UInt64 = 0, uid: UInt32 = 0
        guard tp_proc_bsd(pid, &ppid, &s, &us, &uid) == 0 else { return nil }
        var buf = [CChar](repeating: 0, count: 4096)
        let pfad = tp_proc_path(pid, &buf, Int32(buf.count)) == 0 ? String(cString: buf) : ""
        var roh = [CChar](repeating: 0, count: 8192)
        let n = tp_proc_args(pid, &roh, Int32(roh.count))
        var argv: [String] = []
        if n > 0 {
            argv = roh[0..<Int(n)].split(separator: 0, omittingEmptySubsequences: false)
                .map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
        }
        return Prozess(pid: pid, ppid: ppid, start: "\(s).\(us)", pfad: pfad, argv: argv)
    }
}

struct Anwendung {
    let schluessel: String  // PID + Startzeit des Ankerprozesses
    let name: String        // „Claude Code · personal/marcell“, „FancyBar“
    let pid: Int32
    let aufrufer: String    // „python3 notion_lib.py“
    var pfad = ""           // Programm des Ankerprozesses, erscheint im Touch-ID-Dialog
}

func arbeitsordner(_ pid: Int32) -> String {
    var buf = [CChar](repeating: 0, count: 1100)
    return tp_proc_cwd(pid, &buf, Int32(buf.count)) == 0 ? String(cString: buf) : ""
}

/// Programm + Skriptdatei, nie weitere Argumente (könnten Werte enthalten).
func kurzbefehl(_ p: Prozess) -> String {
    let programm = p.argv.first.map { ($0 as NSString).lastPathComponent } ?? p.name
    let endungen = ["py", "js", "mjs", "ts", "sh", "rb", "pl", "swift"]
    if let datei = p.argv.dropFirst().first(where: {
        !$0.hasPrefix("-") && endungen.contains(($0 as NSString).pathExtension) && !$0.contains(" ")
    }) {
        return "\(programm) \((datei as NSString).lastPathComponent)"
    }
    return programm
}

func istClaude(_ p: Prozess) -> Bool {
    if p.pfad.contains("/claude/versions/") || p.name == "claude" { return true }
    return p.argv.first.map { ($0 as NSString).lastPathComponent.hasPrefix("claude") } ?? false
}

func bundlePfad(_ pfad: String) -> String? {
    guard let r = pfad.range(of: ".app/") else { return nil }
    return String(pfad[..<r.lowerBound]) + ".app"
}

/// Anker = nächste Claude-Session, sonst oberster Prozess eines App-Bundles, sonst oberster Prozess unter launchd.
func anwendungFinden(_ clientPid: Int32) -> Anwendung? {
    guard let client = Prozess.lesen(clientPid) else { return nil }
    var kette = [client]
    var p = client
    while p.ppid > 1, kette.count < 64, let eltern = Prozess.lesen(p.ppid) {
        kette.append(eltern)
        p = eltern
    }
    let aufrufer = kurzbefehl(client)
    if let c = kette.first(where: istClaude) {
        let ordner = arbeitsordner(c.pid).split(separator: "/").suffix(2).joined(separator: "/")
        return Anwendung(schluessel: "\(c.pid)-\(c.start)", name: "Claude Code · \(ordner)", pid: c.pid, aufrufer: aufrufer, pfad: c.pfad)
    }
    if let i = kette.firstIndex(where: { bundlePfad($0.pfad) != nil }), let b = bundlePfad(kette[i].pfad) {
        var j = i
        while j + 1 < kette.count, bundlePfad(kette[j + 1].pfad) == b { j += 1 }
        let a = kette[j]
        let name = (FileManager.default.displayName(atPath: b) as NSString).deletingPathExtension
        return Anwendung(schluessel: "\(a.pid)-\(a.start)", name: name, pid: a.pid, aufrufer: aufrufer, pfad: b)
    }
    let a = kette[kette.count - 1]
    return Anwendung(schluessel: "\(a.pid)-\(a.start)", name: kurzbefehl(a), pid: a.pid, aufrufer: aufrufer, pfad: a.pfad)
}

// MARK: - Freigaben per Touch ID

enum Pruefung { case ok, abgelehnt, gesperrt }

final class Freigaben {
    struct Eintrag {
        let app: Anwendung
        var bis: Date
        var dienste: Set<String>
    }

    private var aktiv: [String: Eintrag] = [:]
    private var wartend: [String: [(Bool) -> Void]] = [:]
    private var gesperrt: [String: Date] = [:]
    private let lock = NSLock()
    private let dialoge = DispatchQueue(label: "touch-id")  // ein Dialog zur Zeit
    var geaendert: (() -> Void)?

    /// Blockiert, bis die Anwendung freigegeben oder abgelehnt ist.
    func pruefen(_ app: Anwendung, dienst: String, _ k: Konfig) -> Pruefung {
        let jetzt = Date()
        lock.lock()
        aufraeumen(jetzt)
        if var e = aktiv[app.schluessel] {
            e.dienste.insert(dienst)
            if k.freigabeGleitend { e.bis = jetzt.addingTimeInterval(k.freigabeMinuten * 60) }
            aktiv[app.schluessel] = e
            lock.unlock()
            return .ok
        }
        if gesperrt[app.schluessel] != nil {
            lock.unlock()
            return .gesperrt
        }
        let sem = DispatchSemaphore(value: 0)
        var ergebnis = false
        let erster = wartend[app.schluessel] == nil
        wartend[app.schluessel, default: []].append { ok in
            ergebnis = ok
            sem.signal()
        }
        lock.unlock()
        if erster {
            dialoge.async { self.dialog(app, dienst: dienst, minuten: k.freigabeMinuten) }
        }
        sem.wait()
        return ergebnis ? .ok : .abgelehnt
    }

    private func dialog(_ app: Anwendung, dienst: String, minuten: Double) {
        var ok = false
        var grundAblehnung = "Notfall-Sperre"
        // Während der Notfall-Sperre gibt es keinen Dialog. Ein Dialog, der schon offen war, zählt nach der Antwort als abgelehnt.
        if NOTFALL.aktiv {
            abschliessen(app, ok: false, grund: grundAblehnung, minuten: minuten, dienst: dienst)
            return
        }
        log("[\(app.name)] Touch ID angefragt (PID \(app.pid), \(app.aufrufer), \(dienst))")
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Ablehnen"
        let ort = app.pfad.isEmpty ? "" : " – " + app.pfad.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        let grund = "\(app.name) für \(Int(minuten)) min freizugeben (\(app.aufrufer), \(dienst))\(ort)"
        let sem = DispatchSemaphore(value: 0)
        let antwort = Kasten()
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: grund) { ok, fehler in
            antwort.setzen(ok, fehler?.localizedDescription)
            sem.signal()
        }
        if sem.wait(timeout: .now() + DIALOG_SEKUNDEN) == .timedOut {
            ctx.invalidate()
            ok = false
            grundAblehnung = "keine Antwort in \(Int(DIALOG_SEKUNDEN)) s"
        } else {
            (ok, grundAblehnung) = antwort.lesen()
        }
        if NOTFALL.aktiv { ok = false; grundAblehnung = "Notfall-Sperre" }
        abschliessen(app, ok: ok, grund: grundAblehnung, minuten: minuten, dienst: dienst)
    }

    private func abschliessen(_ app: Anwendung, ok angefragt: Bool, grund grundAblehnung: String, minuten: Double, dienst: String) {
        let ok = angefragt && !NOTFALL.aktiv   // Notfall zwischen Antwort und Abschluss: nicht mehr freigeben
        let jetzt = Date()
        lock.lock()
        if ok {
            aktiv[app.schluessel] = Eintrag(app: app, bis: jetzt.addingTimeInterval(minuten * 60), dienste: [dienst])
        } else {
            gesperrt[app.schluessel] = jetzt.addingTimeInterval(SPERRE_SEKUNDEN)
        }
        let liste = wartend.removeValue(forKey: app.schluessel) ?? []
        lock.unlock()
        log(ok ? "[\(app.name)] Freigabe für \(Int(minuten)) min (PID \(app.pid))"
               : "[\(app.name)] abgelehnt (PID \(app.pid)), \(grundAblehnung), \(Int(SPERRE_SEKUNDEN)) s gesperrt")
        HINWEISE.senden(ok ? "Freigabe erteilt" : "Freigabe abgelehnt", ok ? "\(app.name) · \(Int(minuten)) min" : app.name)
        liste.forEach { $0(ok) }
        DispatchQueue.main.async { self.geaendert?() }
    }

    func liste() -> [Eintrag] {
        lock.lock()
        defer { lock.unlock() }
        aufraeumen(Date())
        return aktiv.values.sorted { $0.bis < $1.bis }
    }

    func widerrufen(_ schluessel: String) {
        lock.lock()
        let e = aktiv.removeValue(forKey: schluessel)
        lock.unlock()
        if let e { log("[\(e.app.name)] widerrufen (PID \(e.app.pid))") }
    }

    func alleWiderrufen() {
        lock.lock()
        let n = aktiv.count
        aktiv.removeAll()
        lock.unlock()
        log("alle Freigaben widerrufen (\(n))")
    }

    private func aufraeumen(_ jetzt: Date) {
        aktiv = aktiv.filter { $0.value.bis > jetzt }
        gesperrt = gesperrt.filter { $0.value > jetzt }
    }
}

final class Kasten {
    private let lock = NSLock()
    private var ok = false
    private var text = "abgelehnt"
    func setzen(_ o: Bool, _ t: String?) { lock.lock(); ok = o; text = t ?? "abgelehnt"; lock.unlock() }
    func lesen() -> (Bool, String) { lock.lock(); defer { lock.unlock() }; return (ok, text) }
}

let FREIGABEN = Freigaben()

// MARK: - Bitwarden

enum ProxyFehler: Error {
    case nichtEingerichtet(String)
    case freigabeFehlt(String)
    case anmeldung(String)
    case refreshUngueltig
    case deaktiviert(String)
}

let bwLock = NSLock()  // eine Bitwarden-Abfrage zur Zeit

/// Session-Key der Bitwarden-CLI. Nur im Speicher. Verfällt nach `sitzung_minuten` ohne Nutzung.
final class BwSitzung {
    private let lock = NSLock()
    private var key: String?
    private var zuletzt = Date.distantPast

    func holen(_ minuten: Double) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if key != nil, Date().timeIntervalSince(zuletzt) > minuten * 60 { key = nil }
        if key != nil { zuletzt = Date() }
        return key
    }

    func setzen(_ k: String?) {
        lock.lock()
        key = k
        zuletzt = Date()
        lock.unlock()
    }

    /// Nur ansehen, ohne die Sitzung zu verlängern.
    func vorhanden(_ minuten: Double) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return key != nil && Date().timeIntervalSince(zuletzt) <= minuten * 60
    }
}

let BWSITZUNG = BwSitzung()

/// Startet bw mit minimaler Umgebung (keine geerbten Variablen). Rückgabe: Exit-Code, stdout, stderr (200 Zeichen).
func bwLaufen(_ k: Konfig, _ args: [String], stdin: Data?, session: String?) -> (Int32, Data, String)? {
    var argv: [UnsafeMutablePointer<CChar>?] = ([k.bw] + args).map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    let h = ProcessInfo.processInfo.environment
    var umg = ["PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin", "BW_NOINTERACTION=true", "LANG=en_US.UTF-8"]
    for n in ["HOME", "USER", "TMPDIR"] { if let v = h[n] { umg.append("\(n)=\(v)") } }
    if let s = session { umg.append("BW_SESSION=\(s)") }
    var envp: [UnsafeMutablePointer<CChar>?] = umg.map { strdup($0) } + [nil]
    defer { envp.forEach { free($0) } }
    var ein: Int32 = -1, aus: Int32 = -1, err: Int32 = -1
    let pid = tp_spawn(k.bw, &argv, &envp, &ein, &aus, &err)
    guard pid > 0 else { return nil }
    let einH = FileHandle(fileDescriptor: ein, closeOnDealloc: true)
    let ausH = FileHandle(fileDescriptor: aus, closeOnDealloc: true)
    let errH = FileHandle(fileDescriptor: err, closeOnDealloc: true)
    if let d = stdin { einH.write(d) }
    try? einH.close()
    let wecker = DispatchWorkItem { kill(pid, SIGTERM) }
    DispatchQueue.global().asyncAfter(deadline: .now() + 120, execute: wecker)
    let daten = ausH.readDataToEndOfFile()
    let fehler = String(decoding: errH.readDataToEndOfFile().prefix(200), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    let code = tp_warten(pid)
    wecker.cancel()
    return (code, daten, fehler)
}

/// Fragt das Master-Passwort in einem eigenen Dialog. nil = abgebrochen oder keine Antwort in DIALOG_SEKUNDEN.
func passwortFragen(wiederholung: Bool) -> String? {
    var ergebnis: String?
    let sem = DispatchSemaphore(value: 0)
    DispatchQueue.main.async {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Bitwarden entsperren"
        a.informativeText = wiederholung ? "Master-Passwort falsch. Noch einmal." : "Master-Passwort für den Token-Proxy."
        let feld = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        a.accessoryView = feld
        a.addButton(withTitle: "Entsperren")
        a.addButton(withTitle: "Abbrechen")
        a.window.initialFirstResponder = feld
        let wecker = DispatchWorkItem { NSApp.abortModal() }
        DispatchQueue.main.asyncAfter(deadline: .now() + DIALOG_SEKUNDEN, execute: wecker)
        let r = a.runModal()
        wecker.cancel()
        a.window.orderOut(nil)
        if r == .alertFirstButtonReturn, !feld.stringValue.isEmpty { ergebnis = feld.stringValue }
        feld.stringValue = ""
        sem.signal()
    }
    sem.wait()
    return ergebnis
}

/// Entsperrt Bitwarden. Das Master-Passwort geht nur über stdin an bw: nie argv, nie Umgebung, nie Datei.
func entsperren(_ k: Konfig) throws -> String {
    for versuch in 0..<3 {
        guard var pw = passwortFragen(wiederholung: versuch > 0) else {
            throw ProxyFehler.freigabeFehlt("Entsperren abgebrochen")
        }
        var eingabe = Data((pw + "\n").utf8)
        pw = ""
        defer { eingabe.resetBytes(in: 0..<eingabe.count) }
        guard let (code, aus, fehler) = bwLaufen(k, ["unlock", "--passwordfile", "/dev/stdin", "--raw"],
                                                 stdin: eingabe, session: nil) else {
            throw ProxyFehler.freigabeFehlt("bw startet nicht: \(k.bw)")
        }
        if code == 0 {
            let key = String(decoding: aus, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty {
                BWSITZUNG.setzen(key)
                log("Bitwarden entsperrt")
                return key
            }
        }
        let f = fehler.lowercased()
        if f.contains("not logged in") {
            throw ProxyFehler.freigabeFehlt("bw nicht angemeldet: im Terminal bw login ausführen")
        }
        if f.contains("invalid master password") { continue }
        throw ProxyFehler.freigabeFehlt("bw unlock Exit \(code): \(fehler)")
    }
    throw ProxyFehler.freigabeFehlt("Master-Passwort dreimal falsch")
}

/// Verweis: `bw://<Eintrag>/<Feld>`, Feld = password, username, notes, uri oder totp.
func wertHolen(_ name: String, _ ref: String, _ k: Konfig) throws -> String {
    let teile = ref.dropFirst(5).split(separator: "/", maxSplits: 1).map(String.init)
    guard ref.hasPrefix("bw://"), teile.count == 2, !teile[0].isEmpty,
          ["password", "username", "notes", "uri", "totp"].contains(teile[1]) else {
        throw ProxyFehler.nichtEingerichtet("\(name) (Verweis ungültig, Aufbau bw://<Eintrag>/<Feld>)")
    }
    var synchronisiert = false
    for _ in 0..<4 {
        let sitzung = try BWSITZUNG.holen(k.sitzungMinuten) ?? entsperren(k)
        guard let (code, aus, fehler) = bwLaufen(k, ["get", teile[1], teile[0]], stdin: nil, session: sitzung) else {
            throw ProxyFehler.freigabeFehlt("bw startet nicht: \(k.bw)")
        }
        if code == 0 {
            let wert = String(decoding: aus, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if wert.isEmpty { throw ProxyFehler.nichtEingerichtet("\(name) (Feld leer)") }
            return wert
        }
        let f = fehler.lowercased()
        if f.contains("locked") || f.contains("session key") || f.contains("not logged in") {
            BWSITZUNG.setzen(nil)
            continue
        }
        if f.contains("not found"), !synchronisiert {
            synchronisiert = true
            _ = bwLaufen(k, ["sync"], stdin: nil, session: sitzung)
            continue
        }
        if f.contains("not found") { throw ProxyFehler.nichtEingerichtet("\(name) (Eintrag nicht gefunden)") }
        if f.contains("more than one result") { throw ProxyFehler.nichtEingerichtet("\(name) (Eintragsname nicht eindeutig)") }
        throw ProxyFehler.freigabeFehlt("bw get Exit \(code): \(fehler)")
    }
    throw ProxyFehler.freigabeFehlt("Bitwarden gesperrt")
}

// MARK: - 1Password (Add-on)

/// Holt alle op://-Verweise einer Anfrage mit einem `op inject`. Freigabe per Touch ID in 1Password.
/// op startet eigenverantwortlich (tp_spawn, disclaim): sonst rechnet macOS den Zugriff von op
/// auf den 1Password-Ordner dieser App zu und verweigert ihn ohne Dialog.
func opHolen(_ namen: [String], _ k: Konfig) throws -> [String: String] {
    let vorlage = namen.map { "\($0)\t{{ \(k.refs[$0]!) }}\n" }.joined()
    var argv: [UnsafeMutablePointer<CChar>?] = [strdup(k.op), strdup("inject"), nil]
    defer { argv.forEach { free($0) } }
    var ein: Int32 = -1, aus: Int32 = -1, err: Int32 = -1
    let pid = tp_spawn(k.op, &argv, nil, &ein, &aus, &err)
    guard pid > 0 else { throw ProxyFehler.freigabeFehlt("op startet nicht: \(k.op)") }
    let einH = FileHandle(fileDescriptor: ein, closeOnDealloc: true)
    let ausH = FileHandle(fileDescriptor: aus, closeOnDealloc: true)
    let errH = FileHandle(fileDescriptor: err, closeOnDealloc: true)
    einH.write(Data(vorlage.utf8))
    try? einH.close()
    var daten = ausH.readDataToEndOfFile()
    defer { daten.resetBytes(in: 0..<daten.count) }
    let fehler = String(decoding: errH.readDataToEndOfFile().prefix(200), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    var status: Int32 = 0
    waitpid(pid, &status, 0)
    let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : -1
    guard code == 0 else { throw ProxyFehler.freigabeFehlt("op inject Exit \(code): \(fehler)") }
    var werte: [String: String] = [:]
    for zeile in String(decoding: daten, as: UTF8.self).split(separator: "\n") {
        let teile = zeile.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        if teile.count == 2, namen.contains(String(teile[0])), !teile[1].isEmpty {
            werte[String(teile[0])] = String(teile[1])
        }
    }
    let leer = namen.filter { werte[$0] == nil }
    if !leer.isEmpty { throw ProxyFehler.nichtEingerichtet("\(leer.joined(separator: ", ")) (Feld leer)") }
    return werte
}

/// Holt nur die Werte dieses Aufrufs frisch aus dem Passwortmanager und behält nichts
/// (außer dem Bitwarden-Session-Key im Speicher). bw:// geht an Bitwarden, op:// an 1Password.
/// Ausgeschaltete Passwortmanager werden nie gestartet. Gilt für jeden Weg zu einem Schlüssel, auch Google-OAuth.
func anbieterPruefen(_ namen: [String], _ k: Konfig) throws {
    for n in namen {
        guard let ref = k.refs[n] else { continue }
        if ref.hasPrefix("bw://") && !k.bwAktiv {
            throw ProxyFehler.deaktiviert(FileManager.default.isExecutableFile(atPath: k.bw)
                ? "Bitwarden ist in den Einstellungen von Token-Proxy ausgeschaltet" : "Bitwarden-Programm nicht gefunden: \(k.bw)")
        }
        if ref.hasPrefix("op://") && !k.opAktiv {
            throw ProxyFehler.deaktiviert(FileManager.default.isExecutableFile(atPath: k.op)
                ? "1Password ist in den Einstellungen von Token-Proxy ausgeschaltet" : "1Password-Programm nicht gefunden: \(k.op)")
        }
    }
}

func werteHolen(_ namen: [String], _ k: Konfig) throws -> [String] {
    let fehlt = namen.filter { (k.refs[$0] ?? "").isEmpty }
    if !fehlt.isEmpty { throw ProxyFehler.nichtEingerichtet(fehlt.joined(separator: ", ")) }
    try anbieterPruefen(namen, k)
    func sekunden(_ von: Date) -> String { String(format: "%.1f", Date().timeIntervalSince(von)) }
    bwLock.lock()
    defer { bwLock.unlock() }
    let opNamen = namen.filter { k.refs[$0]!.hasPrefix("op://") }
    var opWerte: [String: String] = [:]
    if !opNamen.isEmpty {
        let t = Date()
        opWerte = try opHolen(opNamen, k)
        log("1Password: \(opNamen.count) Wert(e) in \(sekunden(t)) s")
    }
    var werte: [String] = []
    var bwAnzahl = 0
    let tb = Date()
    for n in namen {
        if let w = opWerte[n] { werte.append(w) } else { werte.append(try wertHolen(n, k.refs[n]!, k)); bwAnzahl += 1 }
    }
    if bwAnzahl > 0 { log("Bitwarden: \(bwAnzahl) Wert(e) in \(sekunden(tb)) s") }
    return werte
}

// MARK: - Weiterleitung

final class OhneRedirect: NSObject, URLSessionTaskDelegate {
    /// Redirects nicht folgen: sonst ginge der Schlüssel an den neuen Host.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

let SITZUNG: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.httpCookieStorage = nil
    c.httpShouldSetCookies = false
    c.urlCache = nil
    c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    c.timeoutIntervalForRequest = 120
    return URLSession(configuration: c, delegate: OhneRedirect(), delegateQueue: nil)
}()

func http(_ req: URLRequest) throws -> (Int, [(String, String)], Data) {
    let sem = DispatchSemaphore(value: 0)
    var ergebnis: Result<(Int, [(String, String)], Data), Error> = .failure(URLError(.unknown))
    SITZUNG.dataTask(with: req) { daten, antwort, fehler in
        if let h = antwort as? HTTPURLResponse {
            let kopf = h.allHeaderFields.compactMap { (k, v) -> (String, String)? in
                guard let k = k as? String else { return nil }
                return (k, "\(v)")
            }
            ergebnis = .success((h.statusCode, kopf, daten ?? Data()))
        } else {
            ergebnis = .failure(fehler ?? URLError(.badServerResponse))
        }
        sem.signal()
    }.resume()
    sem.wait()
    return try ergebnis.get()
}

func formKodieren(_ felder: [(String, String)]) -> Data {
    var erlaubt = CharacterSet.alphanumerics
    erlaubt.insert(charactersIn: "-._~")
    let s = felder.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: erlaubt) ?? "")" }
        .joined(separator: "&")
    return Data(s.utf8)
}

// MARK: - Google OAuth (Art "google-oauth")

/// Feste Adresse, nicht aus der Config: der Refresh-Token geht nur dorthin.
let GOOGLE_TOKEN_URL = "https://oauth2.googleapis.com/token"

/// Access-Token je Dienst. Nur im Speicher, nie auf der Platte. Kein Timer, keine Ablaufzeit:
/// abgelaufen heißt 401 von Google, dann erneuern und einmal wiederholen.
final class ZugriffsTokenSpeicher {
    private var token: [String: String] = [:]
    private let sperre = NSLock()
    func holen(_ name: String) -> String? { sperre.lock(); defer { sperre.unlock() }; return token[name] }
    func setzen(_ name: String, _ wert: String?) { sperre.lock(); defer { sperre.unlock() }; token[name] = wert }
    func leeren() { sperre.lock(); defer { sperre.unlock() }; token = [:] }
}
let TOKENSPEICHER = ZugriffsTokenSpeicher()

/// Schlüssel in der Reihenfolge: client_id, client_secret, refresh_token (frisch aus Bitwarden).
func googleTokenErneuern(_ name: String, _ dienst: Dienst, _ k: Konfig) throws -> String {
    var w = try werteHolen(dienst.schluessel, k)
    defer { w = [] }
    var req = URLRequest(url: URL(string: GOOGLE_TOKEN_URL)!, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                         timeoutInterval: 30)
    req.httpMethod = "POST"
    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    req.httpBody = formKodieren([("client_id", w[0]), ("client_secret", w[1]),
                                 ("refresh_token", w[2]), ("grant_type", "refresh_token")])
    let (status, _, body) = try http(req)
    let j = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    if status == 200, let t = j["access_token"] as? String, !t.isEmpty {
        TOKENSPEICHER.setzen(name, t)
        log("\(name): Access-Token erneuert")
        return t
    }
    let fehler = (j["error"] as? String) ?? "HTTP \(status)"
    log("\(name): Token-Erneuerung fehlgeschlagen (\(fehler))")
    TOKENSPEICHER.setzen(name, nil)
    if fehler == "invalid_grant" { throw ProxyFehler.refreshUngueltig }
    throw ProxyFehler.anmeldung("google-oauth: \(fehler)")
}

/// Art "helpscout" (Add-on): Schlüssel app_id + app_secret, Token per client_credentials.
/// Feste Adresse, nicht aus der Config: die Schlüssel gehen nur dorthin.
func helpscoutToken(_ id: String, _ secret: String) throws -> String {
    var req = URLRequest(url: URL(string: "https://api.helpscout.net/v2/oauth2/token")!,
                         cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 30)
    req.httpMethod = "POST"
    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    req.httpBody = formKodieren([("grant_type", "client_credentials"), ("client_id", id), ("client_secret", secret)])
    let (status, _, body) = try http(req)
    guard status == 200, let j = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
          let t = j["access_token"] as? String else { throw ProxyFehler.anmeldung("helpscout \(status)") }
    return t
}

func anmeldung(_ art: String, _ w: [String]) throws -> [(String, String)] {
    switch art {
    case "helpscout": return [("Authorization", "Bearer \(try helpscoutToken(w[0], w[1]))")]
    case "bearer": return [("Authorization", "Bearer \(w[0])")]
    case "basic": return [("Authorization", "Basic " + Data("\(w[0]):\(w[1])".utf8).base64EncodedString())]
    default:
        if art.hasPrefix("header:") { return [(String(art.dropFirst(7)), w[0])] }
        if art.hasPrefix("query:") { return [] } // Schlüssel geht als URL-Parameter, siehe queryMitSchluessel
        throw ProxyFehler.anmeldung(art)
    }
}

/// Entfernt die Werte aus der Antwort, falls ein Dienst sie zurückspiegelt.
func scrub(_ d: Data, _ werte: [String]) -> Data {
    var aus = d
    let ersatz = Data("<Passwortmanager>".utf8)
    for w in werte where w.utf8.count >= 6 {
        let muster = Data(w.utf8)
        while let r = aus.range(of: muster) { aus.replaceSubrange(r, with: ersatz) }
    }
    return aus
}

struct Antwort {
    var status: Int
    var kopf: [(String, String)]
    var body: Data
}

func json(_ status: Int, _ obj: [String: Any]) -> Antwort {
    let body = (try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes])) ?? Data()
    return Antwort(status: status, kopf: [("Content-Type", "application/json; charset=utf-8")], body: body)
}

func anfrage(methode: String, ziel: String, kopf: [(String, String)], body: Data,
             peerPort: Int, eigenerPort: Int) -> Antwort {
    func h(_ n: String) -> String? { kopf.first { $0.0.lowercased() == n }?.1 }
    // Nur lokale Skripte: Browser-Anfragen (Origin) und fremde Host-Header abweisen.
    let host = (h("host") ?? "").split(separator: ":").first.map(String.init) ?? ""
    if h("origin") != nil || h("sec-fetch-mode") != nil || !["127.0.0.1", "localhost"].contains(host) {
        return json(403, ["fehler": "nur lokale Skripte"])
    }
    // Ein Fragment (#) kommt in echten Anfragen nicht vor. Es würde den Pfad für Proxy und Dienst verschieden lesbar machen.
    if ziel.contains("#") { return json(400, ["fehler": "ungültige Adresse (#)"]) }
    let k: Konfig
    do { k = try Konfig.laden() } catch { return json(503, ["fehler": "Config fehlt, ungültig oder nicht root-geschützt: \(CONFIG_PFAD)"]) }

    let pfadUndQuery = ziel.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
    let pfad = String(pfadUndQuery[0]).drop { $0 == "/" }
    let query = pfadUndQuery.count > 1 ? String(pfadUndQuery[1]) : ""
    let teile = pfad.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
    let name = teile.first.map(String.init) ?? ""
    let rest = teile.count > 1 ? String(teile[1]) : ""
    if name != "_status" && k.dienste[name] == nil {
        return json(404, ["fehler": "unbekannter Dienst: \(name)", "dienste": k.dienste.keys.sorted()])
    }

    let pid = tp_peer_pid(Int32(peerPort), Int32(eigenerPort), getpid())
    guard pid > 0, let app = anwendungFinden(pid) else {
        log("\(methode) \(name) -> 403 (Anwendung nicht erkennbar, Port \(peerPort))")
        return json(403, ["fehler": "Anwendung nicht erkennbar"])
    }
    if NOTFALL.aktiv {
        log("[\(app.name)] \(methode) \(name)/\(rest.prefix(80)) -> 403 (Notfall-Sperre)")
        return json(403, ["fehler": "Notfall-Sperre aktiv. Im Menü von Token-Proxy aufheben."])
    }
    // Regeln zuerst: Was verboten ist, löst weder Touch ID noch einen Zugriff auf den Passwortmanager aus.
    if name != "_status", let d = k.dienste[name] {
        var verbot: String?
        if case .verboten(let grund) = regelPruefen(d.regeln, anwendung: app.name, methode: methode, pfad: rest) { verbot = grund }
        if verbot == nil, d.regeln.aktiv {
            // Zweite Prüfung auf dem Pfad, der wirklich gesendet wird. Wo Proxy und URL-Bau den Pfad verschieden lesen, gewinnt die Sperre.
            guard let u = URL(string: "\(d.basis)/\(rest)") else { return json(400, ["fehler": "ungültiger Pfad"]) }
            let basisPfad = URL(string: d.basis)?.path ?? ""
            var gebaut = u.path
            if !basisPfad.isEmpty, gebaut.hasPrefix(basisPfad) { gebaut = String(gebaut.dropFirst(basisPfad.count)) }
            if case .verboten(let grund) = regelPruefen(d.regeln, anwendung: app.name, methode: methode, pfad: gebaut) { verbot = "\(grund) (nach URL-Aufbau)" }
        }
        if let grund = verbot {
            log("[\(app.name)] \(methode) \(name)/\(rest.prefix(80)) -> 403 (Regel: \(grund))")
            HINWEISE.senden("Regel hat blockiert", "\(app.name): \(methode) \(name)", schluessel: "regel:\(app.schluessel):\(name):\(grund)", pause: 60)
            return json(403, ["fehler": "Regel: \(grund)"])
        }
    }
    switch FREIGABEN.pruefen(app, dienst: name, k) {
    case .ok: break
    case .abgelehnt:
        return json(403, ["fehler": "Touch ID abgelehnt: \(app.name)"])
    case .gesperrt:
        return json(403, ["fehler": "\(app.name) gesperrt nach Ablehnung, \(Int(SPERRE_SEKUNDEN)) s warten"])
    }
    if NOTFALL.aktiv { return json(403, ["fehler": "Notfall-Sperre aktiv. Im Menü von Token-Proxy aufheben."]) }
    let anzahl = ZAEHLER.zaehlen(app.schluessel)
    if k.warnungAktiv, anzahl > k.warnungAnfragen, ZAEHLER.darfWarnen(app.schluessel) {
        log("[\(app.name)] Warnung: \(anzahl) Anfragen in 60 s")
        HINWEISE.senden("Viele Anfragen", "\(app.name): \(anzahl) Anfragen in 60 s", schluessel: "rate:\(app.schluessel)", pause: 300)
    }
    if name == "_status" { return json(200, ["dienste": k.dienste.keys.sorted(), "anwendung": app.name, "version": VERSION_INSTALLIERT, "update": UPDATE.neueVersion ?? ""]) }

    let dienst = k.dienste[name]!
    let google = dienst.art == "google-oauth"
    // Art helpscout: Skripte holen sich erst selbst ein Token. Platzhalter zurückgeben, der Proxy setzt das echte ein.
    if dienst.art == "helpscout" && rest.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == "v2/oauth2/token" {
        return json(200, ["access_token": "token-proxy", "token_type": "bearer", "expires_in": 7200])
    }
    var werte: [String] = []
    var auth: [(String, String)] = []
    do {
        if google {
            try anbieterPruefen(dienst.schluessel, k)
            let t = try TOKENSPEICHER.holen(name) ?? googleTokenErneuern(name, dienst, k)
            auth = [("Authorization", "Bearer \(t)")]
        } else {
            werte = try werteHolen(dienst.schluessel, k)
            auth = try anmeldung(dienst.art, werte)
        }
    } catch ProxyFehler.refreshUngueltig {
        return json(503, ["fehler": "\(name): Refresh-Token ungültig oder widerrufen. Neu anmelden, Token in Bitwarden ersetzen."])
    } catch ProxyFehler.deaktiviert(let grund) {
        log("\(name): \(grund)")
        return json(503, ["fehler": grund])
    } catch ProxyFehler.nichtEingerichtet(let fehlt) {
        return json(503, ["fehler": "\(name) nicht eingerichtet, Verweis fehlt in \(CONFIG_PFAD): \(fehlt)"])
    } catch ProxyFehler.freigabeFehlt(let grund) {
        log("\(name): Passwortmanager nicht verfügbar (\(grund))")
        HINWEISE.senden("Passwortmanager nicht verfügbar", "\(app.name): \(name)", schluessel: "pm", pause: 60)
        return json(503, ["fehler": "Passwortmanager nicht verfügbar: Bitwarden gesperrt oder 1Password-Freigabe fehlt"])
    } catch {
        log("\(name) Anmeldung fehlgeschlagen: \(error)")
        return json(502, ["fehler": "Anmeldung bei \(name) fehlgeschlagen"])
    }

    var queryEnde = query
    if dienst.art.hasPrefix("query:"), let wert = werte.first {
        // Art "query:<name>": Schlüssel als URL-Parameter (z. B. Bing Webmaster: apikey). Parameter des Aufrufers gleichen Namens entfallen.
        let pname = String(dienst.art.dropFirst(6))
        var erlaubt = CharacterSet.urlQueryAllowed
        erlaubt.remove(charactersIn: "&=+#")
        let uebrige = query.split(separator: "&").filter { !$0.lowercased().hasPrefix(pname.lowercased() + "=") }.map(String.init)
        queryEnde = (uebrige + ["\(pname)=\(wert.addingPercentEncoding(withAllowedCharacters: erlaubt) ?? "")"]).joined(separator: "&")
    }
    guard let url = URL(string: "\(dienst.basis)/\(rest)" + (queryEnde.isEmpty ? "" : "?\(queryEnde)")) else {
        return json(400, ["fehler": "ungültiger Pfad"])
    }
    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 120)
    req.httpMethod = methode
    // Bei aktiven Regeln fallen alle Header weg, die eine Methode überschreiben könnten (auch mit Unterstrich statt Bindestrich).
    func methodenHeader(_ n: String) -> Bool {
        let l = n.lowercased().replacingOccurrences(of: "_", with: "-")
        return METHODEN_OVERRIDE.contains(l) || l.contains("method")
    }
    for (kk, v) in kopf where !STRIP_REQ.contains(kk.lowercased()) && !(dienst.regeln.aktiv && methodenHeader(kk)) {
        req.addValue(v, forHTTPHeaderField: kk)
    }
    for (kk, v) in auth { req.setValue(v, forHTTPHeaderField: kk) }
    if !body.isEmpty { req.httpBody = body }
    func geheimliste() -> [String] {
        werte + auth.map { $0.1 } + auth.compactMap { $0.1.split(separator: " ", maxSplits: 1).last.map(String.init) }
    }
    do {
        var (status, rkopf, rbody) = try http(req)
        if google && status == 401 {
            // Access-Token abgelaufen: erneuern, genau einmal wiederholen.
            TOKENSPEICHER.setzen(name, nil)
            let t = try googleTokenErneuern(name, dienst, k)
            auth = [("Authorization", "Bearer \(t)")]
            req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
            (status, rkopf, rbody) = try http(req)
        }
        let geheim = geheimliste()
        werte = []
        auth = []
        log("[\(app.name)] \(methode) \(name)/\(rest.prefix(80)) -> \(status)")
        let gefiltert = rkopf.filter { !STRIP_RESP.contains($0.0.lowercased()) }
        return Antwort(status: status, kopf: gefiltert, body: scrub(rbody, geheim))
    } catch ProxyFehler.deaktiviert(let grund) {
        log("\(name): \(grund)")
        return json(503, ["fehler": grund])
    } catch ProxyFehler.refreshUngueltig {
        return json(503, ["fehler": "\(name): Refresh-Token ungültig oder widerrufen. Neu anmelden, Token in Bitwarden ersetzen."])
    } catch ProxyFehler.freigabeFehlt(let grund) {
        log("\(name): Passwortmanager nicht verfügbar (\(grund))")
        HINWEISE.senden("Passwortmanager nicht verfügbar", "\(app.name): \(name)", schluessel: "pm", pause: 60)
        return json(503, ["fehler": "Passwortmanager nicht verfügbar: Bitwarden gesperrt oder 1Password-Freigabe fehlt"])
    } catch {
        log("[\(app.name)] \(methode) \(name)/\(rest.prefix(80)) -> Fehler \((error as NSError).code)")
        return json(502, ["fehler": "\(name) nicht erreichbar: \((error as NSError).localizedDescription)"])
    }
}

// MARK: - HTTP-Server

let GRUND: [Int: String] = [200: "OK", 201: "Created", 204: "No Content", 207: "Multi-Status", 301: "Moved Permanently",
                            302: "Found", 304: "Not Modified", 400: "Bad Request", 401: "Unauthorized",
                            403: "Forbidden", 404: "Not Found", 409: "Conflict", 422: "Unprocessable Entity",
                            429: "Too Many Requests", 500: "Internal Server Error", 502: "Bad Gateway",
                            503: "Service Unavailable"]

final class Verbindung {
    let fd: Int32
    let peerPort: Int
    let eigenerPort: Int
    var puffer = Data()

    init(fd: Int32, peerPort: Int, eigenerPort: Int) {
        self.fd = fd
        self.peerPort = peerPort
        self.eigenerPort = eigenerPort
    }

    private func lesen() -> Data? {
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = read(fd, &buf, buf.count)
        return n > 0 ? Data(buf[0..<n]) : nil
    }

    private func bis(_ trenner: String, max: Int) -> Data? {
        let t = Data(trenner.utf8)
        while puffer.range(of: t) == nil {
            if puffer.count > max { return nil }
            guard let d = lesen() else { return nil }
            puffer.append(d)
        }
        let r = puffer.range(of: t)!
        let teil = Data(puffer[puffer.startIndex..<r.lowerBound])
        puffer = Data(puffer[r.upperBound...])
        return teil
    }

    private func genau(_ n: Int) -> Data? {
        while puffer.count < n {
            guard let d = lesen() else { return nil }
            puffer.append(d)
        }
        let teil = Data(puffer.prefix(n))
        puffer = Data(puffer.dropFirst(n))
        return teil
    }

    private func chunked() -> Data? {
        var body = Data()
        while true {
            guard let z = bis("\r\n", max: 1024) else { return nil }
            let groesse = String(decoding: z, as: UTF8.self).split(separator: ";").first ?? ""
            guard let n = Int(groesse.trimmingCharacters(in: .whitespaces), radix: 16) else { return nil }
            if n == 0 {
                while let t = bis("\r\n", max: 8192), !t.isEmpty {}
                return body
            }
            guard let d = genau(n) else { return nil }
            body.append(d)
            _ = bis("\r\n", max: 16)
        }
    }

    private func schreiben(_ d: Data) {
        d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            var off = 0
            while off < d.count {
                let n = write(fd, p.baseAddress! + off, d.count - off)
                if n <= 0 { break }
                off += n
            }
        }
    }

    func bearbeiten() {
        defer { close(fd) }
        var an: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &an, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 60, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        guard let kopfDaten = bis("\r\n\r\n", max: 65536) else { return }
        var zeilen = String(decoding: kopfDaten, as: UTF8.self).components(separatedBy: "\r\n")
        let start = zeilen.removeFirst().split(separator: " ")
        var kopf: [(String, String)] = []
        for z in zeilen {
            guard let i = z.firstIndex(of: ":") else { continue }
            kopf.append((String(z[..<i]).trimmingCharacters(in: .whitespaces),
                         String(z[z.index(after: i)...]).trimmingCharacters(in: .whitespaces)))
        }
        guard start.count >= 2 else { return antworten(json(400, ["fehler": "ungültige Anfrage"]), "GET") }
        let methode = String(start[0]), ziel = String(start[1])
        func h(_ n: String) -> String? { kopf.first { $0.0.lowercased() == n }?.1 }

        if h("expect")?.lowercased() == "100-continue" { schreiben(Data("HTTP/1.1 100 Continue\r\n\r\n".utf8)) }
        var body = Data()
        if h("transfer-encoding")?.lowercased().contains("chunked") == true {
            guard let b = chunked() else { return }
            body = b
        } else if let l = Int(h("content-length") ?? ""), l > 0 {
            guard let b = genau(l) else { return }
            body = b
        }
        let a = anfrage(methode: methode, ziel: ziel, kopf: kopf, body: body, peerPort: peerPort, eigenerPort: eigenerPort)
        antworten(a, methode)
    }

    private func antworten(_ a: Antwort, _ methode: String) {
        var s = "HTTP/1.1 \(a.status) \(GRUND[a.status] ?? "Status")\r\n"
        for (k, v) in a.kopf {
            let wert = v.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            s += "\(k): \(wert)\r\n"
        }
        s += "Content-Length: \(a.body.count)\r\nConnection: close\r\n\r\n"
        var d = Data(s.utf8)
        if methode != "HEAD" { d.append(a.body) }
        schreiben(d)
    }
}

final class Server {
    let fd: Int32
    let port: Int

    init(port: Int) throws {
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s >= 0 else { throw POSIXError(.EIO) }
        var an: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &an, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr(HOST)
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard r == 0, listen(s, 128) == 0 else {
            let e = errno
            close(s)
            throw POSIXError(POSIXErrorCode(rawValue: e) ?? .EADDRINUSE)
        }
        fd = s
        self.port = port
    }

    func laufen() {
        let fd = self.fd, port = self.port
        let t = Thread {
            while true {
                var addr = sockaddr_in()
                var len = socklen_t(MemoryLayout<sockaddr_in>.size)
                let c = withUnsafeMutablePointer(to: &addr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(fd, $0, &len) }
                }
                if c < 0 {
                    if errno != EINTR { usleep(100_000) }
                    continue
                }
                let peer = Int(UInt16(bigEndian: addr.sin_port))
                let arbeiter = Thread { Verbindung(fd: c, peerPort: peer, eigenerPort: port).bearbeiten() }
                arbeiter.stackSize = 1 << 20
                arbeiter.start()
            }
        }
        t.start()
    }
}

// MARK: - Icon: P und X, leicht überlappend

func glyphPfad(_ zeichen: String, _ font: CTFont) -> CGPath {
    var chars = Array(zeichen.utf16)
    var glyphs = [CGGlyph](repeating: 0, count: chars.count)
    CTFontGetGlyphsForCharacters(font, &chars, &glyphs, chars.count)
    return CTFontCreatePathForGlyph(font, glyphs[0], nil) ?? CGMutablePath()
}

/// Zeichnet P und X ineinander. `luecke` nil = Kontur um das X ausstanzen (Template), sonst in dieser Farbe.
func pxZeichnen(_ ctx: CGContext, _ rect: CGRect, p farbeP: CGColor, x farbeX: CGColor, luecke: CGColor?, verlaufX: [CGColor]? = nil, glanz: CGColor? = nil) {
    let groesse = rect.height / 0.72
    let font = NSFont.systemFont(ofSize: groesse, weight: .heavy) as CTFont
    let p = glyphPfad("P", font), x = glyphPfad("X", font)
    let bp = p.boundingBoxOfPath, bx = x.boundingBoxOfPath
    let ueberlappung = bx.width * 0.32
    let breite = bp.width + bx.width - ueberlappung
    let hoehe = max(bp.height, bx.height)
    let ox = rect.midX - breite / 2, oy = rect.midY - hoehe / 2
    var tp = CGAffineTransform(translationX: ox - bp.minX, y: oy - bp.minY)
    var tx = CGAffineTransform(translationX: ox + bp.width - ueberlappung - bx.minX, y: oy - bx.minY)
    let pp = p.copy(using: &tp)!, xp = x.copy(using: &tx)!

    ctx.saveGState()
    ctx.addPath(pp)
    ctx.setFillColor(farbeP)
    ctx.fillPath()
    ctx.addPath(xp)
    ctx.setLineWidth(groesse * 0.10)
    ctx.setLineJoin(.round)
    if let l = luecke { ctx.setStrokeColor(l) } else { ctx.setBlendMode(.clear) }
    ctx.strokePath()
    ctx.setBlendMode(.normal)
    if let g = glanz { ctx.setShadow(offset: .zero, blur: groesse * 0.07, color: g) }
    ctx.addPath(xp)
    if let farben = verlaufX, let verlauf = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: farben as CFArray, locations: nil) {
        ctx.saveGState()
        ctx.clip()
        let b = xp.boundingBoxOfPath
        ctx.drawLinearGradient(verlauf, start: CGPoint(x: b.minX, y: b.maxY), end: CGPoint(x: b.maxX, y: b.minY), options: [])
        ctx.restoreGState()
    } else {
        ctx.setFillColor(farbeX)
        ctx.fillPath()
    }
    ctx.restoreGState()
}

func menueIcon() -> NSImage {
    let bild = NSImage(size: NSSize(width: 24, height: 18), flipped: false) { r in
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        let schwarz = NSColor.black.cgColor
        pxZeichnen(ctx, r.insetBy(dx: 1, dy: 3), p: schwarz, x: schwarz, luecke: nil)
        return true
    }
    bild.isTemplate = true
    return bild
}

func iconsetSchreiben(_ ordner: String) {
    try? FileManager.default.createDirectory(atPath: ordner, withIntermediateDirectories: true)
    let groessen = [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                    ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)]
    // Dunkles Indigo mit Cyan und Violett wie die Oberfläche (quelle/design.swift)
    let grundOben = CGColor(srgbRed: 0x17 / 255, green: 0x24 / 255, blue: 0x58 / 255, alpha: 1)
    let grundUnten = CGColor(srgbRed: 0x08 / 255, green: 0x0D / 255, blue: 0x22 / 255, alpha: 1)
    let weiss = CGColor(srgbRed: 0xE8 / 255, green: 0xEE / 255, blue: 0xFB / 255, alpha: 1)
    let cyan = CGColor(srgbRed: 0x5E / 255, green: 0xE0 / 255, blue: 0xFF / 255, alpha: 1)
    let violett = CGColor(srgbRed: 0x8B / 255, green: 0x6C / 255, blue: 0xFF / 255, alpha: 1)
    for (name, px) in groessen {
        let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let s = CGFloat(px)
        let flaeche = CGRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
        let kachel = CGPath(roundedRect: flaeche, cornerWidth: s * 0.18, cornerHeight: s * 0.18, transform: nil)
        ctx.saveGState()
        ctx.addPath(kachel)
        ctx.clip()
        if let v = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [grundOben, grundUnten] as CFArray, locations: nil) {
            ctx.drawLinearGradient(v, start: CGPoint(x: flaeche.midX, y: flaeche.maxY), end: CGPoint(x: flaeche.midX, y: flaeche.minY), options: [])
        }
        // Raster wie im Fenster
        ctx.setStrokeColor(CGColor(srgbRed: 0.37, green: 0.88, blue: 1, alpha: 0.06))
        ctx.setLineWidth(max(1, s * 0.004))
        let schritt = flaeche.width / 8
        for i in 1..<8 {
            ctx.move(to: CGPoint(x: flaeche.minX + schritt * CGFloat(i), y: flaeche.minY))
            ctx.addLine(to: CGPoint(x: flaeche.minX + schritt * CGFloat(i), y: flaeche.maxY))
            ctx.move(to: CGPoint(x: flaeche.minX, y: flaeche.minY + schritt * CGFloat(i)))
            ctx.addLine(to: CGPoint(x: flaeche.maxX, y: flaeche.minY + schritt * CGFloat(i)))
        }
        ctx.strokePath()
        // Violetter Schein oben rechts
        if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                              colors: [CGColor(srgbRed: 0.55, green: 0.42, blue: 1, alpha: 0.38), CGColor(srgbRed: 0.55, green: 0.42, blue: 1, alpha: 0)] as CFArray, locations: nil) {
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: flaeche.maxX, y: flaeche.maxY), startRadius: 0,
                                   endCenter: CGPoint(x: flaeche.maxX, y: flaeche.maxY), endRadius: flaeche.width * 0.8, options: [])
        }
        ctx.restoreGState()
        // Cyan-Rahmen und Eckmarke oben links
        ctx.addPath(kachel)
        ctx.setStrokeColor(CGColor(srgbRed: 0.37, green: 0.88, blue: 1, alpha: 0.55))
        ctx.setLineWidth(max(1, s * 0.012))
        ctx.strokePath()
        ctx.setStrokeColor(cyan)
        ctx.setLineWidth(max(1.5, s * 0.022))
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: flaeche.minX + s * 0.17, y: flaeche.maxY - s * 0.045))
        ctx.addLine(to: CGPoint(x: flaeche.minX + s * 0.045, y: flaeche.maxY - s * 0.17))
        ctx.strokePath()
        pxZeichnen(ctx, flaeche.insetBy(dx: s * 0.12, dy: s * 0.22), p: weiss, x: cyan, luecke: grundUnten,
                   verlaufX: [cyan, violett], glanz: CGColor(srgbRed: 0.37, green: 0.88, blue: 1, alpha: 0.7))
        let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
        try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: "\(ordner)/icon_\(name).png"))
    }
}

// MARK: - Update-Prüfung

/// Liest die Datei VERSION im öffentlichen GitHub-Repo und vergleicht sie mit der eigenen Version.
/// Sendet nichts außer der Anfrage selbst (IP-Adresse, User-Agent "Token-Proxy/<Version>").
/// Installiert nur nach Dialog "Ja" und macOS-Passwortdialog (siehe SelbstUpdate).
/// Abschalten: "update_pruefung": false in der Config.
let VERSION_URL = "https://raw.githubusercontent.com/xmarzl/tool-token-proxy/main/VERSION"
let PROJEKT_URL = "https://github.com/xmarzl/tool-token-proxy"
let DIST_URL = "https://raw.githubusercontent.com/xmarzl/tool-token-proxy/main/dist"
let VERSION_INSTALLIERT = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"

func versionTeile(_ s: String) -> [Int]? {
    let t = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
    guard !t.isEmpty, t.count <= 4, !t.contains(where: { $0 == nil }) else { return nil }
    return t.map { $0! }
}

func versionNeuer(_ neu: String, als alt: String) -> Bool {
    guard var a = versionTeile(neu), var b = versionTeile(alt) else { return false }
    while a.count < b.count { a.append(0) }
    while b.count < a.count { b.append(0) }
    return a != b && !a.lexicographicallyPrecedes(b)
}

final class UpdatePruefung {
    private let sperre = NSLock()
    private var neu: String?
    private(set) var zuletzt: Date?

    var neueVersion: String? { sperre.lock(); defer { sperre.unlock() }; return neu }

    /// `meldung` kommt auf dem Hauptthread und sagt dem Menü, was gefunden wurde.
    func pruefen(meldung: ((String) -> Void)? = nil) {
        func melden(_ t: String) { if let m = meldung { DispatchQueue.main.async { m(t) } } }
        guard (try? Konfig.laden().updatePruefung) ?? true else { melden("Die Update-Prüfung ist abgeschaltet."); return }
        DispatchQueue.global().async {
            guard let s = UpdatePruefung.onlineVersion() else {
                log("Update-Prüfung: keine gültige Antwort")
                melden("Keine Antwort von GitHub.")
                return
            }
            let neuer = versionNeuer(s, als: VERSION_INSTALLIERT)
            self.sperre.lock()
            self.neu = neuer ? s : nil
            self.zuletzt = Date()
            self.sperre.unlock()
            log("Update-Prüfung: online \(s), installiert \(VERSION_INSTALLIERT)\(neuer ? " -> Update verfügbar" : "")")
            melden(neuer ? "Version \(s) ist verfügbar." : "Version \(VERSION_INSTALLIERT) ist aktuell.\nIm Netz steht \(s).")
        }
    }

    /// Blockierend. Liest VERSION aus dem Repo. nil bei Fehler.
    static func onlineVersion() -> String? {
        var req = URLRequest(url: URL(string: VERSION_URL)!, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        req.setValue("Token-Proxy/\(VERSION_INSTALLIERT)", forHTTPHeaderField: "User-Agent")
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        let sem = DispatchSemaphore(value: 0)
        var ergebnis: String?
        URLSession(configuration: cfg).dataTask(with: req) { data, antwort, fehler in
            if fehler == nil, (antwort as? HTTPURLResponse)?.statusCode == 200, let d = data, d.count <= 32,
               let s = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               versionTeile(s) != nil { ergebnis = s }
            sem.signal()
        }.resume()
        sem.wait()
        return ergebnis
    }
}

let UPDATE = UpdatePruefung()

// MARK: - Selbst-Update

/// Lädt nach "Ja" die fertige App aus dem Repo (dist/<Version>/), prüft die SHA-256-Summe und lässt den
/// root-eigenen Helfer (Contents/Resources/update-helfer.sh) per macOS-Passwortdialog austauschen.
/// Nur aus dem geschützten Installationsordner. Sonst bleibt es beim Öffnen der Projektseite.
let INSTALL_APP = "/Library/Application Support/token-proxy/Token-Proxy.app"
let LAUNCHD_ID = "com.breathworkspace.token-proxy"
let ZIP_MAX = 30 * 1024 * 1024

final class SelbstUpdate {
    private let sperre = NSLock()
    private var laeuft = false

    var istLaufend: Bool { sperre.lock(); defer { sperre.unlock() }; return laeuft }

    static var helferPfad: String { Bundle.main.bundlePath + "/Contents/Resources/update-helfer.sh" }

    /// Nur wenn die App root-geschützt am Installationsort liegt und der Helfer dabei ist.
    static var moeglich: Bool {
        Bundle.main.bundlePath == INSTALL_APP && FileManager.default.isExecutableFile(atPath: helferPfad)
    }

    private func laden(_ pfad: String, max: Int) -> Data? {
        guard let url = URL(string: pfad) else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 60)
        req.setValue("Token-Proxy/\(VERSION_INSTALLIERT)", forHTTPHeaderField: "User-Agent")
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.urlCredentialStorage = nil
        let sem = DispatchSemaphore(value: 0)
        var ergebnis: Data?
        URLSession(configuration: cfg).dataTask(with: req) { data, antwort, fehler in
            if fehler == nil, (antwort as? HTTPURLResponse)?.statusCode == 200, let d = data, d.count <= max { ergebnis = d }
            sem.signal()
        }.resume()
        sem.wait()
        return ergebnis
    }

    /// Läuft im Hintergrund. `fertig` kommt auf dem Hauptthread: nil = Erfolg, sonst Fehlertext.
    func installieren(_ version: String, fertig: @escaping (String?) -> Void) {
        sperre.lock()
        if laeuft { sperre.unlock(); return }
        laeuft = true
        sperre.unlock()
        DispatchQueue.global().async {
            let fehler = self.ablauf(version)
            self.sperre.lock(); self.laeuft = false; self.sperre.unlock()
            DispatchQueue.main.async { fertig(fehler) }
        }
    }

    struct Paket { let zip: String; let soll: String }

    /// Lädt, prüft die Summe, legt die ZIP in einen privaten Ordner. Rückgabe: Paket oder Fehlertext.
    private func vorbereiten(_ version: String, ordner: URL) -> (Paket?, String?) {
        guard versionTeile(version) != nil else { return (nil, "Version ungültig") }
        let basis = "\(DIST_URL)/\(version)"
        log("Selbst-Update \(version): Download")
        guard let zip = laden("\(basis)/Token-Proxy.zip", max: ZIP_MAX) else { return (nil, "Download fehlgeschlagen") }
        guard let sumDaten = laden("\(basis)/Token-Proxy.zip.sha256", max: 512),
              let sumText = String(data: sumDaten, encoding: .utf8),
              let soll = sumText.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }).first.map({ String($0).lowercased() }),
              soll.count == 64, soll.allSatisfy({ $0.isHexDigit }) else { return (nil, "Prüfsumme fehlt") }
        let ist = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined()
        guard ist == soll else { return (nil, "Prüfsumme stimmt nicht") }
        do {
            try FileManager.default.createDirectory(at: ordner, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let ziel = ordner.appendingPathComponent("Token-Proxy.zip")
            try zip.write(to: ziel)
            return (Paket(zip: ziel.path, soll: soll), nil)
        } catch { return (nil, "Zwischenspeichern fehlgeschlagen") }
    }

    private func neuerOrdner() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("token-proxy-update-\(UUID().uuidString)")
    }

    /// Terminal-Weg ohne Oberfläche: `Token-Proxy --update`. Rückgabe = Exit-Code.
    func terminalUpdate() -> Int32 {
        print("Token-Proxy \(VERSION_INSTALLIERT)")
        guard SelbstUpdate.moeglich else {
            print("Nicht möglich: Die App liegt nicht in \(INSTALL_APP) oder der Helfer fehlt.")
            return 1
        }
        guard let online = UpdatePruefung.onlineVersion() else { print("Keine Antwort von GitHub."); return 1 }
        guard versionNeuer(online, als: VERSION_INSTALLIERT) else { print("Aktuell. Im Netz steht \(online)."); return 0 }
        print("Version \(online) ist verfügbar. Installieren? [j/N] ", terminator: "")
        fflush(stdout)
        guard let antwort = readLine()?.lowercased(), antwort == "j" || antwort == "ja" else { print("Abgebrochen."); return 0 }
        let ordner = neuerOrdner()
        defer { try? FileManager.default.removeItem(at: ordner) }
        let (paket, fehler) = vorbereiten(online, ordner: ordner)
        guard let pk = paket else { print(fehler ?? "Fehler"); return 1 }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = [SelbstUpdate.helferPfad, pk.zip, pk.soll, INSTALL_APP, online]
        do { try p.run() } catch { print("sudo nicht startbar."); return 1 }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { print("Installation fehlgeschlagen."); return 1 }
        print("Version \(online) installiert. Neustart …")
        let k = Process()
        k.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        k.arguments = ["kickstart", "-k", "gui/\(getuid())/\(LAUNCHD_ID)"]
        var neuGestartet = false
        if (try? k.run()) != nil { k.waitUntilExit(); neuGestartet = k.terminationStatus == 0 }
        if !neuGestartet { print("Neustart nicht möglich. Bitte den Proxy selbst starten.") }
        return 0
    }

    private func ablauf(_ version: String) -> String? {
        let ordner = neuerOrdner()
        defer { try? FileManager.default.removeItem(at: ordner) }
        let (paket, fehler) = vorbereiten(version, ordner: ordner)
        guard let pk = paket else { return fehler }

        // Argumente einzeln quoten (quoted form), nie in den Skript-Text einbauen.
        let appleScript = [
            "on run argv",
            "set cmd to \"\"",
            "repeat with a in argv",
            "set cmd to cmd & quoted form of (a as text) & \" \"",
            "end repeat",
            "do shell script cmd with administrator privileges",
            "end run",
        ]
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = appleScript.flatMap { ["-e", $0] } + [
            SelbstUpdate.helferPfad, pk.zip, pk.soll, INSTALL_APP, version,
        ]
        let aus = Pipe()
        p.standardOutput = aus
        p.standardError = aus
        do { try p.run() } catch { return "Installer nicht startbar" }
        p.waitUntilExit()
        let text = String(data: aus.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        log("Selbst-Update \(version): Helfer Status \(p.terminationStatus)\n\(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        if p.terminationStatus == 0 { return nil }
        if text.contains("-128") { return "abgebrochen" }
        return "Installation fehlgeschlagen (Log)"
    }
}

let SELBSTUPDATE = SelbstUpdate()

// MARK: - Menüleiste

let EINSTELLUNGEN_OEFFNEN = Notification.Name("com.breathworkspace.token-proxy.einstellungen")

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var statusItem: NSStatusItem!
    var server: Server?
    var portFehler: String?
    var nativesMenu: NSMenu?              // Rückfall: Rechtsklick oder Optionstaste auf das Symbol
    var menuPanel: MenuPanelSteuerung?    // Linksklick: Panel im Proxy-Design

    func applicationDidFinishLaunching(_ notification: Notification) {
        if ProcessInfo.processInfo.environment["TOKEN_PROXY_PORT"] == nil, let id = Bundle.main.bundleIdentifier {
            let andere = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .filter { $0.processIdentifier != getpid() }
            if let a = andere.first {
                // Zweiter Start (Finder, gibby, Spotlight): laufende Instanz öffnet die Einstellungen.
                DistributedNotificationCenter.default().postNotificationName(
                    EINSTELLUNGEN_OEFFNEN, object: nil, userInfo: nil, deliverImmediately: true)
                log("läuft schon (PID \(a.processIdentifier)), zweite Instanz beendet")
                exit(0)
            }
            DistributedNotificationCenter.default().addObserver(
                forName: EINSTELLUNGEN_OEFFNEN, object: nil, queue: .main) { _ in EINSTELLUNGEN.zeigen() }
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = menueIcon()
        statusItem.button?.toolTip = "Token-Proxy"
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        nativesMenu = menu
        HINWEISE.bereit()
        notfallTasteRegistrieren()
        menuPanel = MenuPanelSteuerung(app: self)
        starten()
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { UPDATE.pruefen() }
        Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { _ in UPDATE.pruefen() }
    }

    /// Öffnen der App über Finder, gibby oder Spotlight zeigt die Einstellungen.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        EINSTELLUNGEN.zeigen()
        return false
    }

    func starten() {
        let port = (try? Konfig.laden().port) ?? 8700
        do {
            let s = try Server(port: port)
            s.laufen()
            server = s
            portFehler = nil
            log("läuft auf http://\(HOST):\(port) (\(Bundle.main.bundlePath), PID \(getpid()))")
        } catch {
            if portFehler == nil { log("Port \(port) belegt, neuer Versuch alle 5 s") }
            portFehler = "Port \(port) belegt"
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.starten() }
        }
        statusItem.button?.appearsDisabled = server == nil
    }

    private func zeile(_ titel: String) -> NSMenuItem {
        let item = NSMenuItem(title: titel, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func knopf(_ titel: String, _ aktion: Selector, _ taste: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: titel, action: aktion, keyEquivalent: taste)
        item.target = self
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(zeile(portFehler ?? "Token-Proxy · \(HOST):\(server?.port ?? 0)"))
        menu.addItem(.separator())
        let liste = FREIGABEN.liste()
        if liste.isEmpty { menu.addItem(zeile("Keine Freigaben")) }
        for e in liste {
            let rest = max(1, Int((e.bis.timeIntervalSinceNow / 60).rounded(.up)))
            let item = NSMenuItem(title: "\(e.app.name) · noch \(rest) min", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.autoenablesItems = false
            sub.addItem(zeile("PID \(e.app.pid) · \(e.dienste.sorted().joined(separator: ", "))"))
            let w = knopf("Widerrufen", #selector(widerrufen(_:)))
            w.representedObject = e.app.schluessel
            sub.addItem(w)
            item.submenu = sub
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let alle = knopf("Alle Freigaben widerrufen", #selector(alleWiderrufen))
        alle.isEnabled = !liste.isEmpty
        menu.addItem(alle)
        if bitwardenSichtbar() { menu.addItem(knopf("Bitwarden sperren", #selector(tresorSperren))) }
        menu.addItem(NOTFALL.aktiv ? knopf("Notfall-Sperre aufheben", #selector(notfallAufheben)) : knopf("Notfall: alles sperren", #selector(notfall)))
        menu.addItem(knopf("Einstellungen …", #selector(einstellungenOeffnen), ","))
        menu.addItem(knopf("Log öffnen", #selector(logOeffnen)))
        menu.addItem(.separator())
        if SELBSTUPDATE.istLaufend {
            menu.addItem(zeile("Update läuft …"))
        } else if let neu = UPDATE.neueVersion {
            let titel = SelbstUpdate.moeglich ? "Update \(neu) installieren …" : "Update \(neu) verfügbar (installiert \(VERSION_INSTALLIERT)) …"
            menu.addItem(knopf(titel, #selector(updateSeite)))
        } else {
            menu.addItem(zeile("Version \(VERSION_INSTALLIERT)" + (UPDATE.zuletzt != nil ? " · aktuell" : "")))
        }
        menu.addItem(knopf("Nach Updates suchen …", #selector(updateSuchen)))
        menu.addItem(.separator())
        menu.addItem(knopf("Token-Proxy beenden", #selector(beenden), "q"))
    }

    @objc func widerrufen(_ sender: NSMenuItem) {
        if let s = sender.representedObject as? String { FREIGABEN.widerrufen(s) }
    }

    @objc func alleWiderrufen() { FREIGABEN.alleWiderrufen() }

    @objc func notfallAufheben() { NOTFALL.aufheben() }

    @objc func notfall() {
        DispatchQueue.global().async { notfallAusfuehren(grund: "Menü") }
    }

    @objc func tresorSperren() {
        BWSITZUNG.setzen(nil)
        if let k = try? Konfig.laden() { _ = bwLaufen(k, ["lock"], stdin: nil, session: nil) }
        log("Bitwarden gesperrt über Menü")
    }

    @objc func updateSeite() {
        guard SelbstUpdate.moeglich, let neu = UPDATE.neueVersion else {
            NSWorkspace.shared.open(URL(string: PROJEKT_URL)!)
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let dialog = NSAlert()
        dialog.messageText = "Version \(neu) installieren?"
        dialog.informativeText = "Installiert ist \(VERSION_INSTALLIERT). Der Proxy startet danach neu."
        dialog.addButton(withTitle: "Ja")
        dialog.addButton(withTitle: "Nein")
        guard dialog.runModal() == .alertFirstButtonReturn else { return }
        SELBSTUPDATE.installieren(neu) { fehler in
            if let f = fehler {
                log("Selbst-Update: \(f)")
                if f == "abgebrochen" { return }
                NSApp.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.messageText = "Update nicht installiert"
                a.informativeText = f
                a.addButton(withTitle: "OK")
                a.runModal()
                return
            }
            log("Selbst-Update \(neu) installiert, Neustart")
            let k = Process()
            k.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            k.arguments = ["kickstart", "-k", "gui/\(getuid())/\(LAUNCHD_ID)"]
            if (try? k.run()) == nil {
                NSApp.activate(ignoringOtherApps: true)
                let a = NSAlert()
                a.messageText = "Installiert"
                a.informativeText = "Bitte Token-Proxy neu starten."
                a.addButton(withTitle: "OK")
                a.runModal()
            }
        }
    }

    @objc func updateSuchen() {
        UPDATE.pruefen { text in
            if UPDATE.neueVersion != nil { self.updateSeite(); return }
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = text
            a.addButton(withTitle: "OK")
            a.runModal()
        }
    }

    @objc func einstellungenOeffnen() { EINSTELLUNGEN.zeigen() }

    @objc func logOeffnen() { LOGFENSTER.zeigen() }

    @objc func sessionsOeffnen() { SESSIONSFENSTER.zeigen() }

    @objc func beenden() {
        log("beendet über Menü")
        if let k = try? Konfig.laden(), BWSITZUNG.holen(k.sitzungMinuten) != nil { _ = bwLaufen(k, ["lock"], stdin: nil, session: nil) }
        NSApp.terminate(nil)
    }
}

// MARK: - Start

let argumente = CommandLine.arguments
if argumente.count == 3, argumente[1] == "--iconset" {
    iconsetSchreiben(argumente[2])
    exit(0)
}
if argumente.count == 2, argumente[1] == "--update" {
    exit(SELBSTUPDATE.terminalUpdate())
}
if argumente.count == 2, argumente[1] == "--regeln-test" {
    exit(regelnSelbsttest())
}
if argumente.count == 2, argumente[1] == "--einstellungen-test" {
    exit(einstellungenSelbsttest())
}
signal(SIGPIPE, SIG_IGN)
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
