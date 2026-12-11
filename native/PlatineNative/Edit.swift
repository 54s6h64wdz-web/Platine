// Feuilles de la V1 : Modifier un son (pochette, titre, artiste, BPM, tonalité, projet, notes),
// Ajuster la pochette sur le disque, Chercher une image (Openverse), Ajouter à une playlist,
// Playlist intelligente, Paramètres.
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Petits éléments communs des feuilles
struct SheetHead: View {
    var title: String
    var left: String? = "Annuler"
    var right: String = "OK"
    var onLeft: () -> Void = {}
    var onRight: () -> Void
    var body: some View {
        HStack {
            if let l = left {
                Button(l, action: onLeft).font(.system(size: Theme.fs * 15, weight: .semibold))
                    .padding(.horizontal, 14).frame(height: 38).background(.white.opacity(0.1), in: Capsule())
            } else { Color.clear.frame(width: 60, height: 38) }
            Spacer()
            Text(title).font(.system(size: Theme.fs * 17, weight: .bold)).lineLimit(1)
            Spacer()
            Button(right, action: onRight).font(.system(size: Theme.fs * 15, weight: .bold))
                .padding(.horizontal, 18).frame(height: 38).foregroundStyle(Theme.bg).background(Theme.main, in: Capsule())
        }
    }
}
struct Field: View {
    var label: String
    @Binding var text: String
    var placeholder = ""
    var numeric = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: Theme.fs * 13, weight: .semibold)).opacity(0.7)
            TextField(placeholder, text: $text)
                .keyboardType(numeric ? .decimalPad : .default)
                .padding(.horizontal, 14).frame(height: 46)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}
func pillButton(_ s: String, accent: Bool = false, _ act: @escaping () -> Void) -> some View {
    Button(action: act) {
        Text(s).font(.system(size: Theme.fs * 14, weight: .semibold)).padding(.horizontal, 14).frame(height: 36)
            .foregroundStyle(accent ? Theme.bg : .white)
            .background(accent ? Theme.main : .white.opacity(0.12), in: Capsule())
    }
}

