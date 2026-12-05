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

/// Hover-Zustand ohne @State: Das Macro-Plugin von SwiftUI fehlt in den Command-Line-Tools.
final class Ueber: ObservableObject {
    @Published var an = false
}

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
    var waechst = false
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
                .frame(maxHeight: waechst ? .infinity : nil, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: waechst ? .infinity : nil, alignment: .topLeading)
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
    var klein = false
    @Environment(\.isEnabled) private var aktiv

    func makeBody(configuration: Configuration) -> some View {
        let farbe: Color = art == .gefahr ? Farbe.rot : Farbe.cyan
        configuration.label
            .font(.system(size: klein ? 11 : 12, weight: .semibold))
            .tracking(0.4)
            .foregroundStyle(art == .primaer ? Farbe.grund : farbe)
            .padding(.horizontal, klein ? 10 : 16).padding(.vertical, klein ? 4 : 8)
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

/// Kleiner Schild-Knopf mit X: Freigabe widerrufen. Kein Text, kein Umbruch.
struct SchildKnopf: ButtonStyle {
    @Environment(\.isEnabled) private var aktiv
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Farbe.rot)
            .frame(width: 32, height: 28)
            .background(Abschraegung(ecke: 7).fill(Farbe.rot.opacity(configuration.isPressed ? 0.28 : 0.12)))
            .overlay(Abschraegung(ecke: 7).stroke(Farbe.rot.opacity(0.55), lineWidth: 1))
            .opacity(aktiv ? 1 : 0.35)
    }
}

/// Reihe, die bei Platzmangel in die nächste Zeile umbricht (Dienst-Chips).
struct Umbruch: Layout {
    var abstand: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let breite = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, zeile: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let g = s.sizeThatFits(.unspecified)
            if x > 0, x + g.width > breite { x = 0; y += zeile + abstand; zeile = 0 }
            x += g.width + abstand
            zeile = max(zeile, g.height)
            maxX = max(maxX, x - abstand)
        }
        return CGSize(width: maxX, height: y + zeile)
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, zeile: CGFloat = 0
        for s in subviews {
            let g = s.sizeThatFits(.unspecified)
            if x > b.minX, x + g.width > b.maxX { x = b.minX; y += zeile + abstand; zeile = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += g.width + abstand
            zeile = max(zeile, g.height)
        }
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

// MARK: - Illustration: Client, Proxy, API (Bild, ohne Bewegung)

struct MonitorBild: View {
    let u: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 7 * u).fill(Farbe.cyan.opacity(0.08))
                RoundedRectangle(cornerRadius: 7 * u).stroke(Farbe.cyan, lineWidth: 1.6 * u)
                Path { p in
                    p.move(to: CGPoint(x: 10 * u, y: 36 * u))
                    p.addLine(to: CGPoint(x: 22 * u, y: 26 * u))
                    p.addLine(to: CGPoint(x: 32 * u, y: 31 * u))
                    p.addLine(to: CGPoint(x: 46 * u, y: 16 * u))
                    p.addLine(to: CGPoint(x: 58 * u, y: 22 * u))
                }
                .stroke(Farbe.violett, style: StrokeStyle(lineWidth: 2 * u, lineCap: .round, lineJoin: .round))
                .frame(width: 68 * u, height: 48 * u, alignment: .topLeading)
            }
            .frame(width: 68 * u, height: 48 * u)
            .shadow(color: Farbe.cyan.opacity(0.35), radius: 8 * u)
            Rectangle().fill(Farbe.cyan.opacity(0.6)).frame(width: 6 * u, height: 8 * u)
            Capsule().fill(Farbe.cyan.opacity(0.6)).frame(width: 30 * u, height: 3 * u)
        }
    }
}

struct ServerBild: View {
    let u: CGFloat
    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 5 * u) {
                ForEach(0..<3, id: \.self) { i in
                    HStack(spacing: 5 * u) {
                        Circle().fill(i == 1 ? Farbe.gruen : Farbe.cyan).frame(width: 5 * u, height: 5 * u)
                            .shadow(color: i == 1 ? Farbe.gruen : Farbe.cyan, radius: 3 * u)
                        Circle().fill(Farbe.text2.opacity(0.6)).frame(width: 5 * u, height: 5 * u)
                        Spacer(minLength: 0)
                        Capsule().fill(Farbe.cyan.opacity(0.5)).frame(width: 22 * u, height: 3 * u)
                    }
                    .padding(.horizontal, 9 * u)
                    .frame(width: 78 * u, height: 24 * u)
                    .background(Abschraegung(ecke: 6 * u).fill(LinearGradient(colors: [Farbe.cyan.opacity(0.22), Farbe.violett.opacity(0.22)], startPoint: .leading, endPoint: .trailing)))
                    .overlay(Abschraegung(ecke: 6 * u).stroke(Farbe.cyan.opacity(0.85), lineWidth: 1.4 * u))
                }
            }
            .padding(.top, 16 * u)
            .shadow(color: Farbe.cyan.opacity(0.35), radius: 9 * u)
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 15 * u, weight: .semibold))
                .foregroundStyle(Farbe.grund)
                .frame(width: 30 * u, height: 30 * u)
                .background(Circle().fill(Farbe.cyan))
                .shadow(color: Farbe.cyan.opacity(0.8), radius: 9 * u)
                .offset(y: -2 * u)
        }
    }
}

