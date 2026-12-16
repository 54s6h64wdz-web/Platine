// Moteur audio temps réel de Platine (natif).
// Lit un son déjà décodé en mémoire, à n'importe quelle vitesse (avant/arrière),
// avec boucle (queue de reverb recollée), tape stop, scratch au doigt lissé, plateau lourd,
// et bascule instantanée vers un autre son (fondu de 12 ms, sans coupure).
// Même physique que la version web (scratch-worklet.js).
// Les échantillons appartiennent à Deck (classe PCM) : ce moteur ne libère jamais de mémoire.
import Foundation
import os

/// Réglages de la platine (Paramètres → Platine), mêmes valeurs par défaut que la V1
struct DiscConfig: Codable, Equatable {
    var cap: Double = 1.9        // vitesse max du disque (×)
    var fling: Double = 0.4      // sensibilité du disque
    var smooth: Double = 0.05    // lissage du scratch (s)
    var tapeStop: Double = 0.26  // tape stop (s)
    var torque: Double = 3       // retour au tempo (×/s)
    var brake: Double = 3        // freinage en pause (×/s)
    var ease: Double = 0         // arrivée en douceur (s)
}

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
    private var tailF = 0            // queue recollée au début de la boucle (échantillons, 0 = coupée)
    private var tailOn = false       // la queue ne s'entend qu'après un vrai retour de B vers A (pas au lancement)
    var cfg = DiscConfig()
    var gain: Float = 1
    var reachedEnd = false
    private var lastSpeed: Double = 1, gliding = false   // changement de vitesse en cours : courbe douce
    /// nouveau morceau (ou reparti du début) : il démarre d'un coup, sans tape start ; le tape start reste pour une reprise après pause
    var snap = false

    enum Mode { case play, hold, follow, spin }
    private(set) var mode: Mode = .play

    /// Bascule vers un autre son. Nouvelle position = dt + (pos − df) × k (en échantillons) ;
    /// k = 0 → position absolue `off`.
    struct Swap {
        let L: UnsafeMutablePointer<Float>, R: UnsafeMutablePointer<Float>, frames: Int
        let k: Double, off: Double, df: Double, dt: Double
        let loop: Loop
    }
    struct Loop { var a: Double = -1, b: Double = -1, tail: Int = 0 }

    // Boîte aux lettres : messages de l'interface, lus au début de chaque bloc audio
    private enum Msg { case hold, points([(Double, Double)]), release(Double), seek(Double), loop(Loop), swap(Swap), mute(Int, Double) }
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
    func setLoop(_ l: Loop) { post(.loop(l)) }
    func swap(_ w: Swap) { post(.swap(w)) }
    /// Mute : 0 = coupé, 1 = jusqu'à la position `until` (échantillons, mesure suivante), 2 = tenu
    func mute(_ mode: Int, until: Double = 0) { post(.mute(mode, until)) }
    /// Le mute est-il encore actif (lu par l'interface)
    var muteActive: Bool { muteMode != 0 }
    private var muteMode = 0, muteTarget = 0.0, mg: Float = 1

    // Instant de la fin du dernier bloc audio : entre deux blocs (~10 ms), l'écran extrapole
    // la position pour que le disque et la forme d'onde avancent sans à-coups à 120 images/s
    private var hostT: UInt64 = 0
    private var hostPos: Double = 0, hostV: Double = 0
    private static let tick: Double = { var i = mach_timebase_info_data_t(); mach_timebase_info(&i); return Double(i.numer) / Double(i.denom) / 1e9 }()
    var time: Double {
        let h = hostT
        guard h != 0 else { return pos / sr }
        let now = mach_absolute_time()
        let dt = now > h ? min(0.05, Double(now - h) * Self.tick) : 0
        var p = hostPos + hostV * dt * sr
        if loopB > loopA, loopA >= 0, mode != .follow {
            if hostV > 0, hostPos < loopB, p >= loopB { p -= loopB - loopA }
            else if hostV < 0, hostPos >= loopA, p < loopA { p += loopB - loopA }
        }
        return max(0, min(Double(frames - 2), p)) / sr
    }
    var duration: Double { Double(frames) / sr }
    var scratching: Bool { mode == .hold || mode == .follow }

    private func ks() -> Double { cfg.smooth <= 0 ? 1 : 1 - exp(-1 / (sr * cfg.smooth / 3)) }

    private func processInbox() {
        os_unfair_lock_lock(lock)
        let t = inbox; inbox = work; work = t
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
                let target = max(-cfg.cap, min(cfg.cap, v0))
                if mode == .follow { glideV = target; glideN = Int(0.04 * sr) }
                else { v = target; glideN = 0 }
                mode = .spin
            case .seek(let s):
                pos = max(0, min(Double(frames - 2), s * sr)); hostPos = pos
                tailOn = false
                if mode != .play { mode = .play }
                reachedEnd = false
            case .loop(let l):
                if l.a != loopA { tailOn = false }
                loopA = l.a; loopB = l.b; tailF = l.tail
            case .mute(let m, let u):
                muteMode = m; muteTarget = u
            case .swap(let w):
                oL = L; oR = R; oFrames = frames; oPos = pos; fadeN = fadeLen
                let inside = loopB > loopA && loopA >= 0 && pos >= loopA && pos <= loopB
                var np: Double
                if w.k > 0 { np = pos < w.df ? min(pos, w.dt) : w.dt + (pos - w.df) * w.k }
                else { np = w.off }
                L = w.L; R = w.R; frames = w.frames
                loopA = w.loop.a; loopB = w.loop.b; tailF = w.loop.tail
                if inside || w.k == 0, loopB > loopA, loopA >= 0, np >= loopB { np = loopA + fmod(np - loopA, loopB - loopA) }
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

    /// Appelé par le système audio pour remplir `n` échantillons
    func render(_ n: Int, _ outL: UnsafeMutablePointer<Float>, _ outR: UnsafeMutablePointer<Float>) {
        processInbox()
        let L = self.L, R = self.R
        let dt = 1 / sr
        let C = cfg
        let kStart = 1 - exp(-1 / (sr * 0.03))
        let kStop = 1 - exp(-1 / (sr * max(0.02, C.tapeStop * 0.4)))
        let brakeHold = 1 / (max(0.03, C.tapeStop) * sr)            // tape stop : ×1 → 0 en `tapeStop` s
        let near = 0.18, kEase = 1 - exp(-1 / (sr * max(0.02, C.ease)))
        // vitesse changée pendant la lecture (− / + du lecteur) : le disque ralentit ou accélère en ~0,4 s
        let kGlide = 1 - exp(-1 / (sr * 0.13))
        if speed != lastSpeed {
            if (speed < 0) != (lastSpeed < 0) {
                // Reverse : demi-tour immédiat, à la même vitesse (pas de courbe)
                if playing && v != 0 && mode == .play { v = speed }
                gliding = false
            } else if playing && v != 0 && mode == .play { gliding = true }
            lastSpeed = speed
        }
        let k = ks()
        let vmax = C.cap
        let last = Double(frames - 2)
        let fadeK = 1 / Float(fadeLen)
        let la = loopA, lb = loopB, hasLoop = lb > la && la >= 0
        let tail = tailF, cutFade = max(1.0, 0.004 * sr)
        if mode == .follow, latest - clk > 4 * D { clk = latest - D }   // trop de retard : on rattrape
        let muteStep = Float(1 / (sr * 0.006))        // fondu de 6 ms à la coupure et au retour du son (pas de clic)

        for i in 0..<n {
            let prev = pos
            switch mode {
            case .play:
                let tv = playing ? speed : 0
                if snap && tv != 0 { v = tv; snap = false; gliding = false }
                if gliding && (tv == 0 || abs(tv - v) < 1e-5) { gliding = false }
                v += (tv - v) * (gliding ? kGlide : abs(tv) > abs(v) ? kStart : kStop)
                pos += v
            case .hold:                                   // tape stop (décélération régulière)
                v = abs(v) <= brakeHold ? 0 : v - brakeHold * (v > 0 ? 1 : -1)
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
                    // plateau lourd : le moteur (couple limité) ramène le disque à la vitesse réglée
                    let tv = playing ? speed : 0
                    let acc = (tv == 0 ? C.brake : C.torque) / sr
                    let diff = tv - v
                    if abs(diff) > near { v += diff > 0 ? acc : -acc } else { v += diff * kEase }
                    if tv == 0 && abs(v) < 0.003 { v = 0 }
                    if abs(v - tv) < 0.0005 { v = tv; mode = .play }
                }
                v = max(-vmax, min(vmax, v))
                pos += v
            }
            // boucle : on ne saute que si on la traverse (placé après la boucle, le son continue)
            var wrapped = false
            if hasLoop && mode != .follow {
                if v > 0, prev < lb, pos >= lb { pos -= (lb - la); wrapped = true; tailOn = true }
                else if v < 0, prev >= la, pos < la { pos += (lb - la); wrapped = true; tailOn = false }
            }
            // mute jusqu'à la mesure suivante (ou retour au début de la boucle)
            if muteMode == 1 && (wrapped || (v >= 0 ? pos >= muteTarget : pos <= muteTarget)) { muteMode = 0 }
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
            if hasLoop {
                let j = pos - la
                if tail > 0 {
                    // queue de reverb recollée au début de la boucle, en fondu
                    if !(j >= 0 && j < Double(tail)) { tailOn = false }
                    else if tailOn {
                        let q = pos - la + lb, qi = Int(q)
                        if qi + 1 < frames {
                            let g = Float(0.5 + 0.5 * cos(Double.pi * j / Double(tail)))
                            let qf = Float(q - Double(qi))
                            l += (L[qi] + (L[qi + 1] - L[qi]) * qf) * g
                            r += (R[qi] + (R[qi + 1] - R[qi]) * qf) * g
                        }
                    }
                } else {
                    // coupe propre juste avant la fin de la boucle
                    let e = lb - pos
                    if e >= 0 && e < cutFade { let g = Float(e / cutFade); l *= g; r *= g }
                }
            }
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
            if muteMode == 0 { if mg < 1 { mg = min(1, mg + muteStep) } } else if mg > 0 { mg = max(0, mg - muteStep) }
            outL[i] = l * gain * mg
            outR[i] = r * gain * mg
        }
        hostPos = pos; hostV = v; hostT = mach_absolute_time()
    }
}
