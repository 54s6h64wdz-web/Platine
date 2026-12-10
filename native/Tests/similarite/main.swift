// Essai « sons de la même famille » (sur le Mac, pas dans l'app).
// Pour chaque son : empreinte harmonique calée sur les temps (chroma 12 notes par temps), repliée sur une
// octave de tempo (85–170 BPM) ; on compare des morceaux de 2 mesures, dans les 12 transpositions.
// Vérité de départ : les projets que Platine regroupe déjà par leur nom (Names.vKey).
// Lancer : ./similarite.sh <dossier> [fichier de sortie]
import Foundation
import AVFoundation
import Accelerate

let SR = 11025.0, NFFT = 2048, HOP = 512, MAXSEC = 240.0
let SH = 8              // temps par morceau comparé (2 mesures)
let MAXSH = 220         // morceaux gardés par son

struct Print {
    let path: String, title: String, key: String
    let bpm: Double, named: Bool
    let profile: [Float]          // couleur harmonique globale (12)
    let sh: [Float]               // morceaux (n × 96), normés
    let n: Int
    let dur: Double
    let tonal: Double            // 0 : que du rythme (kick, charley) ; 1 : notes bien nettes
}

// ---------- décodage ----------
func decode(_ url: URL) -> [Float]? {
    guard let f = try? AVAudioFile(forReading: url) else { return nil }
    let inF = f.processingFormat
    guard let outF = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: SR, channels: 1, interleaved: false),
          let conv = AVAudioConverter(from: inF, to: outF) else { return nil }
    let maxIn = AVAudioFrameCount(min(Double(f.length), MAXSEC * inF.sampleRate))
    guard let inBuf = AVAudioPCMBuffer(pcmFormat: inF, frameCapacity: maxIn) else { return nil }
    do { try f.read(into: inBuf, frameCount: maxIn) } catch { return nil }
    let outCap = AVAudioFrameCount(Double(inBuf.frameLength) * SR / inF.sampleRate + 4096)
    guard let outBuf = AVAudioPCMBuffer(pcmFormat: outF, frameCapacity: outCap) else { return nil }
    var given = false
    var err: NSError?
    conv.convert(to: outBuf, error: &err) { _, st in
        if given { st.pointee = .endOfStream; return nil }
        given = true; st.pointee = .haveData; return inBuf
    }
    if err != nil { return nil }
    return Array(UnsafeBufferPointer(start: outBuf.floatChannelData![0], count: Int(outBuf.frameLength)))
}

// ---------- spectre → chroma + flux ----------
let log2n = vDSP_Length(11)
let fft = vDSP.FFT(log2n: log2n, radix: .radix2, ofType: DSPSplitComplex.self)!
let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: NFFT, isHalfWindow: false)
let binPC: [Int] = (0..<NFFT / 2).map { k in
    let f = Double(k) * SR / Double(NFFT)
    if f < 70 || f > 2100 { return -1 }
    let midi = 69 + 12 * log2(f / 440)
    return ((Int(midi.rounded()) % 12) + 12) % 12
}

let KMAX = binPC.lastIndex { $0 >= 0 }! + 1
func median(_ v: inout [Float]) -> Float { v.sort(); return v[v.count / 2] }

