// Version Mac (Mac Catalyst) : le même code que l'iPhone, avec quelques réglages propres au Mac.
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum Mac {
    #if targetEnvironment(macCatalyst)
    static let on = true
    #else
    static let on = false
    #endif

    /// Taille mini de la fenêtre : la bibliothèque et le lecteur (440 pt) tiennent côte à côte
    /// Change la flèche de la souris (curseurs standard de macOS : « resizeLeftRightCursor », « arrowCursor »…).
    /// SwiftUI ne le propose pas sur Mac Catalyst : on passe par NSCursor.
    static func cursor(_ name: String) {
        #if targetEnvironment(macCatalyst)
        guard let cls = NSClassFromString("NSCursor") as AnyObject?,
              let c = cls.perform(NSSelectorFromString(name))?.takeUnretainedValue() as AnyObject? else { return }
        _ = c.perform(NSSelectorFromString("set"))
        #endif
    }

    static func setUpWindows() {
        #if targetEnvironment(macCatalyst)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = CGSize(width: 900, height: 640)
            // pas de barre de titre noire : les boutons rouge / jaune / vert se posent sur la carte de la bibliothèque
            // barre d'outils vide et transparente : macOS place alors les boutons plus bas et plus à droite,
            // bien à l'intérieur de la carte arrondie
            scene.titlebar?.titleVisibility = .hidden
            scene.titlebar?.toolbar = NSToolbar(identifier: "platine")
            scene.titlebar?.toolbarStyle = .unified
            scene.titlebar?.separatorStyle = .none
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

/// Mac : les deux grandes zones (bibliothèque, lecteur) sont des cartes arrondies sur fond noir, séparées de 8 pt.
/// Mac : glisser un son hors de Platine (FL Studio, Finder, Ableton…). C'est le fichier lui-même qui part, sans copie,
/// comme un glisser depuis le Finder.
extension Mac {
    static func fileDrag(_ t: Track?) -> NSItemProvider {
        guard let t else { return NSItemProvider() }
        let p = NSItemProvider()
        p.suggestedName = t.url.deletingPathExtension().lastPathComponent
        let type = UTType(filenameExtension: t.url.pathExtension) ?? .audio
        p.registerFileRepresentation(for: type, visibility: .all, openInPlace: true) { done in done(t.url, true, nil); return nil }
        p.registerObject(t.url as NSURL, visibility: .all)      // adresse du fichier, pour les apps qui lisent le chemin (FL Studio)
        return p
    }
}

extension View {
    /// Sur le Mac seulement : on peut attraper le son et le déposer dans une autre app
    @ViewBuilder func macFileDrag(_ t: @escaping () -> Track?) -> some View {
        if Mac.on { onDrag { Mac.fileDrag(t()) } } else { self }
    }
}

enum MacLook {
    static let radius: CGFloat = 12
    static let gap: CGFloat = 8
}

extension View {
    /// Carte arrondie de la bibliothèque (Mac seulement ; sur iPhone, rien ne change)
    @ViewBuilder func macCard(trailing: Bool) -> some View {
        if Mac.on {
            self.clipShape(RoundedRectangle(cornerRadius: MacLook.radius, style: .continuous))
                .padding(.leading, MacLook.gap).padding(.vertical, MacLook.gap)
                .padding(.trailing, trailing ? MacLook.gap : 0)
        } else { self }
    }
}

/// Le lecteur au Mac : une carte arrondie à droite. Entre les deux cartes, une séparation qui n'apparaît
/// qu'au survol (trait + ◁|▷) : on la glisse pour régler la largeur, double-clic = largeur de départ.
struct MacPlayerCard: View {
    @ObservedObject var deck: Deck
    @Binding var width: Double
    var maxW: Double                    // la bibliothèque garde au moins 420 pt
    var close: () -> Void
    @State private var start: Double?
    @State private var hover = false

    var body: some View {
        let w = min(width, maxW)
        HStack(spacing: 0) {
            divider
            // dans son propre conteneur : ses fenêtres (Modifier, Tempo…) ne bloquent plus celles de la bibliothèque
            Hosted(view: PlayerView(deck: deck, close: close))
                .frame(width: w)
                .clipShape(RoundedRectangle(cornerRadius: MacLook.radius, style: .continuous))
        }
        .padding(.vertical, MacLook.gap).padding(.trailing, MacLook.gap)
    }

    private var divider: some View {
        let on = hover || start != nil
        return Rectangle().fill(.white.opacity(on ? 0.55 : 0)).frame(width: 1.5)
            .frame(width: MacLook.gap).frame(maxHeight: .infinity)
            .contentShape(Rectangle().inset(by: -4))
            // comme Spotify : seul le trait apparaît, et c'est la flèche de la souris qui devient ◁|▷
            .onContinuousHover { phase in
                switch phase {
                case .active: if !hover { withAnimation(.easeOut(duration: 0.12)) { hover = true } }; Mac.cursor("resizeLeftRightCursor")
                case .ended: withAnimation(.easeOut(duration: 0.12)) { hover = false }; if start == nil { Mac.cursor("arrowCursor") }
                }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { v in
                if start == nil { start = width }
                width = min(maxW, max(360, (start ?? width) - Double(v.translation.width)))
                Mac.cursor("resizeLeftRightCursor")
            }.onEnded { _ in start = nil; if !hover { Mac.cursor("arrowCursor") } })
            .onTapGesture(count: 2) { withAnimation(.easeOut(duration: 0.2)) { width = 440 } }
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
