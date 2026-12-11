// Bulle de la tonalité (11 déc., demande de Mounir) : toucher la tonalité au lecteur ouvre une petite bulle en verre
// avec un piano d'une octave. La touche allumée = la « root note » à régler dans FL Studio pour jouer la mélodie
// sur les seules touches blanches (La mineur ou Do majeur), FL transposant vers la vraie tonalité.
// Ex. Bb min : on joue La mineur ; root note B4 au lieu de C5 → tout sonne un demi-ton plus haut → Si♭ mineur.
import SwiftUI

struct RootNote {
    let pc: Int            // note à allumer (0 = C … 11 = B)
    let name: String       // « B4 », comme FL Studio l'écrit (C5 = réglage de base)
    let minor: Bool
    let shift: Int         // demi-tons entre les blanches et la vraie tonalité (-5 … +6)

    static let flNames = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    private static let pcOf: [String: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]

    /// « Bb min », « F# maj », « Am », « Fa mineur »… → root note ; nil si illisible
    static func of(_ key: String) -> RootNote? {
        let k = Names.keyMatch(key)?.key ?? key            // ramène les écritures tapées à « Bb min »
        guard let first = k.first.map(String.init)?.uppercased(), var t = pcOf[first] else { return nil }
        let rest = k.dropFirst()
        if rest.hasPrefix("#") || rest.hasPrefix("♯") { t += 1 } else if rest.hasPrefix("b") || rest.hasPrefix("♭") { t -= 1 }
        let minor = !k.lowercased().contains("maj")
        var shift = ((t - (minor ? 9 : 0)) % 12 + 12) % 12      // La mineur / Do majeur sur les blanches
        if shift > 6 { shift -= 12 }
        let midi = 60 - shift                                      // FL : C5 = 60 ; baisser la root note fait monter le son
        return RootNote(pc: ((midi % 12) + 12) % 12, name: flNames[((midi % 12) + 12) % 12] + String(midi / 12), minor: minor, shift: shift)
    }
}

/// La tonalité au lecteur : un toucher ouvre la bulle
struct KeyChip: View {
    let key: String
    @State private var open = false
    var body: some View {
        if let r = RootNote.of(key) {
            Button { open.toggle() } label: { Chip(text: key, on: open) }
                .buttonStyle(.plain)
                .accessibilityHint("Affiche la root note à régler dans FL Studio")
                .popover(isPresented: $open, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                    KeyBubble(root: r).presentationCompactAdaptation(.popover)
                }
        } else {
            Chip(text: key)
        }
    }
}

struct KeyBubble: View {
    let root: RootNote
    private let ww: CGFloat = 30, h: CGFloat = 74
    private let whites = [0, 2, 4, 5, 7, 9, 11]
    private let blacks: [(pc: Int, after: Int)] = [(1, 1), (3, 2), (6, 4), (8, 5), (10, 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            piano
            HStack(alignment: .firstTextBaseline) {
                Text("Root note FL Studio").font(.system(size: Theme.fs * 13, weight: .semibold))
                Spacer(minLength: 12)
                Text(root.name).font(.system(size: Theme.fs * 20, weight: .heavy))
            }
            .padding(.top, 10)
            Text(sub).font(.system(size: Theme.fs * 12)).opacity(0.85).padding(.top, 2)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: 1, y: 1)
        .padding(14)
        .frame(width: 238)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Root note dans FL Studio : \(root.name). \(sub).")
    }

    private var sub: String {
        if root.shift == 0 { return (root.minor ? "La mineur" : "Do majeur") + " : rien à changer dans FL" }
        return (root.minor ? "La mineur" : "Do majeur") + " sur les touches blanches"
    }

    private var piano: some View {
        let label = RootNote.flNames[root.pc]
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 2) {
                ForEach(whites, id: \.self) { pc in
                    let lit = pc == root.pc
                    UnevenRoundedRectangle(bottomLeadingRadius: 7, bottomTrailingRadius: 7, style: .continuous)
                        .fill(lit ? Theme.main : Color.white.opacity(0.82))
                        .shadow(color: lit ? Theme.main.opacity(0.9) : .clear, radius: 9)
                        .overlay(alignment: .bottom) {
                            if lit { Text(label).font(.system(size: Theme.fs * 12, weight: .heavy)).foregroundStyle(Theme.bg).padding(.bottom, 6) }
                        }
                        .frame(width: ww - 2, height: h)
                }
            }
            ForEach(blacks, id: \.pc) { b in
                let lit = b.pc == root.pc
                UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4, style: .continuous)
                    .fill(lit ? Theme.main : Color(white: 0.07).opacity(0.88))
                    .shadow(color: lit ? Theme.main.opacity(0.9) : .clear, radius: 9)
                    .overlay(alignment: .bottom) {
                        if lit { Text(label).font(.system(size: Theme.fs * 9, weight: .heavy)).foregroundStyle(Theme.bg).padding(.bottom, 4) }
                    }
                    .frame(width: 18, height: 44)
                    .offset(x: CGFloat(b.after) * ww - 10)
            }
        }
        .frame(width: 7 * ww - 2, height: h, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))   // suit l'arrondi de la bulle
        .accessibilityHidden(true)
    }
}
