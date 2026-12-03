// Token-Proxy: Einstellungsfenster.
//
// Öffnen nur nach Touch ID oder GUI-Passwort. Das GUI-Passwort legt der Benutzer bei Bedarf einmal an.
// Es liegt als PBKDF2-Hash in der root-geschützten config.json ("gui_passwort").
// Speichern schreibt die Config als root über den macOS-Administrator-Dialog.
// Der Inhalt geht base64 im Skript mit, nie über eine Datei des Benutzers.

import AppKit
import CommonCrypto
import LocalAuthentication
import SwiftUI

// MARK: - Arten und Schlüssel

let ARTEN = ["bearer", "basic", "header:", "query:", "google-oauth", "helpscout"]

func schluesselTitel(_ artTyp: String) -> [String] {
    switch artTyp {
    case "basic": return ["Login", "Passwort"]
    case "helpscout": return ["App-ID", "App-Secret"]
    case "google-oauth": return ["Client-ID", "Client-Secret", "Refresh-Token"]
    default: return ["Schlüssel"]
    }
}

struct SchluesselZeile: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var verweis: String
}

struct DienstZeile: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var basis: String
    var artTyp: String
    var artWert: String
    var schluessel: [SchluesselZeile]

    var art: String { artTyp.hasSuffix(":") ? artTyp + artWert : artTyp }

    /// Passt die Schlüsselzeilen an die Art an. Vorhandene bleiben stehen.
    mutating func artSetzen(_ typ: String) {
        artTyp = typ
        let n = schluesselTitel(typ).count
        while schluessel.count < n {
            schluessel.append(SchluesselZeile(name: "\(name)_\(schluessel.count + 1)", verweis: ""))
        }
        if schluessel.count > n { schluessel.removeLast(schluessel.count - n) }
    }
}

// MARK: - GUI-Passwort

func pbkdf2(_ passwort: String, _ salz: Data, _ runden: Int) -> Data {
    var aus = Data(count: 32)
    let pw = Array(passwort.utf8)
    aus.withUnsafeMutableBytes { a in
        salz.withUnsafeBytes { s in
            _ = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pw.map { CChar(bitPattern: $0) }, pw.count,
                                     s.bindMemory(to: UInt8.self).baseAddress, salz.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(runden),
                                     a.bindMemory(to: UInt8.self).baseAddress, 32)
        }
    }
    return aus
}

func passwortHash(_ passwort: String) -> String {
    var salz = Data(count: 16)
    _ = salz.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
    let runden = 300_000
    return "pbkdf2-sha256$\(runden)$\(salz.base64EncodedString())$\(pbkdf2(passwort, salz, runden).base64EncodedString())"
}

func passwortPruefen(_ passwort: String, _ gespeichert: String) -> Bool {
    let t = gespeichert.split(separator: "$").map(String.init)
    guard t.count == 4, t[0] == "pbkdf2-sha256", let r = Int(t[1]), r > 0,
          let salz = Data(base64Encoded: t[2]), let soll = Data(base64Encoded: t[3]) else { return false }
    let ist = pbkdf2(passwort, salz, r)
    guard ist.count == soll.count else { return false }
    return zip(ist, soll).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
}

func biometrieVerfuegbar() -> Bool {
    var fehler: NSError?
    return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &fehler)
}

// MARK: - Config lesen und schreiben

/// Schreibt die Config als root. Der macOS-Dialog fragt das Administrator-Passwort.
func configAlsRootSchreiben(_ daten: Data) -> String? {
    let ziel = CONFIG_PFAD
    let neu = ziel + ".neu"
    func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    let sh = "umask 022 && /bin/echo \(daten.base64EncodedString()) | /usr/bin/base64 -D > \(q(neu))"
        + " && /usr/sbin/chown root:wheel \(q(neu)) && /bin/chmod 644 \(q(neu)) && /bin/mv -f \(q(neu)) \(q(ziel))"
    let skript = "do shell script \"\(sh.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
        + " with prompt \"Token-Proxy möchte die Einstellungen speichern.\" with administrator privileges"
    var fehler: NSDictionary?
    NSAppleScript(source: skript)?.executeAndReturnError(&fehler)
    if let f = fehler {
        return (f[NSAppleScript.errorNumber] as? Int) == -128 ? "Speichern abgebrochen" : "Speichern fehlgeschlagen"
    }
    return nil
}

