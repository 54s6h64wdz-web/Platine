// Fichier « Platine.json » à la racine du dossier de sons (iCloud Drive › AUDIO) : les infos que l'iPhone et le Mac
// partagent (infos modifiées, étoiles, playlists, liens de familles, versions masquées, ordre, réglages de chaque son,
// paramètres). Un seul fichier, rien d'autre dans les dossiers (demande de Mounir, 11 déc.).
//
// Format (version 1), pensé pour être lu par la future app Mac :
//   { "format": 1, "updated": "…", "by": "iPhone", "sections": { "<clé>": { "t": <secondes depuis 1970>, "v": <valeur> } } }
// Une section = une clé des préférences de l'app (mêmes noms que sur l'iPhone). Les chemins des sons y sont écrits
// « {iCloud}/com~apple~CloudDocs/AUDIO/… » : chaque appareil remet devant son propre chemin d'iCloud Drive.
// Les valeurs qui étaient du JSON encodé sont rangées { "$json": … }. Une valeur null = clé effacée.
// Fusion : section par section, la plus récente gagne (« t »).
import Foundation
import UIKit

final class PlatineFile {
    static let shared = PlatineFile()
    static let fileName = "Platine.json"

    /// Ce qui est partagé (le reste — caches, empreintes, dossiers choisis — dépend de l'appareil)
    static let fixed = ["platine.native.meta", "platine.native.star", "platine.native.playlists", "platine.native.links",
                        "platine.native.linksNo", "platine.native.hiddenVersions", "platine.native.detached", "platine.native.order", "platine.native.joins",
                        "p.autoNorm", "p.loopDefault", "p.autoBpm", "p.downDefault", "p.amb", "p.coverAuto", "p.writeTags",
                        "p.tilt2", "p.cdVals", "p.families", "p.tabs", "p.disc"]
    static let perSound = "platine.native.s."         // réglages de chaque son (vitesse, volume, loop…)

    private let ud = UserDefaults.standard
    private let q = DispatchQueue(label: "platine.file", qos: .utility)
    private var stamps: [String: Double]
    private var hashes: [String: String]
    private var pending: DispatchWorkItem?
    private var busy = false

