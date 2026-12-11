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
                    Text("Choisir une pochette").font(.system(size: Theme.fs * 15, weight: .semibold)).padding(.horizontal, 14).frame(height: 38)
                        .foregroundStyle(Theme.bg).background(Theme.main, in: Capsule())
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
                        if let m = message { Text(m).font(.system(size: Theme.fs * 13)).foregroundStyle(Theme.main) }
                        Text("La pochette vaut pour toutes les versions du projet.").font(.system(size: Theme.fs * 12)).opacity(0.55)
                        Field(label: "Nom du projet", text: $name, placeholder: "Nom automatique (tiré des fichiers)")
                        Text("Laisse vide pour revenir au nom tiré des fichiers. Le BPM se règle version par version (toucher le BPM au lecteur).")
                            .font(.system(size: Theme.fs * 12)).opacity(0.55)
                        ArtistPicker(label: "Artistes du projet", selection: $artists)
                        Text("Ajouter ou retirer ici le fait sur toutes les versions. Chaque version peut aussi avoir ses propres artistes : + et × sous son nom.")
                            .font(.system(size: Theme.fs * 12)).opacity(0.55)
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

    private static let rowH: CGFloat = 112
    private func versions(_ p: Project) -> some View {
        let all = (p.list + p.hiddenList).sorted { a, b in a == p.main ? b != p.main : b == p.main ? false : lib.rank(a, b) }
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = drag?.ids ?? all.map(\.id)
        return VStack(alignment: .leading, spacing: 0) {
            Text(all.count > 1 ? "\(all.count) VERSIONS" : "1 VERSION").font(.system(size: Theme.fs * 13, weight: .bold)).opacity(0.6)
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
                Text("▶ écouter (même mesure que la version en cours) · ≡ glisser pour changer l'ordre · ★ favorite (se lance par défaut) · « … » : renommer, masquer (reste dans Dossiers et Tous) ou sortir du projet (rangé ici par erreur).")
            }
            .font(.system(size: Theme.fs * 12)).opacity(0.55).padding(.top, 10)
        }
    }
    /// Une version = une petite carte : ligne du haut (écouter, nom, favorite, menu « … »),
    /// ligne du bas en pleine largeur pour ses artistes (× retire, « + Artiste » ajoute)
    private func row(_ t: Track, _ p: Project, ids: [String]) -> some View {
        let hidden = lib.hiddenV.contains(t.id)
        let lastShown = !hidden && p.list.count == 1
        let many = p.list.count + p.hiddenList.count > 1
        let cur = deck.track == t
        let fav = t == p.main
        return HStack(spacing: 6) {
            // la favorite reste en tête : pas de poignée
            if many { handle(t, ids: ids, pinned: p.main.id).opacity(fav ? 0 : openArtists == nil ? 1 : 0.2).allowsHitTesting(openArtists == nil && !fav) }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button { listen(t, p) } label: {
                        Image(systemName: cur && deck.isPlaying ? "pause.fill" : "play.fill").font(.system(size: Theme.fs * 14, weight: .bold))
                            .frame(width: 38, height: 38)
                            .foregroundStyle(cur ? Theme.bg : .white)
                            .background(cur ? Theme.main : .white.opacity(0.1), in: Circle())
                            .contentTransition(.identity)
                    }
                    .buttonStyle(Snap())
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(many ? p.vname(t) : lib.displayTitle(t))
                                .font(.system(size: Theme.fs * 16, weight: .semibold)).lineLimit(1)
                            if hidden { Text("masquée").font(.system(size: Theme.fs * 12, weight: .semibold)).foregroundStyle(.orange) }
                        }
                        Text("\(t.stem).\(t.url.pathExtension) · \(t.folder)")
                            .font(.system(size: Theme.fs * 12)).opacity(0.45).lineLimit(1)
                    }
                    .opacity(hidden ? 0.55 : 1)
                    Spacer(minLength: 2)
                    if many {
                        Button { if !fav { lib.setMain(t); message = "« \(p.vname(t)) » se lance par défaut" } } label: {
                            Image(systemName: fav ? "star.fill" : "star").font(.system(size: Theme.fs * 16, weight: .semibold))
                                .frame(width: 36, height: 38).foregroundStyle(fav ? Theme.main : .white.opacity(0.75))
                        }
                        .accessibilityLabel(fav ? "Version favorite" : "En faire la version favorite")
                    }
                    Menu {
                        Button { renaming = t } label: { Label("Renommer la version", systemImage: "pencil") }
                        if !(lastShown || fav) {
                            Button { lib.setHidden(t, !hidden) } label: {
                                Label(hidden ? "Afficher cette version" : "Masquer cette version", systemImage: hidden ? "eye" : "eye.slash")
                            }
                        }
                        if many {
                            Button(role: .destructive) { out(t, p) } label: { Label("Sortir du projet (erreur)", systemImage: "arrow.up.forward.square") }
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: Theme.fs * 16, weight: .bold))
                            .frame(width: 38, height: 38).background(.white.opacity(0.1), in: Circle())
                    }
                    .accessibilityLabel("Autres actions sur cette version")
                }
                versionArtists(t)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .padding(.vertical, 4)
    }
    private func many(_ p: Project) -> Bool { p.list.count + p.hiddenList.count > 1 }
    private func binding(_ t: Track) -> Binding<[String]> {
        Binding(get: { vArtists[t.id] ?? [] }, set: { vArtists[t.id] = $0 })
    }
    /// Artistes d'une version, sur toute la largeur de la carte : × pour retirer, « + Artiste » pour ajouter
    private func versionArtists(_ t: Track) -> some View {
        let list = vArtists[t.id] ?? []
        let open = openArtists == t.id
        return HStack(spacing: 6) {
            if !list.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(list, id: \.self) { a in
                            Button { withAnimation(.easeOut(duration: 0.15)) { vArtists[t.id]?.removeAll { $0 == a } } } label: {
                                HStack(spacing: 6) {
                                    Text(a).font(.system(size: Theme.fs * 14, weight: .semibold)).lineLimit(1)
                                    Image(systemName: "xmark").font(.system(size: Theme.fs * 9, weight: .heavy)).opacity(0.7)
                                }
                                .padding(.leading, 12).padding(.trailing, 10).frame(height: 32)
                                .foregroundStyle(Theme.main).background(Theme.main.opacity(0.14), in: Capsule())
                            }
                            .accessibilityLabel("\(a), retirer de cette version")
                        }
                    }
                }
                .scrollClipDisabled(false)
            }
            // bouton d'ajout toujours visible au bout de la ligne
            Button { withAnimation(.easeOut(duration: 0.15)) { openArtists = open ? nil : t.id } } label: {
                HStack(spacing: 5) {
                    Image(systemName: open ? "chevron.up" : "plus").font(.system(size: Theme.fs * 11, weight: .bold))
                    if list.isEmpty || open { Text(open ? "Fermer" : "Artiste").font(.system(size: Theme.fs * 14, weight: .semibold)) }
                }
                .padding(.horizontal, list.isEmpty || open ? 12 : 0).frame(minWidth: 32).frame(height: 32)
                .foregroundStyle(.white.opacity(0.85))
                .background(.white.opacity(open ? 0.16 : 0.04), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: open ? [] : [4, 3])))
            }
            .accessibilityLabel(open ? "Fermer l'ajout d'artiste" : "Ajouter un artiste à cette version")
            if list.isEmpty { Spacer(minLength: 0) }
        }
        .frame(height: 32)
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
    private func handle(_ t: Track, ids: [String], pinned: String) -> some View {
        Image(systemName: "line.3.horizontal").font(.system(size: Theme.fs * 16, weight: .semibold)).opacity(0.6)
            .frame(width: 28, height: Self.rowH).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { v in
                    var d = drag ?? Drag(id: t.id, ids: ids, acc: 0)
                    guard var i = d.ids.firstIndex(of: t.id) else { return }
                    var off = v.translation.height - d.acc
                    var moved = false
                    while off > Self.rowH / 2 && i < d.ids.count - 1 { d.ids.swapAt(i, i + 1); i += 1; d.acc += Self.rowH; off -= Self.rowH; moved = true }
                    let top = d.ids.first == pinned ? 1 : 0      // personne ne passe devant la favorite
                    while off < -Self.rowH / 2 && i > top { d.ids.swapAt(i, i - 1); i -= 1; d.acc -= Self.rowH; off += Self.rowH; moved = true }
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
            Text("SORTIS DU PROJET").font(.system(size: Theme.fs * 13, weight: .bold)).opacity(0.6).padding(.top, 8)
            ForEach(undo) { d in
                HStack {
                    Text(lib.displayTitle(d.track)).font(.system(size: Theme.fs * 15, weight: .semibold)).lineLimit(1)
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

// MARK: - Ajouter à un projet
/// Ce qu'on ajoute : tout le projet de ce fichier (fusion), ou ce fichier seul
struct JoinItem: Identifiable {
    let id = UUID()
    let track: Track
    let whole: Bool
}

/// Choisir le projet d'arrivée : les plus proches (même BPM, même tonalité) d'abord, recherche, écoute, confirmation
struct AttachView: View {
    let item: JoinItem
    var done: (String) -> Void = { _ in }
    @ObservedObject private var lib = Library.shared
    @ObservedObject private var deck = Deck.shared
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var target: Project?

    private var from: Project? { lib.project(of: item.track) }
    private var whole: Bool { item.whole && (from.map { $0.list.count + $0.hiddenList.count } ?? 1) > 1 }
    private var what: String {
        if item.whole, let f = from { return f.name }
        return from.map { $0.list.count > 1 ? $0.label(item.track) : $0.name } ?? lib.displayTitle(item.track)
    }
    private var count: Int { whole ? (from.map { $0.list.count + $0.hiddenList.count } ?? 1) : 1 }
    private var others: [Project] { lib.projects.filter { $0.main.id != from?.main.id } }
    /// Proximité : même BPM (ou moitié / double), même tonalité
    private func near(_ p: Project) -> Int {
        var s = 0
        if let a = item.track.bpm, let b = p.bpm, a > 0, b > 0 {
            let r = max(a, b) / min(a, b)
            if abs(a - b) < 1.5 || abs(r - 2) < 0.03 { s += 2 }
        }
        if let k = item.track.key, k == p.main.key { s += 1 }
        return s
    }
    private func matches(_ p: Project) -> Bool {
        let q = Names.deaccent(search.lowercased()).trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return true }
        if Names.deaccent(p.name.lowercased()).contains(q) { return true }
        return p.list.contains { Names.deaccent(lib.displayTitle($0).lowercased()).contains(q) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    SheetHead(title: "Ajouter à un projet", left: nil, right: "Annuler", onRight: { dismiss() })
                    Text(whole ? "Les \(count) versions de « \(what) » rejoignent le projet que tu choisis."
                               : "« \(what) » rejoint le projet que tu choisis, comme une nouvelle version.")
                        .font(.system(size: Theme.fs * 15, weight: .medium))
                    Text(whole ? "Elles prennent le nom, les artistes et la pochette du projet choisi, qui garde aussi sa favorite. Tes fichiers ne bougent pas."
                               : "Elle prend le nom, les artistes et la pochette du projet choisi. Tes fichiers ne bougent pas.")
                        .font(.system(size: Theme.fs * 12.5)).opacity(0.55)
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").opacity(0.5)
                        TextField("Chercher un projet", text: $search).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    .padding(.horizontal, 14).frame(height: 44)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .padding(.top, 4)
                    let all = others.filter(matches)
                    let close = search.isEmpty ? Array(all.filter { near($0) > 0 }.sorted { near($0) > near($1) }.prefix(5)) : []
                    let rest = all.filter { p in !close.contains { $0.id == p.id } }
                    if !close.isEmpty {
                        head("Les plus proches (même BPM ou tonalité)")
                        ForEach(close) { row($0) }
                        if !rest.isEmpty { head("Les autres projets") }
                    }
                    ForEach(rest) { row($0) }
                    if all.isEmpty { Text("Aucun projet trouvé").font(.system(size: Theme.fs * 14)).opacity(0.5).padding(.top, 20) }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.immediately)
            .foregroundStyle(.white)
            .background(Theme.bg.ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
        .confirmationDialog(target.map { "Ajouter « \(what) » à « \($0.name) » ?" } ?? "", isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
                            titleVisibility: .visible, presenting: target) { p in
            Button(whole ? "Ajouter les \(count) versions" : "Ajouter") {
                let msg = "« \(what) » ajouté à « \(p.name) »"
                lib.attach(item.track, whole: item.whole, to: p)
                deck.refreshTrack(); deck.reloadCover()
                done(msg)
                dismiss()
            }
            Button("Annuler", role: .cancel) {}
        } message: { p in
            Text(whole ? "Le projet « \(what) » disparaît : ses versions prennent le nom, les artistes et la pochette de « \(p.name) ». Pour en retirer une : Sortir du projet."
                       : "Cette version prend le nom, les artistes et la pochette de « \(p.name) ». Pour la retirer : Sortir du projet.")
        }
    }

    private func head(_ s: String) -> some View {
        Text(s).font(.system(size: Theme.fs * 13, weight: .semibold)).opacity(0.6).padding(.top, 10)
    }
    private func row(_ p: Project) -> some View {
        let current = deck.track.map { p.list.contains($0) } ?? false
        let n = p.list.count + p.hiddenList.count
        let sub = ["\(n) version\(n > 1 ? "s" : "")", fmtBpm(p.bpm), p.main.key].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 12) {
            Button { target = p } label: {
                HStack(spacing: 12) {
                    CDThumb(cover: p.cover, size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.name).font(.system(size: Theme.fs * 16, weight: .semibold)).lineLimit(1)
                        Text(sub).font(.system(size: Theme.fs * 13)).opacity(0.55).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                if current { deck.toggle() } else { deck.load(p.main, in: [p.main], autoplay: true) }
            } label: {
                Image(systemName: current && deck.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: Theme.fs * 14, weight: .bold)).frame(width: 38, height: 38)
                    .background(.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(Snap())
        }
        .padding(.vertical, 4)
    }
}
