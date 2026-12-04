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
    @Published var version = VERSION_INSTALLIERT
    @Published var bwAktiv = false
    @Published var opAktiv = false
    private var bwStandard = false, opStandard = false          // was ohne Schalter gelten würde
    private var bwSchalter = false, opSchalter = false          // Schalter steht schon in der Config
    var sessions = SessionsModell.echt()
    let geschuetzt = Konfig.geschuetzt()

    private var roh: [String: Any] = [:]
    private var geladeneSchluessel: Set<String> = []
    private var stand: [DienstZeile] = []

    var geaendert: Bool { dienste != stand || allgemeinGeaendert }
    private var allgemeinStand: [String] = []
    private var allgemein: [String] {
        [port, freigabeMinuten, "\(freigabeGleitend)", "\(updatePruefung)", opPfad, bwPfad, sitzungMinuten, "\(bwAktiv)", "\(opAktiv)"]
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
        bwStandard = anbieterAktiv(nil, refs: refs, praefix: "bw://", programm: bwPfad)
        opStandard = anbieterAktiv(nil, refs: refs, praefix: "op://", programm: opPfad)
        bwSchalter = j["bitwarden_aktiv"] is Bool
        opSchalter = j["onepassword_aktiv"] is Bool
        bwAktiv = anbieterAktiv(j["bitwarden_aktiv"], refs: refs, praefix: "bw://", programm: bwPfad)
        opAktiv = anbieterAktiv(j["onepassword_aktiv"], refs: refs, praefix: "op://", programm: opPfad)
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
        // Den Schalter nur festschreiben, wenn er schon stand oder bewusst umgelegt wurde.
        if bwSchalter || bwAktiv != bwStandard { j["bitwarden_aktiv"] = bwAktiv }
        if opSchalter || opAktiv != opStandard { j["onepassword_aktiv"] = opAktiv }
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
        VStack(spacing: 28) {
            Illustration(u: 0.9)
            VStack(spacing: 16) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(Farbe.cyan)
                    .frame(width: 66, height: 66)
                    .background(Circle().fill(Farbe.cyan.opacity(0.10)))
                    .overlay(Circle().stroke(Farbe.cyan.opacity(0.5), lineWidth: 1))
                    .shadow(color: Farbe.cyan.opacity(0.45), radius: 14)
                VStack(spacing: 4) {
                    Text("Token-Proxy").font(.system(size: 22, weight: .semibold))
                    Text("EINSTELLUNGEN GESPERRT").font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(Farbe.text2)
                }
                if biometrie {
                    Button { touchID() } label: { Label("Mit Touch ID entsperren", systemImage: "touchid") }
                        .buttonStyle(KnopfStil(art: .primaer))
                        .keyboardShortcut(m.guiPasswort.isEmpty ? KeyboardShortcut.defaultAction : nil)
                }
                if !m.guiPasswort.isEmpty {
                    Eingabe(titel: "", text: $m.pw, prompt: "Passwort", geheim: true, breite: 260).onSubmit(passwortEntsperren)
                    Button("Mit Passwort entsperren", action: passwortEntsperren).buttonStyle(KnopfStil())
                } else if !biometrie {
                    Eingabe(titel: "", text: $m.pw, prompt: "Neues Passwort", geheim: true, breite: 260)
                    Eingabe(titel: "", text: $m.pw2, prompt: "Passwort wiederholen", geheim: true, breite: 260).onSubmit(passwortAnlegen)
                    Button("Passwort anlegen", action: passwortAnlegen).buttonStyle(KnopfStil(art: .primaer)).keyboardShortcut(.defaultAction)
                }
                if !m.sperrFehler.isEmpty { Chip(text: m.sperrFehler, farbe: Farbe.rot) }
            }
            .padding(.horizontal, 44).padding(.vertical, 34)
            .background(Abschraegung(ecke: 16).fill(Farbe.flaeche.opacity(0.92)))
            .overlay(Abschraegung(ecke: 16).stroke(Farbe.linie, lineWidth: 1))
            .overlay(alignment: .topLeading) { Eckmarke(farbe: Farbe.cyan) }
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

func anbieter(_ verweis: String) -> (name: String, farbe: Color) {
    if verweis.hasPrefix("op://") { return ("1Password", Farbe.op) }
    if verweis.hasPrefix("bw://") { return ("Bitwarden", Farbe.bw) }
    return ("op:// oder bw://", Farbe.orange)
}

func artFarbe(_ artTyp: String) -> Color {
    switch artTyp {
    case "bearer": return Farbe.cyan
    case "basic": return Farbe.violett
    case "google-oauth", "helpscout": return Farbe.gruen
    default: return Farbe.orange
    }
}

/// So sieht der Weg einer Anfrage aus. Die Punkte stehen für den Schlüssel, der nie im Aufruf steckt.
func routenZeilen(_ d: DienstZeile, port: String) -> (lokal: String, ziel: String, einsatz: String) {
    let basis = d.basis.hasSuffix("/") ? String(d.basis.dropLast()) : d.basis
    let name = d.name.isEmpty ? "dienst" : d.name
    let wert = d.artWert.isEmpty ? (d.artTyp == "header:" ? "Header" : "parameter") : d.artWert
    let einsatz: String
    switch d.artTyp {
    case "basic": einsatz = "Authorization: Basic ••••••••"
    case "header:": einsatz = "\(wert): ••••••••"
    case "query:": einsatz = "?\(wert)=••••••••"
    default: einsatz = "Authorization: Bearer ••••••••"
    }
    return ("http://127.0.0.1:\(port)/\(name)/<pfad>", "\(basis)/<pfad>", einsatz)
}

struct DienstAnsicht: View {
    @Binding var d: DienstZeile
    let port: String

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Karte(titel: "Verbindung", symbol: "point.3.connected.trianglepath.dotted") {
                    Eingabe(titel: "Name", text: $d.name)
                    Eingabe(titel: "Basis-URL", text: $d.basis, mono: true)
                    HStack(spacing: 12) {
                        Text("Art").font(.system(size: 12)).foregroundStyle(Farbe.text2).frame(width: 128, alignment: .leading)
                        Menu {
                            ForEach(ARTEN, id: \.self) { a in
                                Button(a.hasSuffix(":") ? a + " …" : a) { d.artSetzen(a) }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(artFarbe(d.artTyp)).frame(width: 7, height: 7).shadow(color: artFarbe(d.artTyp), radius: 3)
                                Text(d.artTyp.hasSuffix(":") ? d.artTyp + " …" : d.artTyp).font(MONO).foregroundStyle(Farbe.text)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(Farbe.text2)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Farbe.grund.opacity(0.85)))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Farbe.linie, lineWidth: 1))
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        Spacer(minLength: 0)
                    }
                    if d.artTyp.hasSuffix(":") {
                        Eingabe(titel: d.artTyp == "header:" ? "Header-Name" : "Parameter-Name", text: $d.artWert, mono: true)
                    }
                }
                ForEach($d.schluessel) { $s in
                    Karte(titel: schluesselTitel(d.artTyp)[safe: d.schluessel.firstIndex(where: { $0.id == s.id }) ?? 0] ?? "Schlüssel", symbol: "key.fill", akzent: Farbe.violett) {
                        Eingabe(titel: "Schlüsselname", text: $s.name, mono: true)
                        Eingabe(titel: "Verweis", text: $s.verweis, prompt: "op://Tresor/Eintrag/Feld", mono: true)
                        HStack(spacing: 12) {
                            Color.clear.frame(width: 128, height: 1)
                            let a = anbieter(s.verweis)
                            Chip(text: a.name, farbe: a.farbe)
                            Spacer(minLength: 0)
                        }
                    }
                }
                let r = routenZeilen(d, port: port)
                Karte(titel: "Route", symbol: "arrow.triangle.swap", akzent: Farbe.gruen) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 0) { Text("GET ").bold().foregroundStyle(Farbe.cyan); Text(r.lokal) }.font(MONO)
                        HStack(spacing: 0) { Text("  → ").foregroundStyle(Farbe.text2); Text(r.ziel) }.font(MONO)
                        HStack(spacing: 0) { Text("  + ").foregroundStyle(Farbe.text2); Text(r.einsatz).foregroundStyle(Farbe.orange) }.font(MONO)
                    }
                    .textSelection(.enabled)
                }
            }
            .padding(18)
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

