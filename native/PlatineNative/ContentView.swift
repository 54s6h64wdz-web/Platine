// Bibliothèque (comme la V1) : Projets / Dossiers / Tous / Playlists, tris, lignes « Liste », mini-lecteur.
import SwiftUI
import UniformTypeIdentifiers

enum LibTab: String, CaseIterable {
    case projets = "Projets", dossiers = "Dossiers", tous = "Tous", playlists = "Playlists"
    var key: String { switch self { case .projets: "projets"; case .dossiers: "dossiers"; case .tous: "tous"; case .playlists: "playlists" } }
}
enum AllSort: String, CaseIterable { case recent = "Récents", name = "A → Z", bpm = "BPM" }
enum ProjSort: String, CaseIterable { case recent = "Récents", name = "A → Z", bpm = "BPM", versions = "Versions" }

struct ContentView: View {
    @StateObject private var lib = Library.shared
    @StateObject private var deck = Deck.shared
    @State private var showPlayer = false
    @State private var pendingFile: URL?          // fichier ouvert pendant la lecture des dossiers
    @State private var picking = false
    @State private var search = ""
    @State private var searching = false               // barre de recherche ouverte (bouton loupe)
    @State private var scrollPos = ScrollPosition()
    @State private var listH: CGFloat = 800
    @FocusState private var searchFocus: Bool
    @AppStorage("platine.native.tab") private var tab: LibTab = .projets
    @AppStorage("platine.native.sort") private var sort: ProjSort = .recent
    @State private var folderPath: [String] = []
    @ObservedObject private var prefs = Prefs.shared
    @AppStorage("platine.native.allSort") private var allSort: AllSort = .recent
    @AppStorage("platine.native.folderSort") private var folderSort: AllSort = .recent
    @State private var settings = false
    @State private var openList: Playlist?
    @State private var editTrack: Track?
    @State private var editProject: Track?
    @State private var joinItem: JoinItem?
    @State private var plTracks: [Track]?
    @State private var newPlaylist = false
    @State private var newName = ""
    @State private var smart = false
    @State private var paint = Prefs.shared.mainColor
    @State private var textScale = Prefs.shared.textScale
    @AppStorage("mac.playerW") private var macPlayerW: Double = 440
    @State private var winW: CGFloat = 1200
    private var visibleTabs: [LibTab] { LibTab.allCases.filter { prefs.tabOn($0.key) } }