// MARK: - Modifier un son
struct TrackEditView: View {
    let track: Track
    @ObservedObject private var lib = Library.shared
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var artists: [String] = []
    @State private var version = ""
    @State private var bpm = ""
    @State private var key = ""
    @State private var project = ""
    @State private var notes = ""
    @State private var message: String?
    @State private var outDone: Library.Detach?
    @State private var joining: JoinItem?
    @ObservedObject private var prefs = Prefs.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SheetHead(title: "Modifier la version", onLeft: { dismiss() }, onRight: save)
                    CoverChooser(track: track, title: lib.project(of: track)?.name ?? title, message: $message)
                    if let m = message { Text(m).font(.system(size: Theme.fs * 13)).foregroundStyle(Theme.main) }
                    Text(prefs.writeTags ? "La pochette vaut pour toutes les versions du projet et s'écrit dans chacun de leurs fichiers (aucune image ajoutée dans tes dossiers)." : "La pochette vaut pour toutes les versions du projet. Pour l'écrire dans les fichiers : bouton plus bas, ou Paramètres → « Modifier automatiquement les métadonnées ».")
                        .font(.system(size: Theme.fs * 12)).opacity(0.55)
                    Field(label: "Titre", text: $title)
                    if let p = lib.project(of: track), lib.members(of: p).count > 1 {
                        Field(label: "Nom de la version", text: $version, placeholder: Names.versionLabel(track.title, base: p.base))
                    }
                    ArtistPicker(label: "Artistes de cette version", selection: $artists)
                    Text("Pour tout le projet : Modifier → Le projet, ou toucher le nom de l'artiste au lecteur.").font(.system(size: Theme.fs * 12)).opacity(0.55)
                    HStack(spacing: 12) {
                        Field(label: "BPM", text: $bpm, numeric: true)
                        Field(label: "Tonalité", text: $key, placeholder: "ex : G min")
                    }
                    pillButton("Ajouter à un projet…") { apply(); joining = JoinItem(track: track, whole: false) }
                    Text("Projet actuel : « \(lib.project(of: track)?.name ?? "") ». Pour ranger cette version dans un autre projet.").font(.system(size: Theme.fs * 12)).opacity(0.55)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notes").font(.system(size: Theme.fs * 13, weight: .semibold)).opacity(0.7)
                        TextField("Idées, artiste visé, version…", text: $notes, axis: .vertical).lineLimit(3...8)
                            .padding(14).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    }
                    Text("Fichier : \(track.stem) · \(track.folder)").font(.system(size: Theme.fs * 12)).opacity(0.45)
                    if let p = lib.project(of: track), p.list.count > 1, p.main != track {
                        pillButton("★ En faire la version principale") { lib.setMain(track); message = "Version principale du projet" }
                    }
                    if let p = lib.project(of: track), lib.members(of: p).count > 1 {
                        pillButton("Sortir de ce projet") {
                            apply()
                            outDone = lib.detach(track)
                            if outDone != nil { project = "" }      // sinon « OK » le remettrait dans le projet
                            if let d = outDone { message = "Sorti de « \(d.from) » : c'est maintenant un projet à part" }
                        }
                    } else if let d = outDone {
                        pillButton("Remettre dans « \(d.from) »") { lib.reattach(d); project = d.projects[track.id] ?? ""; outDone = nil; message = "Remis dans « \(d.from) »" }
                    }
                    let versions = lib.project(of: track)?.list.count ?? 1
                    pillButton(versions > 1 ? "Écrire les infos dans les \(versions) versions" : "Écrire les infos dans le fichier") {
                        apply()
                        message = "Écriture…"
                        // toutes les versions du projet : chacune son titre et son BPM, la même pochette
                        let list = lib.project(of: track)?.list ?? [lib.tracks.first { $0.id == track.id } ?? track]
                        Tagger.shared.writeAll(list, force: !Prefs.shared.writeTags) { message = $0 }
                    }
                }
                .padding(20)
            }
            .foregroundStyle(.white)
            .background(Theme.bg.ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
        .edgeBack { dismiss() }
        .sheet(item: $joining) { j in
            AttachView(item: j) { msg in project = lib.meta(track).project ?? ""; outDone = nil; message = msg }
        }
        .onAppear {
            let m = lib.meta(track)
            title = m.title ?? track.title; artists = m.artistList; version = m.version ?? ""; bpm = (m.bpm ?? track.bpm).map { fmtBpmPlain($0) } ?? ""
            key = m.key ?? track.key ?? Families.shared.keys[track.id] ?? ""; project = m.project ?? ""; notes = m.notes ?? ""
        }
    }

    private func save() { apply(); dismiss() }
    /// Enregistre ce qui est tapé dans Platine (sans fermer)
    private func apply() {
        let b = Double(bpm.replacingOccurrences(of: ",", with: "."))
        let t = title.trimmingCharacters(in: .whitespaces)
        var m = TrackMeta()
        m.title = t.isEmpty || t == track.stem ? nil : t
        m.setArtists(artists)
        let v = version.trimmingCharacters(in: .whitespaces)
        m.version = v.isEmpty || v == lib.project(of: track).map({ Names.versionLabel(track.title, base: $0.base) }) ? nil : v
        let nameBpm = Names.meta(track.stem).bpm
        m.bpm = (b != nil && b! >= 40 && b! <= 250 && b != nameBpm) ? b : nil
        let k = key.trimmingCharacters(in: .whitespaces)
        m.key = k.isEmpty || k == Names.meta(track.stem).key || k == Families.shared.keys[track.id] ? nil : k
        m.project = project.trimmingCharacters(in: .whitespaces).isEmpty ? nil : project.trimmingCharacters(in: .whitespaces)
        m.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes
        if m != lib.meta(track) { lib.setMeta(track, m) }
        Deck.shared.refreshTrack()
    }
}
struct IdentImage: Identifiable { let id = UUID(); let img: UIImage }

// MARK: - Ajuster la pochette (on la place sur le disque, comme la V1)
struct CoverAdjustView: View {
    let image: UIImage
    var title: String
    var done: (Data?) -> Void
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var off: CGSize = .zero
    @State private var baseOff: CGSize = .zero
    private let side: CGFloat = 280

