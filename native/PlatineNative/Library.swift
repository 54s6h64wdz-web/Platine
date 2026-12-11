// Bibliothèque : dossiers choisis (iCloud Drive › AUDIO…), sons, projets (versions regroupées), pochettes.
import Foundation
import Combine
import AVFoundation

struct Track: Identifiable, Hashable {
    let id: String          // chemin complet
    let url: URL
    var title: String       // nom affiché (modifiable dans « Modifier »)
    let stem: String        // nom du fichier sans extension
    let folder: String      // dossier relatif (« AUDIO / LOOPS / 2026 S48 »)
    let modified: Date
    var coverURL: URL?
    var bpm: Double?        // lu dans le nom (ou hérité des autres versions)
    var key: String?
    var duration: Double?
    var cloud = false       // pas encore téléchargé d'iCloud
    var bpmInherited = false // BPM pris aux autres versions (pas dans son nom) : la détection auto passe avant
    var size = 0            // octets (pour garder la meilleure qualité parmi des doublons)
    static func == (a: Track, b: Track) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// Un projet = une prod et toutes ses versions
struct Project: Identifiable {
    let id: String
    let name: String
    let base: String
    let list: [Track]
    let main: Track
    let date: Date
    let bpm: Double?
    var hiddenList: [Track] = []   // versions masquées à la main (Modifier le projet / appui long)
    var dupeCount = 0              // doublons (même audio) rangés avec leur version, non montrés
    var cover: URL? { main.coverURL ?? list.first { $0.coverURL != nil }?.coverURL }
    var names: [String: String] = [:]   // noms de versions choisis à la main
    func label(_ t: Track) -> String { names[t.id] ?? (list.count > 1 ? Names.versionLabel(t.title, base: base) : "Original") }
    /// Nom d'une version (même seule dans le projet)
    func vname(_ t: Track) -> String { names[t.id] ?? Names.versionLabel(t.title, base: base) }
}

/// Dossiers autorisés par l'utilisateur, retrouvés à chaque lancement grâce à un marque-page.
final class Roots {
    static let shared = Roots()
    private let key = "platine.native.roots"
    private(set) var urls: [URL] = []
    init() {
        let saved = UserDefaults.standard.array(forKey: key) as? [Data] ?? []
        var fresh: [Data] = []
        for data in saved {
            var stale = false
            guard let u = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
            _ = u.startAccessingSecurityScopedResource()
            urls.append(u)
            fresh.append(stale ? ((try? u.bookmarkData()) ?? data) : data)
        }
        UserDefaults.standard.set(fresh, forKey: key)
        // Mac : si aucun dossier n'est choisi, on prend iCloud Drive › AUDIO s'il existe
        if Mac.on && urls.isEmpty {
            let audio = URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/AUDIO", isDirectory: true)
            if FileManager.default.fileExists(atPath: audio.path) { add(audio) }
        }
    }
    func add(_ u: URL) {
        _ = u.startAccessingSecurityScopedResource()
        urls.removeAll { $0.standardizedFileURL.path == u.standardizedFileURL.path }
        urls.append(u); save()
    }
    func remove(_ u: URL) { u.stopAccessingSecurityScopedResource(); urls.removeAll { $0 == u }; save() }
    private func save() { UserDefaults.standard.set(urls.compactMap { try? $0.bookmarkData() }, forKey: key) }
}

final class Library: ObservableObject {
    static let shared = Library()
    @Published var tracks: [Track] = []
    @Published var projects: [Project] = []
    @Published var scanning = false
    @Published var lastSync: Date?
    @Published var rootNames: [String] = []
    @Published private(set) var metas: [String: TrackMeta] = [:]
    @Published private(set) var starred: Set<String> = []
    @Published var playlists: [Playlist] = []
    @Published private(set) var coverStamp = 0          // change quand une pochette est réécrite
    @Published var syncLog: [String] = []
    private var projectOf: [String: Int] = [:]
    /// ordre des versions choisi à la main (poignée dans Modifier le projet) : son → rang
    @Published private(set) var order: [String: Int] = UserDefaults.standard.dictionary(forKey: "platine.native.order") as? [String: Int] ?? [:]
    @Published private(set) var hiddenV: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "platine.native.hiddenVersions") ?? [])
    /// sons sortis d'un projet à la main : son → jeton (le son et ses doublons gardent le même, ils restent ensemble)
    private var detached: [String: String] = UserDefaults.standard.dictionary(forKey: "platine.native.detached") as? [String: String] ?? [:]
    /// Ajouts à la main (« Ajouter à un projet ») : [fichier ajouté, version du projet d'arrivée]
    private var joins: [[String]] = UserDefaults.standard.array(forKey: "platine.native.joins") as? [[String]] ?? []
    private var raw: [Track] = []                          // sons tels que lus dans les dossiers

    init() {
        let ud = UserDefaults.standard
        if let d = ud.data(forKey: "platine.native.meta"), let m = try? JSONDecoder().decode([String: TrackMeta].self, from: d) { metas = m }
        starred = Set(ud.stringArray(forKey: "platine.native.star") ?? [])
        if let d = ud.data(forKey: "platine.native.playlists"), let p = try? JSONDecoder().decode([Playlist].self, from: d) { playlists = p }
    }

    // MARK: infos modifiées à la main (titre, artiste, BPM, tonalité, projet, notes)
    func meta(_ t: Track) -> TrackMeta { metas[t.id] ?? TrackMeta() }
    func displayTitle(_ t: Track) -> String { meta(t).title ?? t.title }
    func setMeta(_ t: Track, _ m: TrackMeta) {
        metas[t.id] = m.isEmpty ? nil : m
        if let d = try? JSONEncoder().encode(metas) { UserDefaults.standard.set(d, forKey: "platine.native.meta") }
        regroup()
        if let n = tracks.first(where: { $0.id == t.id }) { Tagger.shared.changed(n) }
    }
    /// Étoile : choisir la version principale d'un projet
    func setMain(_ t: Track) {
        if let p = project(of: t) { for u in members(of: p) { starred.remove(u.id) } }
        starred.insert(t.id)
        if hiddenV.remove(t.id) != nil { UserDefaults.standard.set(Array(hiddenV), forKey: "platine.native.hiddenVersions") }
        UserDefaults.standard.set(Array(starred), forKey: "platine.native.star")
        regroup()
    }
    func coverURL(for t: Track) -> URL? { t.coverURL ?? project(of: t)?.cover }

    // MARK: artistes
    /// Artistes d'un son (vide = rien de choisi)
    func artists(_ t: Track) -> [String] { meta(t).artistList }
    /// Ligne affichée : « Richie Beats & genetic » ; « genetic » si rien n'est choisi
    func artistLine(_ t: Track?) -> String { t.map { Self.join(artists($0)) }.flatMap { $0.isEmpty ? nil : $0 } ?? "genetic" }
    static func join(_ a: [String]) -> String {
        a.count <= 1 ? (a.first ?? "") : a.dropLast().joined(separator: ", ") + " & " + a.last!
    }
    /// Tous les artistes déjà utilisés, les plus fréquents d'abord (même nom à la casse près = un seul)
    var allArtists: [String] {
        var n: [String: (name: String, count: Int)] = [:]
        for m in metas.values { for a in m.artistList {
            let k = Self.norm(a); guard !k.isEmpty else { continue }
            n[k, default: (a, 0)].count += 1
        } }
        return n.values.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.name)
    }
    /// Mêmes artistes pour plusieurs sons (tout le projet, ou une version)
    func setArtists(_ a: [String], for list: [Track]) {
        for t in list {
            var m = metas[t.id] ?? TrackMeta()
            guard m.artistList != a else { continue }
            m.setArtists(a)
            metas[t.id] = m.isEmpty ? nil : m
            if let n = tracks.first(where: { $0.id == t.id }) { Tagger.shared.changed(n) }
        }
        if let d = try? JSONEncoder().encode(metas) { UserDefaults.standard.set(d, forKey: "platine.native.meta") }
        objectWillChange.send()
    }
    /// Renommer une version (vide = nom tiré du fichier)
    func renameVersion(_ t: Track, _ name: String) {
        var n = name.trimmingCharacters(in: .whitespaces)
        if let p = project(of: t), n == Names.versionLabel(t.title, base: p.base) { n = "" }   // nom automatique : rien à garder
        var m = metas[t.id] ?? TrackMeta()
        m.version = n.isEmpty ? nil : n
        metas[t.id] = m.isEmpty ? nil : m
        if let d = try? JSONEncoder().encode(metas) { UserDefaults.standard.set(d, forKey: "platine.native.meta") }
        regroup()
    }

    // MARK: modifier un projet
    /// Tous les sons rangés dans le projet (versions montrées, masquées, doublons)
    func members(of p: Project) -> [Track] {
        guard let i = projectOf[p.main.id] else { return p.list }
        return tracks.filter { projectOf[$0.id] == i }
    }
    /// Nom du projet : écrit dans le champ « Projet » de chaque son (vide = nom automatique tiré des fichiers)
    func renameProject(_ p: Project, _ name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        for t in members(of: p) {
            var m = metas[t.id] ?? TrackMeta()
            m.project = n.isEmpty ? nil : n
            metas[t.id] = m.isEmpty ? nil : m
        }
        if let d = try? JSONEncoder().encode(metas) { UserDefaults.standard.set(d, forKey: "platine.native.meta") }
        regroup()
        slog(n.isEmpty ? "Projet « \(p.name) » : nom automatique" : "Projet renommé « \(n) »")
    }
    /// Ordre des versions d'un projet (du haut vers le bas)
    func setOrder(_ ids: [String]) {
        for (i, id) in ids.enumerated() { order[id] = i }
        UserDefaults.standard.set(order, forKey: "platine.native.order")
        regroup()
    }
    func rank(_ a: Track, _ b: Track) -> Bool { Self.before(a, b, order) }
    static func before(_ a: Track, _ b: Track, _ order: [String: Int]) -> Bool {
        let ra = order[a.id] ?? Int.max, rb = order[b.id] ?? Int.max
        return ra != rb ? ra < rb : a.title.localizedStandardCompare(b.title) == .orderedAscending
    }
    /// Masquer une version : elle n'apparaît plus dans le projet (toujours dans Dossiers et Tous)
    func setHidden(_ t: Track, _ on: Bool) {
        if on { hiddenV.insert(t.id) } else { hiddenV.remove(t.id) }
        UserDefaults.standard.set(Array(hiddenV), forKey: "platine.native.hiddenVersions")
        regroup()
    }
    /// Ce qu'il faut pour annuler une sortie de projet
    struct Detach: Identifiable {
        let id = UUID()
        let track: Track
        let ids: [String]
        let links: [[String]]
        let refusals: [String]
        let projects: [String: String]
        let from: String
        var joins: [[String]] = []          // ajouts à la main avant la sortie
    }
    /// Sortir un son d'un projet (rangé là par erreur) : il devient un projet à part, avec ses doublons.
    /// Les liens de familles avec ce projet sont défaits et ne seront plus proposés.
    @discardableResult
    func detach(_ t: Track) -> Detach? {
        guard let p = project(of: t) else { return nil }
        var ids: Set<String> = [t.id]
        var grew = true
        while grew {
            grew = false
            for l in Families.shared.dupes where l.count == 2 && ids.contains(l[0]) != ids.contains(l[1]) { ids.formUnion(l); grew = true }
        }
        let others = members(of: p).map(\.id).filter { !ids.contains($0) }
        guard !others.isEmpty else { return nil }
        let (links, refusals) = Families.shared.separate(Array(ids), from: others)
        // ajouts à la main : le fichier qui sort n'est plus rattaché ; ceux qui étaient rattachés à lui restent dans le projet
        let oldJoins = joins
        let keep = others.contains(p.main.id) ? p.main.id : others[0]
        joins = joins.compactMap { l in
            guard l.count == 2 else { return nil }
            if ids.contains(l[0]) { return nil }
            if ids.contains(l[1]) { return l[0] == keep ? nil : [l[0], keep] }
            return l
        }
        var old: [String: String] = [:]
        for id in ids {
            if var m = metas[id], let pr = m.project { old[id] = pr; m.project = nil; metas[id] = m.isEmpty ? nil : m }
            detached[id] = t.id
            hiddenV.remove(id)
        }
        saveEdits()
        regroup()
        slog("« \(displayTitle(t)) » sorti du projet « \(p.name) »")
        return Detach(track: t, ids: Array(ids), links: links, refusals: refusals, projects: old, from: p.name, joins: oldJoins)
    }
    /// Ajouter à un projet : tout un projet (fusion), ou une seule version. Le projet d'arrivée garde son nom,
    /// son ambiance et sa favorite. Une version seule sort d'abord de son projet. Annuler : « Sortir du projet ».
    func attach(_ t: Track, whole: Bool, to p: Project) {
        guard let from = project(of: t), from.main.id != p.main.id else { return }
        var moving = whole ? members(of: from) : [t]
        if !whole, members(of: from).count > 1, let d = detach(t) { moving = tracks.filter { d.ids.contains($0.id) } }
        let anchor = p.main.id
        // les versions ajoutées prennent l'identité du projet hôte : nom, artistes, pochette
        let hostArtists = artists(p.main)
        var coverFile = chosen[p.main.id]
        if coverFile == nil, let u = p.cover, let d = try? Data(contentsOf: u) {
            let name = UUID().uuidString + ".jpg"
            if (try? d.write(to: Self.coverDir.appendingPathComponent(name), options: .atomic)) != nil { coverFile = name }
        }
        for u in moving {
            joins.removeAll { $0.first == u.id }
            joins.append([u.id, anchor])
            starred.remove(u.id)            // la favorite reste celle du projet d'arrivée
            var m = metas[u.id] ?? TrackMeta()
            m.project = nil                 // l'ancien nom de projet disparaît
            m.setArtists(hostArtists)
            metas[u.id] = m.isEmpty ? nil : m
            chosen[u.id] = coverFile
        }
        UserDefaults.standard.set(Array(starred), forKey: "platine.native.star")
        UserDefaults.standard.set(chosen, forKey: "platine.native.covers")
        coverStamp += 1
        saveEdits()
        regroup()
        let ids = Set(moving.map(\.id))
        Tagger.shared.changed(tracks.filter { ids.contains($0.id) })
        slog("« \(whole ? from.name : displayTitle(t)) » ajouté au projet « \(p.name) »")
    }
    /// Annuler une sortie de projet
    func reattach(_ d: Detach) {
        for id in d.ids {
            detached[id] = nil
            if let pr = d.projects[id] { var m = metas[id] ?? TrackMeta(); m.project = pr; metas[id] = m }
        }
        Families.shared.restore(d.links, d.refusals)
        joins = d.joins
        saveEdits()
        regroup()
        slog("« \(displayTitle(d.track)) » remis dans « \(d.from) »")
    }
    private func saveEdits() {
        let ud = UserDefaults.standard
        if let d = try? JSONEncoder().encode(metas) { ud.set(d, forKey: "platine.native.meta") }
        ud.set(detached, forKey: "platine.native.detached")
        ud.set(joins, forKey: "platine.native.joins")
        ud.set(Array(hiddenV), forKey: "platine.native.hiddenVersions")
    }

    // MARK: pochettes
    // Une pochette choisie dans Platine est gardée dans l'app (plus de « Nom du projet.jpg » dans les dossiers)
    // et, avec le réglage « Modifier automatiquement les métadonnées », écrite dans chaque version du projet.
    // À la synchro, Platine lit aussi la pochette intégrée aux fichiers (et les anciens .jpg des dossiers).
    static let coverDir: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Pochettes", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    /// son → fichier de pochette choisi dans Platine
    private var chosen: [String: String] = UserDefaults.standard.dictionary(forKey: "platine.native.covers") as? [String: String] ?? [:]

    /// Pochette choisie pour un projet (toutes ses versions)
    @discardableResult
    func writeCover(_ jpeg: Data, for t: Track) -> URL? {
        let list = project(of: t)?.list ?? [t]
        let name = UUID().uuidString + ".jpg"            // nouveau nom à chaque fois : les miniatures se rafraîchissent
        let dest = Self.coverDir.appendingPathComponent(name)
        guard (try? jpeg.write(to: dest, options: .atomic)) != nil else { return nil }
        for u in list { chosen[u.id] = name }
        UserDefaults.standard.set(chosen, forKey: "platine.native.covers")
        // les anciennes pochettes plus utilisées
        let used = Set(chosen.values)
        for f in (try? FileManager.default.contentsOfDirectory(atPath: Self.coverDir.path)) ?? [] where !used.contains(f) {
            try? FileManager.default.removeItem(at: Self.coverDir.appendingPathComponent(f))
        }
        coverStamp += 1
        regroup()
        Tagger.shared.changed(tracks.filter { u in list.contains { $0.id == u.id } })
        slog("Pochette choisie pour « \(project(of: t)?.name ?? displayTitle(t)) »")
        return dest
    }
    func slog(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        syncLog.insert("\(f.string(from: Date())) · \(s)", at: 0)
        if syncLog.count > 80 { syncLog.removeLast(syncLog.count - 80) }
    }

    // MARK: playlists
    private func savePlaylists() { if let d = try? JSONEncoder().encode(playlists) { UserDefaults.standard.set(d, forKey: "platine.native.playlists") } }
    @discardableResult
    func createPlaylist(_ name: String, smart: SmartRule? = nil) -> Playlist {
        let p = Playlist(id: UUID().uuidString, name: name, ids: [], smart: smart, created: Date())
        playlists.insert(p, at: 0); savePlaylists(); return p
    }
    func updatePlaylist(_ p: Playlist) { if let i = playlists.firstIndex(where: { $0.id == p.id }) { playlists[i] = p; savePlaylists() } }
    func deletePlaylist(_ p: Playlist) { playlists.removeAll { $0.id == p.id }; savePlaylists() }
    func toggle(_ t: Track, in p: Playlist) {
        guard var q = playlists.first(where: { $0.id == p.id }), q.smart == nil else { return }
        if let i = q.ids.firstIndex(of: t.id) { q.ids.remove(at: i) } else { q.ids.append(t.id) }
        updatePlaylist(q)
    }
    func tracks(of p: Playlist) -> [Track] {
        if let r = p.smart {
            return tracks.filter { t in
                if !r.folders.isEmpty && !r.folders.contains(where: { t.folder == $0 || t.folder.hasPrefix($0 + " / ") }) { return false }
                if let lo = r.bpmMin, (t.bpm ?? 0) < lo { return false }
                if let hi = r.bpmMax, (t.bpm ?? 9999) > hi { return false }
                if !r.text.isEmpty && !Library.norm(displayTitle(t) + " " + t.stem).contains(Library.norm(r.text)) { return false }
                if !r.key.isEmpty && !Library.norm(t.key ?? "").contains(Library.norm(r.key)) { return false }
                return true
            }
        }
        let byId = Dictionary(tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return p.ids.compactMap { byId[$0] }
    }
    var folders: [String] { Array(Set(tracks.map(\.folder))).sorted() }

    private static let audioExt: Set<String> = ["wav", "wave", "aif", "aiff", "mp3", "m4a", "aac", "flac", "caf"]
    private static let imgExt: Set<String> = ["jpg", "jpeg", "png", "webp", "heic"]
    var hasRoots: Bool { !Roots.shared.urls.isEmpty }

    func addRoot(_ u: URL) { Roots.shared.add(u); rescan() }
    func project(of t: Track) -> Project? { projectOf[t.id].map { projects[$0] } }

    /// Infos reprises de Platine.json (écrit par un autre appareil) : relire puis regrouper
    func reloadShared() {
        let ud = UserDefaults.standard
        metas = (ud.data(forKey: "platine.native.meta").flatMap { try? JSONDecoder().decode([String: TrackMeta].self, from: $0) }) ?? [:]
        starred = Set(ud.stringArray(forKey: "platine.native.star") ?? [])
        playlists = (ud.data(forKey: "platine.native.playlists").flatMap { try? JSONDecoder().decode([Playlist].self, from: $0) }) ?? []
        order = ud.dictionary(forKey: "platine.native.order") as? [String: Int] ?? [:]
        hiddenV = Set(ud.stringArray(forKey: "platine.native.hiddenVersions") ?? [])
        detached = ud.dictionary(forKey: "platine.native.detached") as? [String: String] ?? [:]
        joins = ud.array(forKey: "platine.native.joins") as? [[String]] ?? []
        regroup()
    }

    func rescan() {
        let roots = Roots.shared.urls
        rootNames = roots.map { $0.lastPathComponent }
        guard !roots.isEmpty else { tracks = []; projects = []; return }
        guard !scanning else { return }
        scanning = true
        DispatchQueue.global(qos: .userInitiated).async {
            var all: [Track] = []
            for r in roots { all += Self.scan(r) }
            Self.fillDurations(&all)
            DispatchQueue.main.async {
                let before = Set(self.raw.map(\.id)), after = Set(all.map(\.id))
                let added = after.subtracting(before).count, removed = before.subtracting(after).count
                self.raw = all
                self.regroup()
                self.scanning = false; self.lastSync = Date()
                Families.shared.update(self.tracks)
                PlatineFile.shared.sync()
                if !before.isEmpty && (added > 0 || removed > 0) { self.slog("Synchro : \(added) ajouté\(added > 1 ? "s" : ""), \(removed) retiré\(removed > 1 ? "s" : "")") }
                else if before.isEmpty { self.slog("Synchro : \(all.count) sons trouvés") }
            }
        }
    }

    static func norm(_ s: String) -> String { Names.words(s) }

    /// Applique les infos modifiées et regroupe en projets
    func regroup() {
        var all = raw
        let detected = Families.shared.keys
        for i in all.indices where all[i].key == nil { all[i].key = detected[all[i].id] }     // tonalité détectée si le nom n'en a pas
        for i in all.indices {
            guard let m = metas[all[i].id] else { continue }
            if let t = m.title { all[i].title = t }
            if let b = m.bpm { all[i].bpm = b }
            if let k = m.key { all[i].key = k }
        }
        for i in all.indices { if let f = chosen[all[i].id] { all[i].coverURL = Self.coverDir.appendingPathComponent(f) } }
        let (P, map, withBpm) = Self.group(all, metas: metas, starred: starred, links: Families.shared.links, dupes: Families.shared.dupes,
                                            hiddenV: hiddenV, detached: detached, joins: joins, order: order)
        tracks = withBpm.sorted { $0.modified > $1.modified }
        projects = P; projectOf = map
    }

    // MARK: lecture des dossiers
    private static func scan(_ root: URL) -> [Track] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey, .fileSizeKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return [] }
        let base = root.deletingLastPathComponent().standardizedFileURL.path
        var sounds: [Track] = []
        var sizes: [String: Int] = [:]
        var images: [(dir: String, name: String, url: URL)] = []
        for case let u as URL in en {
            var name = u.lastPathComponent
            let vals = try? u.resourceValues(forKeys: Set(keys))
            if vals?.isDirectory == true { if name.hasPrefix(".") { en.skipDescendants() }; continue }
            var real = u, cloud = false
            if name.hasPrefix("."), name.hasSuffix(".icloud") {
                name = String(name.dropFirst().dropLast(7)); real = u.deletingLastPathComponent().appendingPathComponent(name); cloud = true
            } else if name.hasPrefix(".") { continue }
            if let st = vals?.ubiquitousItemDownloadingStatus, st != .current { cloud = true }
            let ext = (name as NSString).pathExtension.lowercased()
            let stem = (name as NSString).deletingPathExtension
            let dirPath = real.deletingLastPathComponent().standardizedFileURL.path
            if audioExt.contains(ext) {
                sizes[real.path] = vals?.fileSize ?? 0
                let folder = String(dirPath.dropFirst(base.count)).split(separator: "/").joined(separator: " / ")
                let m = Names.meta(stem)
                sounds.append(Track(id: real.path, url: real, title: stem, stem: stem, folder: folder, modified: vals?.contentModificationDate ?? .distantPast,
                                    coverURL: nil, bpm: m.bpm, key: m.key, duration: nil, cloud: cloud, size: vals?.fileSize ?? 0))
            } else if imgExt.contains(ext) {
                images.append((dirPath, norm(stem.replacingOccurrences(of: "pochette", with: "", options: .caseInsensitive)), real))
            }
        }
        // Pochette : « Nolah.jpg » à côté des sons, ou dans un dossier « Pochettes »
        let pochettes = images.filter { $0.dir.lowercased().hasSuffix("/pochettes") || $0.dir.lowercased().hasSuffix("/covers") }
        for i in sounds.indices {
            let n = norm(sounds[i].stem)
            let dir = sounds[i].url.deletingLastPathComponent().standardizedFileURL.path
            let pick = { (list: [(dir: String, name: String, url: URL)]) -> URL? in
                list.filter { !$0.name.isEmpty && (n == $0.name || n.hasPrefix($0.name + " ")) }.max { $0.name.count < $1.name.count }?.url
            }
            sounds[i].coverURL = pick(images.filter { $0.dir == dir }) ?? pick(pochettes)
        }
        // sinon : la pochette intégrée au fichier (lue une fois, gardée en cache tant que le fichier ne change pas)
        var known = UserDefaults.standard.dictionary(forKey: "platine.native.embedded") as? [String: String] ?? [:]
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("PochettesIntegrees", isDirectory: true)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        for i in sounds.indices where sounds[i].coverURL == nil && !sounds[i].cloud {
            let path = sounds[i].url.path, size = sizes[path] ?? 0
            let file = cache.appendingPathComponent(Self.stableName(path) + "-\(size).jpg")
            let k = known[path]
            if k == file.lastPathComponent, FileManager.default.fileExists(atPath: file.path) { sounds[i].coverURL = file; continue }
            if k == "-\(size)" { continue }                       // déjà regardé : pas de pochette
            if let old = k, old.hasSuffix(".jpg") { try? FileManager.default.removeItem(at: cache.appendingPathComponent(old)) }
            if let img = AudioTagFile.readCover(sounds[i].url), (try? img.write(to: file)) != nil {
                known[path] = file.lastPathComponent; sounds[i].coverURL = file
            } else { known[path] = "-\(size)" }
        }
        UserDefaults.standard.set(known, forKey: "platine.native.embedded")
        return sounds
    }

    /// Nom de fichier stable tiré d'un chemin (FNV-1a)
    static func stableName(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 36)
    }

    /// Qualité d'un son parmi des doublons : étoile, puis sans perte (WAV, AIFF, FLAC) > AAC > MP3, puis débit, puis le plus récent
    static func quality(_ t: Track, _ starred: Set<String>) -> (Int, Int, Int, Double) {
        let ext = t.url.pathExtension.lowercased()
        let kind = ["wav", "wave", "aif", "aiff", "flac", "caf"].contains(ext) ? 3 : ["m4a", "aac"].contains(ext) ? 2 : 1
        let rate = t.duration.map { $0 > 0 ? Int(Double(t.size) / $0) : 0 } ?? 0
        return (starred.contains(t.id) ? 1 : 0, kind, rate, t.modified.timeIntervalSince1970)
    }

    /// Durée lue dans l'en-tête du fichier (rapide), mémorisée d'une fois sur l'autre
    private static func fillDurations(_ all: inout [Track]) {
        var cache = UserDefaults.standard.dictionary(forKey: "platine.native.durations") as? [String: Double] ?? [:]
        for i in all.indices {
            let k = all[i].id + "|" + String(Int(all[i].modified.timeIntervalSince1970))
            if let d = cache[k] { all[i].duration = d; continue }
            if all[i].cloud { continue }
            if let f = try? AVAudioFile(forReading: all[i].url), f.fileFormat.sampleRate > 0 {
                let d = Double(f.length) / f.fileFormat.sampleRate
                all[i].duration = d; cache[k] = d
            }
        }
        UserDefaults.standard.set(cache, forKey: "platine.native.durations")
    }

    // MARK: projets
    private static func group(_ tracks: [Track], metas: [String: TrackMeta], starred: Set<String>, links: [[String]] = [], dupes: [[String]] = [],
                              hiddenV: Set<String> = [], detached: [String: String] = [:], joins: [[String]] = [],
                              order: [String: Int] = [:]) -> ([Project], [String: Int], [Track]) {
        let n = tracks.count
        // « Projet » choisi à la main dans Modifier : il décide du regroupement
        let keys = tracks.map { t -> String in
            if let p = metas[t.id]?.project, !p.trimmingCharacters(in: .whitespaces).isEmpty { return "§" + Names.words(p) }
            if let d = detached[t.id] { return "§\u{1}" + d }        // sorti d'un projet à la main : seul (avec ses doublons)
            return Names.vKey(t.title)
        }
        // un son sorti à la main ne suit plus les liens de familles ni les doublons (sauf « Projet » tapé dans Modifier)
        func free(_ id: String) -> Bool { detached[id] == nil || !(metas[id]?.project ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
        var parent = Array(0..<n)
        func find(_ x: Int) -> Int { var x = x; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
        // regroupement rapide : par premier mot de la clé, puis comparaison fine
        var byHead: [String: [Int]] = [:]
        for i in 0..<n where !keys[i].isEmpty { byHead[String(keys[i].prefix(3)), default: []].append(i) }
        for (_, idx) in byHead {
            for a in 0..<idx.count { for b in (a + 1)..<idx.count where keys[idx[a]] == keys[idx[b]] || (!keys[idx[a]].hasPrefix("§") && !keys[idx[b]].hasPrefix("§") && Names.sameWork(keys[idx[a]], keys[idx[b]])) {
                let ra = find(idx[a]), rb = find(idx[b]); if ra != rb { parent[ra] = rb }
            } }
        }
        // familles de sons confirmées (même loop, noms différents) et doublons (même audio)
        let at = Dictionary(tracks.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        for l in links + dupes where l.count == 2 && free(l[0]) && free(l[1]) {
            guard let a = at[l[0]], let b = at[l[1]] else { continue }
            let ra = find(a), rb = find(b); if ra != rb { parent[ra] = rb }
        }
        // ajouts à la main : toujours suivis. Le fichier ajouté ne décide ni du nom ni de l'identité du projet d'arrivée
        let joinedSrc = Set(joins.compactMap { $0.count == 2 ? $0[0] : nil })
        for l in joins where l.count == 2 {
            guard let a = at[l[0]], let b = at[l[1]] else { continue }
            let ra = find(a), rb = find(b); if ra != rb { parent[ra] = rb }
        }
        // doublons : on ne garde que le meilleur de chaque groupe (les autres restent dans Dossiers et Tous)
        var hidden = Set<String>()
        if !dupes.isEmpty {
            var dp = Array(0..<n)
            func df(_ x: Int) -> Int { var x = x; while dp[x] != x { dp[x] = dp[dp[x]]; x = dp[x] }; return x }
            for l in dupes where l.count == 2 {
                guard let a = at[l[0]], let b = at[l[1]] else { continue }
                let ra = df(a), rb = df(b); if ra != rb { dp[ra] = rb }
            }
            var sets: [Int: [Int]] = [:]
            for l in dupes { for id in l { if let i = at[id] { sets[df(i), default: []].append(i) } } }
            for (_, g) in sets {
                let ids = Array(Set(g)).map { tracks[$0] }
                guard ids.count > 1 else { continue }
                let best = ids.max { Self.quality($0, starred) < Self.quality($1, starred) }!
                for t in ids where t.id != best.id { hidden.insert(t.id) }
            }
        }
        var groups: [Int: [Int]] = [:]
        for i in 0..<n { groups[find(i), default: []].append(i) }
        var out = tracks
        var projects: [Project] = []
        var map: [String: Int] = [:]
        for (_, idx) in groups {
            let visible = idx.filter { !hidden.contains(out[$0].id) }.nonEmpty ?? idx
            let shown = visible.filter { !hiddenV.contains(out[$0].id) }.nonEmpty ?? visible     // jamais toutes masquées
            let masked = visible.filter { !shown.contains($0) }.map { out[$0] }.sorted { before($0, $1, order) }
            var list = shown.map { out[$0] }.sorted { before($0, $1, order) }
            // nom, BPM dominant et identité du projet : sur toutes ses versions, même masquées (sinon masquer changerait le nom et l'ambiance)
            let every = list + masked
            var cnt: [Double: Int] = [:]
            for t in every { if let b = t.bpm { cnt[b, default: 0] += 1 } }
            let dom = cnt.max { $0.value < $1.value || ($0.value == $1.value && abs($0.key - 120) > abs($1.key - 120)) }?.key
            // version principale : étoile (favorite), sinon BPM dominant et nom le plus court
            func pick(_ l: [Track]) -> Track {
                l.sorted {
                    let a = ($0.bpm != nil && $0.bpm == dom) ? 1 : 0, b = ($1.bpm != nil && $1.bpm == dom) ? 1 : 0
                    return a != b ? a > b : $0.title.count < $1.title.count
                }[0]
            }
            let core = every.filter { !joinedSrc.contains($0.id) }.nonEmpty ?? every     // sans les fichiers ajoutés à la main
            let natural = pick(core)
            let main = list.first(where: { starred.contains($0.id) }) ?? (list.contains(natural) ? natural : pick(list))
            if let d = dom { for j in list.indices where list[j].bpm == nil { list[j].bpm = d; list[j].bpmInherited = true } }
            for t in list { if let i = idx.first(where: { out[$0].id == t.id }) { out[i].bpm = t.bpm; out[i].bpmInherited = t.bpmInherited } }
            let base = core.map { Names.vKey($0.title) }.filter { !$0.isEmpty }.min { $0.count < $1.count } ?? ""
            var name = ""
            if let pn = core.compactMap({ metas[$0.id]?.project }).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                name = pn.trimmingCharacters(in: .whitespaces)
            } else if core.count > 1 {
                for u in core {
                    if let a = Names.splitArtist(u.title) { if Names.words(a.core) == base { name = a.core; break }; continue }
                    let first = u.title.components(separatedBy: CharacterSet.alphanumerics.inverted).first { !$0.isEmpty } ?? ""
                    if Names.deaccent(first) == base { name = first; break }
                }
                if name.isEmpty { name = base.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }
            } else {
                name = Names.cleanName(Names.workTitle(natural.title))
            }
            // la favorite est toujours la première de la liste
            if let i = list.firstIndex(where: { $0.id == main.id }), i > 0 { list.insert(list.remove(at: i), at: 0) }
            let mainT = list.first { $0.id == main.id } ?? main
            let p = Project(id: natural.id, name: name, base: base, list: list, main: mainT,
                            date: list.map(\.modified).max() ?? .distantPast, bpm: mainT.bpm,
                            hiddenList: masked, dupeCount: idx.count - visible.count,
                            names: Dictionary((list + masked).compactMap { t in metas[t.id]?.version.map { (t.id, $0) } }, uniquingKeysWith: { a, _ in a }))
            projects.append(p)
        }
        projects.sort { $0.date > $1.date }
        for (i, p) in projects.enumerated() { for t in p.list { map[t.id] = i } }
        // un doublon masqué appartient au projet de celui qu'on garde
        for (_, idx) in groups { if let i = idx.lazy.compactMap({ map[out[$0].id] }).first { for k in idx where map[out[k].id] == nil { map[out[k].id] = i } } }
        return (projects, map, out)
    }
}


extension Array { var nonEmpty: Self? { isEmpty ? nil : self } }

/// Infos d'un son modifiées à la main (« Modifier »)
struct TrackMeta: Codable, Equatable {
    var title: String?
    var artist: String?             // ancien champ (un seul artiste) : lu, remplacé par `artists` à la 1re modif
    var artists: [String]?          // artistes du son (projet ou version), dans l'ordre choisi
    var version: String?            // nom de la version choisi à la main (sinon tiré du nom de fichier)
    var bpm: Double?
    var key: String?
    var project: String?
    var notes: String?
    var isEmpty: Bool { self == TrackMeta() }
    var artistList: [String] { artists ?? artist.map { [$0] } ?? [] }
    mutating func setArtists(_ a: [String]) { artist = nil; artists = a.isEmpty ? nil : a }
}

/// Règles d'une playlist intelligente
struct SmartRule: Codable, Equatable, Hashable {
    var folders: [String] = []
    var bpmMin: Double?
    var bpmMax: Double?
    var text = ""
    var key = ""
}

struct Playlist: Codable, Identifiable, Equatable, Hashable {
    var id: String
    var name: String
    var ids: [String]
    var smart: SmartRule?
    var created: Date
}
