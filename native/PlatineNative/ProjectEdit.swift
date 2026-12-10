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
    @State private var message: String?
    @State private var undo: [Library.Detach] = []

    private var p: Project? { lib.project(of: anchor) }

    var body: some View {
        NavigationStack {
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
                        versions(p)
                    }
                    if !undo.isEmpty { taken }
                }
                .padding(20)
            }
            .foregroundStyle(.white)
            .background(Theme.bg.ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
        .edgeBack { dismiss() }
        .onAppear { name = p?.name ?? ""; startName = name }
    }

    private func versions(_ p: Project) -> some View {
        let all = (p.list + p.hiddenList).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 10) {
            Text(all.count > 1 ? "\(all.count) VERSIONS" : "1 VERSION").font(.system(size: 13, weight: .bold)).opacity(0.6).padding(.top, 8)
            ForEach(all) { t in row(t, p) }
            if p.dupeCount > 0 {
                Text("\(p.dupeCount) doublon\(p.dupeCount > 1 ? "s" : "") (même audio, autre nom ou autre qualité) rangé\(p.dupeCount > 1 ? "s" : "") avec leur version : seul le meilleur fichier est montré.")
                    .font(.system(size: 12)).opacity(0.55)
            }
            Text("Masquer : la version n'apparaît plus dans le projet, elle reste dans Dossiers et Tous.\nSortir : le son a été rangé ici par erreur, il redevient un projet à part et Platine ne le reproposera plus ici.")
                .font(.system(size: 12)).opacity(0.55)
        }
    }
    private func row(_ t: Track, _ p: Project) -> some View {
        let hidden = lib.hiddenV.contains(t.id)
        let lastShown = !hidden && p.list.count == 1
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if t == p.main { Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(Theme.lime) }
                    Text(p.list.count + p.hiddenList.count > 1 ? Names.versionLabel(t.title, base: p.base) : lib.displayTitle(t))
                        .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if hidden { Text("masquée").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange) }
                }
                Text("\(t.stem).\(t.url.pathExtension) · \(t.folder)").font(.system(size: 12)).opacity(0.45).lineLimit(1)
            }
            .opacity(hidden ? 0.5 : 1)
            Spacer(minLength: 4)
            Button { lib.setHidden(t, !hidden) } label: {
                Image(systemName: hidden ? "eye" : "eye.slash").font(.system(size: 15, weight: .semibold))
                    .frame(width: 40, height: 36).background(.white.opacity(0.1), in: Capsule())
            }
            .disabled(lastShown).opacity(lastShown ? 0.3 : 1)
            .accessibilityLabel(hidden ? "Afficher cette version" : "Masquer cette version")
            if p.list.count + p.hiddenList.count > 1 {
                Button { out(t, p) } label: {
                    Text("Sortir").font(.system(size: 14, weight: .semibold)).padding(.horizontal, 12).frame(height: 36)
                        .background(.white.opacity(0.1), in: Capsule())
                }
            }
        }
        .padding(.vertical, 4)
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
        if let p, name.trimmingCharacters(in: .whitespaces) != startName.trimmingCharacters(in: .whitespaces) { lib.renameProject(p, name) }
        Deck.shared.refreshTrack()
        dismiss()
    }
}
