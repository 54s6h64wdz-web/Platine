// Écrire les infos d'un son DANS le fichier audio (titre, artiste, BPM, tonalité, pochette),
// là où les lisent FL Studio, le Finder, Musique, VLC…
//   MP3 : étiquette ID3v2 au début du fichier (on garde les autres infos déjà présentes)
//   WAV : bloc « id3 » (ID3v2) + bloc LIST/INFO (titre, artiste) ; le son n'est pas touché
//   M4A : métadonnées iTunes (copie sans réencodage)
// Sécurité : on écrit une copie, on vérifie qu'elle se lit avec exactement la même durée,
// puis on remplace l'original en gardant sa date (l'ordre « Récents » ne bouge pas).
import Foundation
import AVFoundation

/// Infos à écrire dans un fichier audio (nil = on ne touche pas à ce champ)
struct AudioTags: Equatable {
    var title: String?
    var artist: String?
    var bpm: Double?
    var key: String?          // « C# min », « Ab maj »
    var cover: Data?          // JPEG
}

enum TagError: LocalizedError {
    case format(String), broken(String), verify
    var errorDescription: String? {
        switch self {
        case .format(let e): return "format .\(e) non pris en charge"
        case .broken(let s): return "fichier illisible (\(s))"
        case .verify: return "vérification ratée, fichier laissé tel quel"
        }
    }
}

enum AudioTagFile {
    static let formats: Set<String> = ["mp3", "wav", "wave", "m4a"]

