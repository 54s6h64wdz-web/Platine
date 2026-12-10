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
    static let bareBpmRe = re(#"@\d{2,3}\b|[\[(]\s*\d{2,3}\s*[\])]"#, [])
    static func stripTags(_ s: String) -> String { sub(tagsRe, sub(keyFr, sub(keyRe, sub(bareBpmRe, sub(bpmRe2, sub(bpmRe, s)))))) }
    /// mots alphanumériques en minuscules sans accents, séparés par une espace
    static func words(_ s: String) -> String {
        deaccent(s).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // Tonalité, anglais : « Cmin », « C# minor », « Bbm », « Ab major », « CMIN » ; le « m » seul exige une
    // note en majuscule ou une altération (« am » ou « _AM_ » ne sont pas des tonalités).
    static let keyEn = re(#"(?:^|[^A-Za-z0-9#])([A-Ga-g])([#b♯♭]?)\s?([Mm][Ii][Nn](?:[Oo][Rr])?|[Mm][Aa][Jj](?:[Oo][Rr])?|m)(?=$|[^A-Za-z0-9])"#, [])
    // Tonalité, français : « Fa mineur », « do majeur », « La# min », « sol dièse mineur »
    static let keyFr = re(#"(?:^|[^a-z0-9])(do|ré|re|mi|fa|sol|la|si)\s?(#|♯|b|♭|dièse|diese|bémol|bemol)?\s?(mineur|majeur|min|maj)(?=$|[^a-z])"#)
    private static let frNote: [String: String] = ["do": "C", "ré": "D", "re": "D", "mi": "E", "fa": "F", "sol": "G", "la": "A", "si": "B"]

    /// Tonalité lue dans le nom, et où elle se trouve (pour repérer un BPM écrit juste à côté)
    static func keyMatch(_ name: String) -> (key: String, range: NSRange)? {
        let ns = name as NSString, all = NSRange(location: 0, length: ns.length)
        for m in keyEn.matches(in: name, range: all) {
            let note = ns.substring(with: m.range(at: 1)), acc = ns.substring(with: m.range(at: 2)), q = ns.substring(with: m.range(at: 3))
            if q == "m" && acc.isEmpty && note == note.lowercased() { continue }
            let a = acc.replacingOccurrences(of: "♯", with: "#").replacingOccurrences(of: "♭", with: "b")
            return (note.uppercased() + a + (q.lowercased().hasPrefix("maj") ? " maj" : " min"), m.range)
        }
        if let m = keyFr.firstMatch(in: name, range: all) {
            let note = frNote[ns.substring(with: m.range(at: 1)).lowercased()] ?? "C"
            let accRaw = m.range(at: 2).location == NSNotFound ? "" : ns.substring(with: m.range(at: 2)).lowercased()
            let acc = ["#", "♯", "dièse", "diese"].contains(accRaw) ? "#" : accRaw.isEmpty ? "" : "b"
            let q = ns.substring(with: m.range(at: 3)).lowercased()
            return (note + acc + (q.hasPrefix("maj") ? " maj" : " min"), m.range)
        }
        return nil
    }

    /// BPM et tonalité lus dans le nom. Le BPM peut être écrit « 140bpm », « 140 BPM », « bpm140 »,
    /// mais aussi sans le mot : « @140 », « (140) », « [140] », « Titre_140_Cmin », « Titre - 140 - Gm »,
    /// « Titre 140 Am », « Titre Gm 140 », « Titre_v3_FINAL_140 ».
    static func meta(_ name: String) -> (bpm: Double?, key: String?) {
        let ns = name as NSString, all = NSRange(location: 0, length: ns.length)
        let km = keyMatch(name)
        func num(_ m: NSTextCheckingResult, _ g: Int = 1) -> Double? {
            Double(ns.substring(with: m.range(at: g)).replacingOccurrences(of: ",", with: "."))
        }
        var bpm: Double?
        // 1) avec le mot « bpm »
        let r1 = re(#"(?:^|[^\d])(\d{2,3}(?:[.,]\d)?)\s*[-_ ]?\s*b\.?p\.?m?(?![a-z])"#)
        let r2 = re(#"bpm\s*[-_ ]?\s*(\d{2,3}(?:[.,]\d)?)"#)
        if let m = r1.firstMatch(in: name, range: all) ?? r2.firstMatch(in: name, range: all), let v = num(m), v >= 40 && v <= 250 { bpm = v }
        // 2) sans le mot : nombre seul de 60 à 200, seulement là où c'est clairement un tempo
        if bpm == nil {
            let bare = #"(\d{2,3}(?:[.,]\d)?)"#
            let pats = [
                "@" + bare + #"(?!\d)"#,                                             // @140
                #"[\[(]\s*"# + bare + #"\s*(?:[\])]|\s+[A-Ga-g])"#,                  // (140) [140] (140 Fm)
                #"(?:^|_)"# + bare + #"(?=_|$)"#,                                      // Titre_140_Cmin, Titre_v3_140
                #"\s[-–]\s"# + bare + #"(?=\s[-–]\s|$)"#,                              // Titre - 140 - Gm
            ]
            for p in pats {
                if let m = re(p).firstMatch(in: name, range: all), let v = num(m), v >= 60 && v <= 200 { bpm = v; break }
            }
            // à côté de la tonalité : « 140 Cmin », « Gm 140 », « Sol mineur 90 »
            if bpm == nil, let k = km {
                for m in re(#"(?:^|[^\d.,:/])(\d{2,3})(?![\d.,:/])"#).matches(in: name, range: all) {
                    let r = m.range(at: 1)
                    let gapBefore = k.range.location - (r.location + r.length), gapAfter = r.location - (k.range.location + k.range.length)
                    if (0...3).contains(gapBefore) || (-1...3).contains(gapAfter), let v = num(m), v >= 60 && v <= 200 { bpm = v; break }
                }
            }
        }
        return (bpm, km?.key)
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
        // à droite du tiret, il faut un titre : « Nuit Blanche - 140 BPM - final » n'est pas « artiste - titre »
        let real = words(core).split(separator: " ").map(String.init).filter { !isVersionToken($0) && !stop.contains($0) }
        if real.joined().filter(\.isLetter).count < 2 { return nil }
        return (artist.trimmingCharacters(in: .whitespaces), work, core)
    }
    static func workTitle(_ title: String) -> String { splitArtist(title)?.work ?? title }

    static let stop: Set<String> = ["untitled", "loop", "loops", "beat", "beats", "audio", "sample", "samples", "test", "final", "master", "bounce", "export", "track", "instru", "instrumental", "prod", "gntk", "song", "demo", "idea", "nouveau", "version", "copie", "copy",
                                    // noms par défaut des logiciels et du téléphone
                                    "new", "recording", "enregistrement", "sans", "titre", "projet", "project", "pattern", "session", "voice", "memo", "memos", "mix"]
    /// Mots de version : à partir de l'un d'eux, la suite du nom décrit la version, pas le morceau
    static let versionWords: Set<String> = ["final", "finale", "finals", "master", "mastered", "mastering", "mix", "mixed", "mixdown", "rough", "roughmaster", "ref", "reference",
                                            "demo", "draft", "bounce", "export", "render", "clean", "dirty", "edit", "version", "take", "open", "tagged", "untagged", "notag",
                                            "instrumental", "instru", "inst", "copy", "copie", "alt", "remix", "stems", "stem", "acapella", "acap", "wip", "old", "new", "maquette",
                                            "part", "pt", "partie"]
    static func isVersionToken(_ w: String) -> Bool {
        versionWords.contains(w) || Int(w) != nil || w.range(of: #"^(v|take|ver|vers)\d+$"#, options: .regularExpression) != nil || w == "v"
    }
    /// « Copy of X », « Copie de X », « X - Copie », « X (1) » → X
    static func dropCopy(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"^\s*(copy of|copie de|copie of)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\s*[-–]\s*(copy|copie)(\s*\d+)?\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"\s*\(\d+\)\s*$"#, with: "", options: .regularExpression)
        return t
    }

    /// Clé de version : deux sons sont des versions l'un de l'autre quand leurs clés se recoupent
    static func vKey(_ title: String) -> String {
        let t = dropCopy(title)
        // « Rewind - 20260809-134550_bass » : nom + horodatage = une prise (ses pistes vont ensemble)
        if let m = re(#"^(.+?)\s+[-–—]\s+(\d{6,})[-_ ]?(\d{4,})?"#, []).firstMatch(in: t, range: NSRange(location: 0, length: (t as NSString).length)) {
            let ns = t as NSString
            let stamp = [m.range(at: 2), m.range(at: 3)].filter { $0.location != NSNotFound }.map { ns.substring(with: $0) }
            return ([words(ns.substring(with: m.range(at: 1)))] + stamp).joined(separator: " ")
        }
        var k: String
        if let a = splitArtist(t) {
            // « why master v2 0 » → « why » ; « first time in a long time 12 15 21 » → « first time in a long time »
            var ws: [String] = []
            for w in words(a.core).split(separator: " ").map(String.init) {
                if !ws.isEmpty && isVersionToken(w) { break }
                ws.append(w)
            }
            k = ws.joined(separator: " ")
        } else {
            // premier vrai mot ; s'il est court (« We Did It Kid »), on y ajoute le suivant
            let ws = deaccent(sub(keyEn, t)).components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty && Int($0) == nil && !$0.hasSuffix("bpm") && !$0.hasPrefix("bpm") }
            guard let i = ws.firstIndex(where: { !stop.contains($0) && !isVersionToken($0) }) else { return "" }
            k = ws[i]
            if k.count < 3, i + 1 < ws.count, !isVersionToken(ws[i + 1]), !stop.contains(ws[i + 1]) { k += " " + ws[i + 1] }
        }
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
            // « ZOOMOUT(-200) » → « -200 » : parenthèses retirées, un signe collé à un nombre gardé
            r = r.replacingOccurrences(of: #"[()\[\]]"#, with: " ", options: .regularExpression)
            r = r.replacingOccurrences(of: #"^(?:[^A-Za-z0-9+\-]|[+\-](?![0-9]))+"#, with: "", options: .regularExpression).replacingOccurrences(of: "_", with: " ")
        }
        r = squash(stripTags(r))
        return r.isEmpty ? "Original" : String(r.prefix(22))
    }
}