    var body: some View {
        HStack(spacing: 0) {
            NavigationStack {
            root
                .navigationDestination(item: $openList) { p in CollectionView(playlist: p, deck: deck, showPlayer: $showPlayer) }
                .toolbar(.hidden, for: .navigationBar)
            }
            // Mac : la bibliothèque est une carte arrondie sur fond noir (comme Spotify sur Mac)
            .macCard(trailing: !(deck.track != nil && showPlayer))
            // Mac : lecteur dans une carte arrondie à droite, posée au-dessus de l'app (comme l'app Mac de la V1)
            if Mac.on && deck.track != nil && showPlayer {
                MacPlayerCard(deck: deck, width: $macPlayerW, maxW: max(360, min(900, Double(winW) - 420))) { withAnimation(.easeOut(duration: 0.2)) { showPlayer = false } }
                    .id(textScale)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: showPlayer)
        .ignoresSafeArea(edges: Mac.on ? .top : [])   // Mac : les cartes montent jusqu'en haut (plus de barre de titre)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { winW = $0 }
        .background { if Mac.on { Color.black.ignoresSafeArea() } }
        .id(paint + "\(textScale)")   // couleur principale ou taille du texte changée : on redessine en fermant Paramètres
        .background { if Mac.on { MacKeys(deck: deck) } }
        .overlay(alignment: .topTrailing) { if prefs.monitor { MonitorOverlay().padding(.trailing, 12).padding(.top, 2) } }
        // fond transparent : quand on fait glisser le lecteur (bord gauche ou vers le bas), la bibliothèque apparaît derrière
        .fullScreenCover(isPresented: Mac.on ? .constant(false) : $showPlayer) { PlayerView(deck: deck) { showPlayer = false }.presentationBackground(.clear) }
        .sheet(isPresented: $settings, onDismiss: { paint = prefs.mainColor; textScale = prefs.textScale }) { SettingsView() }
        .sheet(item: $editTrack) { t in TrackEditView(track: t) }
        .sheet(item: $editProject) { t in ProjectEditView(anchor: t) }
        .sheet(item: $joinItem) { j in AttachView(item: j) { deck.say($0) } }
        .sheet(isPresented: Binding(get: { plTracks != nil }, set: { if !$0 { plTracks = nil } })) { if let l = plTracks { AddToPlaylistView(tracks: l) } }
        .sheet(isPresented: $smart) { SmartPlaylistView() }
        .alert("Nouvelle playlist", isPresented: $newPlaylist) {
            TextField("Nom", text: $newName)
            Button("Annuler", role: .cancel) { newName = "" }
            Button("Créer") { let n = newName.trimmingCharacters(in: .whitespaces); if !n.isEmpty { lib.createPlaylist(n) }; newName = "" }
        }
    }

    private var root: some View {
        ZStack(alignment: .bottom) {
            Theme.bg.ignoresSafeArea()
            LibraryAura().allowsHitTesting(false)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if searching { searchBar.padding(.top, 8).transition(.move(edge: .top).combined(with: .opacity)) }
                    // tout ce qui est sous la barre de recherche : un toucher n'importe où range le clavier
                    // (toucher la barre le fait revenir) ; les lignes et boutons marchent toujours
                    VStack(alignment: .leading, spacing: 0) {
                    header
                    if !lib.hasRoots { emptyState }
                    else if searching && !Library.norm(search).isEmpty { searchResults }
                    else {
                        tabs.padding(.bottom, 10)
                        Group {
                            switch visibleTabs.contains(tab) ? tab : (visibleTabs.first ?? .projets) {
                            case .projets: projectsView
                            case .dossiers: foldersView
                            case .tous: allView
                            case .playlists: playlistsView
                            }
                        }
                    }
                    Color.clear.frame(height: 120)
                    }
                    .frame(maxWidth: .infinity, minHeight: max(0, listH - (searching ? 60 : 0)), alignment: .topLeading)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture().onEnded { if searchFocus { searchFocus = false } })
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            .scrollPosition($scrollPos)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listH = $0 }
            // tirer vers le bas : synchro des dossiers (la roue tourne jusqu'à la fin du scan)
            .refreshable {
                lib.rescan()
                for _ in 0..<300 where lib.scanning { try? await Task.sleep(nanoseconds: 100_000_000) }
            }
            // parcourir les résultats : le clavier se range dès que le doigt fait défiler la liste
            .onScrollPhaseChange { _, phase in
                if phase == .interacting && searchFocus { searchFocus = false }
            }
            // balayer à gauche / à droite : onglet suivant / précédent ; depuis le bord gauche : retour
            .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
                let dx = v.translation.width, dy = v.translation.height
                guard abs(dx) > 70, abs(dx) > 2 * abs(dy) else { return }
                if v.startLocation.x < 24 && dx > 0 { return }      // bord gauche : c'est le retour
                let l = visibleTabs
                guard let i = l.firstIndex(of: tab) else { return }
                let j = dx < 0 ? i + 1 : i - 1
                if l.indices.contains(j) { withAnimation(.easeOut(duration: 0.2)) { tab = l[j] } }
            })
            if deck.track != nil && !showPlayer { MiniPlayer(deck: deck) { showPlayer = true } }
        }
        .edgeBack(tab == .dossiers && !folderPath.isEmpty, slideOut: false) { withAnimation(.easeOut(duration: 0.2)) { _ = folderPath.removeLast() } }
        .preferredColorScheme(.dark)
        .onAppear { lib.rescan(); Bench.start() }
        .onOpenURL { openFile($0) }                     // « Ouvrir avec Platine » (Fichiers, Finder, partager)
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])   // Mac : dans la fenêtre ouverte, pas une nouvelle
        .onChange(of: lib.scanning) { _, busy in if !busy, let u = pendingFile { pendingFile = nil; openFile(u, waited: true) } }
        .onReceive(NotificationCenter.default.publisher(for: Bench.showPlayer)) { n in showPlayer = (n.object as? Bool) ?? false }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in lib.rescan() }
        .sheet(isPresented: $picking) {
            FolderPicker { url in picking = false; if let u = url { lib.addRoot(u) } }.ignoresSafeArea()
        }
    }

    // MARK: en-tête
    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Platine").font(Theme.display(30)).foregroundStyle(Theme.main)
                    Text("BY GENETIC").font(.system(size: Theme.fs * 7, weight: .semibold)).kerning(1.6).foregroundStyle(Theme.mainSub.opacity(0.85))
                }
                Spacer()
                // les trois boutons en verre partagent un seul calcul (GlassEffectContainer : moins de travail graphique)
                GlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        Button { settings = true } label: { RoundIcon(name: "gearshape") }
                        // recherche (la synchro se lance aussi en fond) ; « Annuler » la referme
                        Button { openSearch() } label: { RoundIcon(name: "magnifyingglass") }
                        Button { picking = true } label: { RoundIcon(name: "plus", accent: true) }
                    }
                }
            }
            if lib.hasRoots {
                Text(syncText).font(.system(size: Theme.fs * 14)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.top, Mac.on ? 0 : 10).padding(.bottom, 18)   // Mac : place pour les boutons de la fenêtre
    }
    private var syncText: String {
        let name = lib.rootNames.first.map { "« \($0) »" } ?? ""
        if lib.scanning { return "Synchro \(name)…" }
        guard let d = lib.lastSync else { return "Synchro \(name)" }
        return "Synchro \(name) \(shortDate(d))"
    }

    private var tabs: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(visibleTabs, id: \.self) { t in
                    Button { withAnimation(.easeOut(duration: 0.15)) { tab = t } } label: {
                        Text(t.rawValue).font(.system(size: Theme.fs * 15, weight: tab == t ? .semibold : .medium))
                            .padding(.horizontal, 15).frame(height: 38)
                            .foregroundStyle(tab == t ? Theme.bg : .white.opacity(0.75))
                            .background(tab == t ? Theme.main : .clear, in: Capsule())
                    }
                }
            }
            if tab == .projets {
                HStack(spacing: 4) {
                    ForEach(ProjSort.allCases, id: \.self) { s in
                        Button { sort = s } label: {
                            Text(s.rawValue).font(.system(size: Theme.fs * 14, weight: .medium))
                                .padding(.horizontal, 13).frame(height: 32)
                                .foregroundStyle(sort == s ? .white : .white.opacity(0.6))
                                .background(sort == s ? Color.white.opacity(0.12) : .clear, in: Capsule())
                        }
                    }
                }
            }
            if tab == .tous { sortPills($allSort) }
        }
        .foregroundStyle(.white)
    }

    // MARK: recherche (bouton loupe)
    private func openSearch() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.2)) { scrollPos.scrollTo(edge: .top) }
        guard !searching else { searchFocus = true; return }
        withAnimation(.spring(duration: 0.3)) { searching = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { searchFocus = true }
    }
    private func closeSearch() {
        searchFocus = false
        withAnimation(.spring(duration: 0.3)) { searching = false; search = "" }
    }
    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").opacity(0.55)
                TextField("Projet, version, artiste, BPM…", text: $search)
                    .focused($searchFocus).submitLabel(.search)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill").opacity(0.5) }
                }
            }
            .padding(.horizontal, 14).frame(height: 44)
            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
            Button("Annuler", action: closeSearch).font(.system(size: Theme.fs * 16, weight: .medium)).foregroundStyle(Theme.main)
        }
        .foregroundStyle(.white)
    }
    /// Résultats dans toute la bibliothèque : projets (nom ou une de leurs versions), puis sons
    private var searchResults: some View {
        let q = Library.norm(search)
        let hit = { (t: Track) in Library.norm(t.title + " " + t.folder + " " + (fmtBpm(t.bpm) ?? "") + " " + lib.artists(t).joined(separator: " ") + " " + (lib.meta(t).version ?? "")).contains(q) }
        let projs = sortedProjects.filter { Library.norm($0.name).contains(q) || $0.list.contains(where: hit) }
        let sons = sorted(lib.tracks.filter(hit), allSort)
        return LazyVStack(alignment: .leading, spacing: 2) {
            if projs.isEmpty && sons.isEmpty {
                Text("Rien ne correspond à « \(search) ».").font(.system(size: Theme.fs * 15)).opacity(0.55).padding(.vertical, 24)
            }
            if !projs.isEmpty {
                sectionTitle("Projets", projs.count)
                ForEach(projs) { p in projectRow(p, in: projs) }
            }
            if !sons.isEmpty {
                sectionTitle("Fichiers", sons.count).padding(.top, projs.isEmpty ? 0 : 14)
                ForEach(sons) { t in
                    TrackRow(t: t, sub: t.folder, current: deck.track == t, playing: deck.isPlaying, menu: menu(t)) { play(t, in: sons) }
                }
            }
        }
        .foregroundStyle(.white)
    }
    private func sectionTitle(_ s: String, _ n: Int) -> some View {
        Text("\(s) · \(n)").font(.system(size: Theme.fs * 13, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
            .padding(.bottom, 4)
    }

    private func sortPills(_ b: Binding<AllSort>) -> some View {
        HStack(spacing: 4) {
            ForEach(AllSort.allCases, id: \.self) { s in
                Button { b.wrappedValue = s } label: {
                    Text(s.rawValue).font(.system(size: Theme.fs * 14, weight: .medium))
                        .padding(.horizontal, 13).frame(height: 32)
                        .foregroundStyle(b.wrappedValue == s ? .white : .white.opacity(0.6))
                        .background(b.wrappedValue == s ? Color.white.opacity(0.12) : .clear, in: Capsule())
                }
            }
        }
    }
    private func sorted(_ l: [Track], _ s: AllSort) -> [Track] {
        switch s {
        case .recent: return l.sorted { $0.modified > $1.modified }
        case .name: return l.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .bpm: return l.sorted { ($0.bpm ?? 999, $0.title) < ($1.bpm ?? 999, $1.title) }
        }
    }
    private func menu(_ t: Track, project: Bool = false) -> RowMenu {
        RowMenu(track: t, open: { play(t, in: [t]) }, addTo: { plTracks = [t] }, edit: { editTrack = t },
                editProject: project ? { editProject = t } : nil, join: { joinItem = JoinItem(track: t, whole: project) })
    }

    // MARK: Playlists
    private var playlistsView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                pillButton("+ Nouvelle playlist", accent: true) { newPlaylist = true }
                pillButton("+ Playlist intelligente") { smart = true }
            }
            .padding(.bottom, 8)
            if lib.playlists.isEmpty {
                Text("Aucune playlist. Ajoute des versions depuis la platine (bouton liste) ou par un appui long sur une ligne.")
                    .font(.system(size: Theme.fs * 14)).opacity(0.55).padding(.vertical, 20)
            }
            ForEach(lib.playlists) { p in
                let n = lib.tracks(of: p).count
                Button { openList = p } label: {
                    HStack(spacing: 14) {
                        Image(systemName: p.smart != nil ? "sparkles" : "music.note.list").font(.system(size: Theme.fs * 22)).foregroundStyle(Theme.main)
                            .frame(width: 54, height: 54).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(p.name).font(.system(size: Theme.fs * 17, weight: .semibold)).lineLimit(1)
                                if p.smart != nil { Text("AUTO").font(.system(size: Theme.fs * 10, weight: .heavy)).padding(.horizontal, 6).padding(.vertical, 2).foregroundStyle(Theme.bg).background(Theme.main, in: Capsule()) }
                            }
                            Text("\(n) version\(n > 1 ? "s" : "")").font(.system(size: Theme.fs * 14)).foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: Theme.fs * 13, weight: .semibold)).opacity(0.35)
                    }
                    .padding(.vertical, 8).contentShape(Rectangle())
                }
            }
        }
        .foregroundStyle(.white)
    }

    // MARK: Projets
    private var sortedProjects: [Project] {
        var l = lib.projects
        switch sort {
        case .recent: l.sort { $0.date > $1.date }
        case .name: l.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .bpm: l.sort { ($0.bpm ?? 999, $0.name) < ($1.bpm ?? 999, $1.name) }
        case .versions: l.sort { $0.list.count != $1.list.count ? $0.list.count > $1.list.count : $0.date > $1.date }
        }
        return l
    }
    private var projectsView: some View {
        let list = sortedProjects
        return LazyVStack(spacing: 2) {
            FamiliesBanner()
            ForEach(list) { p in projectRow(p, in: list) }
        }
    }
    private func projectRow(_ p: Project, in list: [Project]) -> some View {
        ProjectRow(p: p, current: deck.track.map { t in p.list.contains(t) } ?? false, playing: deck.isPlaying, menu: menu(p.main, project: true)) {
            let queue = list.map(\.main)
            if let t = deck.track, p.list.contains(t) { showPlayer = true; return }
            deck.load(p.main, in: queue, autoplay: true); showPlayer = true
        } onPlay: {
            if let t = deck.track, p.list.contains(t) { deck.toggle() }
            else { deck.load(p.main, in: list.map(\.main), autoplay: true) }
        }
    }

    // MARK: Dossiers
    private var foldersView: some View {
        let prefix = folderPath.joined(separator: " / ")
        let inside = lib.tracks.filter { prefix.isEmpty || $0.folder == prefix || $0.folder.hasPrefix(prefix + " / ") }
        var subs: [String: (count: Int, date: Date, cover: URL?)] = [:]
        var here: [Track] = []
        for t in inside {
            let parts = t.folder.components(separatedBy: " / ")
            if parts.count > folderPath.count {
                let k = parts[folderPath.count]
                let cur = subs[k]
                subs[k] = ((cur?.count ?? 0) + 1, max(cur?.date ?? .distantPast, t.modified), cur?.cover ?? t.coverURL)
            } else { here.append(t) }
        }
        let folders = subs.sorted { $0.value.date > $1.value.date }
        return VStack(alignment: .leading, spacing: 2) {
            if !folderPath.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button { folderPath = [] } label: { Chip(text: "Tous les dossiers") }
                        ForEach(Array(folderPath.enumerated()), id: \.offset) { i, name in
                            Image(systemName: "chevron.right").font(.system(size: Theme.fs * 10, weight: .bold)).opacity(0.4)
                            Button { folderPath = Array(folderPath.prefix(i + 1)) } label: { Chip(text: name, on: i == folderPath.count - 1) }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            ForEach(folders, id: \.key) { name, info in
                Button { withAnimation(.easeOut(duration: 0.15)) { folderPath.append(name) } } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "folder.fill").font(.system(size: Theme.fs * 24)).foregroundStyle(Theme.main.opacity(0.9))
                            .frame(width: 54, height: 54).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name).font(.system(size: Theme.fs * 17, weight: .semibold)).lineLimit(1)
                            Text("\(info.count) fichier\(info.count > 1 ? "s" : "")").font(.system(size: Theme.fs * 14)).foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer()
                        Text(shortDate(info.date)).font(.system(size: Theme.fs * 13)).foregroundStyle(.white.opacity(0.45))
                        Image(systemName: "chevron.right").font(.system(size: Theme.fs * 13, weight: .semibold)).opacity(0.35)
                    }
                    .padding(.vertical, 8).contentShape(Rectangle())
                }
            }
            if !here.isEmpty { sortPills($folderSort).padding(.vertical, 6) }
            let hs = sorted(here, folderSort)
            ForEach(hs) { t in
                TrackRow(t: t, sub: lib.project(of: t)?.label(t), current: deck.track == t, playing: deck.isPlaying, menu: menu(t)) {
                    play(t, in: hs)
                }
            }
        }
        .foregroundStyle(.white)
    }

    // MARK: Tous
    private var allView: some View {
        let list = sorted(lib.tracks, allSort)
        return LazyVStack(spacing: 2) {
            Text("\(list.count) fichier\(list.count > 1 ? "s" : "")").font(.system(size: Theme.fs * 13)).foregroundStyle(.white.opacity(0.45))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
            ForEach(list) { t in
                TrackRow(t: t, sub: t.folder, current: deck.track == t, playing: deck.isPlaying, menu: menu(t)) { play(t, in: list) }
            }
        }
    }

    /// Fichier audio ouvert depuis Fichiers, le Finder ou un partage : joué dans son projet s'il est dans la bibliothèque, sinon tout seul
    private func openFile(_ u: URL, waited: Bool = false) {
        guard u.isFileURL else { return }
        _ = u.startAccessingSecurityScopedResource()        // gardé ouvert : le son peut être relu
        let path = { (x: URL) in x.standardizedFileURL.resolvingSymlinksInPath().path }
        let k = path(u)
        if let t = lib.tracks.first(where: { path($0.url) == k }) {
            if deck.track != t { deck.load(t, in: sortedProjects.map(\.main), autoplay: true) }
            showPlayer = true
            return
        }
        // au lancement, les dossiers ne sont pas encore lus : on attend la fin (8 s au plus)
        if !waited && (lib.scanning || (lib.tracks.isEmpty && !Roots.shared.urls.isEmpty)) {
            pendingFile = u
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { if pendingFile == u { pendingFile = nil; openFile(u, waited: true) } }
            return
        }
        let stem = u.deletingPathExtension().lastPathComponent
        let m = Names.meta(stem)
        let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date()
        let t = Track(id: k, url: u, title: stem, stem: stem, folder: u.deletingLastPathComponent().lastPathComponent, modified: date,
                      coverURL: nil, bpm: m.bpm, key: m.key, duration: nil)
        deck.load(t, in: [t], autoplay: true)
        showPlayer = true
    }

    private func play(_ t: Track, in list: [Track]) {
        if deck.track == t { showPlayer = true; return }
        deck.load(t, in: list, autoplay: true); showPlayer = true
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            CDThumb(cover: nil, size: 180).padding(.top, 40)
            Text("Choisis ton dossier de sons").font(.system(size: Theme.fs * 20, weight: .bold))
            Text("Par exemple iCloud Drive › AUDIO. Platine lit les sons directement dedans, sans les copier.")
                .font(.system(size: Theme.fs * 15)).multilineTextAlignment(.center).opacity(0.7).padding(.horizontal, 20)
            Button { picking = true } label: {
                Text("Choisir un dossier").font(.system(size: Theme.fs * 17, weight: .bold))
                    .padding(.horizontal, 26).padding(.vertical, 14)
                    .background(Theme.main, in: Capsule()).foregroundStyle(Theme.bg)
            }
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(.white)
    }
}

