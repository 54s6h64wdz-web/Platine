// Artistes d'un son ou d'un projet (plusieurs possibles) : sélecteur avec recherche rapide parmi les artistes
// déjà utilisés, feuille « Artistes » du lecteur, et renommer une version.
import SwiftUI

// MARK: - Rangée qui passe à la ligne (pastilles)
struct Flow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > w { x = 0; y += line + spacing; line = 0 }
            x += s.width + spacing; line = max(line, s.height); maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(maxX, w), height: y + line)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, line: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > b.minX && x + s.width > b.maxX { x = b.minX; y += line + spacing; line = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; line = max(line, s.height)
        }
    }
}

// MARK: - Choisir les artistes
/// Pastilles des artistes choisis (toucher = retirer, appui long = changer l'ordre), champ de recherche,
/// suggestions parmi les artistes déjà utilisés (les plus fréquents d'abord).
struct ArtistPicker: View {
    var label = "Artistes"
    @Binding var selection: [String]
    var autoFocus = false
    var showChips = true                   // pastilles des choisis (cachées quand elles sont déjà affichées à côté)
    @ObservedObject private var lib = Library.shared
    @State private var text = ""
    @FocusState private var focus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.system(size: Theme.fs * 13, weight: .semibold)).opacity(0.7)
            if showChips && !selection.isEmpty {
                Flow(spacing: 6) {
                    ForEach(selection, id: \.self) { a in
                        Button { withAnimation(.easeOut(duration: 0.15)) { selection.removeAll { $0 == a } } } label: {
                            HStack(spacing: 6) {
                                Text(a).font(.system(size: Theme.fs * 15, weight: .semibold)).lineLimit(1)
                                Image(systemName: "xmark").font(.system(size: Theme.fs * 10, weight: .bold)).opacity(0.6)
                            }
                            .padding(.horizontal, 12).frame(height: 34)
                            .foregroundStyle(Theme.bg).background(Theme.main, in: Capsule())
                        }
                        .contextMenu {
                            if selection.first != a { Button { move(a, to: 0) } label: { Label("Mettre en premier", systemImage: "arrow.left.to.line") } }
                            if selection.last != a { Button { move(a, to: selection.count - 1) } label: { Label("Mettre en dernier", systemImage: "arrow.right.to.line") } }
                        }
                        .accessibilityLabel("\(a), toucher pour retirer")
                    }
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "person.badge.plus").opacity(0.5)
                TextField(selection.isEmpty ? "Ajouter un artiste (genetic par défaut)" : "Ajouter un artiste", text: $text)
                    .focused($focus).submitLabel(.done)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit { add(text) }
                if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").opacity(0.5) } }
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
            let sug = suggestions
            if !sug.isEmpty || !typed.isEmpty {
                Flow(spacing: 6) {
                    if !typed.isEmpty && !exact {
                        suggestion("Ajouter « \(typed) »", new: true) { add(typed) }
                    }
                    ForEach(sug, id: \.self) { a in suggestion(a, new: false) { add(a) } }
                }
            }
        }
        .onAppear { if autoFocus { DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { focus = true } } }
    }
    private var typed: String { text.trimmingCharacters(in: .whitespaces) }
    /// le texte tapé est déjà un artiste connu ou choisi (à la casse près)
    private var exact: Bool {
        let q = Library.norm(typed)
        return (lib.allArtists + selection).contains { Library.norm($0) == q }
    }
    private var suggestions: [String] {
        let chosen = Set(selection.map { Library.norm($0) })
        var all = lib.allArtists
        if !all.contains(where: { Library.norm($0) == "genetic" }) { all.append("genetic") }
        all = all.filter { !chosen.contains(Library.norm($0)) }
        let q = Library.norm(typed)
        guard !q.isEmpty else { return Array(all.prefix(10)) }
        let hits = all.filter { Library.norm($0).contains(q) }
        return Array((hits.filter { Library.norm($0).hasPrefix(q) } + hits.filter { !Library.norm($0).hasPrefix(q) }).prefix(10))
    }
    private func suggestion(_ s: String, new: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 5) {
                Image(systemName: "plus").font(.system(size: Theme.fs * 11, weight: .bold)).opacity(0.7)
                Text(s).font(.system(size: Theme.fs * 15, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 12).frame(height: 34)
            .foregroundStyle(new ? Theme.main : .white)
            .background(.white.opacity(new ? 0.06 : 0.12), in: Capsule())
            .overlay { if new { Capsule().strokeBorder(Theme.main.opacity(0.6), lineWidth: 1) } }
        }
    }
    private func add(_ s: String) {
        let n = s.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { focus = false; return }
        // même orthographe que l'artiste déjà connu (« richie beats » → « Richie Beats »)
        let known = lib.allArtists.first { Library.norm($0) == Library.norm(n) } ?? n
        if !selection.contains(where: { Library.norm($0) == Library.norm(known) }) {
            withAnimation(.easeOut(duration: 0.15)) { selection.append(known) }
            UISelectionFeedbackGenerator().selectionChanged()
        }
        text = ""
    }
    private func move(_ a: String, to i: Int) {
        guard let j = selection.firstIndex(of: a) else { return }
        withAnimation(.easeOut(duration: 0.15)) { selection.remove(at: j); selection.insert(a, at: i) }
    }
}

