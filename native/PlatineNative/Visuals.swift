// Visuels du prototype en natif : ambiances « grainy aura » (Thermique / Chrome),
// grain de pellicule 24 i/s, CD (reflets arc-en-ciel fixes + impression qui tourne).
import SwiftUI
import UIKit

func hsl(_ h: Double, _ s: Double, _ l: Double, _ a: Double = 1) -> Color {
    let hh = (h.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
    let ss = s / 100, ll = l / 100
    let v = ll + ss * min(ll, 1 - ll)
    let sv = v == 0 ? 0 : 2 * (1 - ll / v)
    return Color(hue: hh, saturation: sv, brightness: v, opacity: a)
}

// MARK: - Ambiances
struct Ambiance: Equatable {
    enum Style: String { case thermique, chrome, cover }
    var style: Style
    var o: Double                        // décalage de teinte
    var coverCols: [Color] = []
    var base: Color {
        switch style {
        case .thermique: return Theme.bg
        case .chrome: return hsl(252 + o, 40, 15)
        case .cover: return coverCols.first ?? Theme.bg
        }
    }
    var title: Color { style == .thermique ? Theme.main : .white }
    var sub: Color { style == .thermique ? Theme.mainSub : Color(red: 0.89, green: 0.86, blue: 1) }
    var play: Color { title }
    var playFg: Color { style == .thermique ? Theme.bg : base }
    /// bande arc-en-ciel (Thermique)
    var band: [Gradient.Stop] {
        [.init(color: hsl(193 + o, 100, 89), location: 0.12), .init(color: hsl(242 + o, 100, 76), location: 0.22),
         .init(color: hsl(5 + o, 100, 64), location: 0.32), .init(color: hsl(113 + o, 45, 42), location: 0.42),
         .init(color: hsl(247 + o, 100, 71), location: 0.52), .init(color: base.opacity(0), location: 0.68)]
    }
    /// trois nappes de lumière qui se baladent (mélange « écran »)
    var blobs: [Color] {
        switch style {
        case .thermique: return [hsl(242 + o, 100, 66, 0.42), hsl(5 + o, 100, 60, 0.34), hsl(170 + o, 70, 50, 0.3)]
        case .chrome: return [hsl(330 + o, 100, 66, 0.5), hsl(197 + o, 100, 58, 0.48), hsl(30 + o, 100, 64, 0.4)]
        case .cover:
            let c = coverCols.dropFirst()
            return c.count >= 3 ? Array(c.prefix(3)).map { $0.opacity(0.55) } : [hsl(242, 100, 66, 0.4), hsl(5, 100, 60, 0.34), hsl(170, 70, 50, 0.3)]
        }
    }

    static let chromeOffsets: [Double] = [-110, -55, -22, 0, 45, 85, 140]
    /// Ambiance tirée au hasard (mais toujours la même) pour un projet
    static func forKey(_ key: String) -> Ambiance {
        var h: UInt64 = 1469598103934665603
        for b in key.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let pick = Prefs.shared.amb          // Paramètres : Aléatoire, Thermique ou Chrome
        let thermique = pick == "thermique" || (pick != "chrome" && h % 2 == 0)
        if thermique { return Ambiance(style: .thermique, o: Double(Int(h >> 8 % 31)) - 15) }
        return Ambiance(style: .chrome, o: chromeOffsets[Int((h >> 16) % 7)] + Double(Int((h >> 24) % 11)) - 5)
    }
    static func fromCover(_ img: UIImage) -> Ambiance? {
        let cols = img.vividColors()
        guard cols.count >= 4 else { return nil }
        return Ambiance(style: .cover, o: 0, coverCols: cols)
    }
}

/// Une étape d'animation façon @keyframes de la V1 : décalage (en vmin), rotation, échelle
struct Pose { var x = 0.0, y = 0.0, rot = 0.0, scale = 1.0 }
/// Valeur au temps t d'une animation en boucle de `period` secondes (ease-in-out entre les étapes, comme le CSS)
func keyframes(_ t: Double, _ period: Double, _ steps: [(Double, Pose)], alternate: Bool = false, delay: Double = 0) -> Pose {
    var u = ((t + delay) / period).truncatingRemainder(dividingBy: alternate ? 2 : 1)
    if alternate && u > 1 { u = 2 - u }
    var i = 0
    while i < steps.count - 2 && u > steps[i + 1].0 { i += 1 }
    let (u0, a) = steps[i], (u1, b) = steps[i + 1]
    let k = 0.5 - 0.5 * cos(.pi * min(1, max(0, (u - u0) / max(1e-6, u1 - u0))))
    return Pose(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k, rot: a.rot + (b.rot - a.rot) * k, scale: a.scale + (b.scale - a.scale) * k)
}

/// Fond vivant du lecteur, repris de la V1 : grandes nappes qui dérivent, tournent et respirent,
/// trois calques de couleur en mode « Écran » qui errent au hasard (là où ils se croisent, les couleurs se mélangent).
struct AuraBackground: View {
    var amb: Ambiance
    var playing: Bool = true

    // mêmes animations que la V1 (ambDriftA/B pour Thermique, ambFloatC/D pour Chrome)
    static let driftA: [(Double, Pose)] = [(0, Pose()), (0.33, Pose(x: 7, y: 3, rot: 6, scale: 1.06)), (0.66, Pose(x: -6, y: 2, rot: -5, scale: 0.97)), (1, Pose())]
    static let driftB: [(Double, Pose)] = [(0, Pose()), (0.4, Pose(x: -8, y: -3, rot: -7, scale: 1.05)), (0.75, Pose(x: 5, y: -1, rot: 4, scale: 0.98)), (1, Pose())]
    static let floatC: [(Double, Pose)] = [(0, Pose(x: -22, y: -18)), (0.25, Pose(x: 18, y: -6, scale: 1.15)), (0.5, Pose(x: 10, y: 24, scale: 0.9)), (0.75, Pose(x: -16, y: 14, scale: 1.1)), (1, Pose(x: -22, y: -18))]
    static let floatD: [(Double, Pose)] = [(0, Pose(x: 20, y: 16, scale: 1.05)), (0.3, Pose(x: -18, y: 10, scale: 0.92)), (0.6, Pose(x: -8, y: -22, scale: 1.12)), (0.8, Pose(x: 14, y: -8)), (1, Pose(x: 20, y: 16, scale: 1.05))]
    /// chemins « au hasard » des trois calques (7 étapes, 27 à 43 s, aller-retour), tirés une fois pour toutes
    static let wander: [(period: Double, delay: Double, steps: [(Double, Pose)])] = (0..<3).map { i in
        var seed = UInt64(0x9E3779B97F4A7C15) &* UInt64(i + 1)
        func r(_ a: Double, _ b: Double) -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return a + Double(seed >> 11) / Double(1 << 53) * (b - a)
        }
        let steps = (0..<7).map { k in (Double(k) / 6, Pose(x: r(-34, 34), y: r(-40, 40), scale: r(0.75, 1.35))) }
        return (r(27, 43), r(0, 20), steps)
    }

    var body: some View {
        GeometryReader { g in
            // dérives très lentes (13 à 43 s) : 30 i/s suffisent, l'œil ne voit pas la différence
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { ctx in
                AuraScene(amb: amb, t: ctx.date.timeIntervalSinceReferenceDate, w: g.size.width, h: g.size.height)
                    .drawingGroup()
            }
        }
        .ignoresSafeArea()
    }
}

