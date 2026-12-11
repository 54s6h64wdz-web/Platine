// Couleurs, polices et petits éléments communs (repris du prototype web).
import SwiftUI
import UIKit

enum Theme {
    static let bg = Color(red: 0.071, green: 0.071, blue: 0.071)          // #121212
    static let surface = Color(red: 0.102, green: 0.102, blue: 0.110)     // #1a1a1c
    static let surface2 = Color(red: 0.141, green: 0.141, blue: 0.153)    // #242427
    /// Couleur principale de l'app (boutons allumés, pastilles, titre…) : se change à un seul endroit,
    /// `Palette` plus bas (réglage « Couleur principale » dans Paramètres). Texte posé dessus : noir.
    static var main: Color { Palette.current.main }
    static var mainSub: Color { Palette.current.sub }
    static let accent = Color(red: 1, green: 0.42, blue: 0.21)            // #ff6b35
    static let rev = Color(red: 0.231, green: 0.510, blue: 0.965)          // #3b82f6 (Reverse)
    static let muted = Color(red: 0.55, green: 0.55, blue: 0.57)          // #8c8c92

    /// Titre « Platine » : large et gras, dans l'esprit de la police Unbounded du prototype
    /// Taille des caractères (Paramètres) : multiplie toutes les tailles de texte de l'app
    nonisolated(unsafe) static var fs: CGFloat = CGFloat(UserDefaults.standard.object(forKey: "p.textScale") as? Double ?? 1)
    static func display(_ size: CGFloat) -> Font { .system(size: size * fs, weight: .heavy).width(.expanded) }
}

/// Date courte : « à l'instant », « 3 h », « 3 j », « 24 nov. »
func shortDate(_ d: Date) -> String {
    let s = Date().timeIntervalSince(d)
    if s < 60 { return "à l'instant" }
    if s < 3600 { return "\(Int(s / 60)) min" }
    if s < 86400 { return "\(Int(s / 3600)) h" }
    if s < 7 * 86400 { return "\(Int(s / 86400)) j" }
    let f = DateFormatter(); f.locale = Locale(identifier: "fr_FR")
    f.dateFormat = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "d MMM" : "d MMM yyyy"
    return f.string(from: d)
}
func fmtTime(_ s: Double?) -> String {
    guard let s, s.isFinite, s >= 0 else { return "–" }
    return String(format: "%d:%02d", Int(s) / 60, Int(s) % 60)
}
func fmtBpm(_ b: Double?) -> String? {
    guard let b else { return nil }
    return b == b.rounded() ? "\(Int(b)) BPM" : String(format: "%.1f BPM", b).replacingOccurrences(of: ".", with: ",")
}

/// Petite pochette en forme de CD (image du disque calculée une seule fois)
struct CDThumb: View {
    var cover: URL?
    var size: CGFloat = 54
    @MainActor static let disc: UIImage = {
        let r = ImageRenderer(content: DiscBase().frame(width: 160, height: 160))
        r.scale = 2
        return r.uiImage ?? UIImage()
    }()
    var body: some View {
        ZStack {
            Image(uiImage: Self.disc).resizable()
            if let u = cover, let img = ThumbCache.shared.image(u) {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(width: size * 0.68, height: size * 0.68).clipShape(Circle())
            }
            Circle().fill(Color(white: 0.78)).frame(width: size * 0.2, height: size * 0.2)
            Circle().fill(Theme.bg).frame(width: size * 0.09, height: size * 0.09)
        }
        .frame(width: size, height: size)
    }
}

/// Miniatures de pochettes (chargées une fois)
final class ThumbCache {
    static let shared = ThumbCache()
    private var cache: [URL: UIImage] = [:]
    func image(_ u: URL) -> UIImage? {
        if let i = cache[u] { return i }
        guard let img = Deck.loadImage(u) else { return nil }
        let s = CGSize(width: 120, height: 120)
        let small = UIGraphicsImageRenderer(size: s).image { _ in img.draw(in: CGRect(origin: .zero, size: s)) }
        cache[u] = small
        return small
    }
    func forget(_ u: URL) { cache[u] = nil }
}

/// Bouton sans fondu : appuyé, il rétrécit un peu, d'un coup, sans animation (bouton play)
struct Snap: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .transaction { $0.animation = nil }
    }
}