/// Séparation « notes / batterie » (Fitzgerald 2010) : une note tient dans le temps (ligne horizontale du spectre),
/// un coup de batterie s'étale sur toutes les fréquences (ligne verticale). On garde les notes pour l'empreinte.
func analyse(_ x: [Float]) -> (chroma: [[Float]], flux: [Float], harm: Double) {
    var spec: [[Float]] = []
    var flux: [Float] = []
    var prev = [Float](repeating: 0, count: NFFT / 2)
    var re = [Float](repeating: 0, count: NFFT / 2), im = [Float](repeating: 0, count: NFFT / 2)
    var frame = [Float](repeating: 0, count: NFFT)
    var mag = [Float](repeating: 0, count: NFFT / 2)
    var i = 0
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
            let m = log1p(mag[k])
            let d = m - prev[k]; if d > 0 { fl += d }
            prev[k] = m
        }
        spec.append(Array(mag[0..<KMAX])); flux.append(fl)
        i += HOP
    }
    let F = spec.count, W = 8
    var chroma = [[Float]](repeating: [Float](repeating: 0, count: 12), count: F)
    var eH = 0.0, eAll = 0.0
    var tv = [Float](repeating: 0, count: 2 * W + 1), fv = [Float](repeating: 0, count: 2 * W + 1)
    for f in 0..<F {
        for k in 1..<KMAX {
            let m = spec[f][k]
            if m <= 0 { continue }
            var n = 0
            for d in -W...W { let ff = min(F - 1, max(0, f + d)); tv[n] = spec[ff][k]; n += 1 }
            n = 0
            for d in -W...W { let kk = min(KMAX - 1, max(1, k + d)); fv[n] = spec[f][kk]; n += 1 }
            let h = median(&tv), pp = median(&fv)
            let mask = h * h / max(1e-12, h * h + pp * pp)
            let hm = m * mask
            eAll += Double(m * m); eH += Double(hm * hm)
            if binPC[k] >= 0 { chroma[f][binPC[k]] += hm }
        }
    }
    return (chroma, flux, eAll > 0 ? eH / eAll : 0)
}

// tempo par autocorrélation du flux, si le nom n'en donne pas
func tempo(_ flux: [Float]) -> Double {
    let fps = SR / Double(HOP)
    var o = flux
    let mean = vDSP.mean(o); o = o.map { max(0, $0 - mean) }
    var best = 120.0, bestS = -Double.infinity
    var b = 70.0
    while b <= 180 {
        let L = 60 / b * fps
        var s = 0.0
        for m in 1...4 {
            let lag = L * Double(m)
            let l0 = Int(lag), fr = Float(lag - Double(l0))
            var acc: Float = 0
            var t = 0
            while t + l0 + 1 < o.count { acc += o[t] * (o[t + l0] * (1 - fr) + o[t + l0 + 1] * fr); t += 1 }
            s += Double(acc) / Double(m)
        }
        let prior = exp(-pow(log2(b / 120) / 0.9, 2) / 2)
        if s * prior > bestS { bestS = s * prior; best = b }
        b += 0.5
    }
    return best
}

func norm(_ v: inout [Float]) { let n = sqrt(vDSP.sumOfSquares(v)); if n > 1e-9 { vDSP.divide(v, n, result: &v) } }

func fingerprint(_ url: URL) -> Print? {
    guard let x = decode(url), x.count > NFFT * 8 else { return nil }
    let (ch, flux, harm) = analyse(x)
    let title = url.deletingPathExtension().lastPathComponent
    let nb = Names.meta(title).bpm
    var bpm = nb ?? tempo(flux)
    while bpm < 85 { bpm *= 2 }
    while bpm >= 170 { bpm /= 2 }
    let fps = SR / Double(HOP)
    let per = 60 / bpm * fps
    var beats: [[Float]] = []
    var t = 0.0
    while Int(t + per) <= ch.count {
        var c = [Float](repeating: 0, count: 12)
        for k in Int(t)..<Int(t + per) { vDSP.add(c, ch[k], result: &c) }
        c = c.map { log1p(20 * $0) }
        let mx = c.max() ?? 0
        if mx > 0 { c = c.map { $0 / mx } }
        beats.append(c)
        t += per
    }
    let tonal = harm
    // énergie : on écarte les temps silencieux
    var profile = [Float](repeating: 0, count: 12)
    for c in beats { vDSP.add(profile, c, result: &profile) }
    norm(&profile)
    var sh: [Float] = []
    var n = 0
    let starts = Array(stride(from: 0, to: max(0, beats.count - SH + 1), by: 1))
    let step = max(1, Int(ceil(Double(starts.count) / Double(MAXSH))))
    for s in stride(from: 0, to: starts.count, by: step) {
        var v = [Float](); v.reserveCapacity(SH * 12)
        for j in 0..<SH { v += beats[starts[s] + j] }
        // centrer : on compare des formes d'accords, pas la quantité de son
        let m = vDSP.mean(v); v = v.map { $0 - m }
        norm(&v)
        sh += v; n += 1
    }
    if n < 2 { return nil }
    return Print(path: url.path, title: title, key: Names.vKey(title), bpm: bpm, named: nb != nil,
                 profile: profile, sh: sh, n: n, dur: Double(x.count) / SR, tonal: tonal)
}

