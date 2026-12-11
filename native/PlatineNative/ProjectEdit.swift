// Modifier un projet : nom, pochette, versions (masquer / sortir du projet en cas d'erreur).
// Pas de BPM ici : il change d'une version à l'autre (il se règle dans « Modifier » de chaque son).
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Choisir une pochette (commun à « Modifier » d'un son et d'un projet)
struct CoverChooser: View {
    let track: Track
    var title: String
    @Binding var message: String?
    @ObservedObject private var lib = Library.shared
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var searching = false
    @State private var adjusting: UIImage?

    var body: some View {
        HStack(spacing: 16) {
            CDThumb(cover: lib.coverURL(for: track), size: 96).id(lib.coverStamp)
            VStack(alignment: .leading, spacing: 8) {
                PhotosPicker(selection: $photo, matching: .images) {
                    Text("Choisir une pochette").font(.system(size: 15, weight: .semibold)).padding(.horizontal, 14).frame(height: 38)
                        .foregroundStyle(Theme.bg).background(Theme.lime, in: Capsule())
                }
                HStack(spacing: 6) {
                    pillButton("Chercher une image") { searching = true }
                    pillButton("Coller") { paste() }
                }
                pillButton("Fichiers…") { importing = true }
            }
        }
        .navigationDestination(isPresented: $searching) {
            ImageSearchView(query: title) { img in searching = false; adjusting = img }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) { adjusting = img }
                photo = nil
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { r in
            guard case .success(let u) = r else { return }
            let ok = u.startAccessingSecurityScopedResource()
            defer { if ok { u.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: u), let img = UIImage(data: d) { adjusting = img }
        }
        .fullScreenCover(item: Binding(get: { adjusting.map { IdentImage(img: $0) } }, set: { adjusting = $0?.img })) { it in
            CoverAdjustView(image: it.img, title: title) { jpeg in
                adjusting = nil
                if let jpeg { store(jpeg) }
            }
        }
    }
    private func paste() {
        if let img = UIPasteboard.general.image { adjusting = img } else { message = "Aucune image dans le presse-papiers" }
    }
    private func store(_ jpeg: Data) {
        if lib.writeCover(jpeg, for: track) != nil {
            let n = lib.project(of: track)?.list.count ?? 1
            message = Prefs.shared.writeTags ? "Pochette enregistrée, écriture dans \(n == 1 ? "le fichier" : "les \(n) versions")…" : "Pochette enregistrée"
            if let t = Deck.shared.track, lib.project(of: t)?.list.contains(track) ?? (t == track) { Deck.shared.reloadCover() }
        } else { message = "Pochette non enregistrée" }
    }
}

// MARK: - Modifier un projet
struct ProjectEditView: View {
    @State var anchor: Track                       // un son du projet (change si on le sort du projet)
    @ObservedObject private var lib = Library.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var startName = ""
    @State private var artists: [String] = []
    @State private var startArtists: [String] = []
    @State private var renaming: Track?
    @State private var vArtists: [String: [String]] = [:]     // artistes de chaque son du projet, modifiés sur place
    @State private var startV: [String: [String]] = [:]
    @State private var openArtists: String?                    // version dont l'ajout d'artiste est ouvert
    @State private var message: String?
    @State private var undo: [Library.Detach] = []
    @ObservedObject private var deck = Deck.shared
    struct Drag { var id: String; var ids: [String]; var acc: CGFloat }
    @State private var drag: Drag?
    @State private var dragOff: CGFloat = 0

    private var p: Project? { lib.project(of: anchor) }