    /// Écrit les infos dans le fichier (copie vérifiée puis remplacement)
    static func write(_ t: AudioTags, to url: URL) throws {
        let ext = url.pathExtension.lowercased()
        guard formats.contains(ext) else { throw TagError.format(ext) }
        let fm = FileManager.default
        let dir = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? fm.removeItem(at: dir) }
        let tmp = dir.appendingPathComponent(url.lastPathComponent)
        var readErr: NSError?, failure: Error?
        // lecture coordonnée (iCloud)
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &readErr) { u in
            do {
                switch ext {
                case "mp3": try writeMP3(t, from: u, to: tmp)
                case "m4a": try writeM4A(t, from: u, to: tmp)
                default: try writeWAV(t, from: u, to: tmp)
                }
                // le son doit se relire à l'identique (même nombre d'échantillons)
                let a = try AVAudioFile(forReading: u), b = try AVAudioFile(forReading: tmp)
                guard a.length == b.length, a.fileFormat.sampleRate == b.fileFormat.sampleRate,
                      a.fileFormat.channelCount == b.fileFormat.channelCount else { throw TagError.verify }
            } catch { failure = error }
        }
        if let e = readErr ?? failure { throw e }
        let attrs = (try? fm.attributesOfItem(atPath: url.path)) ?? [:]
        var writeErr: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &writeErr) { u in
            do {
                _ = try fm.replaceItemAt(u, withItemAt: tmp, backupItemName: nil, options: [])
                var keep: [FileAttributeKey: Any] = [:]
                if let d = attrs[.modificationDate] { keep[.modificationDate] = d }
                if let d = attrs[.creationDate] { keep[.creationDate] = d }
                if !keep.isEmpty { try? fm.setAttributes(keep, ofItemAtPath: u.path) }
            } catch { failure = error }
        }
        if let e = writeErr ?? failure { throw e }
    }

    // MARK: - ID3v2
    struct Frame { var id: String; var flags: Data; var payload: Data }
    struct ID3 { var major: UInt8; var frames: [Frame]; var end: Int }

    static func syncsafe(_ d: Data, _ o: Int) -> Int {
        Int(d[o] & 0x7f) << 21 | Int(d[o + 1] & 0x7f) << 14 | Int(d[o + 2] & 0x7f) << 7 | Int(d[o + 3] & 0x7f)
    }
    static func be32(_ d: Data, _ o: Int) -> Int { Int(d[o]) << 24 | Int(d[o + 1]) << 16 | Int(d[o + 2]) << 8 | Int(d[o + 3]) }
    static func syncsafeBytes(_ v: Int) -> Data { Data([UInt8(v >> 21 & 0x7f), UInt8(v >> 14 & 0x7f), UInt8(v >> 7 & 0x7f), UInt8(v & 0x7f)]) }
    static func be32Bytes(_ v: Int) -> Data { Data([UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)]) }
    static func le32(_ d: Data, _ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 | Int(d[o + 2]) << 16 | Int(d[o + 3]) << 24 }
    static func le32Bytes(_ v: Int) -> Data { Data([UInt8(v & 0xff), UInt8(v >> 8 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 24 & 0xff)]) }

    /// Lit une étiquette ID3v2 qui commence à `o` (d doit être indexé à partir de 0)
    static func parseID3(_ d: Data, at o: Int = 0) -> ID3? {
        guard d.count >= o + 10, d[o] == 0x49, d[o + 1] == 0x44, d[o + 2] == 0x33 else { return nil }
        let major = d[o + 3], flags = d[o + 5]
        let size = syncsafe(d, o + 6)
        let limit = min(d.count, o + 10 + size)
        let end = o + 10 + size + (flags & 0x10 != 0 ? 10 : 0)
        guard major == 3 || major == 4, flags & 0x80 == 0 else { return ID3(major: major, frames: [], end: end) }
        var p = o + 10
        if flags & 0x40 != 0, p + 4 <= limit { p += major == 4 ? syncsafe(d, p) : be32(d, p) + 4 }
        var frames: [Frame] = []
        while p + 10 <= limit {
            guard d[p] != 0, let id = String(data: Data(d[p..<p + 4]), encoding: .ascii) else { break }
            let fsize = major == 4 ? syncsafe(d, p + 4) : be32(d, p + 4)
            guard fsize >= 0, p + 10 + fsize <= limit else { break }
            frames.append(Frame(id: id, flags: Data(d[p + 8..<p + 10]), payload: Data(d[p + 10..<p + 10 + fsize])))
            p += 10 + fsize
        }
        return ID3(major: major, frames: frames, end: end)
    }

    /// « C# min » → « C#m », « Ab maj » → « Ab » (notation du champ TKEY)
    static func id3Key(_ k: String) -> String {
        let p = k.split(separator: " ")
        guard let n = p.first else { return k }
        return String(n) + (p.count > 1 && p[1].hasPrefix("min") ? "m" : "")
    }
    static func textPayload(_ s: String, v4: Bool) -> Data {
        if let l = s.data(using: .isoLatin1) { return Data([0]) + l }
        if v4 { return Data([3]) + Data(s.utf8) }
        return Data([1, 0xFF, 0xFE]) + (s.data(using: .utf16LittleEndian) ?? Data())
    }

    /// Nouvelle étiquette : les anciennes infos gardées, les nôtres remplacées
    static func buildID3(_ t: AudioTags, keeping old: ID3?) -> Data {
        let v4 = old?.major == 4
        var mine: [Frame] = []
        let z = Data([0, 0])
        if let s = t.title, !s.isEmpty { mine.append(Frame(id: "TIT2", flags: z, payload: textPayload(s, v4: v4))) }
        if let s = t.artist, !s.isEmpty { mine.append(Frame(id: "TPE1", flags: z, payload: textPayload(s, v4: v4))) }
        if let b = t.bpm { mine.append(Frame(id: "TBPM", flags: z, payload: textPayload(String(Int(b.rounded())), v4: v4))) }
        if let k = t.key { mine.append(Frame(id: "TKEY", flags: z, payload: textPayload(id3Key(k), v4: v4))) }
        if let c = t.cover {
            var p = Data([0]); p += "image/jpeg".data(using: .ascii)!; p += Data([0, 3, 0]); p += c
            mine.append(Frame(id: "APIC", flags: z, payload: p))
        }
        let replaced = Set(mine.map(\.id))
        let frames = (old?.frames ?? []).filter { !replaced.contains($0.id) } + mine
        var body = Data()
        for f in frames {
            body += f.id.data(using: .ascii)!
            body += v4 ? syncsafeBytes(f.payload.count) : be32Bytes(f.payload.count)
            body += f.flags
            body += f.payload
        }
        body += Data(count: 2048)                        // marge : la prochaine écriture n'aura pas à tout décaler
        var tag = Data([0x49, 0x44, 0x33, v4 ? 4 : 3, 0, 0])
        tag += syncsafeBytes(body.count)
        return tag + body
    }

    // MARK: - MP3
    static func writeMP3(_ t: AudioTags, from src: URL, to dst: URL) throws {
        let d = try Data(contentsOf: src, options: .alwaysMapped)
        let old = parseID3(d)
        let start = min(d.count, old?.end ?? 0)
        var out = buildID3(t, keeping: old)
        out += d[start...]
        try out.write(to: dst)
    }

    // MARK: - WAV
    static func writeWAV(_ t: AudioTags, from src: URL, to dst: URL) throws {
        let d = try Data(contentsOf: src, options: .alwaysMapped)
        guard d.count >= 12, String(data: Data(d[0..<4]), encoding: .ascii) == "RIFF",
              String(data: Data(d[8..<12]), encoding: .ascii) == "WAVE" else { throw TagError.broken("pas un WAV RIFF") }
        var chunks: [(id: String, data: Data)] = []
        var p = 12
        while p + 8 <= d.count {
            let id = String(data: Data(d[p..<p + 4]), encoding: .ascii) ?? "????"
            let size = le32(d, p + 4)
            let end = min(d.count, p + 8 + size)
            chunks.append((id, Data(d[p + 8..<end])))
            p += 8 + size + (size & 1)
        }
        guard chunks.contains(where: { $0.id == "data" }) else { throw TagError.broken("pas de bloc data") }
        let oldID3 = chunks.first { $0.id.lowercased() == "id3 " }.flatMap { parseID3($0.data) }
        let id3 = buildID3(t, keeping: oldID3)

        // LIST/INFO : titre (INAM) et artiste (IART), les autres champs gardés
        func info(_ data: Data) -> [(String, Data)] {
            var r: [(String, Data)] = [], q = 4
            while q + 8 <= data.count {
                let id = String(data: Data(data[q..<q + 4]), encoding: .ascii) ?? "????"
                let n = le32(data, q + 4)
                let e = min(data.count, q + 8 + n)
                r.append((id, Data(data[q + 8..<e])))
                q += 8 + n + (n & 1)
            }
            return r
        }
        func cstr(_ s: String) -> Data { (s.data(using: .isoLatin1) ?? Data(s.utf8)) + Data([0]) }
        let infoIdx = chunks.firstIndex { $0.id == "LIST" && $0.data.count >= 4 && String(data: Data($0.data[0..<4]), encoding: .ascii) == "INFO" }
        var fields = infoIdx.map { info(chunks[$0].data) } ?? []
        func setField(_ id: String, _ v: String?) {
            guard let v, !v.isEmpty else { return }
            if let i = fields.firstIndex(where: { $0.0 == id }) { fields[i].1 = cstr(v) } else { fields.append((id, cstr(v))) }
        }
        setField("INAM", t.title); setField("IART", t.artist)
        var listData = "INFO".data(using: .ascii)!
        for (id, v) in fields {
            listData += id.data(using: .ascii)!; listData += le32Bytes(v.count); listData += v
            if v.count & 1 == 1 { listData += Data([0]) }
        }

        var body = "WAVE".data(using: .ascii)!
        func put(_ id: String, _ data: Data) {
            body += id.data(using: .ascii)!; body += le32Bytes(data.count); body += data
            if data.count & 1 == 1 { body += Data([0]) }
        }
        for (i, c) in chunks.enumerated() {
            if c.id.lowercased() == "id3 " { continue }
            if i == infoIdx { if fields.count > 0 { put("LIST", listData) }; continue }
            put(c.id, c.data)
        }
        if infoIdx == nil && fields.count > 0 { put("LIST", listData) }
        put("id3 ", id3)
        guard body.count < Int(UInt32.max) else { throw TagError.broken("fichier trop gros") }
        var out = "RIFF".data(using: .ascii)!
        out += le32Bytes(body.count)
        out += body
        try out.write(to: dst)
    }

    // MARK: - M4A (copie sans réencodage avec les nouvelles métadonnées iTunes)
    static func writeM4A(_ t: AudioTags, from src: URL, to dst: URL) throws {
        let asset = AVURLAsset(url: src)
        guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { throw TagError.broken("export impossible") }
        var drop: Set<AVMetadataIdentifier> = []
        var items: [AVMetadataItem] = []
        func add(_ id: AVMetadataIdentifier, _ v: (NSCopying & NSObjectProtocol)?, _ type: String? = nil, also: [AVMetadataIdentifier] = []) {
            guard let v else { return }
            let m = AVMutableMetadataItem()
            m.identifier = id; m.value = v
            if let type { m.dataType = type }
            items.append(m); drop.insert(id); also.forEach { drop.insert($0) }
        }
        add(.iTunesMetadataSongName, t.title as NSString?, also: [.commonIdentifierTitle])
        add(.iTunesMetadataArtist, t.artist as NSString?, also: [.commonIdentifierArtist])
        add(.iTunesMetadataBeatsPerMin, t.bpm.map { NSNumber(value: Int($0.rounded())) })
        add(.iTunesMetadataCoverArt, t.cover as NSData?, kCMMetadataBaseDataType_JPEG as String, also: [.commonIdentifierArtwork])
        // tonalité : champ « initialkey » (celui de Musique, Traktor, Rekordbox)
        add(AVMetadataIdentifier(rawValue: "itlk/com.apple.iTunes.initialkey"), t.key.map { AudioTagFile.id3Key($0) as NSString }, kCMMetadataBaseDataType_UTF8 as String)
        let kept = asset.metadata.filter { m in m.identifier.map { !drop.contains($0) } ?? true }
        ex.metadata = kept + items
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var failure: Error?
        nonisolated(unsafe) let session = ex
        Task.detached {
            do { try await session.export(to: dst, as: .m4a) } catch { failure = error }
            sem.signal()
        }
        sem.wait()
        if let failure { throw TagError.broken(failure.localizedDescription) }
    }
}