    var body: some View {
        VStack(spacing: 18) {
            SheetHead(title: "Ajuster la pochette", onLeft: { done(nil) }, onRight: { done(render()) })
            ZStack {
                Image(uiImage: DiscArt.base(side)).resizable().frame(width: side, height: side)
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: side, height: side)
                    .scaleEffect(zoom).offset(off)
                    .frame(width: side * 0.952, height: side * 0.952).clipShape(Circle())
                    .mask(RadialGradient(stops: [.init(color: .clear, location: 0.319), .init(color: .black, location: 0.325)],
                                         center: .center, startRadius: 0, endRadius: side * 0.476))
                Image(uiImage: DiscArt.sheen(side)).resizable().frame(width: side, height: side).allowsHitTesting(false)
            }
            .frame(width: side, height: side)
            .contentShape(Circle())
            .gesture(DragGesture().onChanged { v in off = CGSize(width: baseOff.width + v.translation.width, height: baseOff.height + v.translation.height) }
                .onEnded { _ in baseOff = off })
            .simultaneousGesture(MagnifyGesture().onChanged { v in zoom = max(1, min(4, baseZoom * v.magnification)) }.onEnded { _ in baseZoom = zoom })
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text("Zoom").opacity(0.8); Spacer(); Text("\(Int(zoom * 100)) %").bold().monospacedDigit() }
                Slider(value: Binding(get: { zoom }, set: { zoom = $0; baseZoom = $0 }), in: 1...4).tint(Theme.main)
            }
            .padding(16).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
            Text("Fais glisser l'image sur le disque pour la placer, pince ou utilise le curseur pour zoomer.")
                .font(.system(size: Theme.fs * 13)).opacity(0.6).multilineTextAlignment(.center)
            pillButton("Recentrer") { withAnimation { zoom = 1; baseZoom = 1; off = .zero; baseOff = .zero } }
            Spacer()
        }
        .padding(20)
        .foregroundStyle(.white)
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .edgeBack { done(nil) }
    }

    /// Carré de 800 px, cadré comme à l'écran
    private func render() -> Data? {
        let out: CGFloat = 800, k = out / side
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0 else { return nil }
        let fill = max(side / w, side / h) * zoom
        let dw = w * fill * k, dh = h * fill * k
        let r = UIGraphicsImageRenderer(size: CGSize(width: out, height: out), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        let img = r.image { _ in
            UIColor.black.setFill(); UIRectFill(CGRect(x: 0, y: 0, width: out, height: out))
            image.draw(in: CGRect(x: out / 2 - dw / 2 + off.width * k, y: out / 2 - dh / 2 + off.height * k, width: dw, height: dh))
        }
        return img.jpegData(compressionQuality: 0.88)
    }
}

// MARK: - Chercher une image (images libres de droits, Openverse)
struct ImageSearchView: View {
    @State var query: String
    var pick: (UIImage) -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    struct Photo: Identifiable { let id = UUID(); let thumb: URL; let tries: [URL]; let credit: String }
    @State private var photos: [Photo] = []
    @State private var page = 1
    @State private var more = false
    @State private var loading = false
    @State private var status: String?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                TextField("ex. néon, désert, voiture la nuit…", text: $query).submitLabel(.search)
                    .onSubmit { search(reset: true) }
                    .padding(.horizontal, 14).frame(height: 44).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                pillButton("OK", accent: true) { search(reset: true) }
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 6)], spacing: 6) {
                    ForEach(photos) { p in
                        AsyncImage(url: p.thumb) { img in img.resizable().scaledToFill() } placeholder: { Color.white.opacity(0.06) }
                            .frame(height: 104).clipped().clipShape(RoundedRectangle(cornerRadius: 10))
                            .onTapGesture { fetch(p) }
                    }
                }
                if more { pillButton(loading ? "…" : "Plus d'images") { search(reset: false) }.padding(.top, 10) }
                if let s = status { Text(s).font(.system(size: Theme.fs * 13)).opacity(0.65).padding(.top, 10) }
            }
            HStack {
                Button("Chercher sur Google Images ›") {
                    let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                    if let u = URL(string: "https://www.google.com/search?tbm=isch&q=\(q)") { openURL(u) }
                }
                Spacer()
                Text("Images libres : Openverse").opacity(0.6)
            }
            .font(.system(size: Theme.fs * 12.5))
        }
        .padding(16)
        .foregroundStyle(.white)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Chercher une image").navigationBarTitleDisplayMode(.inline)
        .onAppear { if photos.isEmpty && !query.isEmpty { search(reset: true) } }
    }

    private func search(reset: Bool) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, !loading else { return }
        if reset { page = 1; photos = [] } else { page += 1 }
        loading = true; status = nil
        var c = URLComponents(string: "https://api.openverse.org/v1/images/")!
        c.queryItems = [.init(name: "q", value: q), .init(name: "page_size", value: "20"), .init(name: "page", value: "\(page)")]
        var req = URLRequest(url: c.url!); req.setValue("application/json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: req) { d, r, _ in
            var list: [Photo] = [], next = false, err: String?
            if (r as? HTTPURLResponse)?.statusCode == 429 { err = "Trop de recherches d'un coup : réessaie dans une minute." }
            else if let d, let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                for x in j["results"] as? [[String: Any]] ?? [] {
                    let url = (x["url"] as? String).flatMap(URL.init(string:))
                    let th = (x["thumbnail"] as? String).flatMap(URL.init(string:))
                    guard let thumb = th ?? url else { continue }
                    var tries: [URL] = []
                    if let url { tries.append(url) }
                    if let s = x["thumbnail"] as? String, let full = URL(string: s + (s.contains("?") ? "&" : "?") + "full_size=true") { tries.append(full) }
                    if let th { tries.append(th) }
                    list.append(Photo(thumb: thumb, tries: tries, credit: (x["creator"] as? String) ?? ""))
                }
                next = ((j["page_count"] as? Int) ?? 0) > page && page < 12
                if list.isEmpty && page == 1 { err = "Aucune image trouvée" }
            } else { err = "Recherche impossible (réseau ?)" }
            DispatchQueue.main.async { photos += list; more = next; loading = false; status = err }
        }.resume()
    }
    private func fetch(_ p: Photo) {
        status = "Téléchargement…"
        func attempt(_ i: Int) {
            guard i < p.tries.count else { DispatchQueue.main.async { status = "Image indisponible, essaie une autre" }; return }
            URLSession.shared.dataTask(with: p.tries[i]) { d, _, _ in
                if let d, let img = UIImage(data: d), img.size.width >= 120 { DispatchQueue.main.async { status = nil; pick(img) } }
                else { attempt(i + 1) }
            }.resume()
        }
        attempt(0)
    }
}