// MARK: - Lignes
struct ProjectRow: View {
    let p: Project
    var current: Bool
    var playing: Bool
    var menu: RowMenu? = nil
    var open: () -> Void
    var onPlay: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            CDThumb(cover: p.cover, size: 58)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(p.name).font(.system(size: Theme.fs * 17, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(shortDate(p.date)).font(.system(size: Theme.fs * 13)).foregroundStyle(.white.opacity(0.45))
                }
                meta
                if p.list.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) { ForEach(p.list.prefix(8)) { t in Chip(text: p.label(t)) } }
                    }
                    .allowsHitTesting(false)
                } else {
                    Text(p.main.folder).font(.system(size: Theme.fs * 13)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                }
            }
            Button(action: onPlay) {
                Image(systemName: current && playing ? "pause.fill" : "play.fill")
                    .font(.system(size: Theme.fs * 17, weight: .bold))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(current ? Theme.bg : .white)
                    .background(current ? Theme.main : .clear, in: Circle())
                    .contentTransition(.identity)
            }
            .buttonStyle(Snap())
        }
        .padding(.vertical, 10).padding(.horizontal, current ? 10 : 0)
        .background(current ? Color.white.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 18))
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .rowMenu(menu, corner: 18)
        .macFileDrag { p.main }                      // Mac : glisser la favorite vers FL Studio, le Finder…
    }
    private var meta: some View {
        var parts: [String] = []
        let who = Library.join(Library.shared.artists(p.main))
        if !who.isEmpty { parts.append(who) }
        if let b = fmtBpm(p.bpm) { parts.append(b) }
        if let k = p.main.key { parts.append(k) }
        if let d = p.main.duration { parts.append(fmtTime(d)) }
        let rest = parts.joined(separator: " · ")
        return HStack(spacing: 0) {
            if p.list.count > 1 {
                Text("\(p.list.count) versions").foregroundStyle(Theme.main).fontWeight(.semibold)
                if !rest.isEmpty { Text(" · " + rest).foregroundStyle(.white.opacity(0.55)) }
            } else {
                Text(rest).foregroundStyle(.white.opacity(0.55))
            }
        }
        .font(.system(size: Theme.fs * 14)).lineLimit(1)
    }
}

