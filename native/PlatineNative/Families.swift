// Familles de sons : retrouver qu'une loop modifiée, une instru ou un morceau avec voix vient d'une de tes loops,
// même renommé, pitché, accéléré, raccourci, avec des instruments en plus ou en moins.
// Méthode (essayée sur le Mac : Tests/similarite) :
//  1. on sépare les notes tenues des coups de batterie (filtres médians, Fitzgerald 2010) ;
//  2. on note les 12 notes de la gamme temps par temps (le BPM est replié entre 85 et 170) ;
//  3. on compare des bouts de 2 mesures dans les 12 transpositions : chaque bout du son le plus court est cherché
//     n'importe où dans l'autre ; un couple ressort quand il dépasse nettement ce que chacun obtient avec les autres sons.
// Le calcul se fait une fois par son (empreinte gardée en cache), en fond, puis Platine propose des liens à confirmer.
import Foundation
import AVFoundation
import Accelerate
import Combine
import UIKit

// MARK: - empreinte d'un son
enum SoundPrint {
    static let SR = 11025.0, NFFT = 2048, HOP = 512, MAXSEC = 180.0
    static let SH = 8, DIM = 96, MAXSH = 160          // bouts de 8 temps (2 mesures), 160 bouts au plus
    static let minTonal: Float = 0.08                  // en dessous : kick, snare, charley seuls (pas d'harmonie)

    struct Print {
        let bpm: Float, tonal: Float, n: Int
        let sh: [Float]                                // n × 96, chaque bout centré et normé
        var bands: [Float] = []                        // doublons : énergie (dB) de 6 bandes, ≈ 10,8 fois par seconde
        var prof: [Float] = []                         // tonalité : 36 nombres = 12 notes sur tout le son, 12 à la basse, 12 sur la 1re mesure
        var frames: Int { bands.count / 6 }
    }
    static let empty = Print(bpm: 0, tonal: 0, n: 0, sh: [])