    var body: some View {
        NavigationStack {
          ScrollViewReader { sp in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SheetHead(title: "Projet", onLeft: { dismiss() }, onRight: save)
                    if let p {
                        CoverChooser(track: anchor, title: name.isEmpty ? p.name : name, message: $message)
                        if let m = message { Text(m).font(.system(size: 13)).foregroundStyle(Theme.lime) }
                        Text("La pochette vaut pour toutes les versions du projet.").font(.system(size: 12)).opacity(0.55)
                        Field(label: "Nom du projet", text: $name, placeholder: "Nom automatique (tiré des fichiers)")
                        Text("Laisse vide pour revenir au nom tiré des fichiers. Le BPM se règle son par son (Modifier, dans le lecteur).")
                            .font(.system(size: 12)).opacity(0.55)
                        ArtistPicker(label: "Artistes du projet", selection: $artists)
                        Text("Ajouter ou retirer ici le fait sur toutes les versions. Chaque version peut aussi avoir ses propres artistes : + et × sous son nom.")
                            .font(.system(size: 12)).opacity(0.55)
                        versions(p)
                    }
                    if !undo.isEmpty { taken }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: openArtists) { _, id in
                // l'ajout d'artiste s'ouvre sous la version : on le remonte au-dessus du clavier
                guard let id else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { withAnimation { sp.scrollTo("edit-" + id, anchor: .bottom) } }
            }
          }
            .foregroundStyle(.white)
            .background(Theme.bg.ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(drag != nil)
        .edgeBack { dismiss() }
        .onAppear {
            name = p?.name ?? ""; startName = name
            artists = p.map { lib.artists($0.main) } ?? []; startArtists = artists
            for t in p.map({ lib.members(of: $0) }) ?? [] { vArtists[t.id] = lib.artists(t) }
            startV = vArtists
        }
        .onChange(of: artists) { old, new in spread(old, new) }
        .versionRename($renaming)

    }

    private static let rowH: CGFloat = 80
    private func versions(_ p: Project) -> some View {
        let all = (p.list + p.hiddenList).sorted { lib.rank($0, $1) }
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = drag?.ids ?? all.map(\.id)
        return VStack(alignment: .leading, spacing: 0) {
            Text(all.count > 1 ? "\(all.count) VERSIONS" : "1 VERSION").font(.system(size: 13, weight: .bold)).opacity(0.6)
                .padding(.top, 8).padding(.bottom, 6)
            ForEach(ids.compactMap { byId[$0] }) { t in
                let moving = drag?.id == t.id
                row(t, p, ids: ids)
                    .frame(height: Self.rowH)
                    .background(moving ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 14))
                    .offset(y: moving ? dragOff : 0)
                    .zIndex(moving ? 1 : 0)
                    .transaction { if moving { $0.animation = nil } }
                if openArtists == t.id {
                    VStack(alignment: .leading, spacing: 8) {
                        ArtistPicker(label: "Ajouter à « \(many(p) ? p.vname(t) : lib.displayTitle(t)) »", selection: binding(t), autoFocus: true, showChips: false)
                        Button("Fermer") { withAnimation(.easeOut(duration: 0.15)) { openArtists = nil } }
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.lime)
                    }
                    .padding(12)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                    .padding(.bottom, 8)
                    .id("edit-" + t.id)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                if p.dupeCount > 0 {
                    Text("\(p.dupeCount) doublon\(p.dupeCount > 1 ? "s" : "") (même audio, autre nom ou autre qualité) rangé\(p.dupeCount > 1 ? "s" : "") avec leur version : seul le meilleur fichier est montré.")
                }
                Text("▶ écouter (même mesure que la version en cours) · ≡ glisser pour changer l'ordre · ★ favorite (se lance par défaut) · œil : masquer (reste dans Dossiers et Tous) · Sortir : rangé ici par erreur, redevient un projet à part.")
            }
            .font(.system(size: 12)).opacity(0.55).padding(.top, 10)
        }
    }
    private func row(_ t: Track, _ p: Project, ids: [String]) -> some View {
        let hidden = lib.hiddenV.contains(t.id)
        let lastShown = !hidden && p.list.count == 1
        let many = p.list.count + p.hiddenList.count > 1
        let cur = deck.track == t
        let fav = t == p.main
        return HStack(spacing: 8) {
            if many { handle(t, ids: ids).opacity(openArtists == nil ? 1 : 0.2).allowsHitTesting(openArtists == nil) }
            Button { listen(t, p) } label: {
                Image(systemName: cur && deck.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 14, weight: .bold))
                    .frame(width: 38, height: 38)
                    .foregroundStyle(cur ? Theme.bg : .white)
                    .background(cur ? Theme.lime : .white.opacity(0.1), in: Circle())
                    .contentTransition(.identity)
            }
            .buttonStyle(Snap())
            VStack(alignment: .leading, spacing: 3) {
                Menu {
                    Button { renaming = t } label: { Label("Renommer la version", systemImage: "pencil") }
                } label: {
                    HStack(spacing: 6) {
                        Text(many ? p.vname(t) : lib.displayTitle(t))
                            .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.4)
                        if hidden { Text("masquée").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange) }
                    }
                    .foregroundStyle(.white)
                }
                versionArtists(t)
                Text("\(t.stem).\(t.url.pathExtension) · \(t.folder)")
                    .font(.system(size: 12)).opacity(0.45).lineLimit(1)
            }
            .opacity(hidden ? 0.5 : 1)
            Spacer(minLength: 2)
            if many {
                Button { if !fav { lib.setMain(t); message = "« \(p.vname(t)) » se lance par défaut" } } label: {
                    Image(systemName: fav ? "star.fill" : "star").font(.system(size: 15, weight: .semibold))
                        .frame(width: 34, height: 36).foregroundStyle(fav ? Theme.lime : .white.opacity(0.75))
                }
                .accessibilityLabel(fav ? "Version favorite" : "En faire la version favorite")
            }
            Button { lib.setHidden(t, !hidden) } label: {
                Image(systemName: hidden ? "eye" : "eye.slash").font(.system(size: 14, weight: .semibold))
                    .frame(width: 36, height: 34).background(.white.opacity(0.1), in: Capsule())
            }
            .disabled(lastShown || fav).opacity(lastShown || fav ? 0.3 : 1)
            .accessibilityLabel(hidden ? "Afficher cette version" : "Masquer cette version")
            if many {
                Button { out(t, p) } label: {
                    Text("Sortir").font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10).frame(height: 34)
                        .background(.white.opacity(0.1), in: Capsule())
                }
            }
        }
        .padding(.horizontal, 4)
    }
    private func many(_ p: Project) -> Bool { p.list.count + p.hiddenList.count > 1 }
    private func binding(_ t: Track) -> Binding<[String]> {
        Binding(get: { vArtists[t.id] ?? [] }, set: { vArtists[t.id] = $0 })
    }
    /// Artistes d'une version, sous son nom : × pour retirer, + pour ajouter (sans quitter l'écran)
    private func versionArtists(_ t: Track) -> some View {
        let list = vArtists[t.id] ?? []
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(list, id: \.self) { a in
                    Button { withAnimation(.easeOut(duration: 0.15)) { vArtists[t.id]?.removeAll { $0 == a } } } label: {
                        HStack(spacing: 4) {
                            Text(a).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).opacity(0.6)
                        }
                        .padding(.horizontal, 8).frame(height: 22)
                        .foregroundStyle(Theme.lime).background(Theme.lime.opacity(0.14), in: Capsule())
                    }
                    .accessibilityLabel("\(a), retirer de cette version")
                }
                Button { withAnimation(.easeOut(duration: 0.15)) { openArtists = openArtists == t.id ? nil : t.id } } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                        if list.isEmpty { Text("artiste").font(.system(size: 12, weight: .semibold)) }
                    }
                    .padding(.horizontal, 8).frame(minWidth: 26).frame(height: 22)
                    .foregroundStyle(.white.opacity(0.8))
                    .background(.white.opacity(openArtists == t.id ? 0.22 : 0.1), in: Capsule())
                }
                .accessibilityLabel("Ajouter un artiste à cette version")
            }
        }
        .frame(height: 22)
    }
    /// Ce qu'on ajoute / retire aux artistes du projet est ajouté / retiré sur chaque version
    private func spread(_ old: [String], _ new: [String]) {
        let n = { (s: String) in Library.norm(s) }
        let added = new.filter { a in !old.contains { n($0) == n(a) } }
        let removed = Set(old.filter { a in !new.contains { n($0) == n(a) } }.map(n))
        for (k, cur) in vArtists {
            if cur.map(n) == old.map(n) { vArtists[k] = new; continue }      // même liste que le projet : on suit, ordre compris
            var a = cur.filter { !removed.contains(n($0)) }
            for x in added where !a.contains(where: { n($0) == n(x) }) { a.append(x) }
            vArtists[k] = a
        }
    }
    /// Poignée : on glisse la ligne, elle échange sa place avec la voisine à mi-hauteur
    private func handle(_ t: Track, ids: [String]) -> some View {
        Image(systemName: "line.3.horizontal").font(.system(size: 16, weight: .semibold)).opacity(0.6)
            .frame(width: 28, height: Self.rowH).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in
                    var d = drag ?? Drag(id: t.id, ids: ids, acc: 0)
                    guard var i = d.ids.firstIndex(of: t.id) else { return }
                    var off = v.translation.height - d.acc
                    var moved = false
                    while off > Self.rowH / 2 && i < d.ids.count - 1 { d.ids.swapAt(i, i + 1); i += 1; d.acc += Self.rowH; off -= Self.rowH; moved = true }
                    while off < -Self.rowH / 2 && i > 0 { d.ids.swapAt(i, i - 1); i -= 1; d.acc -= Self.rowH; off += Self.rowH; moved = true }
                    if moved { UISelectionFeedbackGenerator().selectionChanged() }
                    dragOff = off
                    withAnimation(.easeOut(duration: 0.15)) { drag = d }
                }
                .onEnded { _ in
                    if let d = drag { lib.setOrder(d.ids) }
                    drag = nil; dragOff = 0
                })
            .accessibilityLabel("Glisser pour changer l'ordre")
    }
    /// Écouter une version : à la même mesure si une version du projet joue déjà, sinon depuis le début
    private func listen(_ t: Track, _ p: Project) {
        if deck.track == t { deck.toggle(); return }
        if let cur = deck.track, lib.members(of: p).contains(cur) {
            if !deck.isPlaying { deck.play() }
            deck.switchVersion(t)
        } else {
            deck.load(t, in: p.list, autoplay: true)
        }
    }
    /// Sons sortis pendant que la feuille est ouverte : on peut les remettre
    private var taken: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SORTIS DU PROJET").font(.system(size: 13, weight: .bold)).opacity(0.6).padding(.top, 8)
            ForEach(undo) { d in
                HStack {
                    Text(lib.displayTitle(d.track)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer()
                    pillButton("Remettre") {
                        lib.reattach(d); undo.removeAll { $0.id == d.id }
                        message = "« \(lib.displayTitle(d.track)) » remis dans le projet"
                    }
                }
            }
        }
    }
    private func out(_ t: Track, _ p: Project) {
        // si on sort le son qui sert de repère, on prend un autre son du projet
        if t.id == anchor.id, let other = lib.members(of: p).first(where: { $0.id != t.id }) { anchor = other }
        if let d = lib.detach(t) {
            undo.append(d)
            message = "« \(lib.displayTitle(t)) » est maintenant un projet à part"
        }
    }
    private func save() {
        if let p { for t in lib.members(of: p) { if let a = vArtists[t.id], a != startV[t.id] { lib.setArtists(a, for: [t]) } } }
        if let p, name.trimmingCharacters(in: .whitespaces) != startName.trimmingCharacters(in: .whitespaces) { lib.renameProject(p, name) }
        Deck.shared.refreshTrack()
        dismiss()
    }
}