struct TrackRow: View {
    let t: Track
    var sub: String?
    var current: Bool
    var playing: Bool
    var menu: RowMenu? = nil
    var open: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            CDThumb(cover: Library.shared.coverURL(for: t), size: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.title).font(.system(size: Theme.fs * 16, weight: .semibold)).lineLimit(1)
                Text([fmtBpm(t.bpm), t.key, t.duration.map { fmtTime($0) }, sub].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: Theme.fs * 13)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            Spacer()
            if t.cloud { Image(systemName: "icloud.and.arrow.down").font(.system(size: Theme.fs * 14)).opacity(0.4) }
            if current { Image(systemName: playing ? "waveform" : "pause.fill").foregroundStyle(Theme.main) }
            else { Text(shortDate(t.modified)).font(.system(size: Theme.fs * 12)).foregroundStyle(.white.opacity(0.4)) }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .rowMenu(menu)
        .macFileDrag { t }
    }
}

// MARK: - Mini-lecteur
struct MiniPlayer: View {
    @ObservedObject var deck: Deck
    var open: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !deck.isPlaying)) { _ in
                CDThumb(cover: deck.track.flatMap { Library.shared.coverURL(for: $0) }, size: 46).rotationEffect(.degrees(deck.time * 36))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(deck.track.map { Library.shared.project(of: $0)?.name ?? $0.title } ?? "").font(.system(size: Theme.fs * 15, weight: .semibold)).lineLimit(1)
                Text(Library.shared.artistLine(deck.track)).font(.system(size: Theme.fs * 12)).opacity(0.6).lineLimit(1)
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let pk = deck.peaks, prog = deck.duration > 0 ? deck.time / deck.duration : 0
                Canvas { c, size in
                    guard !pk.isEmpty else { return }
                    let n = 28, w = size.width / CGFloat(n)
                    for i in 0..<n {
                        let a = i * pk.count / n, b = max(a + 1, (i + 1) * pk.count / n)
                        let v = CGFloat(pk[a..<min(b, pk.count)].max() ?? 0)
                        let h = max(2, v * size.height * 0.9)
                        c.fill(Path(roundedRect: CGRect(x: CGFloat(i) * w + 0.5, y: (size.height - h) / 2, width: w - 1.5, height: h), cornerRadius: 1),
                               with: .color(.white.opacity(Double(i) / Double(n) <= prog ? 0.95 : 0.35)))
                    }
                }
            }
            .frame(width: 70, height: 26)
            Button { deck.toggle() } label: {
                Image(systemName: deck.isPlaying ? "pause.fill" : "play.fill").font(.system(size: Theme.fs * 18, weight: .bold))
                    .frame(width: 44, height: 44).foregroundStyle(Theme.bg).background(Theme.main, in: Circle())
                    .contentTransition(.identity)
            }
            .buttonStyle(Snap())
            if let u = deck.track?.url {
                ShareLink(item: u) { Image(systemName: "square.and.arrow.up").font(.system(size: Theme.fs * 17, weight: .semibold)).frame(width: 36, height: 44) }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .glass(RoundedRectangle(cornerRadius: 24), interactive: false, fallback: 0.1)
        .padding(.horizontal, 12).padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
}