struct GlobusBild: View {
    let u: CGFloat
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Farbe.violett.opacity(0.30), Farbe.violett.opacity(0.04)], center: .center, startRadius: 2, endRadius: 40 * u))
            Circle().stroke(Farbe.cyan, lineWidth: 1.6 * u)
            Ellipse().stroke(Farbe.cyan.opacity(0.7), lineWidth: 1.2 * u).frame(width: 36 * u)
            Ellipse().stroke(Farbe.cyan.opacity(0.7), lineWidth: 1.2 * u).frame(width: 12 * u)
            Rectangle().fill(Farbe.cyan.opacity(0.7)).frame(width: 70 * u, height: 1.2 * u)
            Path { p in
                p.move(to: CGPoint(x: 6 * u, y: 23 * u)); p.addLine(to: CGPoint(x: 64 * u, y: 23 * u))
                p.move(to: CGPoint(x: 6 * u, y: 47 * u)); p.addLine(to: CGPoint(x: 64 * u, y: 47 * u))
            }
            .stroke(Farbe.cyan.opacity(0.45), lineWidth: 1 * u)
            .frame(width: 70 * u, height: 70 * u, alignment: .topLeading)
        }
        .frame(width: 70 * u, height: 70 * u)
        .clipShape(Circle())
        .overlay(Circle().stroke(Farbe.cyan, lineWidth: 1.6 * u))
        .shadow(color: Farbe.cyan.opacity(0.4), radius: 9 * u)
    }
}

struct Verbinder: View {
    let u: CGFloat
    let text: String
    let farbe: Color

    var body: some View {
        VStack(spacing: 4 * u) {
            Text(text).font(.system(size: max(8, 10 * u), design: .monospaced)).foregroundStyle(farbe)
            Canvas { g, size in
                let y = size.height / 2
                var linie = Path()
                linie.move(to: CGPoint(x: 8 * u, y: y)); linie.addLine(to: CGPoint(x: size.width - 8 * u, y: y))
                g.stroke(linie, with: .color(farbe.opacity(0.8)), style: StrokeStyle(lineWidth: 1.5 * u, dash: [4 * u, 4 * u]))
                var rechts = Path()
                rechts.move(to: CGPoint(x: size.width, y: y))
                rechts.addLine(to: CGPoint(x: size.width - 9 * u, y: y - 5 * u))
                rechts.addLine(to: CGPoint(x: size.width - 9 * u, y: y + 5 * u))
                rechts.closeSubpath()
                g.fill(rechts, with: .color(farbe))
                var links = Path()
                links.move(to: CGPoint(x: 0, y: y))
                links.addLine(to: CGPoint(x: 9 * u, y: y - 5 * u))
                links.addLine(to: CGPoint(x: 9 * u, y: y + 5 * u))
                links.closeSubpath()
                g.fill(links, with: .color(farbe.opacity(0.55)))
            }
            .frame(height: 12 * u)
        }
        .frame(width: 98 * u)
    }
}

struct Illustration: View {
    var u: CGFloat = 1
    var beschriftung = true

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            teil(MonitorBild(u: u), "CLIENT", stark: false)
            Verbinder(u: u, text: "GET /github", farbe: Farbe.cyan).padding(.bottom, 24 * u)
            teil(ServerBild(u: u), "PROXY", stark: true)
            Verbinder(u: u, text: "Bearer ••••", farbe: Farbe.orange).padding(.bottom, 24 * u)
            teil(GlobusBild(u: u), "API", stark: false)
        }
    }

    func teil<V: View>(_ v: V, _ titel: String, stark: Bool) -> some View {
        VStack(spacing: 8 * u) {
            v.frame(height: 92 * u)
            if beschriftung {
                Text(titel).font(.system(size: max(8, 10 * u), weight: .semibold)).tracking(1.6)
                    .foregroundStyle(stark ? Farbe.cyan : Farbe.text2)
            }
        }
    }
}

// MARK: - Marke

struct Marke: View {
    var body: some View {
        Text("PX")
            .font(.system(size: 17, weight: .heavy, design: .rounded))
            .foregroundStyle(LinearGradient(colors: [Farbe.cyan, Farbe.violett], startPoint: .topLeading, endPoint: .bottomTrailing))
            .shadow(color: Farbe.cyan.opacity(0.6), radius: 5)
            .frame(width: 42, height: 42)
            .background(Abschraegung(ecke: 10).fill(LinearGradient(colors: [Color(hex: 0x17245B), Farbe.grund], startPoint: .top, endPoint: .bottom)))
            .overlay(Abschraegung(ecke: 10).stroke(Farbe.cyan.opacity(0.6), lineWidth: 1))
            .shadow(color: Farbe.violett.opacity(0.5), radius: 9)
    }
}