/// Bouton rond de l'en-tête
struct RoundIcon: View {
    var name: String
    var accent = false
    var body: some View {
        Image(systemName: name).font(.system(size: Theme.fs * 18, weight: .semibold))
            .frame(width: 46, height: 46)
            .foregroundStyle(accent ? Theme.bg : .white)
            // Liquid Glass (essai du 10 déc.) : verre clair, ou teinté citron pour le bouton principal
            .glass(Circle(), tint: accent ? Theme.main : nil)
    }
}

// MARK: - Liquid Glass (iOS 26 et plus ; avant : l'ancien fond)
extension View {
    @ViewBuilder func glass<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = true, fallback: Double = 0.12) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            self.background(tint ?? Color.white.opacity(fallback), in: shape)
        }
    }
}
/// Plusieurs boutons en verre proches : un seul calcul pour tous (moins de travail graphique)
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: Content
    var body: some View {
        if #available(iOS 26.0, *) { GlassEffectContainer(spacing: spacing) { content } } else { content }
    }
}

/// Pastille (version, tag…)
struct Chip: View {
    var text: String
    var on = false
    var body: some View {
        Text(text).font(.system(size: Theme.fs * 13, weight: .medium)).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(on ? Theme.bg : .white.opacity(0.85))
            .background(on ? Theme.main : Color.white.opacity(0.08), in: Capsule())
    }
}

/// Glisser depuis le bord gauche de l'écran vers la droite : retour en arrière (comme la V1 et iOS)
struct EdgeBack: ViewModifier {
    var enabled = true
    var slideOut = true
    var action: () -> Void
    @State private var dx: CGFloat = 0
    @State private var active = false
    func body(content: Content) -> some View {
        content
            .offset(x: dx)
            .overlay(alignment: .leading) {
                if enabled {
                    Color.clear.frame(width: 22).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                            .onChanged { v in
                                let w = v.translation.width, h = v.translation.height
                                if !active { if w > 10 && w > 1.4 * abs(h) { active = true } else { return } }
                                dx = slideOut ? max(0, w) : max(0, min(60, w * 0.4))
                            }
                            .onEnded { v in
                                let go = active && (v.translation.width > 100 || v.predictedEndTranslation.width > 320)
                                active = false
                                if go && slideOut {
                                    withAnimation(.easeOut(duration: 0.18)) { dx = 500 }
                                    // l'écran est déjà parti à droite : on ferme sans la descente habituelle
                                    // (sinon il glisse à droite puis redescend : double animation)
                                    // on ne remet pas l'écran à sa place tout de suite : sinon il réapparaît
                                    // une image avant de disparaître (flash)
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.17) {
                                        var t = Transaction(); t.disablesAnimations = true
                                        withTransaction(t) { action() }
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { dx = 0 }
                                    }
                                } else {
                                    if go { action() }
                                    withAnimation(.spring(duration: 0.3)) { dx = 0 }
                                }
                            })
                }
            }
    }
}
extension View {
    func edgeBack(_ enabled: Bool = true, slideOut: Bool = true, _ action: @escaping () -> Void) -> some View {
        modifier(EdgeBack(enabled: enabled, slideOut: slideOut, action: action))
    }
}

/// Couleurs principales possibles. Pour en ajouter une : une ligne ici (claire, pour que le texte noir reste lisible).
enum Palette: String, CaseIterable {
    case citron, platine, lavande, ciel, rose, sable, menthe
    var name: String {
        switch self {
        case .citron: "Citron"; case .platine: "Platine"; case .lavande: "Lavande"; case .ciel: "Ciel"
        case .rose: "Rose"; case .sable: "Sable"; case .menthe: "Menthe"
        }
    }
    private var hex: (UInt32, UInt32) {          // couleur, et sa version adoucie (sous-titres)
        switch self {
        case .citron: (0xd4ef6f, 0xc9d99a)
        case .platine: (0xe4e2ec, 0xc6c4d0)
        case .lavande: (0xc4b5ff, 0xb9b0dc)
        case .ciel: (0x8ed8ff, 0xa9cbe0)
        case .rose: (0xffa8d4, 0xe0b3c9)
        case .sable: (0xf5d77a, 0xdccb94)
        case .menthe: (0x8ff0c4, 0xa8d9c1)
        }
    }
    var main: Color { Self.color(hex.0) }
    var sub: Color { Self.color(hex.1) }
    private static func color(_ h: UInt32) -> Color {
        Color(red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255)
    }
    nonisolated(unsafe) static var current: Palette = Palette(rawValue: UserDefaults.standard.string(forKey: "p.mainColor") ?? "") ?? .citron
}