// MARK: - Ajouter à une playlist
struct AddToPlaylistView: View {
    let tracks: [Track]
    @ObservedObject private var lib = Library.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SheetHead(title: "Ajouter à une playlist", left: nil, onRight: { dismiss() })
                ForEach(lib.playlists.filter { $0.smart == nil }) { p in
                    let all = tracks.allSatisfy { p.ids.contains($0.id) }
                    Button {
                        for t in tracks where p.ids.contains(t.id) == all { lib.toggle(t, in: lib.playlists.first { $0.id == p.id } ?? p) }
                    } label: {
                        HStack {
                            Image(systemName: "music.note.list").frame(width: 40, height: 40).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading) { Text(p.name).font(.system(size: Theme.fs * 16, weight: .semibold)); Text("\(p.ids.count) version\(p.ids.count > 1 ? "s" : "")").font(.system(size: Theme.fs * 13)).opacity(0.55) }
                            Spacer()
                            Image(systemName: all ? "checkmark.circle.fill" : "circle").font(.system(size: Theme.fs * 22)).foregroundStyle(all ? Theme.main : .white.opacity(0.4))
                        }
                    }
                }
                HStack {
                    TextField("Nouvelle playlist…", text: $newName)
                        .padding(.horizontal, 14).frame(height: 44).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    pillButton("Créer", accent: true) {
                        let n = newName.trimmingCharacters(in: .whitespaces); guard !n.isEmpty else { return }
                        var p = lib.createPlaylist(n); p.ids = tracks.map(\.id); lib.updatePlaylist(p); newName = ""
                    }
                }
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .edgeBack { dismiss() }
    }
}

