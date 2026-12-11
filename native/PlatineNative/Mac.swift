// Version Mac (Mac Catalyst) : le même code que l'iPhone, avec quelques réglages propres au Mac.
import SwiftUI
import UIKit

enum Mac {
    #if targetEnvironment(macCatalyst)
    static let on = true
    #else
    static let on = false
    #endif

    /// Taille mini de la fenêtre : la bibliothèque et le lecteur (440 pt) tiennent côte à côte
    static func setUpWindows() {
        #if targetEnvironment(macCatalyst)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = CGSize(width: 900, height: 640)
        }
        #endif
    }
}

/// Raccourcis clavier du Mac : espace = lecture / pause, ← / → = version précédente / suivante.
/// Boutons invisibles : ils ne prennent pas la main quand on écrit dans un champ.
struct MacKeys: View {
    @ObservedObject var deck: Deck
    var body: some View {
        ZStack {
            Button("") { deck.toggle() }.keyboardShortcut(.space, modifiers: [])
            Button("") { deck.next() }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { deck.prev() }.keyboardShortcut(.leftArrow, modifiers: [])
        }
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

/// Le lecteur au Mac : une carte arrondie à droite, avec une poignée à gauche pour régler sa largeur
/// (glisser ; double-clic = largeur de départ). La bibliothèque prend le reste de la place.
struct MacPlayerCard: View {
    @ObservedObject var deck: Deck
    @Binding var width: Double
    var close: () -> Void
    @State private var start: Double?
    @State private var hover = false

    var body: some View {
        GeometryReader { g in
            let maxW = max(360, min(820, Double(g.size.width) - 8))
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                // poignée : une barre verticale qu'on attrape
                ZStack {
                    Capsule().fill(.white.opacity(hover || start != nil ? 0.55 : 0.22)).frame(width: 5, height: 54)
                }
                .frame(width: 16).frame(maxHeight: .infinity).contentShape(Rectangle())
                .onHover { hover = $0 }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { v in
                    if start == nil { start = width }
                    width = min(maxW, max(360, (start ?? width) - Double(v.translation.width)))
                }.onEnded { _ in start = nil })
                .onTapGesture(count: 2) { withAnimation(.easeOut(duration: 0.2)) { width = 440 } }
                .help("Glisser pour élargir ou réduire le lecteur")
                // dans son propre conteneur : ses fenêtres (Modifier, Tempo…) ne bloquent plus celles de la bibliothèque
                Hosted(view: PlayerView(deck: deck, close: close))
                    .frame(width: min(width, maxW))
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
                    .shadow(color: .black.opacity(0.5), radius: 18, x: -4, y: 6)
            }
            .padding(.vertical, 10).padding(.trailing, 10)
        }
        .frame(width: min(width, 820) + 26)
        .ignoresSafeArea(edges: .vertical)
    }
}

/// Une vue SwiftUI dans son propre contrôleur UIKit (présente ses feuilles elle-même)
struct Hosted<V: View>: UIViewControllerRepresentable {
    let view: V
    func makeUIViewController(context: Context) -> UIHostingController<V> {
        let h = UIHostingController(rootView: view)
        h.view.backgroundColor = .clear
        return h
    }
    func updateUIViewController(_ h: UIHostingController<V>, context: Context) { h.rootView = view }
}
