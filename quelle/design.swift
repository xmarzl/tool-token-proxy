// Token-Proxy: Design-System der Oberfläche.
//
// Dunkel, technisch, wie ein Netzwerk-Werkzeug: tiefes Indigo, Cyan als Hauptakzent, Violett als zweiter.
// Eckige Karten mit Eckmarken (HUD), runde Eingabefelder, Monospace für alles Technische.
// Nur Darstellung. Keine Logik, keine Config, kein Passwortmanager.

import AppKit
import SwiftUI

// MARK: - Farben

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

enum Farbe {
    static let grund = Color(hex: 0x0A1024)
    static let grundNS = NSColor(srgbRed: 0x11 / 255, green: 0x1B / 255, blue: 0x42 / 255, alpha: 1)  // = grundOben, Titelleiste ohne Naht
    static let grundOben = Color(hex: 0x111B42)
    static let flaeche = Color(hex: 0x0F1A38)
    static let erhoeht = Color(hex: 0x16244D)
    static let linie = Color(hex: 0x27386B)
    static let cyan = Color(hex: 0x5EE0FF)
    static let violett = Color(hex: 0x8B6CFF)
    static let gruen = Color(hex: 0x3DDC97)
    static let orange = Color(hex: 0xFF9F43)
    static let rot = Color(hex: 0xFF5C7A)
    static let text = Color(hex: 0xE8EEFB)
    static let text2 = Color(hex: 0x8FA3C8)
    static let op = Color(hex: 0x4C8DFF)  // 1Password
    static let bw = Color(hex: 0x9D7BFF)  // Bitwarden
}

let MONO = Font.system(size: 12, design: .monospaced)

// MARK: - Formen

/// Rechteck mit abgeschrägten Ecken oben links und unten rechts, wie die Panels der HUD-Vorlage.
struct Abschraegung: Shape {
    var ecke: CGFloat = 10
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + ecke, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - ecke))
        p.addLine(to: CGPoint(x: r.maxX - ecke, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + ecke))
        p.closeSubpath()
        return p
    }
}

// MARK: - Hintergrund

struct Hintergrund: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Farbe.grundOben, Farbe.grund], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Farbe.violett.opacity(0.20), .clear], center: .topTrailing, startRadius: 10, endRadius: 520)
            RadialGradient(colors: [Farbe.cyan.opacity(0.10), .clear], center: .bottomLeading, startRadius: 10, endRadius: 460)
            Canvas { g, size in
                var p = Path()
                var x: CGFloat = 0
                while x <= size.width { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)); x += 36 }
                var y: CGFloat = 0
                while y <= size.height { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)); y += 36 }
                g.stroke(p, with: .color(Farbe.cyan.opacity(0.035)), lineWidth: 1)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Karte

struct Karte<Inhalt: View>: View {
    let titel: String
    var symbol: String? = nil
    var akzent: Color = Farbe.cyan
    @ViewBuilder var inhalt: () -> Inhalt

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let s = symbol { Image(systemName: s).font(.system(size: 11, weight: .semibold)).foregroundStyle(akzent) }
                Text(titel.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1.4).foregroundStyle(Farbe.text2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 10)
            VStack(alignment: .leading, spacing: 10) { inhalt() }
                .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Abschraegung(ecke: 12).fill(Farbe.flaeche.opacity(0.92)))
        .overlay(Abschraegung(ecke: 12).stroke(Farbe.linie, lineWidth: 1))
        .overlay(alignment: .topLeading) { Eckmarke(farbe: akzent) }
    }
}

/// Kleine Winkelmarke in der abgeschrägten Ecke.
struct Eckmarke: View {
    let farbe: Color
    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 12, y: 0))
            p.addLine(to: CGPoint(x: 0, y: 12))
        }
        .stroke(farbe, lineWidth: 2)
        .shadow(color: farbe.opacity(0.8), radius: 4)
        .frame(width: 14, height: 14)
    }
}

// MARK: - Felder

struct Eingabe: View {
    let titel: String
    @Binding var text: String
    var prompt = ""
    var mono = false
    var geheim = false
    var breite: CGFloat? = nil
    @FocusState private var fokus: Bool

    var body: some View {
        HStack(spacing: 12) {
            if !titel.isEmpty {
                Text(titel).font(.system(size: 12)).foregroundStyle(Farbe.text2).frame(width: 128, alignment: .leading)
            }
            Group {
                if geheim {
                    SecureField("", text: $text, prompt: Text(prompt).foregroundColor(Farbe.text2.opacity(0.5)))
                } else {
                    TextField("", text: $text, prompt: Text(prompt).foregroundColor(Farbe.text2.opacity(0.5)))
                }
            }
            .textFieldStyle(.plain)
            .font(mono ? MONO : .system(size: 13))
            .foregroundStyle(Farbe.text)
            .focused($fokus)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .frame(maxWidth: breite ?? .infinity)
            .background(RoundedRectangle(cornerRadius: 7).fill(Farbe.grund.opacity(0.85)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(fokus ? Farbe.cyan : Farbe.linie, lineWidth: 1))
            .shadow(color: fokus ? Farbe.cyan.opacity(0.35) : .clear, radius: 5)
        }
    }
}

struct SchalterStil: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label.font(.system(size: 13)).foregroundStyle(Farbe.text)
                Spacer(minLength: 12)
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule().fill(configuration.isOn ? Farbe.cyan : Farbe.erhoeht)
                        .overlay(Capsule().stroke(configuration.isOn ? Farbe.cyan : Farbe.linie, lineWidth: 1))
                        .shadow(color: configuration.isOn ? Farbe.cyan.opacity(0.5) : .clear, radius: 5)
                    Circle().fill(configuration.isOn ? Farbe.grund : Farbe.text2).frame(width: 16, height: 16).padding(3)
                }
                .frame(width: 40, height: 22)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Knöpfe

