// Bibliothèque (comme le prototype) : Projets / Dossiers / Tous, tris, lignes « Liste », mini-lecteur.
import SwiftUI
import UniformTypeIdentifiers

enum LibTab: String, CaseIterable { case projets = "Projets", dossiers = "Dossiers", tous = "Tous" }
enum ProjSort: String, CaseIterable { case recent = "Récents", name = "A → Z", bpm = "BPM", versions = "Versions" }

struct ContentView: View {
    @StateObject private var lib = Library.shared
    @StateObject private var deck = Deck.shared
    @State private var showPlayer = false
    @State private var picking = false
    @State private var search = ""
    @AppStorage("platine.native.tab") private var tab: LibTab = .projets
    @AppStorage("platine.native.sort") private var sort: ProjSort = .recent
    @State private var folderPath: [String] = []

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.bg.ignoresSafeArea()
            LibraryAura().allowsHitTesting(false)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if !lib.hasRoots { emptyState }
                    else {
                        tabs.padding(.bottom, 10)
                        switch tab {
                        case .projets: projectsView
                        case .dossiers: foldersView
                        case .tous: allView
                        }
                    }
                    Color.clear.frame(height: 120)
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            .refreshable { lib.rescan() }
            if deck.track != nil && !showPlayer { MiniPlayer(deck: deck) { showPlayer = true } }
        }
        .preferredColorScheme(.dark)
        .onAppear { lib.rescan() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in lib.rescan() }
        .sheet(isPresented: $picking) {
            FolderPicker { url in picking = false; if let u = url { lib.addRoot(u) } }.ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showPlayer) { PlayerView(deck: deck) { showPlayer = false } }
    }

    // MARK: en-tête
    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Platine").font(Theme.display(30)).foregroundStyle(Theme.lime)
                    Text("BY GENETIC").font(.system(size: 7, weight: .semibold)).kerning(1.6).foregroundStyle(Theme.limeSub.opacity(0.85))
                }
                Spacer()
                Button { lib.rescan() } label: {
                    RoundIcon(name: "arrow.triangle.2.circlepath")
                        .rotationEffect(.degrees(lib.scanning ? 360 : 0))
                        .animation(lib.scanning ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: lib.scanning)
                }
                Button { picking = true } label: { RoundIcon(name: "plus", accent: true) }
            }
            if lib.hasRoots {
                Text(syncText).font(.system(size: 14)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .padding(.top, 10).padding(.bottom, 18)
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
                ForEach(LibTab.allCases, id: \.self) { t in
                    Button { withAnimation(.easeOut(duration: 0.15)) { tab = t } } label: {
                        Text(t.rawValue).font(.system(size: 15, weight: tab == t ? .semibold : .medium))
                            .padding(.horizontal, 15).frame(height: 38)
                            .foregroundStyle(tab == t ? Theme.bg : .white.opacity(0.75))
                            .background(tab == t ? Theme.lime : .clear, in: Capsule())
                    }
                }
            }
            if tab == .projets {
                HStack(spacing: 4) {
                    ForEach(ProjSort.allCases, id: \.self) { s in
                        Button { sort = s } label: {
                            Text(s.rawValue).font(.system(size: 14, weight: .medium))
                                .padding(.horizontal, 13).frame(height: 32)
                                .foregroundStyle(sort == s ? .white : .white.opacity(0.6))
                                .background(sort == s ? Color.white.opacity(0.12) : .clear, in: Capsule())
                        }
                    }
                }
            }
            if tab == .tous {
                HStack {
                    Image(systemName: "magnifyingglass").opacity(0.5)
                    TextField("Rechercher un son, un dossier, un BPM…", text: $search)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                .padding(.horizontal, 14).frame(height: 44)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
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
            ForEach(list) { p in
                ProjectRow(p: p, current: deck.track.map { t in p.list.contains(t) } ?? false, playing: deck.isPlaying) {
                    let queue = list.map(\.main)
                    if let t = deck.track, p.list.contains(t) { showPlayer = true; return }
                    deck.load(p.main, in: queue, autoplay: true); showPlayer = true
                } onPlay: {
                    if let t = deck.track, p.list.contains(t) { deck.toggle() }
                    else { deck.load(p.main, in: list.map(\.main), autoplay: true) }
                }
            }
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
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).opacity(0.4)
                            Button { folderPath = Array(folderPath.prefix(i + 1)) } label: { Chip(text: name, on: i == folderPath.count - 1) }
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            ForEach(folders, id: \.key) { name, info in
                Button { withAnimation(.easeOut(duration: 0.15)) { folderPath.append(name) } } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "folder.fill").font(.system(size: 24)).foregroundStyle(Theme.lime.opacity(0.9))
                            .frame(width: 54, height: 54).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                            Text("\(info.count) son\(info.count > 1 ? "s" : "")").font(.system(size: 14)).foregroundStyle(.white.opacity(0.55))
                        }
                        Spacer()
                        Text(shortDate(info.date)).font(.system(size: 13)).foregroundStyle(.white.opacity(0.45))
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).opacity(0.35)
                    }
                    .padding(.vertical, 8).contentShape(Rectangle())
                }
            }
            ForEach(here.sorted { $0.modified > $1.modified }) { t in
                TrackRow(t: t, sub: lib.project(of: t)?.label(t), current: deck.track == t, playing: deck.isPlaying) {
                    play(t, in: here)
                }
            }
        }
        .foregroundStyle(.white)
    }

    // MARK: Tous
    private var allView: some View {
        let q = Library.norm(search)
        let list = q.isEmpty ? lib.tracks : lib.tracks.filter {
            Library.norm($0.title + " " + $0.folder + " " + (fmtBpm($0.bpm) ?? "")).contains(q)
        }
        return LazyVStack(spacing: 2) {
            Text("\(list.count) son\(list.count > 1 ? "s" : "")").font(.system(size: 13)).foregroundStyle(.white.opacity(0.45))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
            ForEach(list) { t in
                TrackRow(t: t, sub: t.folder, current: deck.track == t, playing: deck.isPlaying) { play(t, in: list) }
            }
        }
    }

    private func play(_ t: Track, in list: [Track]) {
        if deck.track == t { showPlayer = true; return }
        deck.load(t, in: list, autoplay: true); showPlayer = true
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            CDThumb(cover: nil, size: 180).padding(.top, 40)
            Text("Choisis ton dossier de sons").font(.system(size: 20, weight: .bold))
            Text("Par exemple iCloud Drive › AUDIO. Platine lit les sons directement dedans, sans les copier.")
                .font(.system(size: 15)).multilineTextAlignment(.center).opacity(0.7).padding(.horizontal, 20)
            Button { picking = true } label: {
                Text("Choisir un dossier").font(.system(size: 17, weight: .bold))
                    .padding(.horizontal, 26).padding(.vertical, 14)
                    .background(Theme.lime, in: Capsule()).foregroundStyle(Theme.bg)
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
    var open: () -> Void
    var onPlay: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            CDThumb(cover: p.cover, size: 58)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(p.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(shortDate(p.date)).font(.system(size: 13)).foregroundStyle(.white.opacity(0.45))
                }
                meta
                if p.list.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) { ForEach(p.list.prefix(8)) { t in Chip(text: p.label(t)) } }
                    }
                    .allowsHitTesting(false)
                } else {
                    Text(p.main.folder).font(.system(size: 13)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                }
            }
            Button(action: onPlay) {
                Image(systemName: current && playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 17, weight: .bold))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(current ? Theme.bg : .white)
                    .background(current ? Theme.lime : .clear, in: Circle())
            }
        }
        .padding(.vertical, 10).padding(.horizontal, current ? 10 : 0)
        .background(current ? Color.white.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 18))
        .foregroundStyle(.white)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
    private var meta: some View {
        var parts: [String] = []
        if let b = fmtBpm(p.bpm) { parts.append(b) }
        if let d = p.main.duration { parts.append(fmtTime(d)) }
        let rest = parts.joined(separator: " · ")
        return HStack(spacing: 0) {
            if p.list.count > 1 {
                Text("\(p.list.count) versions").foregroundStyle(Theme.lime).fontWeight(.semibold)
                if !rest.isEmpty { Text(" · " + rest).foregroundStyle(.white.opacity(0.55)) }
            } else {
                Text(rest).foregroundStyle(.white.opacity(0.55))
            }
        }
        .font(.system(size: 14)).lineLimit(1)
    }
}

