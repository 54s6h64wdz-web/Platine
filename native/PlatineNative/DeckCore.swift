// Moteur audio temps réel de Platine (natif).
// Lit un son déjà décodé en mémoire, à n'importe quelle vitesse (avant/arrière),
// avec boucle A/B, tape stop, scratch au doigt lissé,
// et bascule instantanée vers un autre son (fondu de 12 ms, sans coupure).
// Même logique que la version web (scratch-worklet.js), mais en Swift.
// Les échantillons appartiennent à Deck (classe PCM) : ce moteur ne libère jamais de mémoire.
import Foundation
import os

final class DeckCore {
    private(set) var L: UnsafeMutablePointer<Float>
    private(set) var R: UnsafeMutablePointer<Float>
    private(set) var frames: Int
    let sr: Double

    // État partagé avec l'interface (lectures/écritures simples)
    var pos: Double = 0              // position en échantillons
    var v: Double = 0                // vitesse actuelle (1 = normal, négatif = à l'envers)
    var playing = false
    var speed: Double = 1
    private(set) var loopA: Double = -1, loopB: Double = -1
    var vmax: Double = 1.9           // vitesse max au doigt / au lancer
    var smooth: Double = 0.05        // lissage du scratch (secondes)
    var tapeStop: Double = 0.26      // durée de l'arrêt « bande »
    var gain: Float = 1
    var reachedEnd = false

    enum Mode { case play, hold, follow, spin }
    private(set) var mode: Mode = .play

    /// Bascule vers un autre son. Nouvelle position = dt + (pos − df) × k (en échantillons) ;
    /// k = 0 → position absolue `off`.
    struct Swap {
        let L: UnsafeMutablePointer<Float>, R: UnsafeMutablePointer<Float>, frames: Int
        let k: Double, off: Double, df: Double, dt: Double
        let la: Double, lb: Double
    }

    // Boîte aux lettres : messages de l'interface, lus au début de chaque bloc audio
    private enum Msg { case hold, points([(Double, Double)]), release(Double), seek(Double), loop(Double, Double), swap(Swap) }
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var inbox: [Msg] = []
    private var work: [Msg] = []

    // Suivi du doigt
    private var qT: [Double] = [], qP: [Double] = []
    private var qi = 0
    private var clk: Double = 0, latest: Double = 0
    private var s0 = 0.0, s1 = 0.0, s2 = 0.0
    private var anchor = 0.0
    private let D = 0.035
    private var glideV = 0.0, glideN = 0

    // Fondu entre l'ancien et le nouveau son
    private var oL: UnsafeMutablePointer<Float>?, oR: UnsafeMutablePointer<Float>?
    private var oFrames = 0, oPos = 0.0, fadeN = 0
    private let fadeLen: Int

    // Anti-continu (évite les « pops » quand le disque est immobile sous le doigt)
    private var hxL: Float = 0, hyL: Float = 0, hxR: Float = 0, hyR: Float = 0

    init(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int, sampleRate: Double) {
        L = left; R = right; self.frames = frames; sr = sampleRate
        fadeLen = max(64, Int(sampleRate * 0.012))
        lock = .allocate(capacity: 1); lock.initialize(to: os_unfair_lock())
        qT.reserveCapacity(512); qP.reserveCapacity(512); inbox.reserveCapacity(64); work.reserveCapacity(64)
    }
    deinit { lock.deallocate() }

    private func post(_ m: Msg) { os_unfair_lock_lock(lock); inbox.append(m); os_unfair_lock_unlock(lock) }

    // ---- Appels depuis l'interface
    func touchDown() { post(.hold) }
    /// points : (instant du doigt en secondes, rotation depuis le toucher en secondes de son)
    func fingerMoved(_ pts: [(Double, Double)]) { if !pts.isEmpty { post(.points(pts)) } }
    func release(_ v0: Double) { post(.release(v0)) }
    func seek(_ seconds: Double) { post(.seek(seconds)) }
    func setLoop(_ a: Double, _ b: Double) { post(.loop(a, b)) }
    func swap(_ w: Swap) { post(.swap(w)) }

    var time: Double { pos / sr }
    var duration: Double { Double(frames) / sr }
    var scratching: Bool { mode == .hold || mode == .follow }

    private func ks() -> Double { smooth <= 0 ? 1 : 1 - exp(-1 / (sr * smooth / 3)) }

