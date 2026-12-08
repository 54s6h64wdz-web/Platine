// Analyses du son, portées telles quelles depuis la V1 (index.html) :
// enveloppe, calage de la loop (downbeat + mesures), queue de reverb, détection du tempo.
import Foundation
import Accelerate

enum Analysis {
    /// Volume moyen par tranche de `hop` échantillons
    static func envelope(_ p: PCM, hop: Int = 256) -> [Float] {
        let n = p.frames / hop
        var env = [Float](repeating: 0, count: n)
        for i in 0..<n {
            var s: Float = 0
            let a = i * hop
            var j = a
            while j < a + hop { let l = p.L[j], r = p.R[j]; s += l * l + r * r; j += 2 }
            env[i] = sqrt(s / Float(hop / 2 * 2))
        }
        return env
    }

    struct LoopFit { var downbeat: Double; var bars: Int; var maxBars: Int }

    /// Début de la 1re mesure et nombre de mesures (multiple de 4 par défaut), comme analyzeLoop()
    static func analyzeLoop(_ p: PCM, env: [Float], bpm: Double, fixedDown: Double?) -> LoopFit {
        let sr = p.sr, hop = 256, nh = env.count
        let barS = 240 / bpm * sr, barH = barS / Double(hop)
        var d = 0
        if let f = fixedDown { d = Int((f * sr).rounded()) }
        else if nh > 2 {
            var on = [Float](repeating: 0, count: nh)
            for i in 1..<nh { on[i] = max(0, env[i] - env[i - 1]) }
            func score(_ ph: Int) -> Float {
                var s: Float = 0, k = 0.0
                while Double(ph) + k * barH < Double(nh) {
                    let i = Int((Double(ph) + k * barH).rounded())
                    s += max(i < nh ? on[i] : 0, i > 0 ? on[i - 1] : 0, i + 1 < nh ? on[i + 1] : 0)
                    k += 1
                }
                return s
            }
            var best = 0, bestS: Float = -1
            let s0 = score(0)
            var ph = 0
            while Double(ph) < barH && ph < nh { let s = score(ph); if s > bestS { bestS = s; best = ph }; ph += 1 }
            d = s0 >= 0.8 * bestS ? 0 : best * hop                 // on privilégie le tout début du fichier
            if d > 0 {                                              // affine au premier échantillon de l'attaque
                let x = p.L, a0 = max(0, d - hop), a1 = min(p.frames, d + 2 * hop)
                var mx: Float = 0, base: Float = 0
                for i in a0..<a1 { mx = max(mx, abs(x[i])) }
                for i in max(0, a0 - hop)..<a0 { base = max(base, abs(x[i])) }
                let thr = max(base * 1.5, base + 0.5 * (mx - base))
                var k = -1
                for i in a0..<a1 where abs(x[i]) > thr { k = i; break }
                if k > 0 {
                    let lim = max(0, k - Int(sr * 0.005))
                    while k > lim && (x[k] >= 0) == (x[k - 1] >= 0) { k -= 1 }
                    d = k
                }
            }
        }
        let maxBars = max(1, Int(floor(Double(p.frames - d) / barS + 0.02)))
        var n = maxBars
        var e: [Float] = []
        for b in 0..<n {
            let i0 = Int(floor((Double(d) + Double(b) * barS) / Double(hop)))
            let i1 = min(nh, Int(floor((Double(d) + Double(b + 1) * barS) / Double(hop))))
            var s: Float = 0
            if i1 > i0 { for i in i0..<i1 { s += env[i] } }
            e.append(s / Float(max(1, i1 - i0)))
        }
        let refN = max(1, n - 1)
        let sorted = e.prefix(refN).sorted()
        let ref = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, refN / 2)]
        while n > 1 && e[n - 1] < 0.35 * ref { n -= 1 }           // dernière mesure = juste la queue
        n = n >= 4 ? n / 4 * 4 : n >= 2 ? 2 : 1                    // multiple de 4 mesures
        return LoopFit(downbeat: Double(d) / sr, bars: max(1, n), maxBars: maxBars)
    }

    /// Longueur de la queue recollée (échantillons) : une mesure pour une reverb,
    /// plus court si la musique continue fort après la boucle
    static func tailLength(_ p: PCM, start: Int, end: Int, bpm: Double) -> Int {
        let loopLen = end - start
        guard loopLen > 0, end < p.frames else { return 0 }
        let x = p.L, sr = p.sr
        let w = min(p.frames - end, Int(sr * 0.15))
        var et: Double = 0
        for i in end..<(end + w) { et += Double(x[i] * x[i]) }
        var el: Double = 0, nl = 0
        var i = start
        while i < end { el += Double(x[i] * x[i]); nl += 1; i += 7 }
        let lr = sqrt(el / Double(max(1, nl)))
        let loud = sqrt(et / Double(max(1, w))) / (lr > 0 ? lr : 1e-9)
        let barN = Int((sr * 240 / bpm).rounded())
        var F = loud > 0.6 ? Int(sr * 0.35) : loud > 0.3 ? barN / 2 : barN
        F = min(F, p.frames - end, loopLen)
        return max(0, F)
    }

    // MARK: tempo
    /// Flux spectral (attaques + changements de notes), comme onsetStrength()
    private static func onsetStrength(_ p: PCM, maxSec: Double = 90) -> (o: [Float], fps: Double) {
        let sr0 = p.sr, dec = sr0 > 32000 ? 2 : 1, sr = sr0 / Double(dec)
        let len = min(p.frames, Int(maxSec * sr0)), n = len / dec
        var x = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let j = i * dec
            var s = p.L[j] + p.R[j]
            if dec > 1 { s += p.L[j + 1] + p.R[j + 1] }
            x[i] = s / Float(2 * dec)
        }
        let N = 1024, hop = 256, log2n = vDSP_Length(10)
        var win = [Float](repeating: 0, count: N)
        for i in 0..<N { win[i] = Float(0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(N))) }
        let kMax = min(N / 2, Int((11000 / sr * Double(N)).rounded()))
        let frames = max(0, (n - N) / hop + 1)
        var o = [Float](repeating: 0, count: frames)
        guard frames > 0, let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return ([], sr / Double(hop)) }
        defer { vDSP_destroy_fftsetup(setup) }
        var frame = [Float](repeating: 0, count: N)
        var re = [Float](repeating: 0, count: N / 2), im = [Float](repeating: 0, count: N / 2)
        var prev = [Float](repeating: 0, count: kMax), cur = [Float](repeating: 0, count: kMax)
        var havePrev = false
        for f in 0..<frames {
            let a = f * hop
            for i in 0..<N { frame[i] = x[a + i] * win[i] }
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var sc = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    frame.withUnsafeBufferPointer { fp in
                        fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: N / 2) { vDSP_ctoz($0, 2, &sc, 1, vDSP_Length(N / 2)) }
                    }
                    vDSP_fft_zrip(setup, &sc, 1, log2n, FFTDirection(FFT_FORWARD))
                }
            }
            // vDSP donne 2 × X[k] : on remet à l'échelle de la V1
            for kk in 1..<kMax { let m = 0.5 * sqrt(re[kk] * re[kk] + im[kk] * im[kk]); cur[kk] = log(1 + 1000 * m) }
            if havePrev {
                var s: Float = 0
                for kk in 1..<kMax {
                    let pk = max(prev[kk], prev[kk - 1], kk + 1 < kMax ? prev[kk + 1] : 0)
                    let d = cur[kk] - pk
                    if d > 0 { s += d }
                }
                o[f] = s
            }
            swap(&prev, &cur); havePrev = true
        }
        // moins la moyenne locale (≈0,4 s) → seules les vraies attaques restent
        let fps = sr / Double(hop), w = max(1, Int((fps * 0.2).rounded()))
        var pre = [Double](repeating: 0, count: frames + 1)
        for i in 0..<frames { pre[i + 1] = pre[i] + Double(o[i]) }
        var out = [Float](repeating: 0, count: frames)
        for i in 0..<frames {
            let a = max(0, i - w), b = min(frames, i + w + 1)
            out[i] = max(0, o[i] - Float((pre[b] - pre[a]) / Double(b - a)))
        }
        return (out, fps)
    }

    /// Tempo en BPM (0 si introuvable), comme detectTempo() de la V1
    static func detectTempo(_ p: PCM, lib: [Double]) -> Double {
        let (o, fps) = onsetStrength(p)
        let n = o.count
        guard Double(n) >= fps * 2 else { return 0 }
        var e0: Double = 0
        for v in o { e0 += Double(v * v) }
        guard e0 > 0 else { return 0 }
        func ac(_ L: Double) -> Double {
            if L >= Double(n - 4) { return 0 }
            let i0 = Int(floor(L)), f = L - Double(i0)
            var s: Double = 0
            if i0 + 1 < n {
                for i in (i0 + 1)..<n { s += Double(o[i]) * (Double(o[i - i0]) * (1 - f) + Double(o[i - i0 - 1]) * f) }
            }
            return s / e0 * Double(n) / (Double(n) - L)
        }
        let maxLag = Double(n - 4)
        func score(_ b: Double) -> Double {
            let P = fps * 60 / b
            var s = 0.0, w = 0.0
            for (k, wt) in [(1.0, 1.0), (2, 1), (4, 1.6), (8, 1.2), (16, 0.8)] where k * P < maxLag * 0.75 { s += wt * ac(k * P); w += wt }
            if 1.5 * 4 * P < maxLag * 0.75 { s -= 0.5 * max(0, ac(1.5 * 4 * P) - ac(4 * P)) }
            return w > 0 ? s / w : 0
        }
        var cand: [(Double, Double)] = []
        var b = 50.0
        while b <= 220 { cand.append((b, score(b))); b += 0.5 }
        let D = p.duration
        func fit(_ b: Double) -> Double {
            let bar = 240 / b
            var best = 0.0
            for nb in [1.0, 2, 4, 8, 12, 16, 24, 32, 48, 64] { best = max(best, exp(-pow(abs(D - nb * bar) / 0.03, 2))) }
            return best
        }
        let lb = lib.filter { $0 >= 50 && $0 <= 220 }
        func prior(_ b: Double) -> Double {
            let base = exp(-0.5 * pow(log2(b / 125) / 0.6, 2))
            if lb.count < 5 { return base }
            var s = 0.0
            for v in lb { s += exp(-0.5 * pow(log2(b / v) / 0.08, 2)) }
            return 0.4 * base + 0.6 * min(1, s / Double(lb.count) * 6)
        }
        var smax = cand.map { $0.1 }.max() ?? 1
        if smax == 0 { smax = 1 }
        var peaks: [Double] = []
        for i in 1..<(cand.count - 1) where cand[i].1 >= cand[i - 1].1 && cand[i].1 >= cand[i + 1].1 && cand[i].1 > 0.35 * smax { peaks.append(cand[i].0) }
        guard !peaks.isEmpty else { return 0 }
        func refine(_ b0: Double) -> (Double, Double) {
            var bb = b0, bs = -1e9, b = b0 - 0.6
            while b <= b0 + 0.6 { let s = score(b) + 0.15 * fit(b) * smax; if s > bs { bs = s; bb = b }; b += 0.05 }
            return (bb, bs)
        }
        let evalP = peaks.map { p -> (b: Double, final: Double) in
            let (b, s) = refine(p)
            return (b, pow(max(0, s / smax), 2) * prior(b) * (1 + 0.25 * fit(b)))
        }
        guard var best = evalP.max(by: { $0.final < $1.final })?.b else { return 0 }
        let r = best.rounded()
        best = abs(best - r) < 0.3 ? r : (best * 10).rounded() / 10
        return best
    }
}