// MARK: - Playlist intelligente
struct SmartPlaylistView: View {
    var existing: Playlist?
    @ObservedObject private var lib = Library.shared
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var rule = SmartRule()
    @State private var bpmMin = ""
    @State private var bpmMax = ""
    private var current: SmartRule {
        var r = rule
        r.bpmMin = Double(bpmMin.replacingOccurrences(of: ",", with: ".")); r.bpmMax = Double(bpmMax.replacingOccurrences(of: ",", with: "."))
        return r
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SheetHead(title: "Playlist intelligente", onLeft: { dismiss() }) {
                    let n = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Playlist intelligente" : name
                    if var p = existing { p.name = n; p.smart = current; lib.updatePlaylist(p) } else { lib.createPlaylist(n, smart: current) }
                    dismiss()
                }
                Field(label: "Nom", text: $name, placeholder: "ex : Shortlists 140 BPM")
                Text("Dossiers (aucun coché = tous)").font(.system(size: Theme.fs * 13, weight: .semibold)).opacity(0.7)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(lib.folders, id: \.self) { f in
                        Button {
                            if let i = rule.folders.firstIndex(of: f) { rule.folders.remove(at: i) } else { rule.folders.append(f) }
                        } label: {
                            HStack {
                                Image(systemName: rule.folders.contains(f) ? "checkmark.square.fill" : "square").foregroundStyle(rule.folders.contains(f) ? Theme.main : .white.opacity(0.5))
                                Text(f).font(.system(size: Theme.fs * 14)).lineLimit(1)
                                Spacer()
                            }
                        }
                    }
                }
                .padding(12).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                HStack(spacing: 12) { Field(label: "BPM min", text: $bpmMin, numeric: true); Field(label: "BPM max", text: $bpmMax, numeric: true) }
                HStack(spacing: 12) { Field(label: "Nom contient", text: $rule.text, placeholder: "ex : GNTK"); Field(label: "Tonalité contient", text: $rule.key, placeholder: "ex : min") }
                let n = lib.tracks(of: Playlist(id: "", name: "", ids: [], smart: current, created: Date())).count
                Text("\(n) version\(n > 1 ? "s" : "") correspondent").font(.system(size: Theme.fs * 13)).opacity(0.6)
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .edgeBack { dismiss() }
        .onAppear {
            if let p = existing, let r = p.smart {
                name = p.name; rule = r
                bpmMin = r.bpmMin.map { fmtBpmPlain($0) } ?? ""; bpmMax = r.bpmMax.map { fmtBpmPlain($0) } ?? ""
            }
        }
    }
}