final class EinstellungsModell: ObservableObject {
    @Published var dienste: [DienstZeile] = []
    @Published var auswahl: UUID?
    @Published var port = ""
    @Published var freigabeMinuten = ""
    @Published var freigabeGleitend = false
    @Published var updatePruefung = true
    @Published var opPfad = ""
    @Published var bwPfad = ""
    @Published var sitzungMinuten = ""
    @Published var meldung = ""
    @Published var guiPasswort = ""
    @Published var entsperrt = false
    @Published var pw = ""
    @Published var pw2 = ""
    @Published var sperrFehler = ""
    @Published var reiter = 0

    private var roh: [String: Any] = [:]
    private var geladeneSchluessel: Set<String> = []
    private var stand: [DienstZeile] = []

    var geaendert: Bool { dienste != stand || allgemeinGeaendert }
    private var allgemeinStand: [String] = []
    private var allgemein: [String] {
        [port, freigabeMinuten, "\(freigabeGleitend)", "\(updatePruefung)", opPfad, bwPfad, sitzungMinuten]
    }
    private var allgemeinGeaendert: Bool { allgemein != allgemeinStand }

    func laden() {
        guard Konfig.geschuetzt(), let d = try? Data(contentsOf: URL(fileURLWithPath: CONFIG_PFAD)),
              let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            meldung = "Config fehlt oder ist nicht root-geschützt"
            return
        }
        roh = j
        let refs = j["refs"] as? [String: String] ?? [:]
        var liste: [DienstZeile] = []
        geladeneSchluessel = []
        for (n, v) in (j["dienste"] as? [String: [String: Any]] ?? [:]) where !n.hasPrefix("_") {
            let a = v["art"] as? String ?? "bearer"
            let sk = v["schluessel"] as? [String] ?? []
            geladeneSchluessel.formUnion(sk)
            let typ = ARTEN.first { $0.hasSuffix(":") ? a.hasPrefix($0) : a == $0 } ?? "bearer"
            liste.append(DienstZeile(name: n, basis: v["basis"] as? String ?? "https://", artTyp: typ,
                                     artWert: typ.hasSuffix(":") ? String(a.dropFirst(typ.count)) : "",
                                     schluessel: sk.map { SchluesselZeile(name: $0, verweis: refs[$0] ?? "") }))
        }
        dienste = liste.sorted { $0.name < $1.name }
        stand = dienste
        if auswahl == nil || !dienste.contains(where: { $0.id == auswahl }) { auswahl = dienste.first?.id }
        port = "\(j["port"] as? Int ?? 8700)"
        freigabeMinuten = Self.zahl(j["freigabe_minuten"], 10)
        freigabeGleitend = j["freigabe_gleitend"] as? Bool ?? false
        updatePruefung = j["update_pruefung"] as? Bool ?? true
        opPfad = j["op"] as? String ?? "/opt/homebrew/bin/op"
        bwPfad = j["bw"] as? String ?? "/opt/homebrew/bin/bw"
        sitzungMinuten = Self.zahl(j["sitzung_minuten"], 30)
        guiPasswort = j["gui_passwort"] as? String ?? ""
        allgemeinStand = allgemein
    }

    static func zahl(_ v: Any?, _ standard: Double) -> String {
        let d = (v as? Double) ?? standard
        return d == d.rounded() ? "\(Int(d))" : "\(d)"
    }

    func fehler() -> String? {
        var namen = Set<String>()
        var schluesselQuelle: [String: String] = [:]
        for d in dienste {
            let n = d.name.trimmingCharacters(in: .whitespaces)
            if n.isEmpty || n.hasPrefix("_") || n.contains("/") || n.contains(" ") { return "Dienstname ungültig: „\(d.name)“" }
            if !namen.insert(n).inserted { return "Dienstname doppelt: \(n)" }
            if !d.basis.hasPrefix("https://") || URL(string: d.basis)?.host == nil { return "\(n): Basis muss mit https:// beginnen" }
            if d.artTyp.hasSuffix(":") && d.artWert.trimmingCharacters(in: .whitespaces).isEmpty { return "\(n): Name für \(d.artTyp) fehlt" }
            for s in d.schluessel {
                if s.name.isEmpty || s.name.contains(" ") { return "\(n): Schlüsselname ungültig" }
                if !(s.verweis.hasPrefix("op://") || s.verweis.hasPrefix("bw://")) { return "\(n): Verweis muss mit op:// oder bw:// beginnen" }
                if let alt = schluesselQuelle[s.name], alt != s.verweis { return "Schlüssel \(s.name) hat zwei Verweise" }
                schluesselQuelle[s.name] = s.verweis
            }
        }
        guard let p = Int(port), (1...65535).contains(p) else { return "Port ungültig" }
        guard let f = Double(freigabeMinuten.replacingOccurrences(of: ",", with: ".")), f > 0 else { return "Freigabe-Minuten ungültig" }
        guard let s = Double(sitzungMinuten.replacingOccurrences(of: ",", with: ".")), s > 0 else { return "Bitwarden-Sitzung ungültig" }
        return nil
    }

    func json(passwort: String? = nil) -> Data? {
        var j = roh
        var refs = (j["refs"] as? [String: String] ?? [:]).filter { !geladeneSchluessel.contains($0.key) }
        var dj = (j["dienste"] as? [String: Any] ?? [:]).filter { $0.key.hasPrefix("_") }
        for d in dienste {
            let n = d.name.trimmingCharacters(in: .whitespaces)
            let b = d.basis.hasSuffix("/") ? String(d.basis.dropLast()) : d.basis
            dj[n] = ["basis": b, "art": d.art, "schluessel": d.schluessel.map(\.name)]
            for s in d.schluessel { refs[s.name] = s.verweis }
        }
        j["dienste"] = dj
        j["refs"] = refs
        j["port"] = Int(port) ?? 8700
        j["freigabe_minuten"] = Double(freigabeMinuten.replacingOccurrences(of: ",", with: ".")) ?? 10
        j["freigabe_gleitend"] = freigabeGleitend
        j["update_pruefung"] = updatePruefung
        j["op"] = opPfad
        j["bw"] = bwPfad
        j["sitzung_minuten"] = Double(sitzungMinuten.replacingOccurrences(of: ",", with: ".")) ?? 30
        if let p = passwort { j["gui_passwort"] = p }
        return try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    func speichern(passwort: String? = nil) {
        if let f = fehler() { meldung = f; return }
        guard let d = json(passwort: passwort) else { meldung = "Config nicht erzeugbar"; return }
        let altPort = (roh["port"] as? Int) ?? 8700
        if let f = configAlsRootSchreiben(d) { meldung = f; return }
        log("Einstellungen gespeichert über GUI")
        laden()
        meldung = Int(port) != altPort ? "Gespeichert. Der Port gilt nach Neustart." : "Gespeichert."
    }

    func dienstNeu() {
        var n = "neu", i = 2
        while dienste.contains(where: { $0.name == n }) { n = "neu\(i)"; i += 1 }
        let d = DienstZeile(name: n, basis: "https://", artTyp: "bearer", artWert: "",
                            schluessel: [SchluesselZeile(name: "token_\(n)", verweis: "op://")])
        dienste.append(d)
        auswahl = d.id
    }

    func dienstLoeschen() {
        guard let a = auswahl, let i = dienste.firstIndex(where: { $0.id == a }) else { return }
        dienste.remove(at: i)
        auswahl = dienste.isEmpty ? nil : dienste[min(i, dienste.count - 1)].id
    }
}