    private func processInbox() {
        os_unfair_lock_lock(lock)
        swapLists()
        os_unfair_lock_unlock(lock)
        for m in work {
            switch m {
            case .hold:
                mode = .hold
            case .points(let pts):
                if mode != .follow {
                    let k = ks()
                    anchor = pos - pts[0].1 * sr
                    mode = .follow
                    qT.removeAll(keepingCapacity: true); qP.removeAll(keepingCapacity: true); qi = 0
                    clk = pts[0].0 - D
                    s2 = pos; s1 = pos + v / k; s0 = s1 + v / k      // on part avec la vitesse du moment
                }
                for (t, d) in pts where qT.isEmpty || t > qT[qT.count - 1] {
                    qT.append(t); qP.append(anchor + d * sr)
                }
                if qT.count > 256 {
                    let cut = qT.count - 128
                    qT.removeFirst(cut); qP.removeFirst(cut); qi = max(0, qi - cut)
                }
                latest = qT.last ?? latest
            case .release(let v0):
                let target = max(-vmax, min(vmax, v0))
                if mode == .follow { glideV = target; glideN = Int(0.04 * sr) }
                else { v = target; glideN = 0 }
                mode = .spin
            case .seek(let s):
                pos = max(0, min(Double(frames - 2), s * sr))
                if mode != .play { mode = .play }
                reachedEnd = false
            case .loop(let a, let b):
                loopA = a; loopB = b
            case .swap(let w):
                oL = L; oR = R; oFrames = frames; oPos = pos; fadeN = fadeLen
                var np: Double
                if w.k > 0 { np = pos < w.df ? min(pos, w.dt) : w.dt + (pos - w.df) * w.k }
                else { np = w.off }
                L = w.L; R = w.R; frames = w.frames
                loopA = w.la; loopB = w.lb
                if loopB > loopA, loopA >= 0, np >= loopB { np = loopA + fmod(np - loopA, loopB - loopA) }
                np = max(0, min(Double(frames - 2), np))
                let delta = np - pos
                pos = np
                if mode == .follow {        // on scratche pendant la bascule : le doigt garde la main
                    anchor += delta; s0 += delta; s1 += delta; s2 += delta
                    for i in qP.indices { qP[i] += delta }
                }
                reachedEnd = false
            }
        }
        work.removeAll(keepingCapacity: true)
    }
    private func swapLists() { let t = inbox; inbox = work; work = t }

    /// Appelé par le système audio pour remplir `n` échantillons
    func render(_ n: Int, _ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>) {
        processInbox()
        let L = self.L, R = self.R
        let dt = 1 / sr
        let kStart = 1 - exp(-1 / (sr * 0.03))
        let kStop = 1 - exp(-1 / (sr * max(0.02, tapeStop)))
        let kSpin = 1 - exp(-1 / (sr * 0.35))
        let k = ks()
        let last = Double(frames - 2)
        let fadeK = 1 / Float(fadeLen)
        if mode == .follow, latest - clk > 4 * D { clk = latest - D }   // trop de retard : on rattrape

        for i in 0..<n {
            switch mode {
            case .play:
                let tv = playing ? speed : 0
                v += (tv - v) * (abs(tv) > abs(v) ? kStart : kStop)
                pos += v
            case .hold:
                v += (0 - v) * kStop
                pos += v
            case .follow:
                clk += dt
                var tgt = s2
                let c = qT.count
                if c > 0 {
                    if clk <= qT[0] { tgt = qP[0] }
                    else {
                        while qi < c - 2 && qT[qi + 1] <= clk { qi += 1 }
                        let b = qi + 1
                        if b >= c || clk >= qT[b] { tgt = qP[min(b, c - 1)] }
                        else {
                            let f = (clk - qT[qi]) / (qT[b] - qT[qi])
                            tgt = qP[qi] + (qP[b] - qP[qi]) * f
                        }
                    }
                }
                s0 += (tgt - s0) * k; s1 += (s0 - s1) * k; s2 += (s1 - s2) * k
                var st = s2 - pos
                st = max(-vmax, min(vmax, st))
                v = st; pos += st
            case .spin:
                if glideN > 0 { v += (glideV - v) / Double(glideN); glideN -= 1 }
                else {
                    let tv = playing ? speed : 0
                    v += (tv - v) * (playing ? kSpin : kStop * 0.5)
                    if abs(v - tv) < 0.002 { v = tv; mode = .play }
                }
                v = max(-vmax, min(vmax, v))
                pos += v
            }
            // boucle A/B
            if mode != .follow, loopB > loopA, loopA >= 0, v > 0, pos >= loopB { pos -= (loopB - loopA) }
            if pos < 0 { pos = 0; if mode != .follow { v = 0 } }
            if pos > last {
                pos = last
                if mode == .play && playing { playing = false; reachedEnd = true }
                if mode != .follow { v = 0 }
            }
            // lecture interpolée
            let p = Int(pos), f = Float(pos - Double(p))
            var l = L[p] + (L[p + 1] - L[p]) * f
            var r = R[p] + (R[p + 1] - R[p]) * f
            // fondu depuis l'ancien son (bascule de version)
            if fadeN > 0, let OL = oL, let OR = oR {
                oPos = max(0, min(Double(oFrames - 2), oPos + v))
                let q = Int(oPos), g = Float(oPos - Double(q))
                let ol = OL[q] + (OL[q + 1] - OL[q]) * g
                let or = OR[q] + (OR[q + 1] - OR[q]) * g
                let w = Float(fadeN) * fadeK
                l = l * (1 - w) + ol * w
                r = r * (1 - w) + or * w
                fadeN -= 1
                if fadeN == 0 { oL = nil; oR = nil }
            }
            // anti-continu ~10 Hz
            let yl = l - hxL + 0.9986 * hyL; hxL = l; hyL = yl; l = yl
            let yr = r - hxR + 0.9986 * hyR; hxR = r; hyR = yr; r = yr
            outL[i] = l * gain
            outR[i] = r * gain
        }
    }
}