// MARK: - Feuille « Artistes » (toucher le nom de l'artiste au lecteur)
struct ArtistsSheet: View {
    let track: Track
    var single = false                     // seulement cette version (depuis Modifier le projet)
    @ObservedObject private var lib = Library.shared
    @Environment(\.dismiss) private var dismiss
    @State private var sel: [String] = []
    @State private var all = true

    private var members: [Track] { lib.project(of: track).map { lib.members(of: $0) } ?? [track] }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SheetHead(title: single ? "Artistes de la version" : "Artistes", onLeft: { dismiss() }, onRight: save)
                if single, let p = lib.project(of: track) {
                    Text("« \(p.vname(track)) » · \(p.name)").font(.system(size: Theme.fs * 14, weight: .semibold)).opacity(0.7)
                }
                ArtistPicker(selection: $sel)
                if !single && members.count > 1 {
                    Toggle(isOn: $all) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Toutes les versions du projet").font(.system(size: Theme.fs * 15, weight: .semibold))
                            Text(all ? "Les \(members.count) versions auront ces artistes." : "Seulement la version jouée.")
                                .font(.system(size: Theme.fs * 12)).opacity(0.55)
                        }
                    }
                    .tint(Theme.main)
                }
                Text("Les artistes s'affichent sous le titre, sur le disque et dans la vidéo, et s'écrivent dans les fichiers si le réglage est allumé. Sans artiste : genetic.")
                    .font(.system(size: Theme.fs * 12)).opacity(0.55)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(.white)
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            sel = lib.artists(track)
            all = !single && members.allSatisfy { lib.artists($0) == sel }
        }
    }
    private func save() {
        lib.setArtists(sel, for: all && !single ? members : [track])
        dismiss()
    }
}

// MARK: - Renommer une version (fenêtre avec un champ)
struct VersionRename: ViewModifier {
    @Binding var track: Track?
    @State private var text = ""
    func body(content: Content) -> some View {
        content
            .alert("Nom de la version", isPresented: Binding(get: { track != nil }, set: { if !$0 { track = nil } })) {
                TextField("Nom", text: $text)
                Button("OK") { if let t = track { Library.shared.renameVersion(t, text) }; track = nil }
                Button("Annuler", role: .cancel) { track = nil }
            } message: {
                Text("Laisse vide pour reprendre le nom tiré du fichier.")
            }
            .onChange(of: track) { _, t in
                guard let t else { return }
                let lib = Library.shared
                text = lib.meta(t).version ?? lib.project(of: t)?.vname(t) ?? ""
            }
    }
}
extension View {
    func versionRename(_ t: Binding<Track?>) -> some View { modifier(VersionRename(track: t)) }
}