// MARK: - Ansichten

struct EntsperrenAnsicht: View {
    @ObservedObject var m: EinstellungsModell
    let biometrie = biometrieVerfuegbar()

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 34)).foregroundStyle(.secondary)
            Text("Token-Proxy Einstellungen").font(.title2)
            if biometrie {
                Button("Mit Touch ID entsperren") { touchID() }.keyboardShortcut(.defaultAction)
            }
            if !m.guiPasswort.isEmpty {
                SecureField("Passwort", text: $m.pw).frame(width: 240).onSubmit(passwortEntsperren)
                Button("Mit Passwort entsperren", action: passwortEntsperren)
            } else if !biometrie {
                SecureField("Neues Passwort", text: $m.pw).frame(width: 240)
                SecureField("Passwort wiederholen", text: $m.pw2).frame(width: 240).onSubmit(passwortAnlegen)
                Button("Passwort anlegen", action: passwortAnlegen).keyboardShortcut(.defaultAction)
            }
            if !m.sperrFehler.isEmpty { Text(m.sperrFehler).foregroundStyle(.red) }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { if biometrie { touchID() } }
    }

    func touchID() {
        let ctx = LAContext()
        ctx.localizedFallbackTitle = ""
        ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "die Einstellungen zu öffnen") { ok, _ in
            DispatchQueue.main.async {
                if ok { log("Einstellungen entsperrt (Touch ID)"); m.entsperrt = true } else { m.sperrFehler = "Touch ID abgelehnt" }
            }
        }
    }

    func passwortEntsperren() {
        if passwortPruefen(m.pw, m.guiPasswort) {
            log("Einstellungen entsperrt (Passwort)")
            m.entsperrt = true
        } else {
            log("Einstellungen: Passwort falsch")
            m.sperrFehler = "Passwort falsch"
        }
        m.pw = ""
    }

    func passwortAnlegen() {
        guard m.pw.count >= 8 else { m.sperrFehler = "Mindestens 8 Zeichen"; return }
        guard m.pw == m.pw2 else { m.sperrFehler = "Passwörter ungleich"; return }
        m.speichern(passwort: passwortHash(m.pw))
        m.pw = ""; m.pw2 = ""
        if m.meldung.hasPrefix("Gespeichert") { m.entsperrt = true } else { m.sperrFehler = m.meldung }
    }
}