/// Menu d'un son (appui long sur la ligne) : ouvrir, ajouter à une playlist, partager, modifier
struct RowMenu: View {
    let track: Track
    var open: () -> Void
    var addTo: () -> Void
    var edit: () -> Void
    var editProject: (() -> Void)? = nil
    var join: (() -> Void)? = nil
    var body: some View {
        Button(action: open) { Label("Ouvrir dans la platine", systemImage: "play.fill") }
        Button(action: addTo) { Label("Ajouter à une playlist", systemImage: "text.badge.plus") }
        ShareLink(item: track.url) { Label("Partager", systemImage: "square.and.arrow.up") }
        if let ep = editProject { Button(action: ep) { Label("Modifier le projet", systemImage: "square.stack") } }
        Button(action: edit) { Label("Modifier la version", systemImage: "pencil") }
        if let j = join { Button(action: j) { Label("Ajouter à un projet…", systemImage: "arrow.triangle.merge") } }
    }
}
extension View {
    /// appui long : le menu du son (au lieu du bouton « … »)
    @ViewBuilder func rowMenu(_ m: RowMenu?, corner: CGFloat = 14) -> some View {
        if let m {
            self.contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: corner))
                .contextMenu { m }
        } else { self }
    }
}

/// Une playlist : lecture, recherche, choix multiple (partage), ordre, renommer, supprimer
struct CollectionView: View {
    let playlist: Playlist
    @ObservedObject var deck: Deck
    @Binding var showPlayer: Bool
    @ObservedObject private var lib = Library.shared
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var selecting = false
    @State private var picked: Set<String> = []
    @State private var ordering = false
    @State private var renaming = false
    @State private var name = ""
    @State private var confirmDelete = false
    @State private var editRules = false
    @State private var editTrack: Track?
    @State private var plTracks: [Track]?
    private var p: Playlist { lib.playlists.first { $0.id == playlist.id } ?? playlist }
    private var list: [Track] {
        let all = lib.tracks(of: p), q = Library.norm(search)
        return q.isEmpty ? all : all.filter { Library.norm($0.title + " " + $0.folder + " " + (fmtBpm($0.bpm) ?? "")).contains(q) }
    }
    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.bg.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button { dismiss() } label: { RoundIcon(name: "chevron.left") }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).font(.system(size: Theme.fs * 20, weight: .bold)).lineLimit(1)
                        Text("\(list.count) version\(list.count > 1 ? "s" : "")").font(.system(size: Theme.fs * 13)).opacity(0.55)
                    }
                    Spacer()
                    pillButton(selecting ? "Annuler" : "Choisir") { selecting.toggle(); picked = [] }
                    if p.smart == nil { pillButton(ordering ? "OK" : "Ordre") { ordering.toggle() } }
                    Button { if let f = list.first { deck.load(f, in: list, autoplay: true); showPlayer = true } } label: { RoundIcon(name: "play.fill", accent: true) }
                }
                HStack {
                    Image(systemName: "magnifyingglass").opacity(0.5)
                    TextField("Rechercher une version, un BPM…", text: $search).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                .padding(.horizontal, 14).frame(height: 44)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                List {
                    ForEach(list) { t in
                        HStack(spacing: 10) {
                            if selecting {
                                Image(systemName: picked.contains(t.id) ? "checkmark.circle.fill" : "circle").font(.system(size: Theme.fs * 22))
                                    .foregroundStyle(picked.contains(t.id) ? Theme.main : .white.opacity(0.4))
                            }
                            TrackRow(t: t, sub: t.folder, current: deck.track == t, playing: deck.isPlaying,
                                     menu: selecting ? nil : RowMenu(track: t, open: { deck.load(t, in: list, autoplay: true); showPlayer = true }, addTo: { plTracks = [t] }, edit: { editTrack = t })) {
                                if selecting { if picked.contains(t.id) { picked.remove(t.id) } else { picked.insert(t.id) } }
                                else if deck.track == t { showPlayer = true } else { deck.load(t, in: list, autoplay: true); showPlayer = true }
                            }
                        }
                        .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    }
                    .onMove { from, to in var q = p; q.ids.move(fromOffsets: from, toOffset: to); lib.updatePlaylist(q) }
                    .onDelete { idx in guard p.smart == nil else { return }; var q = p; let ids = idx.map { list[$0].id }; q.ids.removeAll { ids.contains($0) }; lib.updatePlaylist(q) }
                    HStack(spacing: 10) {
                        if p.smart != nil { pillButton("Modifier les règles") { editRules = true } }
                        else { pillButton("Renommer la playlist") { name = p.name; renaming = true } }
                        Button("Supprimer") { confirmDelete = true }.foregroundStyle(Theme.accent).font(.system(size: Theme.fs * 14, weight: .semibold))
                    }
                    .listRowBackground(Color.clear).listRowSeparator(.hidden).padding(.top, 14)
                    Color.clear.frame(height: 90).listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(ordering ? .active : .inactive))
            }
            .padding(.horizontal, 20).padding(.top, 8)
            if selecting {
                HStack {
                    Text("\(picked.count) choisi\(picked.count > 1 ? "s" : "")").font(.system(size: Theme.fs * 15, weight: .semibold))
                    pillButton("Tout") { picked = Set(list.map(\.id)) }
                    Spacer()
                    ShareLink(items: list.filter { picked.contains($0.id) }.map(\.url)) {
                        Text("Partager").font(.system(size: Theme.fs * 15, weight: .bold)).padding(.horizontal, 18).frame(height: 40)
                            .foregroundStyle(Theme.bg).background(Theme.main, in: Capsule())
                    }
                    .disabled(picked.isEmpty)
                }
                .padding(14).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22)).padding(12)
            } else if deck.track != nil && !showPlayer { MiniPlayer(deck: deck) { showPlayer = true } }
        }
        .foregroundStyle(.white)
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
        .edgeBack { dismiss() }
        .alert("Renommer la playlist", isPresented: $renaming) {
            TextField("Nom", text: $name)
            Button("Annuler", role: .cancel) {}
            Button("OK") { var q = p; q.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? q.name : name; lib.updatePlaylist(q) }
        }
        .confirmationDialog("Supprimer « \(p.name) » ?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Supprimer la playlist", role: .destructive) { lib.deletePlaylist(p); dismiss() }
        } message: { Text("Les fichiers restent dans tes dossiers.") }
        .sheet(isPresented: $editRules) { SmartPlaylistView(existing: p) }
        .sheet(item: $editTrack) { t in TrackEditView(track: t) }
        .sheet(isPresented: Binding(get: { plTracks != nil }, set: { if !$0 { plTracks = nil } })) { if let l = plTracks { AddToPlaylistView(tracks: l) } }
    }
}