// MARK: - Paramètres
struct SettingsView: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var lib = Library.shared
    @Environment(\.dismiss) private var dismiss
    @State private var disc = false
    @State private var addingFolder = false
    @State private var lab = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SheetHead(title: "Paramètres", left: nil, onRight: { dismiss() })
                toggle("Normaliser le volume par défaut", $prefs.autoNorm)
                hint("Chaque version est montée à −0,3 dB de crête (exports trop faibles). Un réglage manuel du volume reste prioritaire.")
                toggle("Loop activée par défaut", $prefs.loopDefault)
                hint("Sur toutes les versions dont le BPM est connu : dans le nom, d'après les autres versions, ou détecté. Si tu coupes la Loop sur une version, elle reste coupée.")
                toggle("Détecter le BPM automatiquement", $prefs.autoBpm)
                hint("Pour les versions sans BPM dans le nom. Corrige-le en touchant le BPM au lecteur (÷2, ×2 ou à la main).")
                toggle("Modifier automatiquement les métadonnées", $prefs.writeTags)
                hint("Platine écrit le titre, l'artiste, le BPM, la tonalité et la pochette dans tes fichiers (WAV, MP3, M4A) dès que tu les changes, pour les retrouver dans FL Studio, le Finder ou Musique. Le son n'est pas touché et la date du fichier est gardée.")
                WriteAllRow()
                FamiliesSettingsRow()
                toggle("Moniteur de performances", $prefs.monitor)
                label("Downbeat par défaut")
                Picker("", selection: $prefs.downDefault) { Text("Début du fichier").tag("start"); Text("Détection auto").tag("auto") }.pickerStyle(.segmented)
                label("Ambiance du lecteur")
                Picker("", selection: $prefs.amb) { Text("Aléatoire").tag("random"); Text("Thermique").tag("thermique"); Text("Chrome").tag("chrome") }.pickerStyle(.segmented)
                hint("En aléatoire, chaque projet est Thermique ou Chrome et garde ses couleurs, toujours les mêmes, et toutes ses versions se ressemblent.")
                label("Taille des caractères")
                Picker("", selection: $prefs.textScale) {
                    Text("Petite").tag(0.9); Text("Normale").tag(1.0); Text("Grande").tag(1.15); Text("Très grande").tag(1.3)
                }.pickerStyle(.segmented)
                hint("Pour toute l'app. Elle se redessine en fermant les Paramètres.")
                label("Couleur principale")
                MainColorPicker()
                label("Icône de l'app")
                IconPicker()
                label("Platine")
                Button { disc = true } label: {
                    HStack { Text("Inertie, tape stop, vitesse max…"); Spacer(); Text("Régler ›").foregroundStyle(Theme.accent) }
                        .padding(16).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                }
                toggle("Reflets du CD qui suivent l'inclinaison", $prefs.tilt)
                hint("L'arc-en-ciel du CD bouge quand tu penches le téléphone. Seulement quand le lecteur est ouvert, coupé en mode Économie d'énergie.")
                Button { lab = true } label: {
                    HStack { Text("Atelier reflets"); Spacer(); Text("Régler ›").foregroundStyle(Theme.accent) }
                        .padding(16).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                }
                .sheet(isPresented: $lab) { CDLab() }
                label("Catégories affichées")
                ForEach([("projets", "Projets", "une ligne par prod"), ("dossiers", "Dossiers", "comme dans iCloud"), ("tous", "Tous", "tous les fichiers"), ("playlists", "Playlists", "tes sélections")], id: \.0) { k, n, s in
                    Toggle(isOn: Binding(get: { prefs.tabOn(k) }, set: { v in
                        var t = prefs.tabs; t[k] = v
                        if t.values.filter({ $0 }).count + ["projets", "dossiers", "tous", "playlists"].filter({ t[$0] == nil }).count == 0 { return }   // au moins une
                        prefs.tabs = t
                    })) { Text(n) + Text(" · " + s).foregroundColor(.white.opacity(0.5)).font(.system(size: Theme.fs * 13)) }
                        .tint(Theme.main).padding(.horizontal, 16).padding(.vertical, 10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                }
                label("Dossiers synchronisés")
                ForEach(Roots.shared.urls, id: \.self) { u in
                    HStack {
                        Image(systemName: "folder.fill").foregroundStyle(Theme.main)
                        Text(u.lastPathComponent).lineLimit(1)
                        Spacer()
                        Button("Retirer") { Roots.shared.remove(u); lib.rescan() }.foregroundStyle(Theme.accent)
                    }
                    .padding(14).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                }
                pillButton("+ Ajouter un dossier", accent: true) { addingFolder = true }
                label("Bibliothèque")
                hint("\(lib.tracks.count) fichiers · \(lib.projects.count) projets · \(lib.playlists.count) playlists")
                label("Journal de synchro")
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(lib.syncLog.prefix(30), id: \.self) { Text($0).font(.system(size: Theme.fs * 12).monospaced()).opacity(0.7) }
                    if lib.syncLog.isEmpty { Text("Rien pour l'instant").font(.system(size: Theme.fs * 12)).opacity(0.5) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                label("Application")
                hint("Platine \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") — app native, installée depuis Xcode")
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .background(Theme.bg.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .edgeBack { dismiss() }
        .sheet(isPresented: $disc) { DiscSettingsView().presentationDetents([.medium, .large]) }
        .sheet(isPresented: $addingFolder) { FolderPicker { u in addingFolder = false; if let u { lib.addRoot(u) } }.ignoresSafeArea() }
    }
    private func toggle(_ s: String, _ b: Binding<Bool>) -> some View {
        Toggle(s, isOn: b).tint(Theme.main).padding(.horizontal, 16).padding(.vertical, 10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
    }
    private func hint(_ s: String) -> some View { Text(s).font(.system(size: Theme.fs * 12.5)).opacity(0.55).padding(.horizontal, 4) }
    private func label(_ s: String) -> some View { Text(s).font(.system(size: Theme.fs * 13, weight: .semibold)).opacity(0.7).padding(.top, 10) }
}

// MARK: - Choix de l'icône de l'app (icône par défaut + 4 autres)
/// Couleur principale : pastilles avec un petit aperçu ; l'app se recolore en fermant Paramètres
struct MainColorPicker: View {
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        let cur = Palette(rawValue: prefs.mainColor) ?? .citron
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Palette.allCases, id: \.self) { p in
                        let on = p == cur
                        Button { prefs.mainColor = p.rawValue } label: {
                            VStack(spacing: 6) {
                                Circle().fill(p.main).frame(width: 44, height: 44)
                                    .overlay(Circle().stroke(on ? p.main : .clear, lineWidth: 2.5).padding(-5))
                                Text(p.name).font(.system(size: Theme.fs * 12, weight: on ? .semibold : .regular)).opacity(on ? 1 : 0.6)
                            }
                            .padding(.vertical, 6).padding(.horizontal, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
            }
            // aperçu : ce que deviennent les boutons, pastilles et interrupteurs
            HStack(spacing: 10) {
                Text("OK").font(.system(size: Theme.fs * 15, weight: .bold)).foregroundStyle(.black)
                    .padding(.horizontal, 16).frame(height: 34).background(cur.main, in: Capsule())
                Text("genetic").font(.system(size: Theme.fs * 14, weight: .semibold)).foregroundStyle(cur.main)
                    .padding(.horizontal, 12).frame(height: 30).background(cur.main.opacity(0.14), in: Capsule())
                Text("Platine").font(Theme.display(18)).foregroundStyle(cur.main)
                Spacer()
                Toggle("", isOn: .constant(true)).labelsHidden().tint(cur.main).allowsHitTesting(false)
            }
            .padding(12).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
            Text("Toute l'app prend cette couleur en fermant les Paramètres. Les icônes de l'app ne changent pas.")
                .font(.system(size: Theme.fs * 12)).foregroundStyle(.white.opacity(0.45))
        }
    }
}

struct IconPicker: View {
    /// nom de l'icône (nil = par défaut), nom de l'aperçu, nom affiché
    static let icons: [(String?, String, String)] = [
        (nil, "Apercu-Defaut", "Aura"), ("AppIcon-Noir", "Apercu-Noir", "Noir"), ("AppIcon-Citron", "Apercu-Citron", "Citron"),
        ("AppIcon-NoirCitron", "Apercu-NoirCitron", "Noir citron"), ("AppIcon-Platine", "Apercu-Platine", "Platine"),
    ]
    @State private var current = UIApplication.shared.alternateIconName
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(Self.icons, id: \.1) { name, preview, label in
                        let on = current == name
                        Button { choose(name) } label: {
                            VStack(spacing: 6) {
                                Image(preview).resizable().frame(width: 64, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(on ? Theme.main : .clear, lineWidth: 2.5).padding(-4))
                                Text(label).font(.system(size: Theme.fs * 12, weight: on ? .semibold : .regular)).opacity(on ? 1 : 0.6)
                            }
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
            }
            if let error { Text(error).font(.system(size: Theme.fs * 12)).foregroundStyle(Theme.accent) }
        }
        .padding(12).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
    }

    private func choose(_ name: String?) {
        guard UIApplication.shared.supportsAlternateIcons, name != current else { return }
        UIApplication.shared.setAlternateIconName(name) { e in
            DispatchQueue.main.async {
                if let e { error = "Icône non changée : \(e.localizedDescription)" }
                else { error = nil; current = name }
            }
        }
    }
}