    // ---- stockage : en-tête (4 nombres), 12 notes, bouts en octets signés, bandes en centièmes de dB (≈ 35 Ko par son)
    static func encode(_ p: Print) -> Data {
        var d = Data()
        var h: [Float] = [p.bpm, p.tonal, Float(p.n), Float(p.frames)]
        d.append(Data(bytes: &h, count: 16))
        var pr = p.prof.count == 36 ? p.prof : [Float](repeating: 0, count: 36)
        d.append(Data(bytes: &pr, count: 144))
        d.append(contentsOf: p.sh.map { UInt8(bitPattern: Int8(max(-127, min(127, ($0 * 127).rounded())))) })
        var b = p.bands.map { Int16(max(-32000, min(32000, ($0 * 100).rounded()))) }
        d.append(Data(bytes: &b, count: b.count * 2))
        return d
    }
    static func decode(_ d: Data) -> Print? {
        guard d.count >= 16 else { return nil }
        let h = d.prefix(16).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let n = Int(h[2]), nb = Int(h[3])
        let o = 160
        guard n >= 0, nb >= 0, d.count == o + n * DIM + nb * 12 else { return nil }
        let prof = d.subdata(in: 16..<o).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let sh = d.subdata(in: o..<(o + n * DIM)).map { Float(Int8(bitPattern: $0)) / 127 }
        let bands = d.subdata(in: (o + n * DIM)..<d.count).withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 100 } }
        return Print(bpm: h[0], tonal: h[1], n: n, sh: sh, bands: bands, prof: prof)
    }

    // ---- tonalité (profils de Krumhansl et Kessler : poids de chaque degré dans une gamme majeure / mineure)
    private static let kMaj: [Float] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    private static let kMin: [Float] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
    static let noteNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    private static func corr(_ a: [Float], _ b: [Float]) -> Float {
        let ma = vDSP.mean(a), mb = vDSP.mean(b)
        var num: Float = 0, da: Float = 0, db: Float = 0
        for i in 0..<12 { let x = a[i] - ma, y = b[i] - mb; num += x * y; da += x * x; db += y * y }
        return num / max(1e-9, sqrt(da * db))
    }
    /// Tonalité la plus probable (« A min », « Eb maj ») et sa netteté (écart avec la 2e) ; nil si le son n'a pas assez de notes
    static func key(_ p: Print) -> (key: String, score: Float, margin: Float)? {
        guard p.prof.count == 36, p.tonal >= minKeyTonal else { return nil }
        let full = Array(p.prof[0..<12]), bass = Array(p.prof[12..<24]), first = Array(p.prof[24..<36])
        guard (full.max() ?? 0) > 0 else { return nil }
        // (tonique, mineur ?, corrélation)
        var all: [(Int, Bool, Float)] = []
        for t in 0..<12 {
            let rot = (0..<12).map { full[(t + $0) % 12] }
            all.append((t, false, corr(rot, kMaj)))
            all.append((t, true, corr(rot, kMin)))
        }
        all.sort { $0.2 > $1.2 }
        var best = all[0]
        // la « jumelle » (relative) a les mêmes notes : si elle est presque aussi bien placée, la basse et la 1re mesure décident
        let relT = best.1 ? (best.0 + 3) % 12 : (best.0 + 9) % 12
        if let rel = all.first(where: { $0.0 == relT && $0.1 != best.1 }), rel.2 >= best.2 - 0.25 {
            func cue(_ k: (Int, Bool, Float)) -> Float {
                let bm = max(1e-6, bass.max() ?? 0), fm = max(1e-6, first.max() ?? 0)
                let triad = [k.0, (k.0 + (k.1 ? 3 : 4)) % 12, (k.0 + 7) % 12]
                return bass[k.0] / bm + triad.reduce(0) { $0 + first[$1] } / (3 * fm)
            }
            let a = cue(best), b = cue(rel)
            if b > a + 0.02 || (abs(b - a) <= 0.02 && rel.1) { best = rel }       // égalité : mineur (le plus courant en beatmaking)
        }
        let second = all.first { !($0.0 == best.0 && $0.1 == best.1) && !($0.0 == relT && $0.1 != all[0].1) }?.2 ?? 0
        return (noteNames[best.0] + (best.1 ? " min" : " maj"), best.2, all[0].2 - second)
    }
    static let minKeyTonal: Float = 0.2

    // ---- doublons : même audio, seule la qualité change (WAV / MP3 / AAC), même avec un autre nom
    private static let bandEdges: [Double] = [30, 150, 400, 1000, 2000, 3500, 5400]
    private static let bandOf: [Int] = (0..<NFFT / 2).map { k in
        let f = Double(k) * SR / Double(NFFT)
        for b in 0..<6 where f >= bandEdges[b] && f < bandEdges[b + 1] { return b }
        return -1
    }
    /// Écart moyen (dB) entre deux sons, au meilleur petit décalage (±0,3 s) et au meilleur gain par bande.
    /// Copie exacte : 0 ; WAV ↔ MP3 ou AAC 128k : ≈ 0,1 ; autre mix, filtre, sans basse : 0,6 et plus.
    static func gap(_ a: Print, _ b: Print) -> Float? {
        let na = a.frames, nb = b.frames
        guard na > 20, nb > 20, abs(na - nb) <= 8 else { return nil }
        var best: Float = 99
        var diffs = [[Float]](repeating: [], count: 6)
        for lag in -3...3 {
            for k in 0..<6 { diffs[k].removeAll(keepingCapacity: true) }
            for t in 0..<na {
                let u = t + lag
                if u < 0 || u >= nb { continue }
                for k in 0..<6 {
                    let x = a.bands[t * 6 + k], y = b.bands[u * 6 + k]
                    if max(x, y) < -20 { continue }        // silence
                    diffs[k].append(x - y)
                }
            }
            var tot: Float = 0, used = 0
            for k in 0..<6 where diffs[k].count > 20 {
                let med = diffs[k].sorted()[diffs[k].count / 2]
                tot += diffs[k].reduce(0) { $0 + abs($1 - med) } / Float(diffs[k].count); used += 1
            }
            if used >= 3 { best = min(best, tot / Float(used)) }
        }
        return best
    }

    // ---- lecture du son en mono 11 kHz, par morceaux (peu de mémoire)
    static func load(_ url: URL) -> [Float]? {
        guard let f = try? AVAudioFile(forReading: url) else { return nil }
        let inF = f.processingFormat
        guard inF.sampleRate > 0,
              let outF = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SR, channels: 1, interleaved: false),
              let conv = AVAudioConverter(from: inF, to: outF) else { return nil }
        let maxIn = AVAudioFramePosition(min(Double(f.length), MAXSEC * inF.sampleRate))
        let chunk: AVAudioFrameCount = 32768
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: inF, frameCapacity: chunk),
              let outBuf = AVAudioPCMBuffer(pcmFormat: outF, frameCapacity: 16384) else { return nil }
        var out = [Float]()
        out.reserveCapacity(Int(Double(maxIn) * SR / inF.sampleRate) + 2048)
        var ended = false
        while true {
            var err: NSError?
            outBuf.frameLength = 0
            let st = conv.convert(to: outBuf, error: &err) { _, s in
                if ended || f.framePosition >= maxIn { ended = true; s.pointee = .endOfStream; return nil }
                let want = AVAudioFrameCount(min(Int64(chunk), maxIn - f.framePosition))
                if (try? f.read(into: inBuf, frameCount: want)) == nil || inBuf.frameLength == 0 { ended = true; s.pointee = .endOfStream; return nil }
                s.pointee = .haveData
                return inBuf
            }
            if outBuf.frameLength > 0, let p = outBuf.floatChannelData?[0] { out.append(contentsOf: UnsafeBufferPointer(start: p, count: Int(outBuf.frameLength))) }
            if st == .error { return nil }
            if st == .endOfStream || (ended && outBuf.frameLength == 0) { break }
        }
        return out
    }

    // ---- spectre
    private static let fft = vDSP.FFT(log2n: 11, radix: .radix2, ofType: DSPSplitComplex.self)!
    private static let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: NFFT, isHalfWindow: false)
    private static let binPC: [Int] = (0..<NFFT / 2).map { k in
        let f = Double(k) * SR / Double(NFFT)
        if f < 70 || f > 2100 { return -1 }
        return ((Int((69 + 12 * log2(f / 440)).rounded()) % 12) + 12) % 12
    }
    private static let KMAX = binPC.lastIndex { $0 >= 0 }! + 1
    /// Notes à la basse, 808 comprises (35–260 Hz)
    private static let bassPC: [Int] = (0..<NFFT / 2).map { k in
        let f = Double(k) * SR / Double(NFFT)
        if f < 35 || f > 260 { return -1 }
        return ((Int((69 + 12 * log2(f / 440)).rounded()) % 12) + 12) % 12
    }

    static func compute(_ url: URL, bpm nameBpm: Double?) -> Print? {
        guard let x = load(url), x.count > NFFT * 8 else { return nil }
        // spectre (basses et médiums) + flux (pour le tempo)
        var spec = [Float](), flux = [Float]()
        var re = [Float](repeating: 0, count: NFFT / 2), im = re, mag = re, prev = re
        var bands = [Float](), acc = [Float](repeating: 0, count: 6), half = 0
        var frame = [Float](repeating: 0, count: NFFT)
        var i = 0, F = 0
        spec.reserveCapacity((x.count / HOP + 1) * KMAX)
        while i + NFFT <= x.count {
            vDSP.multiply(x[i..<(i + NFFT)], window, result: &frame)
            re.withUnsafeMutableBufferPointer { rp in im.withUnsafeMutableBufferPointer { ip in
                var sc = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                frame.withUnsafeBufferPointer { fp in
                    fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: NFFT / 2) { vDSP_ctoz($0, 2, &sc, 1, vDSP_Length(NFFT / 2)) }
                }
                fft.forward(input: sc, output: &sc)
                vDSP.absolute(sc, result: &mag)
            } }
            var fl: Float = 0
            for k in 1..<(NFFT / 2) {
                let m = log1p(mag[k]); let d = m - prev[k]; if d > 0 { fl += d }; prev[k] = m
                if bandOf[k] >= 0 { acc[bandOf[k]] += mag[k] * mag[k] }
            }
            half += 1
            if half == 2 { bands += acc.map { 10 * log10($0 + 1e-6) }; acc = [Float](repeating: 0, count: 6); half = 0 }
            spec.append(contentsOf: mag[0..<KMAX]); flux.append(fl)
            F += 1; i += HOP
        }
        // séparation notes / batterie, puis 12 notes par image
        let W = 6
        var chroma = [Float](repeating: 0, count: F * 12)
        var eH = 0.0, eAll = 0.0
        var tv = [Float](repeating: 0, count: 2 * W + 1), fv = tv
        for f in 0..<F {
            for k in 1..<KMAX {
                let m = spec[f * KMAX + k]
                if m <= 1e-6 { continue }
                for d in -W...W { tv[d + W] = spec[min(F - 1, max(0, f + d)) * KMAX + k] }
                for d in -W...W { fv[d + W] = spec[f * KMAX + min(KMAX - 1, max(1, k + d))] }
                tv.sort(); fv.sort()
                let h = tv[W], p = fv[W]
                let hm = m * h * h / max(1e-12, h * h + p * p)
                eAll += Double(m * m); eH += Double(hm * hm)
                if binPC[k] >= 0 { chroma[f * 12 + binPC[k]] += hm }
            }
        }
        // tonalité : chaque image compte pareil (normée par sa note la plus forte), pour qu'un passage fort n'écrase pas le reste ;
        // plus la basse (70–260 Hz) et la première mesure jouée, pour départager La mineur et Do majeur (mêmes notes)
        var prof = [Float](repeating: 0, count: 36)
        var e = [Float](repeating: 0, count: F)
        for f in 0..<F {
            let mx = (0..<12).map { chroma[f * 12 + $0] }.max() ?? 0
            if mx > 1e-6 { for p in 0..<12 { prof[p] += chroma[f * 12 + p] / mx } }
            var bmx: Float = 0, b = [Float](repeating: 0, count: 12)
            for k in 1..<KMAX where bassPC[k] >= 0 { b[bassPC[k]] += spec[f * KMAX + k]; e[f] += spec[f * KMAX + k] }
            bmx = b.max() ?? 0
            if bmx > 1e-6 { for p in 0..<12 { prof[12 + p] += b[p] / bmx } }
            e[f] += (0..<12).reduce(0) { $0 + chroma[f * 12 + $1] }
        }
        if let peak = e.max(), peak > 0, let f0 = e.firstIndex(where: { $0 > peak * 0.1 }) {
            let barFrames = Int(4 * 60 / (nameBpm ?? 120) * SR / Double(HOP))
            for f in f0..<min(F, f0 + max(8, barFrames)) {
                let mx = (0..<12).map { chroma[f * 12 + $0] }.max() ?? 0
                if mx > 1e-6 { for p in 0..<12 { prof[24 + p] += chroma[f * 12 + p] / mx } }
            }
        }
        let tonal = Float(eAll > 0 ? eH / eAll : 0)
        if tonal < minTonal { return Print(bpm: 0, tonal: tonal, n: 0, sh: [], bands: bands, prof: prof) }
        // temps : BPM du nom, sinon estimé ; replié entre 85 et 170
        var bpm = nameBpm ?? tempo(flux)
        while bpm < 85 { bpm *= 2 }
        while bpm >= 170 { bpm /= 2 }
        let per = 60 / bpm * SR / Double(HOP)
        var beats: [[Float]] = []
        var t = 0.0
        while Int(t + per) <= F {
            var c = [Float](repeating: 0, count: 12)
            for k in Int(t)..<Int(t + per) { for p in 0..<12 { c[p] += chroma[k * 12 + p] } }
            c = c.map { log1p(20 * $0) }
            if let mx = c.max(), mx > 0 { c = c.map { $0 / mx } }
            beats.append(c); t += per
        }
        let starts = max(0, beats.count - SH + 1)
        let step = max(1, Int(ceil(Double(starts) / Double(MAXSH))))
        var sh = [Float](), n = 0
        for s in stride(from: 0, to: starts, by: step) {
            var v = [Float](); v.reserveCapacity(DIM)
            for j in 0..<SH { v += beats[s + j] }
            let mean = vDSP.mean(v); v = v.map { $0 - mean }
            let nn = sqrt(vDSP.sumOfSquares(v)); if nn > 1e-9 { v = v.map { $0 / nn } }
            sh += v; n += 1
        }
        if n < 2 { return Print(bpm: Float(bpm), tonal: tonal, n: 0, sh: [], bands: bands, prof: prof) }
        return Print(bpm: Float(bpm), tonal: tonal, n: n, sh: sh, bands: bands, prof: prof)
    }

    /// Tempo par autocorrélation du flux (70–180 BPM, avec une préférence douce autour de 120)
    static func tempo(_ flux: [Float]) -> Double {
        let fps = SR / Double(HOP)
        let mean = vDSP.mean(flux)
        let o = flux.map { max(0, $0 - mean) }
        var best = 120.0, bestS = -Double.infinity
        var b = 70.0
        while b <= 180 {
            let L = 60 / b * fps
            var s = 0.0
            for m in 1...4 {
                let lag = L * Double(m), l0 = Int(lag), fr = Float(lag - Double(l0))
                guard l0 + 1 < o.count else { continue }
                var acc: Float = 0
                for t in 0..<(o.count - l0 - 1) { acc += o[t] * (o[t + l0] * (1 - fr) + o[t + l0 + 1] * fr) }
                s += Double(acc) / Double(m)
            }
            let prior = exp(-pow(log2(b / 120) / 0.9, 2) / 2)
            if s * prior > bestS { bestS = s * prior; best = b }
            b += 0.5
        }
        return best
    }

    /// Transposer chaque bout de t demi-tons
    static func roll(_ sh: [Float], _ n: Int, _ t: Int) -> [Float] {
        if t == 0 { return sh }
        var out = sh
        for i in 0..<(n * SH) { for p in 0..<12 { out[i * 12 + (p + t) % 12] = sh[i * 12 + p] } }
        return out
    }
}