// MARK: - Platine → fichiers : quand écrire, et quoi
import ImageIO
import UniformTypeIdentifiers

/// Écrit les infos de Platine dans les fichiers audio (réglage « Modifier automatiquement les métadonnées »,
/// éteint par défaut, ou bouton « Écrire dans le fichier » de Modifier). Une écriture à la fois, en fond.
final class Tagger {
    static let shared = Tagger()
    private let queue = DispatchQueue(label: "platine.tags", qos: .utility)
    private let doneKey = "platine.native.tagged"
    /// Ce qui a déjà été écrit dans chaque fichier (pour ne pas le réécrire pour rien)
    private var done: [String: String] = UserDefaults.standard.dictionary(forKey: "platine.native.tagged") as? [String: String] ?? [:]

    /// Infos actuelles d'un son dans Platine
    static func tags(for t: Track) -> AudioTags {
        let lib = Library.shared, m = lib.meta(t)
        let st = Deck.stored(t)
        let auto = Prefs.shared.autoBpm ? st.bpmAuto.flatMap { $0 >= 40 && $0 <= 250 ? $0 : nil } : nil
        let bpm = st.bpm ?? (t.bpmInherited ? nil : t.bpm) ?? auto ?? t.bpm
        return AudioTags(title: lib.displayTitle(t), artist: m.artist, bpm: bpm, key: m.key ?? t.key, cover: nil)
    }

