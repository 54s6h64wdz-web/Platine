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
            scene.sizeRestrictions?.minimumSize = CGSize(width: 880, height: 620)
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