// transposer un morceau (96 valeurs) de t demi-tons
func roll(_ sh: [Float], _ n: Int, _ t: Int) -> [Float] {
    if t == 0 { return sh }
    var out = sh
    for i in 0..<(n * SH) { for p in 0..<12 { out[i * 12 + (p + t) % 12] = sh[i * 12 + p] } }
    return out
}

// score : pour chaque morceau du plus court, sa meilleure ressemblance dans l'autre ; moyenne
func score(_ a: Print, _ b: Print, _ rolled: [[Float]]) -> (Double, Int) {
    let (q, r) = a.n <= b.n ? (a, b) : (b, a)
    var best = -1.0, bestT = 0
    var S = [Float](repeating: 0, count: q.n * r.n)
    for tr in 0..<12 {
        let qq = (q.path == a.path) ? rolled[tr] : roll(q.sh, q.n, tr)
        // pour b, on transpose a dans l'autre sens : même chose
        cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasTrans, Int32(q.n), Int32(r.n), Int32(SH * 12), 1,
                    qq, Int32(SH * 12), r.sh, Int32(SH * 12), 0, &S, Int32(r.n))
        var tot = 0.0
        for i in 0..<q.n {
            var mx: Float = -1
            vDSP_maxv(Array(S[(i * r.n)..<((i + 1) * r.n)]), 1, &mx, vDSP_Length(r.n))
            tot += Double(mx)
        }
        let s = tot / Double(q.n)
        if s > best { best = s; bestT = tr }
    }
    return (best, bestT)
}

// ---------- programme ----------
let dir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let outPath = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "similarite.txt"
let exts: Set<String> = ["wav", "mp3", "m4a", "aif", "aiff", "flac", "aac"]
var urls: [URL] = []
if let en = FileManager.default.enumerator(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil) {
    for case let u as URL in en where exts.contains(u.pathExtension.lowercased()) { urls.append(u) }
}
urls.sort { $0.path < $1.path }
let t0 = Date()
var prints = [Print?](repeating: nil, count: urls.count)
let lock = NSLock()
DispatchQueue.concurrentPerform(iterations: urls.count) { i in
    let p = autoreleasepool { fingerprint(urls[i]) }
    lock.lock(); prints[i] = p; lock.unlock()
}
let P = prints.compactMap { $0 }
let tFp = Date().timeIntervalSince(t0)
FileHandle.standardError.write("\(P.count)/\(urls.count) empreintes en \(Int(tFp)) s\n".data(using: .utf8)!)

let N = P.count
var M = [Double](repeating: 0, count: N * N)
var T = [Int](repeating: 0, count: N * N)
DispatchQueue.concurrentPerform(iterations: N) { i in
    let rolled = (0..<12).map { roll(P[i].sh, P[i].n, $0) }
    var row = [Double](repeating: 0, count: N), rt = [Int](repeating: 0, count: N)
    for j in (i + 1)..<N {
        if P[i].n <= P[j].n { let (s, t) = score(P[i], P[j], rolled); row[j] = s; rt[j] = t }
        else { let (s, t) = score(P[j], P[i], (0..<12).map { roll(P[j].sh, P[j].n, $0) }); row[j] = s; rt[j] = (12 - t) % 12 }
    }
    lock.lock()
    for j in (i + 1)..<N { M[i * N + j] = row[j]; M[j * N + i] = row[j]; T[i * N + j] = rt[j]; T[j * N + i] = (12 - rt[j]) % 12 }
    lock.unlock()
}
let tAll = Date().timeIntervalSince(t0)

