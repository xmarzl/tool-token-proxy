// Token-Proxy: Dienst-Regeln.
//
// Je Dienst: Standard-Modus, Ausnahmen je Anwendung und gesperrte Pfade.
// Geprüft wird vor dem Touch-ID-Dialog und vor jedem Zugriff auf den Passwortmanager.
// Im Zweifel gesperrt: unbekannter Modus, unlesbarer Pfad und Umgehungsversuche sind verboten.
// Reine Logik, keine Oberfläche. Selbsttest: `Token-Proxy --regeln-test`.

import Foundation

enum Modus: String {
    case alles, lesen, gesperrt

    /// Unbekannte Werte gelten als gesperrt (fail closed).
    static func aus(_ text: Any?, vorgabe: Modus) -> Modus {
        guard let t = text else { return vorgabe }          // fehlt: Vorgabe
        guard let s = t as? String else { return .gesperrt } // falscher Typ: gesperrt
        return Modus(rawValue: s) ?? .gesperrt
    }
}

struct Regeln: Equatable {
    var standard: Modus = .alles
    var anwendungen: [String: Modus] = [:]   // Anfang des Anwendungsnamens -> Modus
    var gesperrt: [String] = []              // „METHODE pfadmuster“, Methode * = alle

    /// Ohne Regeln läuft der Dienst unverändert (kein Pfad-Check, keine Header-Filter).
    var aktiv: Bool { standard != .alles || !anwendungen.isEmpty || !gesperrt.isEmpty }

    static func aus(_ j: Any?) -> Regeln {
        guard let roh = j else { return Regeln() }                              // keine Regeln
        guard let d = roh as? [String: Any] else { return Regeln(standard: .gesperrt) } // falscher Typ: gesperrt
        var r = Regeln()
        r.standard = Modus.aus(d["standard"], vorgabe: .alles)
        // Falscher Typ heißt gesperrt, nie still gelockert.
        if let a = d["anwendungen"] {
            if let dict = a as? [String: Any] {
                for (name, m) in dict where !name.isEmpty { r.anwendungen[name] = Modus.aus(m, vorgabe: .gesperrt) }
            } else {
                r.standard = .gesperrt
            }
        }
        if let g = d["gesperrt"] {
            if let liste = g as? [Any] {
                // Ein Eintrag, der kein Text ist, wird zur unlesbaren Zeile und sperrt damit den ganzen Dienst.
                r.gesperrt = liste.map { ($0 as? String ?? "?").trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            } else {
                r.gesperrt = ["?"]
            }
        }
        return r
    }

    func json() -> [String: Any] {
        var d: [String: Any] = ["standard": standard.rawValue]
        if !anwendungen.isEmpty { d["anwendungen"] = anwendungen.mapValues { $0.rawValue } }
        if !gesperrt.isEmpty { d["gesperrt"] = gesperrt }
        return d
    }
}

enum Entscheidung: Equatable {
    case erlaubt
    case verboten(String)
}

let LESE_METHODEN: Set<String> = ["GET", "HEAD", "OPTIONS"]
/// Header, mit denen ein Client die Methode erst beim Dienst ändern könnte. Bei aktiven Regeln werden sie entfernt.
let METHODEN_OVERRIDE: Set<String> = ["x-http-method-override", "x-method-override", "x-http-method"]
let REGEL_METHODEN: Set<String> = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS", "*"]

/// Längster passender Anfang gewinnt, Groß- und Kleinschreibung egal. „Claude Code“ passt auf jede Claude-Session, egal aus welchem Ordner.
func modusFuer(_ r: Regeln, anwendung: String) -> Modus {
    let name = anwendung.lowercased()
    var beste: (laenge: Int, modus: Modus)?
    for (anfang, modus) in r.anwendungen {
        let a = anfang.lowercased()
        guard name.hasPrefix(a) else { continue }
        // Gleich lange Anfänge (nur Groß-/Kleinschreibung verschieden): der strengste Modus gilt.
        if let b = beste, a.count == b.laenge { beste = (a.count, strenger(b.modus, modus)) }
        else if a.count > (beste?.laenge ?? -1) { beste = (a.count, modus) }
    }
    return beste?.modus ?? r.standard
}

func strenger(_ a: Modus, _ b: Modus) -> Modus {
    func stufe(_ m: Modus) -> Int { m == .gesperrt ? 2 : (m == .lesen ? 1 : 0) }
    return stufe(a) >= stufe(b) ? a : b
}

/// Pfad so, wie ihn der Dienst liest: ohne Query, Prozent-Kodierung aufgelöst, ohne doppelte Schrägstriche.
/// Nil = verdächtig: kodierte Schrägstriche oder Backslashes, doppelte Kodierung (%25), Punkt-Segmente, Steuerzeichen.
func pfadNormalisieren(_ roh: String) -> String? {
    let ohneQuery = roh.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
    let klein = ohneQuery.lowercased()
    if klein.contains("%2f") || klein.contains("%5c") || klein.contains("%25") || klein.contains("%00") { return nil }
    // `#` (Fragment) und `;` (Pfadparameter) liest ein Dienst anders als der Proxy.
    if ohneQuery.contains("#") || ohneQuery.contains(";") { return nil }
    guard let dekodiert = ohneQuery.removingPercentEncoding else { return nil }
    if dekodiert.contains("\\") || dekodiert.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) { return nil }
    let teile = dekodiert.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    if teile.contains("..") || teile.contains(".") { return nil }
    return teile.joined(separator: "/")
}