struct TrackRow: View {
    let t: Track
    var sub: String?
    var current: Bool
    var playing: Bool
    var open: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            CDThumb(cover: t.coverURL, size: 50)
            VStack(alignment: .leading, spacing: 3) {
                Text(t.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Text([fmtBpm(t.bpm), t.duration.map { fmtTime($0) }, sub].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            Spacer()
            if t.cloud { Image(systemName: "icloud.and.arrow.down").font(.system(size: 14)).opacity(0.4) }
            if current { Image(systemName: playing ? "waveform" : "pause.fill").foregroundStyle(Theme.lime) }
            else { Text(shortDate(t.modified)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.4)) }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
}

// MARK: - Mini-lecteur
struct MiniPlayer: View {
    @ObservedObject var deck: Deck
    var open: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !deck.isPlaying)) { _ in
                CDThumb(cover: deck.track?.coverURL, size: 46).rotationEffect(.degrees(deck.time * 36))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(deck.track?.title ?? "").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(deck.track?.folder ?? "").font(.system(size: 12)).opacity(0.6).lineLimit(1)
            }
            Spacer()
            Button { deck.toggle() } label: {
                Image(systemName: deck.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .bold))
                    .frame(width: 44, height: 44).foregroundStyle(Theme.bg).background(Theme.lime, in: Circle())
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.08)))
        .padding(.horizontal, 12).padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
}

/// Halo arc-en-ciel flou en haut de la bibliothèque (comme le prototype)
struct LibraryAura: View {
    var body: some View {
        GeometryReader { g in
            Ellipse()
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
                .opacity(0.95)
                .position(x: g.size.width / 2, y: -175)
        }
        .ignoresSafeArea()
        .overlay(Grain(opacity: 0.08).mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.2))))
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