// MARK: - familles : calcul en fond, liens confirmés, suggestions
final class Families: ObservableObject {
    static let shared = Families()

    /// Un rapprochement entre deux sons (identifiants = chemins)
    struct Pair: Codable, Hashable {
        let a: String, b: String
        let z: Float                                   // combien le couple ressort (écarts-types)
        let shift: Int                                 // écart de hauteur trouvé (demi-tons, -5…6)
        var key: String { Families.key(a, b) }
    }
    /// Suggestion affichée : deux projets, et le couple de sons qui les relie le mieux
    struct Suggestion: Identifiable {
        let pair: Pair
        let a: Project, b: Project
        var id: String { pair.key }
    }

    static let threshold: Float = 3.0
    // Réglé avec les choix de Mounir (10 déc. : 21 « Relier », 11 « Pas lié », tous retrouvés par ces deux règles) :
    static let minPairTonal: Float = 0.2      // un son presque sans notes (plucks courts, voix, coups) donne une empreinte peu fiable
    static let shiftedZ: Float = 4.0          // avec un pitch différent, 12 essais = plus de chances de hasard : il faut plus sûr
    static let version = "v4"                 // changer ce nom refait la comparaison chez tout le monde
    @Published private(set) var pairs: [Pair] = []
    @Published private(set) var links: [[String]] = []          // liens confirmés (couples de sons)
    @Published private(set) var refused: Set<String> = []       // « pas lié »
    @Published private(set) var dupes: [[String]] = []          // même audio (copies, WAV/MP3…) : un seul affiché
    @Published private(set) var done = 0                        // avancement de l'analyse
    @Published private(set) var total = 0
    @Published private(set) var running = false
    @Published private(set) var analysed = 0                    // sons qui ont une empreinte utilisable
    /// Tonalités détectées (son → « A min »), seulement quand la détection est nette
    @Published private(set) var keys: [String: String] = [:]
    static let keyMargin: Float = 0.05        // mesuré le 11 déc. : 90 % des versions d'une même prod d'accord au-dessus