struct DienstAnsicht: View {
    @Binding var d: DienstZeile

    var body: some View {
        Form {
            TextField("Name", text: $d.name)
            TextField("Basis-URL", text: $d.basis)
            Picker("Art", selection: Binding(get: { d.artTyp }, set: { d.artSetzen($0) })) {
                ForEach(ARTEN, id: \.self) { Text($0.hasSuffix(":") ? $0 + " …" : $0).tag($0) }
            }
            if d.artTyp.hasSuffix(":") {
                TextField(d.artTyp == "header:" ? "Header-Name" : "Parameter-Name", text: $d.artWert)
            }
            ForEach(Array(d.schluessel.indices), id: \.self) { i in
                Section(schluesselTitel(d.artTyp)[safe: i] ?? "Schlüssel") {
                    TextField("Schlüsselname", text: $d.schluessel[i].name)
                    TextField("Verweis", text: $d.schluessel[i].verweis, prompt: Text("op://Tresor/Eintrag/Feld"))
                        .font(.system(.body, design: .monospaced))
                }
            }
        }
        .formStyle(.grouped)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

struct AllgemeinAnsicht: View {
    @ObservedObject var m: EinstellungsModell

    var body: some View {
        Form {
            Section("Proxy") {
                TextField("Port", text: $m.port)
                TextField("Freigabe in Minuten", text: $m.freigabeMinuten)
                Toggle("Freigabe verlängert sich bei jeder Anfrage", isOn: $m.freigabeGleitend)
                Toggle("Nach Updates suchen", isOn: $m.updatePruefung)
            }
            Section("Passwortmanager") {
                TextField("1Password-CLI", text: $m.opPfad).font(.system(.body, design: .monospaced))
                TextField("Bitwarden-CLI", text: $m.bwPfad).font(.system(.body, design: .monospaced))
                TextField("Bitwarden-Sitzung in Minuten", text: $m.sitzungMinuten)
            }
            Section(m.guiPasswort.isEmpty ? "GUI-Passwort anlegen" : "GUI-Passwort ändern") {
                SecureField("Neues Passwort", text: $m.pw)
                SecureField("Passwort wiederholen", text: $m.pw2)
                Button(m.guiPasswort.isEmpty ? "Anlegen" : "Ändern") {
                    guard m.pw.count >= 8 else { m.meldung = "Mindestens 8 Zeichen"; return }
                    guard m.pw == m.pw2 else { m.meldung = "Passwörter ungleich"; return }
                    m.speichern(passwort: passwortHash(m.pw))
                    m.pw = ""; m.pw2 = ""
                }
                .disabled(m.pw.isEmpty)
            }
        }
        .formStyle(.grouped)
    }
}

struct EinstellungsAnsicht: View {
    @ObservedObject var m: EinstellungsModell

    var body: some View {
        if !m.entsperrt {
            EntsperrenAnsicht(m: m)
        } else {
            VStack(spacing: 0) {
                Picker("", selection: $m.reiter) {
                    Text("Dienste").tag(0)
                    Text("Allgemein").tag(1)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().padding(10)
                Divider()
                if m.reiter == 0 { dienstReiter } else { AllgemeinAnsicht(m: m) }
                Divider()
                HStack {
                    Text(m.meldung).foregroundStyle(m.meldung.hasPrefix("Gespeichert") ? Color.secondary : Color.red)
                    Spacer()
                    Button("Verwerfen") { m.laden(); m.meldung = "" }.disabled(!m.geaendert)
                    Button("Speichern") { m.speichern() }.keyboardShortcut("s").disabled(!m.geaendert)
                }
                .padding(10)
            }
        }
    }

    var dienstReiter: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $m.auswahl) {
                    ForEach(m.dienste) { d in
                        VStack(alignment: .leading) {
                            Text(d.name)
                            Text(d.art).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(d.id)
                    }
                }
                HStack(spacing: 0) {
                    Button(action: m.dienstNeu) { Image(systemName: "plus").frame(width: 24, height: 20) }
                    Button(action: m.dienstLoeschen) { Image(systemName: "minus").frame(width: 24, height: 20) }
                        .disabled(m.auswahl == nil)
                    Spacer()
                }
                .buttonStyle(.borderless).padding(6)
            }
            .frame(minWidth: 180, idealWidth: 210, maxWidth: 280)
            Group {
                if let i = m.dienste.firstIndex(where: { $0.id == m.auswahl }) {
                    DienstAnsicht(d: $m.dienste[i])
                } else {
                    Color.clear
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Fenster

final class EinstellungsFenster: NSObject, NSWindowDelegate {
    private var fenster: NSWindow?
    private let modell = EinstellungsModell()

    func zeigen() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let f = fenster {
            f.makeKeyAndOrderFront(nil)
            return
        }
        modell.entsperrt = false
        modell.meldung = ""
        modell.sperrFehler = ""
        modell.laden()
        let f = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 560),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        f.title = "Token-Proxy Einstellungen"
        f.contentView = NSHostingView(rootView: EinstellungsAnsicht(m: modell))
        f.isReleasedWhenClosed = false
        f.delegate = self
        f.center()
        f.setFrameAutosaveName("Einstellungen")
        f.makeKeyAndOrderFront(nil)
        fenster = f
    }

    /// Schließen sperrt wieder. Nicht gespeicherte Änderungen verfallen.
    func windowWillClose(_ notification: Notification) {
        modell.entsperrt = false
        fenster = nil
        NSApp.setActivationPolicy(.accessory)
    }
}

let EINSTELLUNGEN = EinstellungsFenster()

/// Lädt die Config ins Modell und erzeugt sie neu. Ohne Änderung muss derselbe Inhalt herauskommen.
func einstellungenSelbsttest() -> Int32 {
    let m = EinstellungsModell()
    m.laden()
    if !m.meldung.isEmpty { print("Fehler: \(m.meldung)"); return 1 }
    if let f = m.fehler() { print("Prüfung: \(f)"); return 1 }
    guard let alt = (try? Data(contentsOf: URL(fileURLWithPath: CONFIG_PFAD))).flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? NSDictionary,
          let neu = m.json().flatMap({ try? JSONSerialization.jsonObject(with: $0) }) as? NSDictionary else { print("JSON fehlt"); return 1 }
    var ok = true
    for k in Set(alt.allKeys as! [String]).union(neu.allKeys as! [String]).sorted() {
        let a = alt[k] as? NSObject, n = neu[k] as? NSObject
        if a == nil, n != nil { print("ergänzt: \(k)") } else if a != n { ok = false; print("anders: \(k)") }
    }
    let h = passwortHash("prüf-passwort-1")
    if !passwortPruefen("prüf-passwort-1", h) || passwortPruefen("prüf-passwort-2", h) { print("Passwort-Hash fehlerhaft"); ok = false }
    print("\(m.dienste.count) Dienste geladen, Rundweg \(ok ? "gleich" : "abweichend")")
    return ok ? 0 : 2
}
