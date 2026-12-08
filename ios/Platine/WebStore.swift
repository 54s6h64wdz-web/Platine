// Copie locale du site Platine (index.html, police, icônes…).
// Au lancement, on récupère la dernière version publiée sur GitHub Pages :
// une correction poussée en ligne arrive dans l'app sans repasser par Xcode.
// Sans réseau, l'app tourne sur la dernière copie téléchargée.
import Foundation

enum WebStore {
    static let remote = URL(string: "https://54s6h64wdz-web.github.io/Platine/")!

    static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("web", isDirectory: true)
    }

    static var hasCopy: Bool { FileManager.default.fileExists(atPath: dir.appendingPathComponent("index.html").path) }

    static func build(at folder: URL) -> Int {
        guard let d = try? Data(contentsOf: folder.appendingPathComponent("version.json")),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return 0 }
        return (j["build"] as? Int) ?? 0
    }
    static var localBuild: Int { build(at: dir) }

    private static func get(_ path: String) async throws -> Data {
        var req = URLRequest(url: remote.appendingPathComponent(path))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 20
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    /// Télécharge la version en ligne si elle est plus récente. Renvoie true si une nouvelle copie a été installée.
    @discardableResult
    static func update() async -> Bool {
        do {
            let vData = try await get("version.json")
            guard let j = try JSONSerialization.jsonObject(with: vData) as? [String: Any],
                  let remoteBuild = j["build"] as? Int else { return false }
            if hasCopy && remoteBuild <= localBuild { return false }

            // Liste des fichiers : celle du service worker (sw.js), qui est tenue à jour à chaque version
            let sw = String(decoding: try await get("sw.js"), as: UTF8.self)
            var files = ["index.html", "sw.js"]
            if let r = sw.range(of: #"ASSETS\s*=\s*\[([^\]]*)\]"#, options: .regularExpression) {
                let block = String(sw[r])
                let re = try NSRegularExpression(pattern: #"'\./([^']+)'"#)
                for m in re.matches(in: block, range: NSRange(block.startIndex..., in: block)) {
                    if let rr = Range(m.range(at: 1), in: block) { files.append(String(block[rr])) }
                }
            }
            let fm = FileManager.default
            let tmp = fm.temporaryDirectory.appendingPathComponent("web-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            for f in Set(files) {
                let data = try await get(f)
                let dest = tmp.appendingPathComponent(f)
                try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: dest)
            }
            try vData.write(to: tmp.appendingPathComponent("version.json"))
            // Remplacement d'un bloc : jamais de copie à moitié installée
            try fm.createDirectory(at: dir.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dir.path) {
                _ = try fm.replaceItemAt(dir, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: dir)
            }
            return true
        } catch {
            print("Platine: mise à jour impossible", error)
            return false
        }
    }
}