// score relatif : combien ce couple ressort par rapport aux autres sons de chacun (écart-type)
var mu = [Double](repeating: 0, count: N), sd = [Double](repeating: 1, count: N)
for i in 0..<N {
    let v = (0..<N).filter { $0 != i }.map { M[i * N + $0] }
    let m = v.reduce(0, +) / Double(v.count)
    mu[i] = m; sd[i] = max(1e-6, sqrt(v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count)))
}
func Z(_ i: Int, _ j: Int) -> Double { min((M[i * N + j] - mu[i]) / sd[i], (M[i * N + j] - mu[j]) / sd[j]) }

let TONAL = Double(ProcessInfo.processInfo.environment["TONAL"] ?? "0.3")!
var out = ""
func say(_ s: String) { out += s + "\n" }
let root = URL(fileURLWithPath: dir).standardizedFileURL.path
func short(_ p: Print) -> String { String(p.path.dropFirst(root.count + 1)) }
say("\(N) sons, empreintes \(Int(tFp)) s, comparaisons \(Int(tAll - tFp)) s, \(Int(N * (N - 1) / 2)) couples")
say("BPM tirés du nom : \(P.filter { $0.named }.count), estimés : \(P.filter { !$0.named }.count)")

say("Sons rythmiques mis de côté (netteté des notes < \(TONAL)) : \(P.filter { $0.tonal < TONAL }.count)")
let tonalStr = P.sorted { $0.tonal < $1.tonal }.map { String(format: "%.2f\t%@", $0.tonal, short($0)) }.joined(separator: "\n")
try! tonalStr.write(toFile: outPath + ".tonal.tsv", atomically: true, encoding: .utf8)
func ok(_ i: Int) -> Bool { P[i].tonal >= TONAL }
// 1) projets regroupés par les noms
var pos: [(Int, Int)] = [], neg = 0
var groups: [String: [Int]] = [:]
for i in 0..<N where !P[i].key.isEmpty && ok(i) { groups[P[i].key, default: []].append(i) }
let multi = groups.filter { $0.value.count >= 2 }
for (_, g) in multi { for a in 0..<g.count { for b in (a + 1)..<g.count { pos.append((g[a], g[b])) } } }
func auc(_ f: (Int, Int) -> Double) -> Double {
    let isPos = Set(pos.map { "\($0.0)-\($0.1)" })
    var ps: [Double] = [], ns: [Double] = []
    for i in 0..<N { for j in (i + 1)..<N {
        let s = f(i, j)
        if !ok(i) || !ok(j) { continue }
        if isPos.contains("\(i)-\(j)") { ps.append(s) }
        else if P[i].key.isEmpty || P[j].key.isEmpty || P[i].key != P[j].key { ns.append(s) }
    } }
    neg = ns.count
    ns.sort()
    var a = 0.0
    for s in ps {
        var lo = 0, hi = ns.count
        while lo < hi { let m = (lo + hi) / 2; if ns[m] < s { lo = m + 1 } else { hi = m } }
        a += Double(lo)
    }
    return a / Double(ps.count) / Double(max(1, ns.count))
}
say("\nProjets regroupés par les noms : \(multi.count) projets, \(pos.count) couples de versions")
say(String(format: "Séparation versions / autres sons (1 = parfait, 0,5 = hasard) : score brut %.3f, score relatif %.3f", auc { M[$0 * N + $1] }, auc(Z)))
var r1 = 0, r3 = 0, tot = 0
var misses: [String] = []
for (_, g) in multi {
    for i in g {
        let order = (0..<N).filter { $0 != i && ok($0) }.sorted { Z(i, $0) > Z(i, $1) }
        let rank = order.firstIndex { g.contains($0) }!
        tot += 1; if rank == 0 { r1 += 1 }; if rank < 3 { r3 += 1 }
        if rank >= 3 { misses.append("  \(short(P[i]))  → sa version la plus proche est \(rank + 1)e ; le plus proche : \(short(P[order[0]]))") }
    }
}
say("Pour chaque son d'un projet : sa propre version est le son le plus proche dans \(r1)/\(tot) cas, dans les 3 plus proches dans \(r3)/\(tot)")