    init() {
        stamps = ud.dictionary(forKey: "platine.native.syncStamps") as? [String: Double] ?? [:]
        hashes = ud.dictionary(forKey: "platine.native.syncHashes") as? [String: String] ?? [:]
        let nc = NotificationCenter.default
        nc.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in self?.changed() }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in self?.sync() }
    }

    // MARK: où
    private func root() -> URL? {
        let r = Roots.shared.urls
        return r.first { $0.path.contains("/Mobile Documents/") } ?? r.first
    }
    private var url: URL? { root()?.appendingPathComponent(Self.fileName) }
    /// « /private/var/mobile/Library/Mobile Documents/ » sur l'iPhone, « /Users/…/Library/Mobile Documents/ » sur le Mac
    private var prefix: String {
        guard let r = root()?.path, let rg = r.range(of: "/Mobile Documents/") else { return "" }
        return String(r[..<rg.upperBound])
    }

    // MARK: chemins portables
    private static let re = try! NSRegularExpression(pattern: "/[^\\n]*?/Mobile Documents/")   // du 1er « / » de chaque ligne
    static func port(_ s: String) -> String {
        guard s.contains("/Mobile Documents/") else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "{iCloud}/")
    }
    static func local(_ s: String, _ p: String) -> String { p.isEmpty ? s : s.replacingOccurrences(of: "{iCloud}/", with: p) }
    static func walk(_ v: Any, _ f: (String) -> String) -> Any {
        switch v {
        case let s as String: return f(s)
        case let a as [Any]: return a.map { walk($0, f) }
        case let d as [String: Any]: var o: [String: Any] = [:]; for (k, x) in d { o[f(k)] = walk(x, f) }; return o
        default: return v
        }
    }
    private func pack(_ v: Any) -> Any {
        if let d = v as? Data {
            if let j = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) { return ["$json": Self.walk(j, Self.port)] }
            return ["$data": d.base64EncodedString()]
        }
        return Self.walk(v, Self.port)
    }
    private func unpack(_ v: Any, _ p: String) -> Any? {
        if v is NSNull { return nil }
        if let d = v as? [String: Any], d.count == 1 {
            if let j = d["$json"] { return try? JSONSerialization.data(withJSONObject: Self.walk(j, { Self.local($0, p) }), options: [.fragmentsAllowed, .withoutEscapingSlashes]) }
            if let b = d["$data"] as? String { return Data(base64Encoded: b) }
        }
        return Self.walk(v, { Self.local($0, p) })
    }
    private func digest(_ packed: Any?) -> String {
        guard let packed, let d = try? JSONSerialization.data(withJSONObject: ["v": packed], options: [.sortedKeys, .withoutEscapingSlashes]) else { return "-" }
        var h: UInt64 = 0xcbf29ce484222325
        for b in d { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }
    private func keysNow() -> [String] {
        Self.fixed + ud.dictionaryRepresentation().keys.filter { $0.hasPrefix(Self.perSound) } + hashes.keys.filter { $0.hasPrefix(Self.perSound) }
    }

    // MARK: quand
    /// Une préférence a changé : 3 s plus tard, on regarde si c'est une info partagée
    private func changed() {
        q.async { [self] in
            if busy { return }
            pending?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.localCheck() }
            pending = w
            q.asyncAfter(deadline: .now() + 3, execute: w)
        }
    }
    private func localCheck() {
        let now = Date().timeIntervalSince1970
        var any = false
        for k in Set(keysNow()) {
            let h = digest(ud.object(forKey: k).map(pack))
            if hashes[k] == nil && h == "-" { hashes[k] = h; continue }     // jamais réglé ici : ne pas écraser l'autre appareil
            if hashes[k] != h { hashes[k] = h; stamps[k] = now; any = true }
        }
        if any { saveState(); syncNow() }
    }
    /// Lire le fichier, prendre ce qui est plus récent, écrire ce qui est plus récent ici (après chaque synchro et au retour dans l'app)
    func sync() { q.async { [self] in localCheckQuiet(); syncNow() } }
    private func localCheckQuiet() {
        let now = Date().timeIntervalSince1970
        for k in Set(keysNow()) {
            let h = digest(ud.object(forKey: k).map(pack))
            if hashes[k] == nil && h == "-" { hashes[k] = h; continue }
            if hashes[k] != h { hashes[k] = h; stamps[k] = now }
        }
    }

    // MARK: fusion
    private func syncNow() {
        guard let url else { return }
        busy = true; defer { busy = false }
        let p = prefix
        // 1) lire (téléchargé d'iCloud si besoin)
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var file: [String: Any] = [:], unreadable = false
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in
            guard let d = try? Data(contentsOf: u) else { return }          // pas encore de fichier
            if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let s = o["sections"] as? [String: Any] { file = s }
            else { unreadable = true }
        }
        if unreadable { return }                                             // fichier abîmé : on n'écrase rien
        // 2) importer les sections plus récentes que les nôtres
        var imported: [String] = []
        for (pk, e) in file {
            guard let e = e as? [String: Any], let t = e["t"] as? Double else { continue }
            let k = Self.local(pk, p)
            guard Self.fixed.contains(k) || k.hasPrefix(Self.perSound), t > (stamps[k] ?? 0) else { continue }
            let v = e["v"].flatMap { unpack($0, p) }
            if let v { ud.set(v, forKey: k) } else { ud.removeObject(forKey: k) }
            stamps[k] = t; hashes[k] = digest(ud.object(forKey: k).map(pack))
            imported.append(k)
        }
        // 3) écrire ce qui est plus récent ici
        var out = file, write = false
        for (k, t) in stamps where Self.fixed.contains(k) || k.hasPrefix(Self.perSound) {
            let pk = Self.port(k)
            let ft = ((file[pk] as? [String: Any])?["t"] as? Double) ?? 0
            if t > ft { out[pk] = ["t": t, "v": ud.object(forKey: k).map(pack) ?? NSNull()]; write = true }
        }
        if write {
            let doc: [String: Any] = ["format": 1, "by": UIDevice.current.model, "updated": ISO8601DateFormatter().string(from: Date()), "sections": out]
            if let d = try? JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys, .withoutEscapingSlashes]) {
                NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &err) { u in try? d.write(to: u, options: .atomic) }
            }
        }
        saveState()
        if !imported.isEmpty {
            DispatchQueue.main.async {
                Prefs.shared.reload(); Families.shared.reloadShared(); Library.shared.reloadShared()
                Library.shared.slog("Infos reprises de Platine.json (\(imported.count))")
            }
        }
    }
    private func saveState() {
        busy = true
        ud.set(stamps, forKey: "platine.native.syncStamps"); ud.set(hashes, forKey: "platine.native.syncHashes")
        busy = false
    }
}