/// Une image du fond vivant au temps t (aussi utilisée pour l'export vidéo)
struct AuraScene: View {
    var amb: Ambiance
    var t: Double
    var w: CGFloat
    var h: CGFloat
    var body: some View {
        let m = min(w, h) / 100   // 1 vmin
        ZStack {
            amb.base
            if amb.style == .chrome {
                chromeBg(amb.o)
                // un second dégradé, décalé, apparaît et disparaît très lentement
                chromeBg(amb.o + 18).opacity(0.85 * (0.5 - 0.5 * cos(2 * .pi * t / 23)))
                let a = keyframes(t, 20.5, AuraBackground.floatC), b = keyframes(t, 17.5, AuraBackground.floatD)
                blob(hsl(252 + amb.o, 100, 83, 0.4), w: 125 * m, h: 125 * m)
                    .scaleEffect(a.scale).position(x: w / 2 + a.x * m, y: 0.52 * h + 62.5 * m + a.y * m)
                blob(hsl(285 + amb.o, 90, 68, 0.38), w: 88 * m, h: 68 * m)
                    .scaleEffect(b.scale).position(x: w / 2 - 41 * m + b.x * m, y: 0.94 * h - 34 * m + b.y * m)
            } else {
                // deux grandes bandes arc-en-ciel, en haut et en bas, bien plus larges que l'écran
                let a = keyframes(t, 13, AuraBackground.driftA), b = keyframes(t, 15.5, AuraBackground.driftB)
                band(w: 205 * m, h: 150 * m)
                    .scaleEffect(a.scale).rotationEffect(.degrees(a.rot))
                    .position(x: w / 2 + a.x * m, y: -37 * m + a.y * m)
                band(w: 215 * m, h: 155 * m)
                    .scaleEffect(b.scale).rotationEffect(.degrees(b.rot))
                    .position(x: w / 2 + b.x * m, y: h + 37.5 * m + b.y * m)
            }
            ForEach(0..<3, id: \.self) { i in
                let c = amb.blobs[i], wd = AuraBackground.wander[i]
                let p = keyframes(t, wd.period, wd.steps, alternate: true, delay: wd.delay)
                Rectangle().fill(RadialGradient(stops: [.init(color: c, location: 0), .init(color: c.opacity(0.55), location: 0.32), .init(color: c.opacity(0), location: 0.66)],
                                                center: .center, startRadius: 0, endRadius: 84.85 * m))
                    .frame(width: 120 * m, height: 120 * m)
                    .scaleEffect(p.scale)
                    .position(x: w / 2 + p.x * m, y: 0.46 * h + p.y * m)
                    .blendMode(.screen)
            }
        }
        .frame(width: w, height: h)
    }

