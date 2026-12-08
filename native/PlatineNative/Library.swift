// Bibliothèque : dossiers choisis (iCloud Drive › AUDIO…), sons, projets (versions regroupées), pochettes.
import Foundation
import Combine
import AVFoundation

struct Track: Identifiable, Hashable {
    let id: String          // chemin complet
    let url: URL
    let title: String       // nom sans extension
    let folder: String      // dossier relatif (« AUDIO / LOOPS / 2026 S48 »)
    let modified: Date
    var coverURL: URL?
    var bpm: Double?        // lu dans le nom (ou hérité des autres versions)
    var key: String?
    var duration: Double?
    var cloud = false       // pas encore téléchargé d'iCloud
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
    var cover: URL? { main.coverURL ?? list.first { $0.coverURL != nil }?.coverURL }
    func label(_ t: Track) -> String { list.count > 1 ? Names.versionLabel(t.title, base: base) : "Original" }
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
    private var projectOf: [String: Int] = [:]

    private static let audioExt: Set<String> = ["wav", "wave", "aif", "aiff", "mp3", "m4a", "aac", "flac", "caf"]
    private static let imgExt: Set<String> = ["jpg", "jpeg", "png", "webp", "heic"]
    var hasRoots: Bool { !Roots.shared.urls.isEmpty }

    func addRoot(_ u: URL) { Roots.shared.add(u); rescan() }
    func project(of t: Track) -> Project? { projectOf[t.id].map { projects[$0] } }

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
            let (P, map, withBpm) = Self.group(all)
            DispatchQueue.main.async {
                self.tracks = withBpm.sorted { $0.modified > $1.modified }
                self.projects = P; self.projectOf = map
                self.scanning = false; self.lastSync = Date()
            }
        }
    }

    static func norm(_ s: String) -> String { Names.words(s) }

    // MARK: lecture des dossiers
    private static func scan(_ root: URL) -> [Track] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return [] }
        let base = root.deletingLastPathComponent().standardizedFileURL.path
        var sounds: [Track] = []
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
                let folder = String(dirPath.dropFirst(base.count)).split(separator: "/").joined(separator: " / ")
                let m = Names.meta(stem)
                sounds.append(Track(id: real.path, url: real, title: stem, folder: folder, modified: vals?.contentModificationDate ?? .distantPast,
                                    coverURL: nil, bpm: m.bpm, key: m.key, duration: nil, cloud: cloud))
            } else if imgExt.contains(ext) {
                images.append((dirPath, norm(stem.replacingOccurrences(of: "pochette", with: "", options: .caseInsensitive)), real))
            }
        }
        // Pochette : « Nolah.jpg » à côté des sons, ou dans un dossier « Pochettes »
        let pochettes = images.filter { $0.dir.lowercased().hasSuffix("/pochettes") || $0.dir.lowercased().hasSuffix("/covers") }
        for i in sounds.indices {
            let n = norm(sounds[i].title)
            let dir = sounds[i].url.deletingLastPathComponent().standardizedFileURL.path
            let pick = { (list: [(dir: String, name: String, url: URL)]) -> URL? in
                list.filter { !$0.name.isEmpty && (n == $0.name || n.hasPrefix($0.name + " ")) }.max { $0.name.count < $1.name.count }?.url
            }
            sounds[i].coverURL = pick(images.filter { $0.dir == dir }) ?? pick(pochettes)
        }
        return sounds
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
    private static func group(_ tracks: [Track]) -> ([Project], [String: Int], [Track]) {
        let n = tracks.count
        let keys = tracks.map { Names.vKey($0.title) }
        var parent = Array(0..<n)
        func find(_ x: Int) -> Int { var x = x; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
        // regroupement rapide : par premier mot de la clé, puis comparaison fine
        var byHead: [String: [Int]] = [:]
        for i in 0..<n where !keys[i].isEmpty { byHead[String(keys[i].prefix(3)), default: []].append(i) }
        for (_, idx) in byHead {
            for a in 0..<idx.count { for b in (a + 1)..<idx.count where Names.sameWork(keys[idx[a]], keys[idx[b]]) {
                let ra = find(idx[a]), rb = find(idx[b]); if ra != rb { parent[ra] = rb }
            } }
        }
        var groups: [Int: [Int]] = [:]
        for i in 0..<n { groups[find(i), default: []].append(i) }
        var out = tracks
        var projects: [Project] = []
        var map: [String: Int] = [:]
        for (_, idx) in groups {
            var list = idx.map { out[$0] }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            // BPM des versions sans BPM : le plus fréquent des autres versions
            var cnt: [Double: Int] = [:]
            for t in list { if let b = t.bpm { cnt[b, default: 0] += 1 } }
            let dom = cnt.max { $0.value < $1.value || ($0.value == $1.value && abs($0.key - 120) > abs($1.key - 120)) }?.key
            // version principale : BPM dominant, nom le plus court
            let main = list.sorted {
                let a = ($0.bpm != nil && $0.bpm == dom) ? 1 : 0, b = ($1.bpm != nil && $1.bpm == dom) ? 1 : 0
                return a != b ? a > b : $0.title.count < $1.title.count
            }[0]
            if let d = dom { for j in list.indices where list[j].bpm == nil { list[j].bpm = d } }
            for t in list { if let i = idx.first(where: { out[$0].id == t.id }) { out[i].bpm = t.bpm } }
            let base = list.map { Names.vKey($0.title) }.filter { !$0.isEmpty }.min { $0.count < $1.count } ?? ""
            var name = ""
            if list.count > 1 {
                for u in list {
                    if let a = Names.splitArtist(u.title) { if Names.words(a.core) == base { name = a.core; break }; continue }
                    let first = u.title.components(separatedBy: CharacterSet.alphanumerics.inverted).first { !$0.isEmpty } ?? ""
                    if Names.deaccent(first) == base { name = first; break }
                }
                if name.isEmpty { name = base.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ") }
            } else {
                name = Names.cleanName(Names.workTitle(main.title))
            }
            let mainT = list.first { $0.id == main.id } ?? main
            let p = Project(id: main.id, name: name, base: base, list: list, main: mainT,
                            date: list.map(\.modified).max() ?? .distantPast, bpm: mainT.bpm)
            projects.append(p)
        }
        projects.sort { $0.date > $1.date }
        for (i, p) in projects.enumerated() { for t in p.list { map[t.id] = i } }
        return (projects, map, out)
    }
}