/// Halo arc-en-ciel flou en haut de la bibliothèque (comme le prototype).
/// Dessiné UNE fois en image : redessiner ce dégradé flou à chaque image prenait ~40 % du processeur.
struct LibraryAura: View {
    @MainActor static let halo: UIImage = {
        let v = Ellipse()
            .fill(RadialGradient(stops: [
                .init(color: Color(red: 0.78, green: 0.96, blue: 1), location: 0.12),
                .init(color: Color(red: 0.54, green: 0.53, blue: 1), location: 0.22),
                .init(color: Color(red: 1, green: 0.35, blue: 0.29), location: 0.32),
                .init(color: Color(red: 0.25, green: 0.6, blue: 0.23), location: 0.42),
                .init(color: Color(red: 0.48, green: 0.42, blue: 1), location: 0.52),
                .init(color: Theme.bg.opacity(0), location: 0.68),
            ], center: .center, startRadius: 0, endRadius: 400))
            .frame(width: 800, height: 610)
            .blur(radius: 24)
            .padding(72)                                  // place pour le flou
        let r = ImageRenderer(content: v)
        r.scale = 1                                       // image floue : une petite définition suffit
        return r.uiImage ?? UIImage()
    }()
    var body: some View {
        GeometryReader { g in
            Image(uiImage: Self.halo).resizable()
                .frame(width: 944, height: 754)
                .opacity(0.95)
                .position(x: g.size.width / 2, y: -175 + g.safeAreaInsets.top)   // comme la V1 : calé sous la barre d'état
        }
        .overlay {
            // grain depuis tout en haut de l'écran (barre d'état comprise), fondu vers le bas
            Grain(opacity: 0.08)
                .mask(LinearGradient(colors: [.black, .black.opacity(0.6), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.28)).ignoresSafeArea())
                .ignoresSafeArea()
        }
    }
}

/// Sélecteur de dossier iOS (Fichiers / iCloud Drive)
struct FolderPicker: UIViewControllerRepresentable {
    var done: (URL?) -> Void
    func makeCoordinator() -> Coord { Coord(done) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    final class Coord: NSObject, UIDocumentPickerDelegate {
        let done: (URL?) -> Void
        init(_ d: @escaping (URL?) -> Void) { done = d }
        func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls.first) }
        func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { done(nil) }
    }
}

#Preview { ContentView() }