    /// bande arc-en-ciel en ellipse (dégradé « farthest-corner » du CSS : rayon = demi-côté × √2)
    private func band(w: CGFloat, h: CGFloat) -> some View {
        Rectangle().fill(EllipticalGradient(stops: amb.band, center: .center, startRadiusFraction: 0, endRadiusFraction: 0.7071))
            .frame(width: w, height: h)
    }
    /// nappe ronde ou ovale qui s'éteint à 70 %
    private func blob(_ c: Color, w: CGFloat, h: CGFloat) -> some View {
        Rectangle().fill(EllipticalGradient(stops: [.init(color: c, location: 0), .init(color: c.opacity(0), location: 0.7)],
                                            center: .center, startRadiusFraction: 0, endRadiusFraction: 0.7071))
            .frame(width: w, height: h)
    }
    private func chromeBg(_ o: Double) -> some View {
        LinearGradient(stops: [
            .init(color: hsl(252 + o, 40, 15), location: 0), .init(color: hsl(247 + o, 62, 48), location: 0.24),
            .init(color: hsl(249 + o, 55, 54), location: 0.45), .init(color: hsl(205 + o, 28, 46), location: 0.6),
            .init(color: hsl(262 + o, 60, 52), location: 0.8), .init(color: hsl(252 + o, 40, 15), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Grain (24 images / seconde)
struct Grain: View {
    var opacity: Double = 0.10
    /// le grain bouge (24 i/s) seulement pendant la lecture ; sinon il reste fixe
    var animated = false
    static let tile: UIImage = {
        let s = 192
        var px = [UInt8](repeating: 255, count: s * s * 4)
        var seed: UInt32 = 12345
        for i in stride(from: 0, to: px.count, by: 4) {
            seed = seed &* 1664525 &+ 1013904223
            let g = UInt8(truncatingIfNeeded: seed >> 24)
            px[i] = g; px[i + 1] = g; px[i + 2] = g
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: &px, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s * 4, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        return UIImage(cgImage: ctx.makeImage()!)
    }()
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: !animated)) { ctx in
            let k = Int(ctx.date.timeIntervalSinceReferenceDate * 24) % 8
            Image(uiImage: Self.tile).resizable(resizingMode: .tile)
                .offset(x: CGFloat((k * 61) % 192) - 96, y: CGFloat((k * 113) % 192) - 96)
                .padding(-110)
        }
        .blendMode(.overlay)
        .opacity(opacity)
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

// MARK: - CD : partie fixe (la lumière ne tourne pas avec le disque)
struct DiscBase: View {
    /// argent neutre, sans arc-en-ciel dessiné (l'effet expérimental le calcule)
    var plain = false
    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            var disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            let hole = r * 0.102                     // même trou que le prototype (masque 7,4 % du coin)
            disc.addEllipse(in: CGRect(x: c.x - hole, y: c.y - hole, width: 2 * hole, height: 2 * hole))
            let hex = { (v: UInt32) in Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
            let stops: [(UInt32, Double)] = [(0xc9cdd5, 0), (0xc9a8ff, 16), (0x7fe3ff, 28), (0x9cf5a0, 38), (0xfff08a, 48), (0xff9ccc, 60), (0xcdd0d8, 78), (0xeceef2, 128),
                                             (0xc9cdd5, 180), (0xc9a8ff, 196), (0x7fe3ff, 208), (0x9cf5a0, 218), (0xfff08a, 228), (0xff9ccc, 240), (0xcdd0d8, 258), (0xeceef2, 308), (0xc9cdd5, 360)]
            let g = Gradient(stops: stops.map { .init(color: hex($0.0), location: $0.1 / 360) })
            // « from 25deg » en CSS = 25° depuis le haut ; en SwiftUI l'angle 0 est à droite
            if plain {
                let silver: [(UInt32, Double)] = [(0xd4d7de, 0), (0xb9bdc6, 40), (0xe9ebef, 95), (0xc7cad2, 150), (0xd4d7de, 180), (0xb9bdc6, 220), (0xe9ebef, 275), (0xc7cad2, 330), (0xd4d7de, 360)]
                let gs = Gradient(stops: silver.map { .init(color: hex($0.0), location: $0.1 / 360) })
                ctx.fill(disc, with: .conicGradient(gs, center: c, angle: .degrees(25 - 90)), style: FillStyle(eoFill: true))
            } else {
            ctx.fill(disc, with: .conicGradient(g, center: c, angle: .degrees(25 - 90)), style: FillStyle(eoFill: true))
            let band = Gradient(stops: [
                .init(color: .white.opacity(0), location: 0.10), .init(color: Color(red: 1, green: 0.47, blue: 0.86).opacity(0.3), location: 0.13),
                .init(color: Color(red: 0.47, green: 0.9, blue: 1).opacity(0.3), location: 0.16), .init(color: Color(red: 1, green: 0.94, blue: 0.55).opacity(0.3), location: 0.19),
                .init(color: .white.opacity(0), location: 0.23), .init(color: .white.opacity(0), location: 0.60),
                .init(color: Color(red: 1, green: 0.47, blue: 0.86).opacity(0.24), location: 0.63), .init(color: Color(red: 0.47, green: 0.9, blue: 1).opacity(0.24), location: 0.66),
                .init(color: Color(red: 1, green: 0.94, blue: 0.55).opacity(0.24), location: 0.69), .init(color: .white.opacity(0), location: 0.73),
            ])
            ctx.fill(disc, with: .conicGradient(band, center: c, angle: .degrees(115 - 90)), style: FillStyle(eoFill: true))
            }
            // sillons : 1 pt clair / 1 pt sombre, comme le repeating-radial-gradient du prototype
            var light = Path(), dark = Path()
            var rr = hole + 0.5
            while rr < r - 0.5 {
                light.addEllipse(in: CGRect(x: c.x - rr, y: c.y - rr, width: 2 * rr, height: 2 * rr))
                let rd = rr + 1
                if rd < r { dark.addEllipse(in: CGRect(x: c.x - rd, y: c.y - rd, width: 2 * rd, height: 2 * rd)) }
                rr += 2
            }
            ctx.stroke(light, with: .color(.white.opacity(0.07)), lineWidth: 1)
            ctx.stroke(dark, with: .color(.black.opacity(0.035)), lineWidth: 1)
        }
    }
}

// MARK: - CD : reflets fixes par-dessus (moyeu transparent + lumière en diagonale)
struct DiscSheen: View {
    var body: some View {
        GeometryReader { g in
            let d = min(g.size.width, g.size.height)
            let R = d / 2 * 1.41421                   // « farthest-corner » du CSS
            let hub = Color(red: 225 / 255, green: 230 / 255, blue: 240 / 255)
            let ring = Color(red: 205 / 255, green: 210 / 255, blue: 222 / 255)
            let edge = Color(red: 110 / 255, green: 115 / 255, blue: 135 / 255)
            ZStack {
                Circle().fill(RadialGradient(stops: [
                    .init(color: hub.opacity(0.5), location: 0), .init(color: hub.opacity(0.5), location: 0.136),
                    .init(color: .white.opacity(0.75), location: 0.14),
                    .init(color: ring.opacity(0.32), location: 0.146), .init(color: ring.opacity(0.32), location: 0.206),
                    .init(color: edge.opacity(0.55), location: 0.21), .init(color: edge.opacity(0), location: 0.218),
                ], center: .center, startRadius: 0, endRadius: R))
                // linear-gradient(140deg, …)
                Circle().fill(LinearGradient(stops: [
                    .init(color: .white.opacity(0.42), location: 0), .init(color: .white.opacity(0), location: 0.36),
                    .init(color: .white.opacity(0), location: 0.64), .init(color: .white.opacity(0.16), location: 1),
                ], startPoint: UnitPoint(x: 0.047, y: -0.040), endPoint: UnitPoint(x: 0.953, y: 1.040)))
            }
            .frame(width: d, height: d)
        }
    }
}

/// Parties fixes du disque rendues une seule fois en image (au lieu d'être redessinées à chaque image)
@MainActor enum DiscArt {
    private static var cache: [String: UIImage] = [:]
    static func base(_ d: CGFloat) -> UIImage { render("b\(Int(d))") { DiscBase().frame(width: d, height: d) } }
    static func plainBase(_ d: CGFloat) -> UIImage { render("p\(Int(d))") { DiscBase(plain: true).frame(width: d, height: d) } }
    static func sheen(_ d: CGFloat) -> UIImage { render("s\(Int(d))") { DiscSheen().frame(width: d, height: d) } }
    /// Ombre portée sous le disque (sans remplir le trou central)
    static let shadowPad: CGFloat = 100
    static func shadow(_ d: CGFloat) -> UIImage {
        render("o\(Int(d))") {
            ZStack {
                Circle().fill(.black).frame(width: d * 0.98, height: d * 0.98)
                    .shadow(color: .black.opacity(0.55), radius: 25, y: 24)
                Circle().fill(.black).frame(width: d * 0.98, height: d * 0.98).blendMode(.destinationOut)
            }
            .compositingGroup()
            .frame(width: d + 2 * shadowPad, height: d + 2 * shadowPad)
        }
    }
    private static func render<V: View>(_ key: String, _ v: () -> V) -> UIImage {
        if let i = cache[key] { return i }
        let r = ImageRenderer(content: v())
        r.scale = 3
        let i = r.uiImage ?? UIImage()
        cache[key] = i
        return i
    }
}

// MARK: - CD : impression (tourne avec le disque) — rendue une fois en image
enum DiscPrint {
    private static var cache: [String: UIImage] = [:]

    @MainActor static func image(title: String, artist: String, bpm: Double?, year: Int, cover: UIImage?, coverKey: String, file: String = "") -> UIImage {
        let genetic = GeneticLogo.mentioned(in: [artist, title, file])
        let key = "\(title)|\(artist)|\(bpm ?? 0)|\(year)|\(coverKey)|\(genetic)"
        if let i = cache[key] { return i }
        let r = ImageRenderer(content: PrintView(title: title, artist: artist, bpm: bpm, year: year, cover: cover, genetic: genetic).frame(width: 552, height: 552))
        r.scale = 2
        let img = r.uiImage ?? UIImage()
        cache[key] = img
        return img
    }

    struct PrintView: View {
        let title: String, artist: String, bpm: Double?, year: Int
        let cover: UIImage?
        let genetic: Bool
        var body: some View {
            ZStack {
                if let cover {
                    // CD imprimé : la pochette couvre le disque (moyeu laissé nu)
                    // comme le prototype : pochette à 112 %, moyeu transparent jusqu'à ~30 % du rayon, grain imprimé
                    ZStack {
                        Image(uiImage: cover).resizable().scaledToFill()
                            .frame(width: 552 * 0.952, height: 552 * 0.952)
                            .scaleEffect(1.12)
                        Image(uiImage: Grain.tile).resizable(resizingMode: .tile)
                            .blendMode(.overlay).opacity(0.42)
                    }
                    .frame(width: 552 * 0.952, height: 552 * 0.952)
                    .clipShape(Circle())
                    .mask(RadialGradient(stops: [.init(color: .clear, location: 0.319), .init(color: .black, location: 0.325)],
                                         center: .center, startRadius: 0, endRadius: 552 * 0.476))
                    .compositingGroup()
                }
                Canvas { ctx, size in draw(&ctx, size) }
            }
            .frame(width: 552, height: 552)
        }

        func draw(_ ctx: inout GraphicsContext, _ size: CGSize) {
            let k = size.width / 276                      // mêmes mesures que le SVG du prototype (276 × 276)
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let printed = cover != nil
            let blank = Color(red: 34 / 255, green: 36 / 255, blue: 52 / 255)
            let ink: Color = printed ? .white.opacity(0.94) : blank.opacity(0.72)
            if printed { ctx.addFilter(.shadow(color: .black.opacity(0.55), radius: 1.2 * k / 2)) }
            let A = artist.uppercased(), T = title.uppercased()
            var hub = "\(A) · \(T)\(bpm.map { " · \(Int($0.rounded())) BPM" } ?? "") · PLATINE · "
            let hubR = (printed ? 50.0 : 46.0) * k, rimR = (printed ? 119.0 : 131.0) * k
            let hubMax = Int(hubR * 2 * .pi / (6.4 * k))
            if hub.count > hubMax { hub = String(hub.prefix(hubMax - 4)) + "… · " }
            arc(&ctx, hub, center: c, radius: hubR, size: 7.5 * k, weight: .semibold, color: ink, fill: true)
            if !printed {
                let fs = title.count <= 10 ? 17.0 : max(9, 17 - Double(title.count - 10) * 0.55)
                arc(&ctx, title, center: c, radius: 96 * k, size: fs * k, weight: .heavy, color: blank.opacity(0.72), fill: false, wide: true)
            }
            let rim = "℗ © \(year) \(A) · TOUS DROITS DU PRODUCTEUR ET DE L'AUTEUR RÉSERVÉS · REPRODUCTION, LOCATION, PRÊT ET DIFFUSION INTERDITS · LOOPS ONLY · LISTEN LOUD · MADE IN FRANCE · "
            arc(&ctx, rim, center: c, radius: rimR, size: 4.7 * k, weight: .semibold, color: printed ? ink : blank.opacity(0.58), fill: true)
            // logos
            loopDisc(&ctx, CGRect(x: (printed ? 196 : 202) * k, y: 147.5 * k, width: (printed ? 54 : 56) * k, height: 19.5 * k), ink)
            lll(&ctx, CGRect(x: (printed ? 44 : 40) * k, y: 148 * k, width: 34 * k, height: 17.9 * k), ink)
            if genetic { geneticLogo(&ctx, CGPoint(x: c.x, y: (printed ? 224 : 226) * k), width: 68 * k, ink) }
        }

        /// Texte posé sur un cercle (départ en haut, sens des aiguilles) ; `fill` étire sur tout le tour, sinon centré en haut
        func arc(_ ctx: inout GraphicsContext, _ s: String, center c: CGPoint, radius r: CGFloat, size: CGFloat, weight: Font.Weight, color: Color, fill: Bool, wide: Bool = false) {
            let chars = Array(s)
            var font = Font.system(size: size, weight: weight)
            if wide { font = font.width(.expanded) }
            let glyphs = chars.map { ctx.resolve(Text(String($0)).font(font).foregroundStyle(color)) }
            let widths = glyphs.map { $0.measure(in: CGSize(width: 1000, height: 1000)).width }
            let total = widths.reduce(0, +)
            let circ = 2 * .pi * r
            let gap = fill ? max(0, (circ - total) / CGFloat(chars.count)) : size * 0.06
            let span = total + gap * CGFloat(chars.count)
            var pos: CGFloat = fill ? 0 : -span / 2
            for (i, g) in glyphs.enumerated() {
                let mid = pos + widths[i] / 2
                let ang = Double(mid / r)          // radians depuis le haut, sens horaire
                var cx = ctx
                cx.translateBy(x: c.x + r * CGFloat(sin(ang)), y: c.y - r * CGFloat(cos(ang)))
                cx.rotate(by: .radians(ang))
                cx.draw(g, at: .zero, anchor: .bottom)
                pos += widths[i] + gap
            }
        }

        /// Logo « LOOP DISC · DIGITAL · BEATS » (parodie, inventé) : même dessin que la V1,
        /// les deux O de LOOP forment un ∞ penché
        func loopDisc(_ ctx: inout GraphicsContext, _ rect: CGRect, _ col: Color) {
            let s = rect.width / 260
            var cx = ctx
            cx.translateBy(x: rect.minX, y: rect.minY); cx.scaleBy(x: s, y: s)
            cx.stroke(Path(roundedRect: CGRect(x: 3, y: 3, width: 254, height: 86), cornerRadius: 16), with: .color(col), lineWidth: 3.4)
            cx.stroke(Path(ellipseIn: CGRect(x: 19, y: 19, width: 54, height: 54)), with: .color(col), lineWidth: 5)
            cx.fill(Path(ellipseIn: CGRect(x: 38.5, y: 38.5, width: 15, height: 15)), with: .color(col))
            // reflet sur le petit disque
            var glint = Path()
            glint.addArc(center: CGPoint(x: 46, y: 46), radius: 23, startAngle: .degrees(217.4), endAngle: .degrees(293.2), clockwise: false)
            cx.stroke(glint, with: .color(col.opacity(0.45)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            let big = Font.system(size: 24, weight: .heavy).width(.expanded)
            fit(&cx, "L", big, col, x: 84, y: 50, width: 16, slant: true)
            fit(&cx, "P", big, col, x: 147, y: 50, width: 17, slant: true)
            fit(&cx, "DISC", big, col, x: 174, y: 50, width: 70, slant: true)
            fit(&cx, "DIGITAL · BEATS", .system(size: 10, weight: .bold), col, x: 85, y: 74, width: 128, kerning: 3)
            // ∞ : translate(124 41) skewX(-12)
            var inf = Path()
            inf.move(to: .zero)
            inf.addCurve(to: CGPoint(x: 19, y: 0), control1: CGPoint(x: 6, y: -11), control2: CGPoint(x: 19, y: -11))
            inf.addCurve(to: .zero, control1: CGPoint(x: 19, y: 11), control2: CGPoint(x: 6, y: 11))
            inf.addCurve(to: CGPoint(x: -19, y: 0), control1: CGPoint(x: -6, y: -11), control2: CGPoint(x: -19, y: -11))
            inf.addCurve(to: .zero, control1: CGPoint(x: -19, y: 11), control2: CGPoint(x: -6, y: 11))
            inf.closeSubpath()
            // aplati à la hauteur des lettres (×0,76) et centré sur elles : il se lit comme les deux O de LOOP
            let skew = CGAffineTransform(scaleX: 1, y: 0.76).concatenating(CGAffineTransform(a: 1, b: 0, c: CGFloat(tan(-12 * Double.pi / 180)), d: 1, tx: 124, ty: 41.5))
            cx.stroke(inf.applying(skew), with: .color(col), style: StrokeStyle(lineWidth: 5.2, lineJoin: .round))
        }
        /// Texte étiré à une largeur donnée (comme textLength en SVG), posé sur sa ligne de base
        func fit(_ ctx: inout GraphicsContext, _ str: String, _ font: Font, _ col: Color, x: CGFloat, y: CGFloat, width: CGFloat, kerning: CGFloat = 0, slant: Bool = false) {
            let r = ctx.resolve(Text(str).font(font).kerning(kerning).foregroundStyle(col))
            let w = max(1, r.measure(in: CGSize(width: 2000, height: 200)).width)
            var c = ctx
            c.translateBy(x: x, y: y)
            if slant { c.concatenate(CGAffineTransform(a: 1, b: 0, c: CGFloat(tan(-12 * Double.pi / 180)), d: 1, tx: 0, ty: 0)) }   // italique penché comme le ∞
            c.scaleBy(x: width / w, y: 1)
            // posé sur sa ligne de base (comme en SVG) et pas sur le bas de la boîte du texte
            let box = r.measure(in: CGSize(width: 2000, height: 200))
            c.draw(r, at: CGPoint(x: 0, y: -r.firstBaseline(in: box)), anchor: .topLeading)
        }
        /// Logo GENETIC, en bas du disque (morceaux qui mentionnent « genetic »)
        func geneticLogo(_ ctx: inout GraphicsContext, _ center: CGPoint, width: CGFloat, _ col: Color) {
            let s = width / GeneticLogo.size.width
            let t = CGAffineTransform(translationX: center.x - width / 2, y: center.y - GeneticLogo.size.height * s / 2).scaledBy(x: s, y: s)
            ctx.fill(GeneticLogo.path.applying(t), with: .color(col))
        }
        /// Logo « LLL · LOOPED LAYERED LOUD »
        func lll(_ ctx: inout GraphicsContext, _ rect: CGRect, _ col: Color) {
            let s = rect.width / 160
            var cx = ctx
            cx.translateBy(x: rect.minX, y: rect.minY); cx.scaleBy(x: s, y: s)
            cx.stroke(Path(roundedRect: CGRect(x: 2, y: 2, width: 76, height: 80), cornerRadius: 6), with: .color(col), lineWidth: 3)
            cx.draw(Text("LLL").font(.system(size: 26, weight: .heavy).width(.expanded)).foregroundStyle(col), at: CGPoint(x: 40, y: 42), anchor: .center)
            for (i, w) in ["LOOPED", "LAYERED", "LOUD"].enumerated() {
                cx.draw(Text(w).font(.system(size: 11, weight: .heavy)).kerning(1.5).foregroundStyle(col), at: CGPoint(x: 92, y: 28 + 20 * CGFloat(i)), anchor: .bottomLeading)
            }
        }
    }
}

// MARK: - Couleurs vives d'une image (pour l'ambiance pochette)
extension UIImage {
    func vividColors() -> [Color] {
        let s = 24
        guard let cg = cgImage else { return [] }
        var px = [UInt8](repeating: 0, count: s * s * 4)
        guard let ctx = CGContext(data: &px, width: s, height: s, bitsPerComponent: 8, bytesPerRow: s * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: s, height: s))
        // 12 familles de teintes ; on garde les plus présentes et les plus vives
        var buckets = [(w: Double, h: Double, s: Double, b: Double)](repeating: (0, 0, 0, 0), count: 12)
        var darkH = 0.0, darkS = 0.0, darkN = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let c = UIColor(red: CGFloat(px[i]) / 255, green: CGFloat(px[i + 1]) / 255, blue: CGFloat(px[i + 2]) / 255, alpha: 1)
            var h: CGFloat = 0, sa: CGFloat = 0, br: CGFloat = 0, a: CGFloat = 0
            c.getHue(&h, saturation: &sa, brightness: &br, alpha: &a)
            if br < 0.3 { darkH += Double(h); darkS += Double(sa); darkN += 1; continue }
            if sa < 0.18 { continue }
            let k = min(11, Int(h * 12))
            let w = Double(sa * br)
            buckets[k].w += w; buckets[k].h += Double(h) * w; buckets[k].s += Double(sa) * w; buckets[k].b += Double(br) * w
        }
        let best = buckets.filter { $0.w > 0.5 }.sorted { $0.w > $1.w }.prefix(4)
        guard best.count >= 2 else { return [] }
        let base = Color(hue: darkN > 0 ? darkH / darkN : best[best.startIndex].h / best[best.startIndex].w,
                         saturation: min(0.6, darkN > 0 ? darkS / darkN : 0.4), brightness: 0.12)
        var out = [base]
        for b in best { out.append(Color(hue: b.h / b.w, saturation: min(1, b.s / b.w * 1.1), brightness: min(1, b.b / b.w * 1.05))) }
        while out.count < 4 { out.append(out[out.count - 1]) }
        return out
    }
}