enum KnopfArt { case primaer, sekundaer, gefahr }

struct KnopfStil: ButtonStyle {
    var art: KnopfArt = .sekundaer
    @Environment(\.isEnabled) private var aktiv

    func makeBody(configuration: Configuration) -> some View {
        let farbe: Color = art == .gefahr ? Farbe.rot : Farbe.cyan
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(art == .primaer ? Farbe.grund : farbe)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Abschraegung(ecke: 7).fill(art == .primaer ? farbe : farbe.opacity(configuration.isPressed ? 0.22 : 0.10)))
            .overlay(Abschraegung(ecke: 7).stroke(farbe.opacity(art == .primaer ? 0 : 0.55), lineWidth: 1))
            .shadow(color: art == .primaer && aktiv ? farbe.opacity(0.45) : .clear, radius: 8)
            .opacity(aktiv ? (configuration.isPressed ? 0.8 : 1) : 0.35)
    }
}

struct QuadratKnopf: ButtonStyle {
    @Environment(\.isEnabled) private var aktiv
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(Farbe.cyan)
            .frame(width: 28, height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(Farbe.cyan.opacity(configuration.isPressed ? 0.22 : 0.10)))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Farbe.cyan.opacity(0.45), lineWidth: 1))
            .opacity(aktiv ? 1 : 0.3)
    }
}

// MARK: - Status

struct Chip: View {
    let text: String
    var farbe: Color = Farbe.cyan
    var punkt = true

    var body: some View {
        HStack(spacing: 6) {
            if punkt { Circle().fill(farbe).frame(width: 6, height: 6).shadow(color: farbe, radius: 3) }
            Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(farbe)
        }
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Capsule().fill(farbe.opacity(0.10)))
        .overlay(Capsule().stroke(farbe.opacity(0.40), lineWidth: 1))
    }
}

struct TabLeiste: View {
    @Binding var auswahl: Int
    let eintraege: [(symbol: String, titel: String)]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(eintraege.enumerated()), id: \.offset) { i, e in
                Button { auswahl = i } label: {
                    HStack(spacing: 7) {
                        Image(systemName: e.symbol).font(.system(size: 12, weight: .semibold))
                        Text(e.titel.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(1.3)
                    }
                    .foregroundStyle(auswahl == i ? Farbe.cyan : Farbe.text2)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(auswahl == i ? Farbe.cyan : Color.clear).frame(height: 2)
                            .shadow(color: Farbe.cyan.opacity(0.9), radius: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Fluss: Client, Proxy, API

struct Datenpunkt: View {
    var versatz: Double = 0
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            Canvas { g, size in
                let y = size.height / 2
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: size.width, y: y))
                g.stroke(p, with: .color(Farbe.linie), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                let t = ctx.date.timeIntervalSinceReferenceDate * 0.55 + versatz
                let x = size.width * (t - t.rounded(.down))
                g.fill(Path(ellipseIn: CGRect(x: x - 7, y: y - 7, width: 14, height: 14)), with: .color(Farbe.cyan.opacity(0.18)))
                g.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(Farbe.cyan))
            }
        }
        .frame(height: 16)
    }
}

struct Knoten: View {
    let symbol: String
    let titel: String
    var stark = false

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(stark ? Farbe.grund : Farbe.cyan)
                .frame(width: 42, height: 42)
                .background(Abschraegung(ecke: 9).fill(stark ? Farbe.cyan : Farbe.cyan.opacity(0.08)))
                .overlay(Abschraegung(ecke: 9).stroke(Farbe.cyan.opacity(stark ? 0 : 0.5), lineWidth: 1))
                .shadow(color: Farbe.cyan.opacity(stark ? 0.55 : 0), radius: 10)
            Text(titel).font(.system(size: 9, weight: .semibold)).tracking(1.4).foregroundStyle(stark ? Farbe.cyan : Farbe.text2)
        }
    }
}

struct Fluss: View {
    var body: some View {
        HStack(spacing: 6) {
            Knoten(symbol: "desktopcomputer", titel: "CLIENT")
            Datenpunkt(versatz: 0).frame(width: 52).padding(.bottom, 16)
            Knoten(symbol: "lock.shield.fill", titel: "PROXY", stark: true)
            Datenpunkt(versatz: 0.5).frame(width: 52).padding(.bottom, 16)
            Knoten(symbol: "globe", titel: "API")
        }
    }
}

// MARK: - Marke

struct Marke: View {
    var body: some View {
        Text("PX")
            .font(.system(size: 16, weight: .heavy, design: .rounded))
            .foregroundStyle(Farbe.grund)
            .frame(width: 40, height: 40)
            .background(Abschraegung(ecke: 10).fill(LinearGradient(colors: [Farbe.cyan, Farbe.violett], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .shadow(color: Farbe.violett.opacity(0.6), radius: 9)
    }
}