// 2) seuils
let zs = pos.map { Z($0.0, $0.1) }.sorted()
say(String(format: "Score relatif des vraies versions : médiane %.1f, 10 %% les plus bas sous %.1f", zs[zs.count / 2], zs[zs.count / 10]))

// 3) couples les plus proches qui ne sont PAS regroupés par les noms (familles cachées, ou fausses alertes)
var cand: [(Double, Int, Int)] = []
for i in 0..<N where ok(i) { for j in (i + 1)..<N where ok(j) && (P[i].key.isEmpty || P[i].key != P[j].key) { cand.append((Z(i, j), i, j)) } }
cand.sort { $0.0 > $1.0 }
// rapprochement réciproque : chacun est parmi les K plus proches de l'autre (un son qui « ressemble à tout » ne passe plus)
let K = Int(ProcessInfo.processInfo.environment["MUTUEL"] ?? "4")!
var topK = [Set<Int>](repeating: [], count: N)
for i in 0..<N where ok(i) { topK[i] = Set((0..<N).filter { $0 != i && ok($0) }.sorted { Z(i, $0) > Z(i, $1) }.prefix(K)) }
func mutual(_ i: Int, _ j: Int) -> Bool { topK[i].contains(j) && topK[j].contains(i) }
for th in [2.5, 3.0] {
    var same = 0, diff = 0, missed = 0
    for i in 0..<N where ok(i) { for j in (i + 1)..<N where ok(j) && Z(i, j) >= th {
        let sm = !P[i].key.isEmpty && P[i].key == P[j].key
        if !mutual(i, j) { if sm { missed += 1 }; continue }
        if sm { same += 1 } else { diff += 1 }
    } }
    say(String(format: "Réciproques (K=%d) au-dessus de %.1f : %d du même projet par le nom, %d aux noms différents (%d couples du même projet perdus par la règle)", K, th, same, diff, missed))
}
say("\nRapprochements réciproques aux noms différents :")
for (z, i, j) in cand where z >= 2.5 && mutual(i, j) {
    let t = T[i * N + j]; let tt = t > 6 ? t - 12 : t
    say(String(format: "  %5.1f  %+d demi-tons   %@   ↔   %@", z, tt, short(P[i]), short(P[j])))
}
for th in [2.5, 3.0, 3.5, 4.0] {
    var same = 0, diff = 0
    for i in 0..<N where ok(i) { for j in (i + 1)..<N where ok(j) && Z(i, j) >= th {
        if !P[i].key.isEmpty && P[i].key == P[j].key { same += 1 } else { diff += 1 }
    } }
    say(String(format: "Au-dessus de %.1f : %d couples, dont %d déjà du même projet par le nom, %d aux noms différents", th, same + diff, same, diff))
}
say("\nCouples les plus proches aux noms différents (familles cachées ? ou fausses alertes) :")
for (z, i, j) in cand.prefix(60) {
    let t = T[i * N + j]; let tt = t > 6 ? t - 12 : t
    say(String(format: "  %5.1f  brut %.2f  %+d demi-tons   %@   ↔   %@", z, M[i * N + j], tt, short(P[i]), short(P[j])))
}
say("\nVersions mal retrouvées :")
for m in misses.prefix(40) { say(m) }
try! out.write(toFile: outPath, atomically: true, encoding: .utf8)
print(out)
