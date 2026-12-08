// Dossiers choisis par l'utilisateur (ex. iCloud Drive › AUDIO).
// iOS donne un accès « sécurisé » au dossier choisi : on garde un marque-page
// pour le retrouver à chaque lancement, sans redemander.
import Foundation

final class Roots {
    static let shared = Roots()
    private let key = "platine.roots"
    /// chemin d'origine (celui que connaît la page web) -> URL réelle, accès ouvert
    private(set) var map: [String: URL] = [:]

    init() { load() }

    private func load() {
        let saved = UserDefaults.standard.dictionary(forKey: key) as? [String: Data] ?? [:]
        var fresh: [String: Data] = [:]
        for (path, data) in saved {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { continue }
            _ = url.startAccessingSecurityScopedResource()
            map[path] = url
            fresh[path] = stale ? ((try? url.bookmarkData()) ?? data) : data
        }
        UserDefaults.standard.set(fresh, forKey: key)
    }

    private func save() {
        var out: [String: Data] = [:]
        for (path, url) in map { if let d = try? url.bookmarkData() { out[path] = d } }
        UserDefaults.standard.set(out, forKey: key)
    }

    /// Nouveau dossier choisi dans le sélecteur
    func add(_ url: URL) -> String {
        _ = url.startAccessingSecurityScopedResource()
        let path = url.standardizedFileURL.path
        map[path] = url
        save()
        return path
    }

    func remove(_ path: String) {
        if let u = map[path] { u.stopAccessingSecurityScopedResource() }
        map[path] = nil
        save()
    }

    var paths: [String] { Array(map.keys) }

    /// Chemin « web » -> fichier réel (nil si hors des dossiers autorisés)
    func realURL(_ path: String) -> URL? {
        for (root, url) in map where path == root || path.hasPrefix(root + "/") {
            let rest = String(path.dropFirst(root.count))
            return URL(fileURLWithPath: url.path + rest)
        }
        return nil
    }
}
