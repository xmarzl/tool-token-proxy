// Token-Proxy: Benachrichtigungen, Anfragen-Warnung, Notfall und Verbindungstest.
//
// Benachrichtigungen enthalten nur Anwendungsname, Dienstname und Grund. Nie Werte, nie Pfade mit Query.
// Notfall: alle Freigaben widerrufen, Bitwarden sperren, 1Password-CLI abmelden. Tastenkürzel Ctrl+Option+Cmd+X.

import AppKit
import Carbon
import Foundation
import UserNotifications

// MARK: - Benachrichtigungen

final class Hinweise {
    private var zuletzt: [String: Date] = [:]
    private let lock = NSLock()

    /// Benachrichtigungen brauchen ein App-Bundle. Der Selbsttest und der Bild-Renderer laufen ohne.
    private var moeglich: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app") }

    func bereit() {
        guard moeglich else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// `schluessel` mit `pause`: gleiche Meldung höchstens einmal je `pause` Sekunden.
    func senden(_ titel: String, _ text: String, schluessel: String? = nil, pause: TimeInterval = 0) {
        guard moeglich, (try? Konfig.laden())?.benachrichtigungen ?? true else { return }
        if let s = schluessel {
            lock.lock()
            defer { lock.unlock() }
            if let z = zuletzt[s], Date().timeIntervalSince(z) < pause { return }
            zuletzt[s] = Date()
        }
        let inhalt = UNMutableNotificationContent()
        inhalt.title = titel
        inhalt.body = text
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: inhalt, trigger: nil))
    }
}

let HINWEISE = Hinweise()

// MARK: - Anfragen zählen

final class AnfrageZaehler {
    private var zeiten: [String: [Date]] = [:]
    private var gewarnt: [String: Date] = [:]
    private let lock = NSLock()

    /// Zählt eine Anfrage und liefert die Zahl der letzten 60 Sekunden dieser Anwendung.
    func zaehlen(_ schluessel: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let jetzt = Date()
        var liste = (zeiten[schluessel] ?? []).filter { jetzt.timeIntervalSince($0) < 60 }
        liste.append(jetzt)
        zeiten[schluessel] = liste
        if zeiten.count > 200 { zeiten = zeiten.filter { !$0.value.isEmpty && jetzt.timeIntervalSince($0.value.last!) < 60 } }
        return liste.count
    }

    /// Höchstens eine Warnung je Anwendung und 5 Minuten.
    func darfWarnen(_ schluessel: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let z = gewarnt[schluessel], Date().timeIntervalSince(z) < 300 { return false }
        gewarnt[schluessel] = Date()
        return true
    }
}

let ZAEHLER = AnfrageZaehler()

// MARK: - Notfall

/// Führt ein Programm mit Zeitlimit aus. Rückgabe: Exit-Code oder nil, wenn es nicht startet.
func programmKurzLaufen(_ pfad: String, _ args: [String], sekunden: Double = 15) -> Int32? {
    var argv: [UnsafeMutablePointer<CChar>?] = ([pfad] + args).map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    var ein: Int32 = -1, aus: Int32 = -1, err: Int32 = -1
    let pid = tp_spawn(pfad, &argv, nil, &ein, &aus, &err)
    guard pid > 0 else { return nil }
    let einH = FileHandle(fileDescriptor: ein, closeOnDealloc: true)
    let ausH = FileHandle(fileDescriptor: aus, closeOnDealloc: true)
    let errH = FileHandle(fileDescriptor: err, closeOnDealloc: true)
    try? einH.close()
    let wecker = DispatchWorkItem { kill(pid, SIGTERM) }
    DispatchQueue.global().asyncAfter(deadline: .now() + sekunden, execute: wecker)
    _ = ausH.readDataToEndOfFile()
    _ = errH.readDataToEndOfFile()
    var status: Int32 = 0
    waitpid(pid, &status, 0)
    wecker.cancel()
    return (status & 0x7f) == 0 ? (status >> 8) & 0xff : -1
}

/// Notfall-Sperre: Nach dem Notfall fragt der Proxy nicht mehr nach Touch ID, sondern lehnt alles ab, bis du sie aufhebst (oder 10 Minuten vergehen).
final class NotfallSperre {
    private var bis: Date?
    private let lock = NSLock()
    var aktiv: Bool { lock.lock(); defer { lock.unlock() }; return (bis ?? .distantPast) > Date() }
    func ausloesen(minuten: Double = 10) { lock.lock(); bis = Date().addingTimeInterval(minuten * 60); lock.unlock() }
    func aufheben() {
        lock.lock(); bis = nil; lock.unlock()
        FREIGABEN.alleWiderrufen()   // Dialoge, die noch offen waren, sollen danach nichts mehr freigeben
        log("NOTFALL aufgehoben")
    }
}

let NOTFALL = NotfallSperre()