    /// Après un changement : écrit si le réglage est allumé
    func changed(_ tracks: [Track]) {
        guard Prefs.shared.writeTags else { return }
        for t in tracks { write(t, force: false, result: nil) }
    }
    func changed(_ t: Track) { changed([t]) }

    /// Écrit les infos d'un son dans son fichier ; `force` = même si rien n'a changé depuis la dernière fois
    func write(_ t: Track, force: Bool, done finish: ((String) -> Void)?) {
        write(t, force: force) { msg, _ in finish?(msg) }
    }

    /// Écrit chaque version d'un projet (chacune avec son titre et son BPM, la même pochette pour toutes)
    func writeAll(_ list: [Track], force: Bool, done finish: @escaping (String) -> Void) {
        let ok = list.filter { AudioTagFile.formats.contains($0.url.pathExtension.lowercased()) }
        let skipped = list.count - ok.count
        guard !ok.isEmpty else { finish("Format non pris en charge (WAV, MP3 et M4A seulement)"); return }
        var left = ok.count, written = 0, same = 0
        var failed: [String] = []
        for t in ok {
            write(t, force: force) { msg, res in
                switch res { case true?: written += 1; case false?: failed.append(msg); case nil: same += 1 }
                left -= 1
                guard left == 0 else { return }
                var parts: [String] = []
                if written > 0 { parts.append(written == 1 ? "Infos écrites dans 1 fichier" : "Infos écrites dans \(written) fichiers") }
                if same > 0 { parts.append(same == 1 ? "1 déjà à jour" : "\(same) déjà à jour") }
                if skipped > 0 { parts.append("\(skipped) dans un format non pris en charge") }
                if !failed.isEmpty { parts.append(failed.count == 1 ? failed[0] : "\(failed.count) échecs (voir le journal de synchro)") }
                finish(parts.joined(separator: " · "))
            }
        }
    }