// MARK: - « Écrire tout » : les infos et pochettes de Platine dans tous les fichiers
struct WriteAllRow: View {
    @ObservedObject private var tagger = Tagger.shared
    @ObservedObject private var lib = Library.shared
    @State private var asking = false
    private var count: Int { lib.tracks.filter { AudioTagFile.formats.contains($0.url.pathExtension.lowercased()) }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let p = tagger.progress {
                HStack {
                    Text("Écriture : \(p.done) / \(p.total)").font(.system(size: Theme.fs * 15, weight: .semibold))
                    Spacer()
                    Button("Arrêter") { tagger.stopLibrary() }.foregroundStyle(Theme.accent)
                }
                ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(Theme.main)
                Text("\(p.written) écrits\(p.failed > 0 ? " · \(p.failed) échecs" : ""). Tu peux fermer les Paramètres, ça continue.")
                    .font(.system(size: Theme.fs * 12)).opacity(0.55)
            } else {
                Button { asking = true } label: {
                    HStack { Text("Écrire tout"); Spacer(); Text("\(count) fichiers ›").foregroundStyle(Theme.accent) }
                }
                .disabled(count == 0)
            }
        }
        .padding(16).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
        .confirmationDialog("Écrire les infos de Platine dans les \(count) fichiers ?", isPresented: $asking, titleVisibility: .visible) {
            Button("Écrire dans les \(count) fichiers") { tagger.writeLibrary() }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Titre, artiste, BPM, tonalité et pochette, dans chaque WAV, MP3 et M4A. Les fichiers déjà à jour sont passés. Ceux qui ne sont pas encore sur l'iPhone seront téléchargés d'iCloud, puis renvoyés : ça peut prendre du temps et de la place.")
        }
    }
}