struct AllgemeinAnsicht: View {
    @ObservedObject var m: EinstellungsModell

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 14) {
                VStack(spacing: 14) {
                    Karte(titel: "Proxy", symbol: "bolt.horizontal.fill") {
                        Eingabe(titel: "Port", text: $m.port, mono: true)
                        Eingabe(titel: "Freigabe in Minuten", text: $m.freigabeMinuten, mono: true)
                        Toggle("Freigabe verlängert sich bei jeder Anfrage", isOn: $m.freigabeGleitend).toggleStyle(SchalterStil())
                        Toggle("Nach Updates suchen", isOn: $m.updatePruefung).toggleStyle(SchalterStil())
                    }
                    Karte(titel: "Passwortmanager", symbol: "key.horizontal.fill", akzent: Farbe.violett) {
                        Toggle("1Password verwenden", isOn: $m.opAktiv).toggleStyle(SchalterStil())
                        if m.opAktiv { Eingabe(titel: "1Password-CLI", text: $m.opPfad, mono: true) }
                        Toggle("Bitwarden verwenden", isOn: $m.bwAktiv).toggleStyle(SchalterStil())
                        if m.bwAktiv {
                            Eingabe(titel: "Bitwarden-CLI", text: $m.bwPfad, mono: true)
                            Eingabe(titel: "Bitwarden-Sitzung in Minuten", text: $m.sitzungMinuten, mono: true)
                        }
                    }
                }
                Karte(titel: m.guiPasswort.isEmpty ? "GUI-Passwort anlegen" : "GUI-Passwort ändern", symbol: "lock.fill", akzent: Farbe.gruen) {
                    Eingabe(titel: "Neues Passwort", text: $m.pw, geheim: true)
                    Eingabe(titel: "Passwort wiederholen", text: $m.pw2, geheim: true)
                    HStack {
                        Spacer()
                        Button(m.guiPasswort.isEmpty ? "Anlegen" : "Ändern") {
                            guard m.pw.count >= 8 else { m.meldung = "Mindestens 8 Zeichen"; return }
                            guard m.pw == m.pw2 else { m.meldung = "Passwörter ungleich"; return }
                            m.speichern(passwort: passwortHash(m.pw))
                            m.pw = ""; m.pw2 = ""
                        }
                        .buttonStyle(KnopfStil(art: .primaer))
                        .disabled(m.pw.isEmpty)
                    }
                }
            }
            .padding(18)
        }
    }
}