    /// `finish(message, résultat)` : true = écrit, false = échec, nil = déjà à jour
    private func write(_ t: Track, force: Bool, result finish: ((String, Bool?) -> Void)?) {
        guard AudioTagFile.formats.contains(t.url.pathExtension.lowercased()) else {
            finish?("Format .\(t.url.pathExtension) : infos non écrites (WAV, MP3 et M4A seulement)", false); return
        }
        var tags = Self.tags(for: t)
        let coverURL = Library.shared.coverURL(for: t)
        let name = t.url.lastPathComponent
        queue.async { [self] in
            if let c = coverURL { tags.cover = Self.jpeg(c) }
            let sig = [tags.title ?? "", tags.artist ?? "", tags.bpm.map { String(Int($0.rounded())) } ?? "", tags.key ?? "",
                       tags.cover.map { String($0.count) } ?? ""].joined(separator: "|")
            let already = DispatchQueue.main.sync { self.done[t.id] == sig }
            if already && !force { DispatchQueue.main.async { finish?("Infos déjà à jour dans « \(name) »", nil) }; return }
            let msg: String, success: Bool
            do {
                try AudioTagFile.write(tags, to: t.url)
                msg = "Infos écrites dans « \(name) »"; success = true
                DispatchQueue.main.async {
                    self.done[t.id] = sig
                    UserDefaults.standard.set(self.done, forKey: self.doneKey)
                }
            } catch {
                msg = "Infos non écrites dans « \(name) » : \(error.localizedDescription)"; success = false
            }
            DispatchQueue.main.async { Library.shared.slog(msg); finish?(msg, success) }
        }
    }

    /// Pochette réduite à 600 px en JPEG (taille raisonnable dans chaque fichier)
    static func jpeg(_ url: URL) -> Data? {
        // lecture coordonnée : télécharge la pochette d'iCloud si elle n'est pas encore sur l'iPhone
        var raw: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { u in raw = try? Data(contentsOf: u) }
        guard let raw, let src = CGImageSourceCreateWithData(raw as CFData, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                       kCGImageSourceThumbnailMaxPixelSize: 600,
                                                                       kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, img, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(dst) ? out as Data : nil
    }
}