/// `*` = beliebig innerhalb eines Pfadteils, `**` = beliebig über Schrägstriche, `?` = ein Zeichen. Groß- und Kleinschreibung egal.
func globPasst(_ muster: String, _ pfad: String) -> Bool {
    var re = "^"
    var i = muster.startIndex
    while i < muster.endIndex {
        let c = muster[i]
        if c == "*" {
            let n = muster.index(after: i)
            if n < muster.endIndex, muster[n] == "*" { re += ".*"; i = muster.index(after: n); continue }
            re += "[^/]*"
        } else if c == "?" {
            re += "[^/]"
        } else {
            re += NSRegularExpression.escapedPattern(for: String(c))
        }
        i = muster.index(after: i)
    }
    re += "$"
    return pfad.range(of: re, options: [.regularExpression, .caseInsensitive]) != nil
}

/// „PATCH repos/*/*/git/refs/heads/main“ in Methode und Muster zerlegen. Nil = ungültig.
func regelEintrag(_ zeile: String) -> (methode: String, muster: String)? {
    let t = zeile.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
    guard t.count == 2 else { return nil }
    let m = t[0].uppercased()
    guard REGEL_METHODEN.contains(m) else { return nil }
    let muster = t[1].trimmingCharacters(in: .whitespaces)
    guard !muster.isEmpty else { return nil }
    return (m, muster.hasPrefix("/") ? String(muster.dropFirst()) : muster)
}

func regelPruefen(_ r: Regeln, anwendung: String, methode: String, pfad: String) -> Entscheidung {
    guard r.aktiv else { return .erlaubt }
    let m = methode.uppercased()
    switch modusFuer(r, anwendung: anwendung) {
    case .gesperrt: return .verboten("Dienst für diese Anwendung gesperrt")
    case .lesen: if !LESE_METHODEN.contains(m) { return .verboten("nur Lesen erlaubt, \(m) gesperrt") }
    case .alles: break
    }
    guard let p = pfadNormalisieren(pfad) else { return .verboten("Pfad nicht erlaubt (Kodierung oder ..)") }
    for zeile in r.gesperrt {
        // Ungültige Zeile sperrt alles: lieber zu streng als zu offen.
        guard let e = regelEintrag(zeile) else { return .verboten("Regel unlesbar: \(zeile)") }
        if (e.methode == "*" || e.methode == m), globPasst(e.muster, p) { return .verboten("Pfad gesperrt: \(zeile)") }
    }
    return .erlaubt
}

// MARK: - Selbsttest