/// Alles zu: Freigaben widerrufen, Bitwarden sperren, 1Password-CLI abmelden.
/// Die 1Password-App selbst lässt sich nicht per CLI sperren. Ohne Freigabe kommt aber niemand mehr an Schlüssel.
func notfallAusfuehren(grund: String) {
    log("NOTFALL (\(grund)): alle Freigaben widerrufen, Sperre für 10 Minuten")
    NOTFALL.ausloesen()
    FREIGABEN.alleWiderrufen()
    TOKENSPEICHER.leeren()
    BWSITZUNG.setzen(nil)
    if let k = try? Konfig.laden() {
        if FileManager.default.isExecutableFile(atPath: k.bw) {
            let code = programmKurzLaufen(k.bw, ["lock"])
            log("NOTFALL: Bitwarden gesperrt (Exit \(code.map(String.init) ?? "startet nicht"))")
        }
        if FileManager.default.isExecutableFile(atPath: k.op) {
            let code = programmKurzLaufen(k.op, ["signout", "--all"])
            log("NOTFALL: 1Password-CLI abgemeldet (Exit \(code.map(String.init) ?? "startet nicht"))")
        }
    }
    HINWEISE.senden("Notfall ausgeführt", "Alle Freigaben widerrufen, Bitwarden gesperrt, 1Password-CLI abgemeldet. Neue Anfragen sind 10 Minuten gesperrt.")
}

private var notfallTasteRef: EventHotKeyRef?

/// Ctrl+Option+Cmd+X. Läuft ohne Bedienungshilfen-Recht. Ob die Taste wirkt, steht in der Config (`notfall_taste`).
func notfallTasteRegistrieren() {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
        DispatchQueue.global().async {
            if (try? Konfig.laden())?.notfallTaste ?? true { notfallAusfuehren(grund: "Tastenkürzel") }
        }
        return noErr
    }, 1, &spec, nil, nil)
    let id = EventHotKeyID(signature: OSType(0x5450_5858), id: 1)
    let status = RegisterEventHotKey(UInt32(kVK_ANSI_X), UInt32(controlKey | optionKey | cmdKey), id, GetApplicationEventTarget(), 0, &notfallTasteRef)
    if status != noErr { log("Notfall-Taste nicht belegbar (Fehler \(status)), das Menü funktioniert weiter") }
}

// MARK: - Verbindung testen

struct TestErgebnis: Equatable {
    var ok: Bool
    var meldung: String
    var ms: Int
}

/// Ein GET an Basis + Testpfad mit der Anmeldung des Dienstes. Ergebnis ist nur Status und Dauer, nie der Inhalt der Antwort.
/// Blockiert (Passwortmanager, Netz). Nicht im Hauptthread aufrufen.
func verbindungTesten(name: String, dienst: Dienst, refs: [String: String], konfig: Konfig) -> TestErgebnis {
    var k = konfig
    k.refs = refs
    let start = Date()
    func dauer() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
    func fehler(_ t: String) -> TestErgebnis { TestErgebnis(ok: false, meldung: t, ms: dauer()) }
    do {
        var werte: [String] = []
        var auth: [(String, String)] = []
        if dienst.art == "google-oauth" {
            try anbieterPruefen(dienst.schluessel, k)
            // Eigener Schlüssel im Token-Speicher: Ein Test mit ungespeicherten Verweisen darf den echten Betrieb nicht beeinflussen.
            defer { TOKENSPEICHER.setzen("test:\(name)", nil) }
            auth = [("Authorization", "Bearer \(try googleTokenErneuern("test:\(name)", dienst, k))")]
        } else {
            werte = try werteHolen(dienst.schluessel, k)
            auth = try anmeldung(dienst.art, werte)
        }
        let pfad = dienst.testpfad.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        var adresse = dienst.basis + (pfad.isEmpty ? "" : "/" + pfad)
        if dienst.art.hasPrefix("query:"), let w = werte.first {
            var erlaubt = CharacterSet.urlQueryAllowed
            erlaubt.remove(charactersIn: "&=+#")
            let pname = String(dienst.art.dropFirst(6))
            adresse += (adresse.contains("?") ? "&" : "?") + "\(pname)=\(w.addingPercentEncoding(withAllowedCharacters: erlaubt) ?? "")"
        }
        guard let url = URL(string: adresse), adresse.hasPrefix("https://") else { return fehler("Basis-URL oder Testpfad ungültig") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (kk, v) in auth { req.setValue(v, forHTTPHeaderField: kk) }
        let (status, _, _) = try http(req)
        let ms = dauer()
        switch status {
        case 200..<300: return TestErgebnis(ok: true, meldung: "Verbindung ok, Anmeldung akzeptiert (HTTP \(status))", ms: ms)
        case 401, 403: return TestErgebnis(ok: false, meldung: "Dienst erreichbar, Anmeldung abgelehnt (HTTP \(status))", ms: ms)
        case 404: return TestErgebnis(ok: false, meldung: "Dienst erreichbar, Testpfad nicht gefunden (HTTP 404), Anmeldung ungeprüft", ms: ms)
        case 429: return TestErgebnis(ok: false, meldung: "Dienst erreichbar, zu viele Anfragen (HTTP 429)", ms: ms)
        default: return TestErgebnis(ok: false, meldung: "Dienst antwortet mit HTTP \(status)", ms: ms)
        }
    } catch ProxyFehler.deaktiviert(let grund) {
        return fehler(grund)
    } catch ProxyFehler.nichtEingerichtet(let fehlt) {
        return fehler("Verweis fehlt oder Feld leer: \(fehlt)")
    } catch ProxyFehler.freigabeFehlt {
        return fehler("Passwortmanager nicht verfügbar: gesperrt oder Freigabe fehlt")
    } catch ProxyFehler.refreshUngueltig {
        return fehler("Refresh-Token ungültig oder widerrufen")
    } catch ProxyFehler.anmeldung(let art) {
        return fehler("Art der Anmeldung unbekannt: \(art)")
    } catch {
        return fehler("Dienst nicht erreichbar: \((error as NSError).localizedDescription)")
    }
}