    private let ud = UserDefaults.standard
    private var active = true
    private var again = false
    private let dir: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Empreintes", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()

    init() {
        links = ud.array(forKey: "platine.native.links") as? [[String]] ?? []
        refused = Set(ud.stringArray(forKey: "platine.native.linksNo") ?? [])
        dupes = ud.array(forKey: "platine.native.dupes") as? [[String]] ?? []
        keys = ud.dictionary(forKey: "platine.native.keys") as? [String: String] ?? [:]
        if let d = ud.data(forKey: "platine.native.pairs"), let p = try? JSONDecoder().decode([Pair].self, from: d) { pairs = p }
        analysed = ud.integer(forKey: "platine.native.pairsN")
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.active = false }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in self?.active = true }
    }

    static func key(_ a: String, _ b: String) -> String { a < b ? a + "\n" + b : b + "\n" + a }
    /// Liens repris de Platine.json
    func reloadShared() {
        links = ud.array(forKey: "platine.native.links") as? [[String]] ?? []
        refused = Set(ud.stringArray(forKey: "platine.native.linksNo") ?? [])
    }

    // MARK: liens
    func link(_ p: Pair) {
        links.append([p.a, p.b]); ud.set(links, forKey: "platine.native.links")
        Library.shared.regroup()
    }
    func refuse(_ p: Pair) {
        refused.insert(p.key); ud.set(Array(refused), forKey: "platine.native.linksNo")
    }
    /// Sortir des sons d'un projet : défait leurs liens avec les autres et refuse les couples trouvés entre eux
    func separate(_ ids: [String], from others: [String]) -> ([[String]], [String]) {
        let a = Set(ids), b = Set(others)
        let cut = links.filter { $0.count == 2 && ((a.contains($0[0]) && b.contains($0[1])) || (a.contains($0[1]) && b.contains($0[0]))) }
        links.removeAll { cut.contains($0) }
        var added: [String] = []
        for p in pairs where (a.contains(p.a) && b.contains(p.b)) || (a.contains(p.b) && b.contains(p.a)) {
            if !refused.contains(p.key) { refused.insert(p.key); added.append(p.key) }
        }
        ud.set(links, forKey: "platine.native.links"); ud.set(Array(refused), forKey: "platine.native.linksNo")
        return (cut, added)
    }
    func restore(_ l: [[String]], _ r: [String]) {
        links += l; for k in r { refused.remove(k) }
        ud.set(links, forKey: "platine.native.links"); ud.set(Array(refused), forKey: "platine.native.linksNo")
    }
    func unlink(_ l: [String]) {
        links.removeAll { $0 == l }; ud.set(links, forKey: "platine.native.links")
        Library.shared.regroup()
    }

    /// Suggestions : un couple par paire de projets différents, le plus sûr d'abord
    func suggestions(_ lib: Library) -> [Suggestion] {
        let byId = Dictionary(lib.tracks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var best: [String: Suggestion] = [:]
        var no: Set<String> = []                    // paires de projets déjà refusées
        for k in refused {
            let ids = k.components(separatedBy: "\n")
            guard ids.count == 2, let ta = byId[ids[0]], let tb = byId[ids[1]],
                  let pa = lib.project(of: ta), let pb = lib.project(of: tb) else { continue }
            no.insert(Self.key(pa.id, pb.id))
        }
        for p in pairs {
            guard let ta = byId[p.a], let tb = byId[p.b], let pa = lib.project(of: ta), let pb = lib.project(of: tb), pa.id != pb.id else { continue }
            let k = Self.key(pa.id, pb.id)
            if no.contains(k) { continue }
            if let cur = best[k], cur.pair.z >= p.z { continue }
            best[k] = Suggestion(pair: p, a: pa, b: pb)
        }
        return best.values.sorted { $0.pair.z > $1.pair.z }
    }

    // MARK: analyse
    /// Après chaque synchro : empreintes des nouveaux sons, puis comparaison si quelque chose a changé
    func update(_ tracks: [Track]) {
        guard Prefs.shared.families, !Bench.on else { return }
        if running { again = true; return }
        let list = tracks.filter { !$0.cloud }
        running = true
        let dir = self.dir
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            func file(_ t: Track) -> URL { dir.appendingPathComponent(Library.stableName(t.id) + "-\(Int(t.modified.timeIntervalSince1970)).fp3") }
            let todo = list.filter { !fm.fileExists(atPath: file($0).path) }
            DispatchQueue.main.async { self.total = todo.count; self.done = 0 }
            // empreintes manquantes (deux à la fois)
            let lock = NSLock()
            var next = 0, stopped = false
            DispatchQueue.concurrentPerform(iterations: 2) { _ in
                while true {
                    lock.lock()
                    let i = next; next += 1
                    if !self.active || ProcessInfo.processInfo.isLowPowerModeEnabled { stopped = true }
                    let stop = stopped
                    lock.unlock()
                    if stop || i >= todo.count { return }
                    let t = todo[i]
                    autoreleasepool {
                        let p = SoundPrint.compute(t.url, bpm: t.bpmInherited ? nil : t.bpm) ?? SoundPrint.empty
                        try? SoundPrint.encode(p).write(to: file(t), options: .atomic)
                    }
                    DispatchQueue.main.async { self.done += 1 }
                }
            }
            // ménage : empreintes de sons disparus ou modifiés
            let keep = Set(list.map { file($0).lastPathComponent })
            for f in (try? fm.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(f) { try? fm.removeItem(at: dir.appendingPathComponent(f)) }
            // tonalités (même partiellement analysé), seulement si l'ensemble des empreintes a changé
            let names = list.map { file($0).lastPathComponent }.sorted()
            let ksig = Self.version + "k" + Library.stableName(list.filter { fm.fileExists(atPath: file($0).path) }.map { file($0).lastPathComponent }.sorted().joined(separator: "|"))
            if ksig != UserDefaults.standard.string(forKey: "platine.native.keysSig") {
                var keys: [String: String] = [:]
                for t in list {
                    autoreleasepool {
                        if let d = try? Data(contentsOf: file(t)), let p = SoundPrint.decode(d), let k = SoundPrint.key(p), k.margin >= Self.keyMargin { keys[t.id] = k.key }
                    }
                }
                DispatchQueue.main.async {
                    self.keys = keys
                    UserDefaults.standard.set(keys, forKey: "platine.native.keys"); UserDefaults.standard.set(ksig, forKey: "platine.native.keysSig")
                    Library.shared.regroup()
                }
            }
            if stopped { DispatchQueue.main.async { self.running = false }; return }
            // comparaison, seulement si l'ensemble des empreintes a changé
            let sig = Self.version + Library.stableName(names.joined(separator: "|"))
            if sig == UserDefaults.standard.string(forKey: "platine.native.pairsSig") {
                DispatchQueue.main.async { self.finish() }
                return
            }
            var ids: [String] = [], prints: [SoundPrint.Print] = []
            var all: [(String, SoundPrint.Print)] = []
            for t in list {
                guard let d = try? Data(contentsOf: file(t)), let p = SoundPrint.decode(d) else { continue }
                all.append((t.id, p))
                if p.n >= 2 { ids.append(t.id); prints.append(Self.slim(p)) }
            }
            let dupes = Self.dupes(all)
            all = []
            let found = Self.compare(ids, prints)
            DispatchQueue.main.async {
                self.pairs = found
                self.dupes = dupes
                self.ud.set(dupes, forKey: "platine.native.dupes")
                Library.shared.regroup()
                self.analysed = ids.count
                if let d = try? JSONEncoder().encode(found) { self.ud.set(d, forKey: "platine.native.pairs") }
                self.ud.set(ids.count, forKey: "platine.native.pairsN")
                self.ud.set(sig, forKey: "platine.native.pairsSig")
                self.finish()
            }
        }
    }
    private func finish() {
        running = false
        if again { again = false; update(Library.shared.tracks) }
    }

    static let dupGap: Float = 0.25           // dB : AAC 128k ≈ 0,08, AAC 64k ≈ 0,3, autre mix ≥ 0,6 (mesuré le 10 déc.)
    private static func slim(_ p: SoundPrint.Print) -> SoundPrint.Print { SoundPrint.Print(bpm: p.bpm, tonal: p.tonal, n: p.n, sh: p.sh) }
    /// Couples de doublons : durées proches (on trie par durée pour ne comparer que les voisins)
    private static func dupes(_ all: [(String, SoundPrint.Print)]) -> [[String]] {
        let s = all.filter { $0.1.frames > 20 }.sorted { $0.1.frames < $1.1.frames }
        var out: [[String]] = []
        for i in 0..<s.count {
            var j = i + 1
            while j < s.count && s[j].1.frames - s[i].1.frames <= 8 {
                if let g = SoundPrint.gap(s[i].1, s[j].1), g <= dupGap { out.append([s[i].0, s[j].0]) }
                j += 1
            }
        }
        return out
    }

    /// Tous les couples : score « contenu dans » (12 transpositions), puis score relatif
    private static func compare(_ ids: [String], _ P: [SoundPrint.Print]) -> [Pair] {
        let N = P.count, D = SoundPrint.DIM
        guard N >= 2 else { return [] }
        var M = [Float](repeating: 0, count: N * N)
        var T = [Int8](repeating: 0, count: N * N)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: N) { i in
            let rolled = (0..<12).map { SoundPrint.roll(P[i].sh, P[i].n, $0) }
            var row = [Float](repeating: 0, count: N), rt = [Int8](repeating: 0, count: N)
            var S = [Float]()
            for j in (i + 1)..<N {
                // le plus court est cherché dans l'autre ; on transpose toujours i (j dans l'autre sens revient au même)
                let iShort = P[i].n <= P[j].n
                let qn = iShort ? P[i].n : P[j].n, rn = iShort ? P[j].n : P[i].n
                if S.count < qn * rn { S = [Float](repeating: 0, count: qn * rn) }
                var best: Float = -1, bt = 0
                for tr in 0..<12 {
                    let q = iShort ? rolled[tr] : P[j].sh
                    let r = iShort ? P[j].sh : rolled[tr]
                    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(qn), Int32(rn), Int32(D), 1,
                                q, Int32(D), r, Int32(D), 0, &S, Int32(rn))
                    var tot: Float = 0
                    S.withUnsafeBufferPointer { sp in
                        for a in 0..<qn { var mx: Float = 0; vDSP_maxv(sp.baseAddress! + a * rn, 1, &mx, vDSP_Length(rn)); tot += mx }
                    }
                    let s = tot / Float(qn)
                    if s > best { best = s; bt = tr }
                }
                row[j] = best; rt[j] = Int8(bt > 6 ? bt - 12 : bt)
            }
            lock.lock()
            for j in (i + 1)..<N { M[i * N + j] = row[j]; M[j * N + i] = row[j]; T[i * N + j] = rt[j]; T[j * N + i] = -rt[j] }
            lock.unlock()
        }
        var mu = [Float](repeating: 0, count: N), sd = [Float](repeating: 1, count: N)
        for i in 0..<N {
            var s: Float = 0, s2: Float = 0
            for j in 0..<N where j != i { s += M[i * N + j]; s2 += M[i * N + j] * M[i * N + j] }
            let m = s / Float(N - 1)
            mu[i] = m; sd[i] = max(1e-6, sqrt(max(0, s2 / Float(N - 1) - m * m)))
        }
        var out: [Pair] = []
        for i in 0..<N { for j in (i + 1)..<N {
            let m = M[i * N + j]
            let z = min((m - mu[i]) / sd[i], (m - mu[j]) / sd[j])
            let shift = Int(T[i * N + j])
            if z < threshold || min(P[i].tonal, P[j].tonal) < minPairTonal || (shift != 0 && z < shiftedZ) { continue }
            if z >= threshold { out.append(Pair(a: ids[i], b: ids[j], z: z, shift: Int(T[i * N + j]))) }
        } }
        return out.sorted { $0.z > $1.z }
    }
}
