// Familles de sons : écran des suggestions (relier deux projets qui viennent de la même loop) et bandeau d'accueil.
import SwiftUI

/// Bandeau en haut des Projets quand Platine a trouvé des sons de la même famille
struct FamiliesBanner: View {
    @ObservedObject private var fam = Families.shared
    @ObservedObject private var lib = Library.shared
    @State private var open = false
    var body: some View {
        let n = fam.suggestions(lib).count
        if n > 0 {
            Button { open = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: Theme.fs * 20, weight: .semibold))
                        .foregroundStyle(Theme.bg).frame(width: 42, height: 42).background(Theme.main, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n == 1 ? "1 famille de sons trouvée" : "\(n) familles de sons trouvées").font(.system(size: Theme.fs * 16, weight: .semibold))
                        Text("Des sons aux noms différents qui viennent de la même loop").font(.system(size: Theme.fs * 13)).opacity(0.55).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text("Voir ›").font(.system(size: Theme.fs * 15, weight: .semibold)).foregroundStyle(Theme.main)
                }
                .padding(12).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
                .foregroundStyle(.white)
            }
            .buttonStyle(Snap())
            .padding(.bottom, 10)
            .sheet(isPresented: $open) { FamiliesView() }
        }
    }
}

struct FamiliesView: View {
    @ObservedObject private var fam = Families.shared
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var deck = Deck.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let list = fam.suggestions(lib)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetHead(title: "Familles de sons", left: nil, onRight: { dismiss() })
                Text("Platine compare l'harmonie de tes sons, même pitchés, accélérés, raccourcis ou avec une voix par-dessus. Écoute, puis relie : les deux projets n'en font plus qu'un (tes fichiers ne bougent pas).")
                    .font(.system(size: Theme.fs * 13.5)).opacity(0.6)
                status
                if list.isEmpty && !fam.running {
                    Text("Aucune nouvelle famille pour l'instant.").font(.system(size: Theme.fs * 15)).opacity(0.55).padding(.vertical, 20)
                }
                ForEach(list) { s in card(s) }
                if !fam.links.isEmpty { linked }
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .edgeBack { dismiss() }
    }

    @ViewBuilder private var status: some View {
        if fam.running && fam.total > 0 {
            HStack(spacing: 10) {
                ProgressView(value: Double(fam.done), total: Double(max(1, fam.total))).tint(Theme.main)
                Text("\(fam.done) / \(fam.total)").font(.system(size: Theme.fs * 13, design: .monospaced)).opacity(0.6)
            }
            Text("Analyse des nouveaux fichiers… (une seule fois par fichier)").font(.system(size: Theme.fs * 12.5)).opacity(0.5)
        }
    }

    private func card(_ s: Families.Suggestion) -> some View {
        let byId = Dictionary(lib.tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ta = byId[s.pair.a], tb = byId[s.pair.b]
        // le plus ancien d'abord : la loop d'origine, puis ce qui en est sorti
        let (first, second, pf, ps) = (ta?.modified ?? .distantPast) <= (tb?.modified ?? .distantPast)
            ? (ta, tb, s.a, s.b) : (tb, ta, s.b, s.a)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(confidence(s.pair.z)).font(.system(size: Theme.fs * 12, weight: .bold)).kerning(0.8)
                    .foregroundStyle(s.pair.z >= 4 ? Theme.main : .white.opacity(0.6))
                if s.pair.shift != 0 {
                    Text("· pitch \(s.pair.shift > 0 ? "+" : "−")\(abs(s.pair.shift))").font(.system(size: Theme.fs * 12, weight: .semibold)).opacity(0.5)
                }
                Spacer()
            }
            if let t = first { side(t, pf) }
            Image(systemName: "arrow.down").font(.system(size: Theme.fs * 13, weight: .bold)).opacity(0.4).padding(.leading, 16)
            if let t = second { side(t, ps) }
            HStack(spacing: 10) {
                Button { withAnimation(.easeOut(duration: 0.2)) { fam.link(s.pair) } } label: {
                    Text("Relier").font(.system(size: Theme.fs * 15, weight: .bold)).frame(maxWidth: .infinity).frame(height: 42)
                        .foregroundStyle(Theme.bg).background(Theme.main, in: Capsule())
                }
                Button { withAnimation(.easeOut(duration: 0.2)) { fam.refuse(s.pair) } } label: {
                    Text("Pas lié").font(.system(size: Theme.fs * 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 42)
                        .background(.white.opacity(0.1), in: Capsule())
                }
            }
            .buttonStyle(Snap())
            .padding(.top, 2)
        }
        .padding(14).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18))
    }

    /// Un son : projet, nom du fichier, dossier, bouton écouter
    private func side(_ t: Track, _ p: Project) -> some View {
        HStack(spacing: 12) {
            CDThumb(cover: p.cover, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(lib.displayTitle(t)).font(.system(size: Theme.fs * 15, weight: .semibold)).lineLimit(2)
                Text(p.list.count > 1 ? "Projet \(p.name) · \(p.list.count) versions" : t.folder)
                    .font(.system(size: Theme.fs * 12.5)).opacity(0.5).lineLimit(1)
            }
            Spacer(minLength: 4)
            let cur = deck.track == t
            Button { if cur { deck.toggle() } else { deck.load(t, in: [t], autoplay: true) } } label: {
                Image(systemName: cur && deck.isPlaying ? "pause.fill" : "play.fill").font(.system(size: Theme.fs * 15, weight: .bold))
                    .frame(width: 40, height: 40)
                    .foregroundStyle(cur ? Theme.bg : .white)
                    .background(cur ? Theme.main : Color.white.opacity(0.1), in: Circle())
                    .contentTransition(.identity)
            }
            .buttonStyle(Snap())
        }
    }

    private func confidence(_ z: Float) -> String { z >= 4 ? "TRÈS PROBABLE" : z >= 3.4 ? "PROBABLE" : "POSSIBLE" }

    /// Liens déjà confirmés (pour les défaire)
    private var linked: some View {
        let byId = Dictionary(lib.tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return VStack(alignment: .leading, spacing: 8) {
            Text("Reliés par toi").font(.system(size: Theme.fs * 13, weight: .semibold)).opacity(0.7).padding(.top, 14)
            ForEach(fam.links, id: \.self) { l in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(byId[l.first ?? ""].map { lib.displayTitle($0) } ?? "Fichier introuvable").lineLimit(1)
                        Text(byId[l.last ?? ""].map { lib.displayTitle($0) } ?? "Fichier introuvable").lineLimit(1).opacity(0.7)
                    }
                    .font(.system(size: Theme.fs * 14))
                    Spacer()
                    Button("Séparer") { withAnimation(.easeOut(duration: 0.2)) { fam.unlink(l) } }
                        .font(.system(size: Theme.fs * 14, weight: .semibold)).foregroundStyle(Theme.accent)
                }
                .padding(12).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }
}

/// Ligne des Paramètres : réglage + avancement + accès aux suggestions
struct FamiliesSettingsRow: View {
    @ObservedObject private var fam = Families.shared
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var lib = Library.shared
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Retrouver les familles de sons", isOn: $prefs.families)
                .tint(Theme.main).padding(.horizontal, 16).padding(.vertical, 10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
            Text(hint).font(.system(size: Theme.fs * 12.5)).opacity(0.55).padding(.horizontal, 4)
            if prefs.families {
                Button { open = true } label: {
                    HStack { Text("Familles de sons"); Spacer(); Text("\(fam.suggestions(lib).count) à voir ›").foregroundStyle(Theme.accent) }
                        .padding(16).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                }
                .sheet(isPresented: $open) { FamiliesView() }
            }
        }
    }
    private var hint: String {
        var s = "Platine compare l'harmonie de tes sons pour retrouver ceux qui viennent de la même loop, même renommés, pitchés ou avec une voix. Une analyse par son, en fond, coupée en mode Économie d'énergie."
        if fam.running && fam.total > 0 { s += " Analyse : \(fam.done) / \(fam.total)." }
        else if fam.analysed > 0 { s += " \(fam.analysed) fichiers analysés." }
        return s
    }
}