func regelnSelbsttest() -> Int32 {
    var fehler = 0, gesamt = 0
    func pruefe(_ ok: Bool, _ text: String) {
        gesamt += 1
        if !ok { fehler += 1; print("FEHLER: \(text)") }
    }
    let github = Regeln(standard: .alles, anwendungen: ["Claude Code": .lesen, "python3": .gesperrt],
                        gesperrt: ["PATCH repos/*/*/git/refs/heads/main", "DELETE repos/**", "* admin/**"])
    func e(_ app: String, _ m: String, _ p: String) -> Entscheidung { regelPruefen(github, anwendung: app, methode: m, pfad: p) }

    pruefe(modusFuer(github, anwendung: "Claude Code · projekte/webshop") == .lesen, "Claude-Session aus Ordner A hat Modus lesen")
    pruefe(modusFuer(github, anwendung: "Claude Code · kunden/portal") == .lesen, "Claude-Session aus Ordner B hat Modus lesen")
    pruefe(modusFuer(github, anwendung: "claude code · x/y") == .lesen, "Groß- und Kleinschreibung egal")
    pruefe(modusFuer(github, anwendung: "python3 export.py") == .gesperrt, "python3 export.py gesperrt")
    pruefe(modusFuer(github, anwendung: "FancyBar") == .alles, "FancyBar Standard alles")
    pruefe(modusFuer(Regeln(standard: .alles, anwendungen: ["Claude": .gesperrt, "Claude Code": .lesen]), anwendung: "Claude Code · a/b") == .lesen, "längster Anfang gewinnt")

    pruefe(e("Claude Code · a/b", "GET", "user") == .erlaubt, "Claude darf GET")
    pruefe(e("Claude Code · a/b", "HEAD", "user") == .erlaubt, "Claude darf HEAD")
    pruefe(e("Claude Code · a/b", "get", "user") == .erlaubt, "Methode klein geschrieben")
    pruefe(e("Claude Code · a/b", "POST", "repos/x/y/issues") != .erlaubt, "Claude darf kein POST")
    pruefe(e("Claude Code · a/b", "PATCH", "repos/x/y/git/refs/heads/main") != .erlaubt, "Claude darf kein PATCH")
    pruefe(e("python3 export.py", "GET", "user") != .erlaubt, "python3 gesperrt auch für GET")
    pruefe(e("FancyBar", "POST", "repos/x/y/issues") == .erlaubt, "FancyBar darf POST")
    pruefe(e("FancyBar", "PATCH", "repos/x/y/git/refs/heads/main") != .erlaubt, "main-Schutz gilt für alle")
    pruefe(e("FancyBar", "PATCH", "repos/x/y/git/refs/heads/feature") == .erlaubt, "Feature-Branch bleibt erlaubt")
    pruefe(e("FancyBar", "GET", "repos/x/y/git/refs/heads/main") == .erlaubt, "main lesen bleibt erlaubt")
    pruefe(e("FancyBar", "DELETE", "repos/x/y") != .erlaubt, "DELETE repos/** gesperrt")
    pruefe(e("FancyBar", "DELETE", "repos/x/y/issues/comments/1") != .erlaubt, "DELETE tief verschachtelt gesperrt")
    pruefe(e("FancyBar", "GET", "admin/users") != .erlaubt, "* admin/** sperrt jede Methode")
    pruefe(e("FancyBar", "PATCH", "/repos/x/y/git/refs/heads/main") != .erlaubt, "führender Schrägstrich")
    pruefe(e("FancyBar", "PATCH", "repos//x//y/git/refs/heads/main") != .erlaubt, "doppelte Schrägstriche")
    pruefe(e("FancyBar", "PATCH", "repos/x/y/git/refs/heads/main?force=true") != .erlaubt, "Query ändert nichts")
    pruefe(e("FancyBar", "PATCH", "repos/x/y/git/refs/heads/%6Dain") != .erlaubt, "kodierter Buchstabe wird dekodiert, %6Dain ist main")
    pruefe(e("FancyBar", "PATCH", "repos/x/y/git/refs/heads/%256Dain") != .erlaubt, "doppelte Kodierung verboten")
    pruefe(e("FancyBar", "GET", "ADMIN/users") != .erlaubt, "Großbuchstaben umgehen das Muster nicht")
    pruefe(e("FancyBar", "PATCH", "repos/x/y/git/refs/heads/MAIN") != .erlaubt, "MAIN gleich main")
    pruefe(e("FancyBar", "GET", "repos/x/y/../../admin/users") != .erlaubt, "Punkt-Punkt verboten")
    pruefe(e("FancyBar", "GET", "repos/x/y/%2e%2e/admin") != .erlaubt, "kodierte Punkte verboten")
    pruefe(e("FancyBar", "GET", "repos/x%2Fy") != .erlaubt, "kodierter Schrägstrich verboten")
    pruefe(e("FancyBar", "GET", "repos\\x") != .erlaubt, "Backslash verboten")
    pruefe(e("FancyBar", "GET", "repos/x\ny") != .erlaubt, "Steuerzeichen verboten")

    pruefe(e("FancyBar", "PATCH", "repos/x/y/git/refs/heads/main#x") != .erlaubt, "Fragment # verboten")
    pruefe(e("FancyBar", "PATCH", "repos/x/y/git/refs/heads/main;a=b") != .erlaubt, "Pfadparameter ; verboten")
    pruefe(modusFuer(Regeln(standard: .alles, anwendungen: ["Claude Code": .alles, "claude code": .gesperrt]), anwendung: "Claude Code · a/b") == .gesperrt, "gleich lange Anfänge: strengster Modus")
    pruefe(modusFuer(Regeln(standard: .alles, anwendungen: ["claude code": .gesperrt, "Claude Code": .alles]), anwendung: "Claude Code · a/b") == .gesperrt, "Reihenfolge der Einträge ändert nichts")
    pruefe(Regeln.aus(["gesperrt": ["DELETE a", 1]]).aktiv && regelPruefen(Regeln.aus(["gesperrt": ["DELETE a", 1]]), anwendung: "x", methode: "GET", pfad: "b") != .erlaubt, "Nicht-Text in gesperrt sperrt alles")
    pruefe(regelPruefen(Regeln.aus(["gesperrt": "PATCH a"]), anwendung: "x", methode: "GET", pfad: "b") != .erlaubt, "gesperrt als Text statt Liste sperrt alles")
    pruefe(Regeln.aus(["anwendungen": ["Claude Code"]]).standard == .gesperrt, "anwendungen als Liste statt Objekt: Standard gesperrt")
    pruefe(regelPruefen(Regeln(), anwendung: "irgendwer", methode: "DELETE", pfad: "alles/../egal") == .erlaubt, "ohne Regeln unverändert")
    pruefe(regelPruefen(Regeln(standard: .gesperrt), anwendung: "x", methode: "GET", pfad: "a") != .erlaubt, "Standard gesperrt")
    pruefe(regelPruefen(Regeln(standard: .alles, gesperrt: ["KAPUTT"]), anwendung: "x", methode: "GET", pfad: "a") != .erlaubt, "ungültige Regelzeile sperrt")
    pruefe(regelPruefen(Regeln(standard: .alles, gesperrt: ["FOO a"]), anwendung: "x", methode: "GET", pfad: "a") != .erlaubt, "unbekannte Methode in Regel sperrt")

    pruefe(Modus.aus("lesn", vorgabe: .alles) == .gesperrt, "unbekannter Modus gilt als gesperrt")
    pruefe(Modus.aus(nil, vorgabe: .alles) == .alles, "fehlender Modus nimmt Vorgabe")
    pruefe(Regeln.aus(["standard": "unfug"]).standard == .gesperrt, "unbekannter Standard-Modus in Config gesperrt")
    pruefe(Regeln.aus(["anwendungen": ["x": "unfug"]]).anwendungen["x"] == .gesperrt, "unbekannter Anwendungs-Modus gesperrt")
    pruefe(Regeln.aus(nil) == Regeln(), "keine Regeln in Config")
    pruefe(Regeln.aus("unfug").standard == .gesperrt, "regeln als Text statt Objekt: gesperrt")
    pruefe(Regeln.aus(["standard": 5]).standard == .gesperrt, "standard als Zahl: gesperrt")
    pruefe(Regeln.aus(["standard": NSNull()]).standard == .gesperrt, "standard als null: gesperrt")
    let hin = Regeln.aus(github.json())
    pruefe(hin == github, "JSON Rundweg gleich")
    pruefe(globPasst("a/*/c", "a/b/c") && !globPasst("a/*/c", "a/b/x/c") && globPasst("a/**", "a/b/x/c") && globPasst("a/?", "a/b") && !globPasst("a/b", "a/bc"), "Glob-Grundfälle")
    pruefe(globPasst("a.b", "a.b") && !globPasst("a.b", "axb"), "Punkt im Muster ist wörtlich")

    print("\(gesamt - fehler)/\(gesamt) Regeltests ok")
    return fehler == 0 ? 0 : 3
}