struct DienstEintrag: View {
    let d: DienstZeile
    let aktiv: Bool
    let waehlen: () -> Void

    var body: some View {
        Button(action: waehlen) {
            HStack(spacing: 10) {
                Circle().fill(artFarbe(d.artTyp)).frame(width: 8, height: 8).shadow(color: artFarbe(d.artTyp), radius: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(aktiv ? Farbe.text : Farbe.text.opacity(0.88))
                    Text(d.art).font(.system(size: 11, design: .monospaced)).foregroundStyle(Farbe.text2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Abschraegung(ecke: 8).fill(aktiv ? Farbe.violett.opacity(0.20) : Color.clear))
            .overlay(Abschraegung(ecke: 8).stroke(aktiv ? Farbe.cyan.opacity(0.65) : Color.clear, lineWidth: 1))
            .overlay(alignment: .leading) {
                Rectangle().fill(aktiv ? Farbe.cyan : Color.clear).frame(width: 3, height: 22)
                    .shadow(color: Farbe.cyan.opacity(0.9), radius: 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

let SITE_URL = "https://marcelldirbach.de"
/// PayPal-Spende an info@marcelldirbach.de
let SPENDEN_URL = "https://www.paypal.com/donate/?business=info%40marcelldirbach.de&currency_code=EUR"

/// Zwei Zeilen unter dem Inhalt: Name und Quellcode als Verweise, dazu der Spendenhinweis.
struct Fussleiste: View {
    let version: String

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                Text("Token-Proxy – Version \(version) – ")
                Verweis(text: "Marcell Dirbach", ziel: SITE_URL)
            }
            HStack(spacing: 0) {
                Verweis(text: "Quelloffen", ziel: PROJEKT_URL)
                Text(" und privat kostenlos. ")
                Verweis(text: "Spenden sind willkommen!", ziel: SPENDEN_URL)
            }
        }
        .font(.system(size: 11)).foregroundStyle(Farbe.text2)
        .frame(maxWidth: .infinity).padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Farbe.linie.opacity(0.7)).frame(height: 1) }
    }
}

struct Verweis: View {
    let text: String
    let ziel: String
    @StateObject private var ueber = Ueber()

    var body: some View {
        Button { if let u = URL(string: ziel) { NSWorkspace.shared.open(u) } } label: {
            Text(text).underline().foregroundStyle(ueber.an ? Farbe.cyan : Farbe.text)
        }
        .buttonStyle(.plain)
        .onHover { h in
            guard h != ueber.an else { return }
            ueber.an = h
            if h { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear { if ueber.an { NSCursor.pop(); ueber.an = false } }
    }
}

struct EinstellungsAnsicht: View {
    @ObservedObject var m: EinstellungsModell

    var body: some View {
        ZStack {
            Hintergrund()
            VStack(spacing: 0) {
                if !m.entsperrt {
                    EntsperrenAnsicht(m: m)
                } else {
                    kopf
                    leiste
                    Rectangle().fill(Farbe.linie).frame(height: 1)
                    switch m.reiter {
                    case 0: dienstReiter
                    case 1: AllgemeinAnsicht(m: m)
                    default: SessionsAnsicht(m: m.sessions)
                    }
                    Rectangle().fill(Farbe.linie).frame(height: 1)
                    fuss
                }
                Fussleiste(version: m.version)
            }
        }
        .foregroundStyle(Farbe.text)
        .tint(Farbe.cyan)
        .environment(\.colorScheme, .dark)
    }

    var kopf: some View {
        HStack(spacing: 14) {
            Marke()
            VStack(alignment: .leading, spacing: 3) {
                Text("Token-Proxy").font(.system(size: 20, weight: .semibold))
                Text("LOKALER SCHLÜSSEL-PROXY").font(.system(size: 10, weight: .semibold)).tracking(1.6).foregroundStyle(Farbe.text2)
            }
            Spacer()
            Illustration(u: 0.62)
        }
        .padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 14)
    }

    var leiste: some View {
        HStack(spacing: 10) {
            TabLeiste(auswahl: $m.reiter, eintraege: [("square.stack.3d.up.fill", "Dienste"), ("slider.horizontal.3", "Allgemein"), ("person.2.wave.2.fill", "Aktive Sessions")])
            Spacer()
            Chip(text: "127.0.0.1:\(m.port)", farbe: Farbe.cyan)
            Chip(text: m.geschuetzt ? "Config root-geschützt" : "Config ungeschützt", farbe: m.geschuetzt ? Farbe.gruen : Farbe.rot)
            Chip(text: "v\(m.version)", farbe: Farbe.text2, punkt: false)
        }
        .padding(.horizontal, 14)
    }

    var fuss: some View {
        HStack(spacing: 10) {
            if m.geaendert && (m.meldung.isEmpty || m.meldung.hasPrefix("Gespeichert")) {
                Chip(text: "Ungespeicherte Änderungen", farbe: Farbe.orange)
            } else if !m.meldung.isEmpty {
                Chip(text: m.meldung, farbe: m.meldung.hasPrefix("Gespeichert") ? Farbe.gruen : Farbe.rot)
            }
            Spacer()
            Button("Verwerfen") { m.laden(); m.meldung = "" }.buttonStyle(KnopfStil()).disabled(!m.geaendert)
            Button("Speichern") { m.speichern() }.buttonStyle(KnopfStil(art: .primaer)).keyboardShortcut("s").disabled(!m.geaendert)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }

    /// Binding über die ID: ein gelöschter Dienst lässt keinen veralteten Index zurück.
    func dienstBinding(_ id: UUID) -> Binding<DienstZeile> {
        Binding(
            get: { m.dienste.first(where: { $0.id == id }) ?? DienstZeile(name: "", basis: "https://", artTyp: "bearer", artWert: "", schluessel: []) },
            set: { neu in if let i = m.dienste.firstIndex(where: { $0.id == id }) { m.dienste[i] = neu } })
    }

    var dienstReiter: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(m.dienste) { d in
                            DienstEintrag(d: d, aktiv: m.auswahl == d.id) { m.auswahl = d.id }
                        }
                    }
                    .padding(12)
                }
                Rectangle().fill(Farbe.linie).frame(height: 1)
                HStack(spacing: 8) {
                    Button(action: m.dienstNeu) { Image(systemName: "plus") }.buttonStyle(QuadratKnopf())
                    Button(action: m.dienstLoeschen) { Image(systemName: "minus") }.buttonStyle(QuadratKnopf()).disabled(m.auswahl == nil)
                    Spacer()
                    Text("\(m.dienste.count) Dienste").font(.system(size: 11, design: .monospaced)).foregroundStyle(Farbe.text2)
                }
                .padding(10)
            }
            .frame(width: 240)
            .background(Farbe.flaeche.opacity(0.45))
            Rectangle().fill(Farbe.linie).frame(width: 1)
            Group {
                if let id = m.auswahl, m.dienste.contains(where: { $0.id == id }) {
                    DienstAnsicht(d: dienstBinding(id), port: m.port).id(id)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Fenster

final class EinstellungsFenster: NSObject, NSWindowDelegate {
    private var fenster: NSWindow?
    private let modell = EinstellungsModell()

    func zeigen() {
        if let f = fenster {
            NSApp.activate(ignoringOtherApps: true)
            f.makeKeyAndOrderFront(nil)
            return
        }
        MODUS.an()
        modell.entsperrt = false
        modell.meldung = ""
        modell.sperrFehler = ""
        modell.laden()
        let f = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 720),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        f.title = "Token-Proxy Einstellungen"
        f.titlebarAppearsTransparent = true
        f.titleVisibility = .hidden
        f.appearance = NSAppearance(named: .darkAqua)
        f.backgroundColor = Farbe.grundNS
        f.minSize = NSSize(width: 820, height: 600)
        f.contentView = NSHostingView(rootView: EinstellungsAnsicht(m: modell))
        f.isReleasedWhenClosed = false
        f.delegate = self
        f.center()
        f.setFrameAutosaveName("Einstellungen2")
        f.makeKeyAndOrderFront(nil)
        fenster = f
    }

    /// Schließen sperrt wieder. Nicht gespeicherte Änderungen verfallen.
    func windowWillClose(_ notification: Notification) {
        modell.entsperrt = false
        fenster = nil
        MODUS.aus()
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
