// Lecture des noms de fichiers (même logique que la PWA) :
// BPM et tonalité dans le nom, « Artiste - Titre », clé de version, nom propre du projet.
import Foundation

enum Names {
    private static func re(_ p: String, _ opts: NSRegularExpression.Options = [.caseInsensitive]) -> NSRegularExpression {
        try! NSRegularExpression(pattern: p, options: opts)
    }
    static let bpmRe = re(#"\b\d{2,3}(?:[.,]\d)?\s*-?\s*b\.?p\.?m?\b"#)
    static let bpmRe2 = re(#"\bbpm\s*\d{2,3}\b"#)
    static let keyRe = re(#"\b[A-G][#b]?\s?(?:min|maj|minor|major|m)\b"#, [])
    static let tagsRe = re(#"\b(gntk|genetic|boygnetik|boy\s?gnetik)\b"#)
    static let parensRe = re(#"[\[(][^\])]*[\])]"#, [])
    static let atRe = re(#"@\S+"#, [])

    static func sub(_ r: NSRegularExpression, _ s: String, _ with: String = " ") -> String {
        r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: with)
    }
    static func deaccent(_ s: String) -> String { s.folding(options: [.diacriticInsensitive], locale: nil).lowercased() }
    static func squash(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }
    static func stripTags(_ s: String) -> String { sub(tagsRe, sub(keyRe, sub(bpmRe2, sub(bpmRe, s)))) }
    /// mots alphanumériques en minuscules sans accents, séparés par une espace
    static func words(_ s: String) -> String {
        deaccent(s).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// BPM et tonalité lus dans le nom (« Nolah_140bpm_Amin »)
    static func meta(_ name: String) -> (bpm: Double?, key: String?) {
        var bpm: Double?
        let ns = name as NSString
        let r1 = re(#"(?:^|[^\d])(\d{2,3}(?:[.,]\d)?)\s*[-_ ]?\s*b\.?p\.?m?(?![a-z])"#)
        let r2 = re(#"bpm\s*[-_ ]?\s*(\d{2,3}(?:[.,]\d)?)"#)
        if let m = r1.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)) ?? r2.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)) {
            let v = Double(ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: ".")) ?? 0
            if v >= 40 && v <= 250 { bpm = v }
        }
        var key: String?
        let kr = re(#"(?:^|[\s_\-.])([A-G][#b]?)\s?(min|maj|minor|major|m)(?=$|[\s_\-.])"#)
        if let m = kr.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)) {
            let n = ns.substring(with: m.range(at: 1)), q = ns.substring(with: m.range(at: 2)).lowercased()
            key = n.prefix(1).uppercased() + n.dropFirst() + (q.hasPrefix("maj") ? " maj" : " min")
        }
        return (bpm, key)
    }

    /// « Artiste - Titre » → (artiste, titre, cœur du titre sans tags ni parenthèses)
    static func splitArtist(_ title: String) -> (artist: String, work: String, core: String)? {
        let r = re(#"^(.+?)\s+[-–—]\s+(.+)$"#, [])
        let ns = title as NSString
        guard let m = r.firstMatch(in: title, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let artist = ns.substring(with: m.range(at: 1))
        if artist.count > 40 || re(#"\d{2,3}\s*b\.?p\.?m"#).firstMatch(in: artist, range: NSRange(location: 0, length: (artist as NSString).length)) != nil { return nil }
        let work = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
        let core = squash(stripTags(sub(atRe, sub(parensRe, work))).replacingOccurrences(of: "_", with: " "))
        if deaccent(core).filter({ $0.isLetter || $0.isNumber }).count < 3 { return nil }
        return (artist.trimmingCharacters(in: .whitespaces), work, core)
    }
    static func workTitle(_ title: String) -> String { splitArtist(title)?.work ?? title }

    static let stop: Set<String> = ["untitled", "loop", "loops", "beat", "beats", "audio", "sample", "samples", "test", "final", "master", "bounce", "export", "track", "instru", "instrumental", "prod", "gntk", "song", "demo", "idea", "nouveau", "version", "copie", "copy"]

    /// Clé de version : deux sons sont des versions l'un de l'autre quand leurs clés se recoupent
    static func vKey(_ title: String) -> String {
        var k: String
        if let a = splitArtist(title) { k = words(a.core) }
        else { k = deaccent(title).components(separatedBy: CharacterSet.alphanumerics.inverted).first { !$0.isEmpty && Int($0) == nil } ?? "" }
        if k.count < 3 || stop.contains(k) { k = "" }
        return k
    }
    static func sameWork(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty { return false }
        if a == b { return true }
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        guard short.count >= 5, long.hasPrefix(short) else { return false }
        if !short.contains(" ") { return true }
        let i = long.index(long.startIndex, offsetBy: short.count)
        return long[i] == " "
    }

    /// Nom propre (sans BPM, tonalité, tags)
    static func cleanName(_ title: String) -> String {
        var s = title.replacingOccurrences(of: "_", with: " ")
        s = stripTags(s)
        s = squash(s).trimmingCharacters(in: CharacterSet(charactersIn: " -–."))
        return s.isEmpty ? title : s
    }

    /// Nom court d'une version (« Nolah_nobass_140bpm » → « nobass »)
    static func versionLabel(_ title: String, base: String) -> String {
        var r: String
        if let sa = splitArtist(title) {
            let ws = sa.work.split(separator: " ").map(String.init)
            let n = base.isEmpty ? 0 : base.split(separator: " ").count
            r = ws.dropFirst(n).joined(separator: " ")
            r = r.trimmingCharacters(in: CharacterSet(charactersIn: " -–([)]")).replacingOccurrences(of: #"[()\[\]]"#, with: "", options: .regularExpression)
        } else {
            let low = deaccent(title)
            r = !base.isEmpty && low.hasPrefix(base) ? String(title.dropFirst(base.count)) : title
            r = r.replacingOccurrences(of: #"^[^A-Za-z0-9]+"#, with: "", options: .regularExpression).replacingOccurrences(of: "_", with: " ")
        }
        r = squash(stripTags(r))
        return r.isEmpty ? "Original" : String(r.prefix(22))
    }
}
