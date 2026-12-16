// La platine : charge un son, le décode, le joue via le moteur temps réel (DeckCore),
// garde les réglages de chaque son (vitesse enregistrée, volume, loop, downbeat, BPM).
// Les autres versions du projet en cours sont décodées d'avance en mémoire :
// passer de l'une à l'autre est instantané, à la même mesure, sans coupure.
// Le comportement suit la V1 (index.html) : loop en mesures, A/B calés sur la mesure,
// downbeat en deux temps, normalisation, détection du tempo.
import Foundation
import AVFoundation
import CoreAudio
import MediaPlayer
import UIKit
import Combine

struct SavedSpeed: Codable, Equatable { var rate: Double; var reverse: Bool; var tempo: Bool }

/// Réglages mémorisés pour chaque son
struct TrackSettings: Codable, Equatable {
    var rate: Double = 1
    var tempo = false            // false = Varispeed (vitesse + hauteur), true = Tempo (hauteur gardée)
    var reverse = false
    var savedSpeed: SavedSpeed?  // « Enregistrer pour ce son » ; sinon chaque lancement repart à 100 %
    var gainDb: Double?          // réglage manuel ; nil = normalisation auto (Paramètres)
    var loopOn = false
    var loopSet: Bool?           // true = choisi à la main (sinon : loop dès que le BPM est connu)
    var downbeat: Double = 0     // début de la 1re mesure
    var manualDown: Bool?        // nil = selon Paramètres (début du fichier ou détection)
    var bars: Int?
    var manualBars: Bool?
    var wrap: Bool?              // queue de reverb recollée (nil = oui)
    var a: Double?               // boucle libre (sans BPM)
    var b: Double?
    var bpm: Double?             // BPM tapé à la main
    var bpmAuto: Double?         // BPM détecté (0 = introuvable)
    var marks: [Mark]?           // marqueurs posés sur la forme d'onde (couplet, refrain…)
}

/// Marqueur d'une version : un moment du son et un nom
struct Mark: Codable, Equatable, Hashable {
    var t: Double
    var name: String
    /// Noms proposés : ceux déjà utilisés (les plus récents d'abord), puis les classiques
    static let presets = ["Intro", "Couplet", "Refrain", "Pré-refrain", "Pont", "Drop", "Break", "Outro"]
    static var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: "platine.native.markNames") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(12)), forKey: "platine.native.markNames") }
    }
    static var suggestions: [String] {
        var out: [String] = []
        for n in recent + presets where !out.contains(where: { $0.lowercased() == n.lowercased() }) { out.append(n) }
        return out
    }
}

enum RepeatMode: String { case off, all, one }

/// Un son décodé en mémoire (gauche / droite en Float), libéré quand plus personne ne le garde
final class PCM {
    let L: UnsafeMutablePointer<Float>, R: UnsafeMutablePointer<Float>
    let frames: Int, sr: Double, peaks: [Float], peakDb: Double
    lazy var env: [Float] = Analysis.envelope(self)
    init(L: UnsafeMutablePointer<Float>, R: UnsafeMutablePointer<Float>, frames: Int, sr: Double, peaks: [Float], peakDb: Double) {
        self.L = L; self.R = R; self.frames = frames; self.sr = sr; self.peaks = peaks; self.peakDb = peakDb
    }
    var bytes: Int { frames * 8 }
    var duration: Double { Double(frames) / sr }
    deinit { L.deallocate(); R.deallocate() }
}

/// Boucle calculée pour le son en cours
struct LoopInfo: Equatable { var start: Double; var end: Double; var bars: Int; var maxBars: Int; var tail: Int }

final class Deck: ObservableObject {
    static let shared = Deck()

    private let engine = AVAudioEngine()
    /// Banc de mesure : le moteur tourne normalement mais sans son
    var benchSilent = false { didSet { engine.mainMixerNode.outputVolume = benchSilent ? 0 : 1 } }
    private let pitch = AVAudioUnitTimePitch()
    private var node: AVAudioSourceNode?
    private(set) var core: DeckCore?
    private let prefs = Prefs.shared
    private var bag = Set<AnyCancellable>()

    @Published var track: Track?
    @Published var queue: [Track] = []
    @Published var peaks: [Float] = []
    @Published var loading = false
    @Published var isPlaying = false
    @Published var cover: UIImage?
    @Published var error: String?
    @Published var s = TrackSettings() { didSet { if !quiet { apply() }; save() } }
    @Published var repeatMode: RepeatMode = .off
    @Published private(set) var loopInfo: LoopInfo?
    @Published var dbCand: Double?               // downbeat en cours de choix
    @Published var toast: String?
    @Published var analyzing = false
    /// Mute : un toucher coupe jusqu'à la mesure suivante, deux touchers rapides le tiennent
    enum Mute: Equatable { case off, timed(from: Double, to: Double), held(from: Double) }
    var muteHeld: Bool { if case .held = mute { return true }; return false }
    /// Zone muette sur la forme d'onde (début, fin) en secondes ; fin = .infinity si le mute est tenu
    var muteZone: (Double, Double)? {
        switch mute {
        case .off: return nil
        case .timed(let a, let b): return core?.muteActive == true ? (min(a, b), max(a, b)) : nil
        case .held(let a): return signedSpeed >= 0 ? (a, .infinity) : (-.infinity, a)
        }
    }
    @Published var mute: Mute = .off
    /// Quelque chose bouge à l'écran (lecture, scratch, ralenti du plateau, zoom…) : sinon les animations
    /// du lecteur s'arrêtent (disque, forme d'onde, temps) et l'iPhone ne redessine plus rien pour rien
    @Published private(set) var animating = false
    private var lastTickTime = -1.0
    private var uiUntil = Date.distantPast
    /// Réveille les animations pour au moins `s` secondes
    func kickUI(_ s: Double = 0.6) {
        uiUntil = max(uiUntil, Date().addingTimeInterval(s))
        if !animating { animating = true }
    }
    private var lastMuteTap: Date?

    private var quiet = false
    private var loadID = 0
    private var ticker: Timer?
    private var toastID = 0

    // Mémoire des sons décodés
    private var pcm: PCM?                                // son en cours
    /// Son décodé en cours (export vidéo)
    var currentPCM: PCM? { pcm }
    private var cache: [String: PCM] = [:]
    private var lru: [String] = []
    private var retired: [(PCM, Date)] = []              // gardés 2 s le temps du fondu
    private var waiters: [String: [(Result<PCM, Error>) -> Void]] = [:]
    private var prefetchList: [Track] = []
    private var prefetching = false
    private static let cacheCap = 650 * 1024 * 1024

    var time: Double { core?.time ?? 0 }
    var signedSpeed: Double { core?.speed ?? 1 }
    var duration: Double { pcm?.duration ?? (track?.duration ?? 0) }
    var scratching: Bool { core?.scratching ?? false }
    /// BPM : tapé à la main, sinon lu dans le nom du son, sinon détecté,
    /// sinon (détection éteinte ou ratée) celui des autres versions du projet
    var bpm: Double? {
        if let b = s.bpm { return b }
        if let t = track, let b = t.bpm, !t.bpmInherited { return b }
        if let b = detectedBpm { return b }
        return track?.bpm
    }
    private var detectedBpm: Double? { prefs.autoBpm ? s.bpmAuto.flatMap { $0 >= 40 && $0 <= 250 ? $0 : nil } : nil }
    var bpmIsAuto: Bool { s.bpm == nil && (track?.bpm == nil || track?.bpmInherited == true) && bpm != nil }
    var bar: Double? { bpm.map { 240 / $0 } }
    /// Grille des mesures : début (ramené avant 0) et durée d'une mesure
    var grid: (start: Double, bar: Double)? {
        guard let bar else { return nil }
        let st = dbCand ?? s.downbeat
        return (st - floor(st / bar + 1e-3) * bar, bar)
    }
    /// Boucle active (début, fin) en secondes
    var loopRange: (Double, Double)? {
        if bpm != nil { return loopInfo.map { ($0.start, $0.end) } }
        if let a = s.a, let b = s.b, b > a + 0.05 { return (a, b) }
        return nil
    }
    var gainDb: Double { s.gainDb ?? autoGainDb }
    var autoGainDb: Double { prefs.autoNorm ? normGainDb : 0 }
    var normGainDb: Double {
        guard let p = pcm, p.peakDb.isFinite else { return 0 }
        return max(-24, min(12, ((-0.3 - p.peakDb) * 2).rounded() / 2))
    }

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        // blocs audio de ~5 ms (au lieu de ~20) : mute, scratch et boutons s'entendent plus vite
        try? AVAudioSession.sharedInstance().setPreferredIOBufferDuration(0.005)
        try? AVAudioSession.sharedInstance().setActive(true)
        engine.attach(pitch)
        engine.connect(pitch, to: engine.mainMixerNode, format: nil)
        pitch.bypass = true
        setupRemote()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tick() }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.cache = self.cache.filter { $0.value === self.pcm }
            self.lru = Array(self.cache.keys)
            self.prefetchList = []
        }
        prefs.$disc.sink { [weak self] d in self?.core?.cfg = d }.store(in: &bag)
        prefs.$autoNorm.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.apply() } }.store(in: &bag)
    }

    func say(_ msg: String, _ seconds: Double = 2.2) {
        toastID += 1
        let id = toastID
        toast = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in if self?.toastID == id { self?.toast = nil } }
    }

    // MARK: réglages
    private static func settingsKey(_ t: Track) -> String { "platine.native.s." + t.id }
    private func save() {
        guard let t = track, let d = try? JSONEncoder().encode(s) else { return }
        UserDefaults.standard.set(d, forKey: Self.settingsKey(t))
    }
    static func stored(_ t: Track) -> TrackSettings {
        guard let d = UserDefaults.standard.data(forKey: settingsKey(t)), let v = try? JSONDecoder().decode(TrackSettings.self, from: d) else { return TrackSettings() }
        return v
    }
    /// Réglages au lancement d'un son : vitesse enregistrée (sinon 100 %), le reste mémorisé
    private func settings(for t: Track) -> TrackSettings {
        var n = Self.stored(t)
        n.rate = n.savedSpeed?.rate ?? 1
        n.reverse = n.savedSpeed?.reverse ?? false
        n.tempo = n.savedSpeed?.tempo ?? false
        if n.manualDown == nil { n.manualDown = prefs.downDefault != "auto" }
        return n
    }
    private func apply() {
        guard let c = core else { return }
        let r = max(0.25, s.rate)
        if s.tempo {
            c.speed = s.reverse ? -1 : 1
            pitch.rate = Float(r); pitch.pitch = 0; pitch.bypass = abs(r - 1) < 0.001
        } else {
            c.speed = s.reverse ? -r : r
            pitch.bypass = true
        }
        c.gain = Float(pow(10, gainDb / 20))
        c.cfg = prefs.disc
        c.setLoop(coreLoop(c.sr))
    }
    private func coreLoop(_ sr: Double) -> DeckCore.Loop {
        if bpm != nil, let L = loopInfo { return .init(a: L.start * sr, b: L.end * sr, tail: L.tail) }
        if let (a, b) = loopRange { return .init(a: a * sr, b: b * sr, tail: 0) }
        return .init()
    }

    /// Recalcule la boucle (comme applyLoop() de la V1)
    private func computeLoop(_ p: PCM? = nil) {
        guard let p = p ?? pcm else { loopInfo = nil; return }
        var n = s
        if n.loopSet != true && prefs.loopDefault && bpm != nil { n.loopOn = true }   // l'app est pensée pour la loop
        guard n.loopOn, let bpm else {
            if n != s { quiet = true; s = n; quiet = false }
            loopInfo = nil; return
        }
        let fit = Analysis.analyzeLoop(p, env: p.env, bpm: bpm, fixedDown: n.manualDown == false ? nil : n.downbeat)
        n.downbeat = fit.downbeat
        let bars = n.manualBars == true ? max(1, min(fit.maxBars, n.bars ?? fit.bars)) : fit.bars
        n.bars = bars
        let sr = p.sr
        let d = Int((fit.downbeat * sr).rounded())
        let end = min(p.frames, d + Int((Double(bars) * 240 / bpm * sr).rounded()))
        let wrap = (n.wrap ?? true) && bars >= fit.bars
        let tail = wrap ? Analysis.tailLength(p, start: d, end: end, bpm: bpm) : 0
        if n != s { quiet = true; s = n; quiet = false }
        loopInfo = LoopInfo(start: Double(d) / sr, end: Double(end) / sr, bars: bars, maxBars: fit.maxBars, tail: tail)
    }
    private func refreshLoop() { computeLoop(); apply() }

    // MARK: mémoire
    private func store(_ id: String, _ p: PCM) {
        cache[id] = p
        touch(id)
        var total = cache.values.reduce(0) { $0 + $1.bytes }
        var i = 0
        while total > Self.cacheCap && i < lru.count {
            let k = lru[i]
            if let v = cache[k], v !== pcm, k != id { total -= v.bytes; cache[k] = nil; lru.remove(at: i) } else { i += 1 }
        }
    }
    private func touch(_ id: String) { lru.removeAll { $0 == id }; lru.append(id) }

    /// Donne le son décodé (tout de suite s'il est déjà en mémoire)
    private func fetch(_ t: Track, urgent: Bool, _ done: @escaping (Result<PCM, Error>) -> Void) {
        if let p = cache[t.id] { touch(t.id); done(.success(p)); return }
        if waiters[t.id] != nil { waiters[t.id]!.append(done); return }
        waiters[t.id] = [done]
        DispatchQueue.global(qos: urgent ? .userInitiated : .utility).async {
            let r = Self.decode(t.url)
            if case .success(let p) = r { _ = p.env }          // enveloppe calculée hors de l'écran
            DispatchQueue.main.async {
                if case .success(let p) = r { self.store(t.id, p) }
                for w in self.waiters.removeValue(forKey: t.id) ?? [] { w(r) }
            }
        }
    }

    /// Décode d'avance les autres versions du projet (et le son suivant), une à la fois
    private func schedulePrefetch(_ t: Track) {
        var list = Library.shared.project(of: t)?.list.filter { $0 != t } ?? []
        if let i = queue.firstIndex(where: { $0 == t || (Library.shared.project(of: $0)?.list.contains(t) ?? false) }), i + 1 < queue.count {
            list.append(queue[i + 1])
        }
        prefetchList = Array(list.filter { cache[$0.id] == nil && ($0.duration ?? 0) < 420 && !$0.cloud }.prefix(7))
        prefetchNext()
    }
    private func prefetchNext() {
        guard !prefetching, !prefetchList.isEmpty else { return }
        let t = prefetchList.removeFirst()
        if cache[t.id] != nil { prefetchNext(); return }
        prefetching = true
        fetch(t, urgent: false) { [weak self] _ in self?.prefetching = false; self?.prefetchNext() }
    }

    // MARK: chargement
    func load(_ t: Track, in list: [Track], autoplay: Bool = true, at position: Double? = nil) {
        if !list.isEmpty { queue = list }
        loadID += 1
        let id = loadID
        error = nil
        dbCand = nil
        if cache[t.id] == nil {
            loading = true
            if core == nil { commit(t, keep: nil, peaks: []) }       // premier son : on affiche tout de suite le titre
        }
        fetch(t, urgent: true) { [weak self] r in
            guard let self, id == self.loadID else { return }
            self.loading = false
            switch r {
            case .failure(let e): self.error = "Lecture impossible : \(e.localizedDescription)"
            case .success(let p):
                self.commit(t, keep: nil, peaks: p.peaks)
                self.present(p, autoplay: autoplay, map: .at(position ?? 0))
            }
        }
    }

    /// Autre version du même projet, à la même mesure, sans coupure (comme dans la V1)
    func switchVersion(_ t: Track) {
        guard let from = track, t != from else { return }
        let bf = bpm, df = s.downbeat, keep = s
        loadID += 1
        let id = loadID
        error = nil
        dbCand = nil
        if cache[t.id] == nil { loading = true }
        // l'ancienne version continue de jouer pendant le décodage
        fetch(t, urgent: true) { [weak self] r in
            guard let self, id == self.loadID else { return }
            self.loading = false
            switch r {
            case .failure(let e): self.error = "Lecture impossible : \(e.localizedDescription)"
            case .success(let p):
                self.commit(t, keep: keep, peaks: p.peaks)
                self.present(p, autoplay: nil, map: .bars(k: 0, df: df, dt: 0, bf: bf))
            }
        }
    }

    private enum Map { case at(Double), bars(k: Double, df: Double, dt: Double, bf: Double?) }

    /// Le son devient le son en cours (titre, réglages, pochette, waveform)
    private func commit(_ t: Track, keep: TrackSettings?, peaks: [Float]) {
        track = t
        var ns = settings(for: t)
        if let k = keep { ns.rate = k.rate; ns.tempo = k.tempo; ns.reverse = k.reverse }   // bascule de version : même vitesse
        quiet = true; s = ns; quiet = false
        loopInfo = nil
        self.peaks = peaks
        let u = t.coverURL ?? Library.shared.project(of: t)?.cover
        if u != coverURL || (u != nil && cover == nil) {         // même pochette (versions d'un projet) : on ne touche à rien
            coverURL = u
            cover = u.flatMap { Self.loadImage($0) }
        }
    }
    private var coverURL: URL?
    /// Infos du son modifiées (titre, BPM…) : on reprend la version à jour de la bibliothèque
    func refreshTrack() {
        guard let t = track, let n = Library.shared.tracks.first(where: { $0.id == t.id }) else { return }
        track = n
        refreshLoop(); updateNowPlaying()
    }
    /// La pochette du projet a changé (choisie dans Modifier)
    func reloadCover() {
        guard let t = track else { return }
        let u = Library.shared.coverURL(for: t)
        coverURL = u
        cover = u.flatMap { Self.loadImage($0) }
    }

    /// Envoie le son au moteur : bascule en fondu si possible, sinon nouveau moteur
    private func present(_ p: PCM, autoplay: Bool?, map: Map) {
        if case .timed = mute { mute = .off; core?.mute(0) }
        let old = pcm
        if let o = old, o !== p { retired.append((o, Date())) }
        pcm = p
        computeLoop(p)
        // position d'arrivée : même mesure (versions) ou temps donné
        var k = 0.0, off = 0.0, df = 0.0, dt = 0.0
        switch map {
        case .at(let x): off = x
        case .bars(_, let a, _, let bf):
            if let bf, let bt = bpm, bf > 0, bt > 0 { k = bf / bt; df = a; dt = s.downbeat } else { k = 1 }
        }
        if let c = core, c.sr == p.sr {
            let sr = p.sr
            c.reachedEnd = false
            wake()
            c.swap(.init(L: p.L, R: p.R, frames: p.frames, k: k, off: off * sr, df: df * sr, dt: dt * sr, loop: coreLoop(sr)))
            apply()
        } else {
            // première fois, ou fréquence d'échantillonnage différente : nouveau moteur
            let prevTime = core?.time ?? 0
            let was = core?.playing ?? false
            var start = k > 0 ? (prevTime < df ? min(prevTime, dt) : dt + (prevTime - df) * k) : off
            if k > 0, let L = loopRange, start >= L.1 { start = L.0 + fmod(start - L.0, L.1 - L.0) }
            let c = DeckCore(left: p.L, right: p.R, frames: p.frames, sampleRate: p.sr)
            let fmt = AVAudioFormat(standardFormatWithSampleRate: p.sr, channels: 2)!
            let newNode = Self.makeNode(core: c, format: fmt)
            if let o = node { engine.detach(o) }
            engine.attach(newNode)
            engine.connect(pitch, to: engine.mainMixerNode, format: fmt)
            engine.connect(newNode, to: pitch, format: fmt)
            node = newNode
            core = c
            apply()
            c.pos = max(0, min(Double(p.frames - 2), start * p.sr))
            if !engine.isRunning { try? engine.start() }
            if autoplay == nil && was { c.playing = true }
        }
        core?.snap = true                    // nouveau morceau ou autre version : départ net, sans tape start
        if let a = autoplay { if a { play() } else { pause() } }
        updateNowPlaying()
        if let t = track { schedulePrefetch(t); autoDetectTempo(t, p) }
    }

    /// Sons sans BPM : tempo détecté en fond (comme la V1, affiché « ≈ »)
    private func autoDetectTempo(_ t: Track, _ p: PCM) {
        // aussi pour un son dont le BPM vient seulement des autres versions du projet
        guard prefs.autoBpm, s.bpm == nil, t.bpm == nil || t.bpmInherited, s.bpmAuto == nil else { return }
        let lib = Library.shared.tracks.filter { !$0.bpmInherited }.compactMap(\.bpm)
        analyzing = true
        DispatchQueue.global(qos: .utility).async {
            let b = Analysis.detectTempo(p, lib: lib)
            DispatchQueue.main.async {
                self.analyzing = false
                if self.track == t {
                    var n = self.s; n.bpmAuto = b; self.quiet = true; self.s = n; self.quiet = false
                    self.refreshLoop()
                    if b > 0 { Tagger.shared.changed(t) }
                } else {
                    var n = Self.stored(t); n.bpmAuto = b
                    if let d = try? JSONEncoder().encode(n) { UserDefaults.standard.set(d, forKey: Self.settingsKey(t)) }
                    if b > 0 { Tagger.shared.changed(t) }
                }
            }
        }
    }

    private static func decode(_ url: URL) -> Result<PCM, Error> {
        var out: Result<PCM, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordErr: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordErr) { u in
            out = Result {
                let file = try AVAudioFile(forReading: u)
                let fmt = file.processingFormat
                let total = AVAudioFrameCount(file.length)
                guard total > 2, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: total) else { throw CocoaError(.fileReadCorruptFile) }
                try file.read(into: buf)
                let n = Int(buf.frameLength)
                guard let ch = buf.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
                let L = UnsafeMutablePointer<Float>.allocate(capacity: n + 2)
                let R = UnsafeMutablePointer<Float>.allocate(capacity: n + 2)
                L.update(from: ch[0], count: n)
                R.update(from: fmt.channelCount > 1 ? ch[1] : ch[0], count: n)
                L[n] = 0; L[n + 1] = 0; R[n] = 0; R[n + 1] = 0
                var peak: Float = 0
                for i in 0..<n { peak = max(peak, abs(L[i]), abs(R[i])) }
                let cols = max(2400, min(40000, n / 441)), step = max(1, n / cols)
                var peaks = [Float](repeating: 0, count: cols)
                var mx: Float = 0.0001
                for c in 0..<cols {
                    let a = c * step, b = min(n, a + step)
                    if a >= b { break }
                    var m: Float = 0
                    var i = a
                    while i < b { m = max(m, abs(L[i]), abs(R[i])); i += 3 }
                    peaks[c] = m; mx = max(mx, m)
                }
                peaks = peaks.map { $0 / mx }
                return PCM(L: L, R: R, frames: n, sr: fmt.sampleRate, peaks: peaks, peakDb: peak > 0 ? 20 * log10(Double(peak)) : -.infinity)
            }
        }
        if let e = coordErr { return .failure(e) }
        return out
    }

    private static func makeNode(core: DeckCore, format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, abl -> OSStatus in
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            guard let l = bufs[0].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let r = bufs.count > 1 ? (bufs[1].mData?.assumingMemoryBound(to: Float.self) ?? l) : l
            core.render(Int(frameCount), l, r)
            return noErr
        }
    }

    // MARK: commandes
    func play() {
        guard let c = core else { return }
        if c.reachedEnd || (!s.reverse && c.time >= duration - 0.05) { c.seek(loopRange?.0 ?? 0); c.snap = true }
        if !engine.isRunning { try? engine.start() }
        c.playing = true; isPlaying = true; updateNowPlaying(); kickUI()
    }
    func pause() { core?.playing = false; isPlaying = false; updateNowPlaying() }

    // MARK: enregistrement de ce qu'on entend (vidéo miroir)
    /// Le moteur reste allumé pendant un enregistrement (pas de veille après 30 s)
    private var holdAwake = false
    /// Format de ce qui sort de la platine (après vitesse, gain et mute)
    var outputFormat: AVAudioFormat { engine.mainMixerNode.outputFormat(forBus: 0) }
    /// Reçoit chaque bloc de son qui sort de la platine (`nil` = arrêter). Appelé hors du fil audio.
    func tapOutput(_ block: AVAudioNodeTapBlock?) {
        engine.mainMixerNode.removeTap(onBus: 0)
        holdAwake = block != nil
        guard let block else { return }
        if !engine.isRunning { try? engine.start() }
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 2048, format: nil, block: block)
    }
    func toggle() { isPlaying ? pause() : play() }
    func seek(_ t: Double) { wake(); core?.seek(max(0, min(duration, t))); updateNowPlaying(); kickUI() }
    /// Rallume le moteur audio s'il était en veille (les messages au moteur sont lus pendant la lecture)
    private func wake() { idleSince = nil; if core != nil && !engine.isRunning { try? engine.start() } }

    func next() { step(1) }
    func prev() { if time > 3 { seek(loopRange?.0 ?? 0); return }; step(-1) }
    /// Une autre version du même projet : à la même mesure, sans coupure (comme les pastilles) ; sinon depuis le début
    private func step(_ d: Int) {
        guard let n = neighbor(d) else { return }
        if let t = track, let p = Library.shared.project(of: t), p.list.contains(n) { switchVersion(n); if !isPlaying { play() } }
        else { load(n, in: [], autoplay: true) }
    }
    /// Son d'avant / d'après : d'abord les versions du projet (dans l'ordre choisi), puis le projet voisin de la file.
    /// En arrière, on arrive sur la dernière version du projet précédent. Si la file contient déjà chaque version
    /// (onglet Tous, dossier), on la suit telle quelle.
    private func neighbor(_ d: Int) -> Track? {
        guard let t = track else { return nil }
        let lib = Library.shared
        func versions(_ x: Track) -> [Track]? {
            guard let p = lib.project(of: x), p.list.count > 1, queue.filter({ p.list.contains($0) }).count <= 1 else { return nil }
            return p.list
        }
        if let v = versions(t), let k = v.firstIndex(of: t), v.indices.contains(k + d) { return v[k + d] }
        guard !queue.isEmpty else { return nil }
        let i = queue.firstIndex(of: t) ?? queue.firstIndex { lib.project(of: $0)?.list.contains(t) ?? false } ?? 0
        var j = i + d
        if !queue.indices.contains(j) { guard repeatMode == .all else { return nil }; j = (j + queue.count) % queue.count }
        let n = queue[j]
        if d < 0, let v = versions(n), let last = v.last { return last }
        return n
    }
    /// Pour l'écran verrouillé et CarPlay : « version 2/5 » quand le son a plusieurs versions
    private var versionInfo: String? {
        guard let t = track, let p = Library.shared.project(of: t), p.list.count > 1, let k = p.list.firstIndex(of: t) else { return nil }
        return "\(p.label(t)) · version \(k + 1)/\(p.list.count)"
    }

    // MARK: marqueurs
    var marks: [Mark] { s.marks ?? [] }
    /// Moment où poser un marqueur : le début de la mesure en cours (un appui juste avant la mesure suivante,
    /// à moins d'un tiers de temps, compte pour elle). Sans BPM : la tête de lecture
    func markTime(_ t: Double) -> Double {
        guard let g = grid else { return t }
        let v = g.start + floor((t - g.start) / g.bar + 0.08) * g.bar
        return max(0, min(duration, v))
    }
    /// Marqueur déjà posé près de ce moment (pour le modifier plutôt qu'en ajouter un)
    func mark(near t: Double, within tol: Double) -> Mark? {
        marks.filter { abs($0.t - t) <= tol }.min { abs($0.t - t) < abs($1.t - t) }
    }
    func setMark(_ name: String, at t: Double, replacing old: Mark? = nil) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        var m = marks.filter { $0 != old && abs($0.t - t) > 0.01 }
        m.append(Mark(t: old?.t ?? t, name: n))
        m.sort { $0.t < $1.t }
        quiet = true; s.marks = m; quiet = false
        Mark.recent = [n] + Mark.recent.filter { $0.lowercased() != n.lowercased() }
        kickUI()
    }
    func removeMark(_ k: Mark) {
        let m = marks.filter { $0 != k }
        quiet = true; s.marks = m.isEmpty ? nil : m; quiet = false
        kickUI()
    }

    // MARK: mute
    func muteTap() {
        guard let c = core else { return }
        let now = Date()
        let quick = lastMuteTap.map { now.timeIntervalSince($0) < 0.35 } ?? false
        lastMuteTap = now
        switch mute {
        case .timed(let a, _) where quick:
            mute = .held(from: a); c.mute(2); say("Mute tenu : touche encore pour remettre le son", 1.6)
        case .held, .timed:
            mute = .off; c.mute(0)
        case .off:
            muteUntilNextBar(c)
        }
    }
    /// Coupé jusqu'à la prochaine mesure (dans le sens de lecture)
    private func muteUntilNextBar(_ c: DeckCore) {
        let t = time, fwd = signedSpeed >= 0
        var target: Double
        if let g = grid {
            let k = (t - g.start) / g.bar
            target = g.start + (fwd ? floor(k + 1e-6) + 1 : ceil(k - 1e-6) - 1) * g.bar
            if abs(target - t) < 0.05 { target += fwd ? g.bar : -g.bar }
        } else { target = t + (fwd ? 2 : -2) }
        mute = .timed(from: t, to: target)
        wake()
        c.mute(1, until: target * c.sr)
    }
    /// Doigt posé sur le mute : le son est coupé TOUT DE SUITE (pas d'attente pour savoir si c'est un appui long).
    /// Au lever : appui court = coupé jusqu'à la mesure suivante (deux touchers rapides = tenu, toucher pendant
    /// un mute = son remis) ; appui long = le son revient à la mesure suivante.
    private enum Press { case fresh, double, cancel }
    private var press: Press = .fresh
    func mutePressBegin() {
        guard let c = core else { return }
        let quick = lastMuteTap.map { Date().timeIntervalSince($0) < 0.35 } ?? false
        switch mute {
        case .off: press = .fresh
        case .timed: press = quick ? .double : .cancel
        case .held: press = .cancel
        }
        if case .held = mute {} else { mute = .held(from: time); wake(); c.mute(2) }
    }
    func mutePressEnd(long: Bool) {
        guard let c = core else { return }
        lastMuteTap = Date()
        switch press {
        case .fresh: muteUntilNextBar(c)
        case .double: mute = .held(from: time); c.mute(2); say("Mute tenu : touche encore pour remettre le son", 1.6)
        case .cancel: if long { muteUntilNextBar(c) } else { mute = .off; c.mute(0) }
        }
        press = .fresh
    }
    /// Appui long : coupé tant que le doigt reste posé…
    func muteHoldBegin() {
        guard let c = core else { return }
        mute = .held(from: time); wake(); c.mute(2)
    }
    /// … et au lever du doigt, le son revient à la mesure suivante
    func muteHoldEnd() {
        guard let c = core else { return }
        muteUntilNextBar(c)
    }
    /// Avancement du mute minuté (0 → 1), nil quand il est fini
    var muteProgress: Double? {
        guard case .timed(let a, let b) = mute else { return nil }
        guard core?.muteActive == true else { return nil }
        let t = time
        return max(0, min(1, (t - a) / (b - a)))
    }

    // MARK: vitesse et volume
    func setRate(_ r: Double) { s.rate = max(0.5, min(1.5, r)) }
    func semitone(_ d: Int) { setRate(pow(2, (12 * log2(s.rate)).rounded() / 12 + Double(d) / 12)) }
    var speedSaved: Bool {
        guard let v = s.savedSpeed else { return false }
        return v.rate == s.rate && v.reverse == s.reverse && v.tempo == s.tempo
    }
    func saveSpeed() {
        if s.rate == 1 && !s.reverse && !s.tempo { s.savedSpeed = nil; say("Rien à enregistrer : vitesse 100 %, sans Reverse"); return }
        s.savedSpeed = SavedSpeed(rate: s.rate, reverse: s.reverse, tempo: s.tempo)
        say("Enregistré : cette version démarrera à \(fmtPct(s.rate))\(s.reverse ? " en Reverse" : "")")
    }
    func setGainDb(_ db: Double) { s.gainDb = max(-24, min(12, db)) }
    func resetGain() {
        s.gainDb = nil
        say(prefs.autoNorm ? "Volume normalisé : \(fmtDb(gainDb)) dB" : "Volume remis à 0 dB")
    }
    func normalize() { s.gainDb = normGainDb; say("Normalisé : \(fmtDb(normGainDb)) dB") }

    // MARK: loop (boutons sous la forme d'onde et Edit → Loop)
    func toggleLoop() {
        guard let bpm, let p = pcm else {
            // sans BPM : boucle libre sur tout le son
            if s.a != nil { s.a = nil; s.b = nil; say("Loop coupée"); return }
            s.a = 0; s.b = duration
            say("Loop sur toute la version. Touche « BPM ? » pour l'indiquer et boucler en mesures", 3.5)
            return
        }
        var n = s
        if n.loopOn { n.loopOn = false; n.loopSet = true; s = n; refreshLoop(); say("Loop coupée"); return }
        n.loopOn = true; n.loopSet = true
        let bar = 240 / bpm, now = time
        if p.duration / bar > 34 && n.manualBars != true {      // morceau long : 4 mesures à partir de la phrase en cours
            let g = grid ?? (0, bar), ph = 4 * bar
            let A = now < g.start ? g.start : g.start + floor((now - g.start) / ph) * ph
            n.downbeat = A; n.manualDown = true; n.bars = 4; n.manualBars = true
        }
        s = n; refreshLoop()
        say("Loop activée")
    }
    func setLoopOn(_ on: Bool) { if on != (loopRange != nil) { toggleLoop() } }

    /// A : la boucle commence au début de la mesure en cours ; B : finit à la fin de la mesure en cours
    func mark(_ which: Character, at view: Double? = nil) {
        let dur = duration, now = max(0, min(dur, view ?? time)), R = loopRange
        if let g = grid {
            let i = max(0, Int(floor((now - g.start) / g.bar + 1e-6)))
            let bs = g.start + Double(i) * g.bar, be = min(dur, bs + g.bar)
            var A: Double, B: Double
            if which == "a" { A = bs; B = R.map { $0.1 > A + g.bar / 2 ? $0.1 : min(dur, A + 4 * g.bar) } ?? min(dur, A + 4 * g.bar) }
            else { B = be; A = R.map { $0.0 < B - g.bar / 2 ? $0.0 : max(g.start, B - 4 * g.bar) } ?? max(g.start, B - 4 * g.bar) }
            let nb = Int(((B - A) / g.bar).rounded()), no = Int(((A - g.start) / g.bar).rounded()) + 1
            say(which == "a" ? "A : la loop commence mesure \(no) · \(nb) mes." : "B : la loop finit mesure \(no + nb - 1) · \(nb) mes.")
            var n = s
            n.loopOn = true; n.loopSet = true; n.downbeat = max(0, A); n.manualDown = true
            n.bars = max(1, nb); n.manualBars = true
            s = n; refreshLoop()
            if which == "b" { seek(max(A, B - 2.5)) } else { seek(A) }
        } else {
            var A: Double, B: Double
            if which == "a" { A = now; B = R.map { $0.1 > A + 0.25 ? $0.1 : min(dur, A + 8) } ?? min(dur, A + 8) }
            else { B = now; A = R.map { $0.0 < B - 0.25 ? $0.0 : max(0, B - 8) } ?? max(0, B - 8) }
            s.a = A; s.b = B
            say(which == "a" ? "Début de la loop posé" : "Fin de la loop posée", 1.5)
            if which == "b" { seek(max(A, B - 2.5)) } else { seek(A) }
        }
        if !isPlaying { play() }
    }

    /// Downbeat en deux temps : 1er toucher = on place le trait et on écoute, 2e = OK
    func downbeatButton() {
        if let d = dbCand {
            dbCand = nil
            var n = s
            n.downbeat = d; n.manualDown = true; n.loopOn = true; n.loopSet = true
            s = n; refreshLoop()
            seek(d); if !isPlaying { play() }
            say("Downbeat posé à \(String(format: "%.3f", d).replacingOccurrences(of: ".", with: ",")) s : la loop démarre ici", 2.5)
            return
        }
        guard bpm != nil else { say("Il faut un BPM pour le downbeat (Edit → Loop)"); return }
        dbCand = time
        say("Place le trait sur le 1er temps, relâche pour écouter, puis OK", 3.5)
    }
    func previewDown(_ t: Double) {
        guard dbCand != nil else { return }
        dbCand = max(0, min(duration, t))
        seek(dbCand!); if !isPlaying { play() }
    }

    func setBars(_ d: Int) {
        guard let L = loopInfo else { return }
        var n = s; n.bars = max(1, min(L.maxBars, L.bars + d)); n.manualBars = true; s = n; refreshLoop()
    }
    func downHere() { var n = s; n.downbeat = time; n.manualDown = true; n.manualBars = false; s = n; refreshLoop(); say("Downbeat posé à \(String(format: "%.3f", time)) s") }
    func nudgeDown(_ d: Double) { var n = s; n.downbeat = max(0, n.downbeat + d); n.manualDown = true; s = n; refreshLoop() }
    func downZero() { var n = s; n.downbeat = 0; n.manualDown = true; n.manualBars = false; s = n; refreshLoop() }
    func downAuto() { var n = s; n.manualDown = false; n.manualBars = false; s = n; refreshLoop(); say("Downbeat détecté automatiquement") }
    func setWrap(_ w: Bool) { var n = s; n.wrap = w; s = n; refreshLoop() }
    func testJoin() {
        guard let L = loopRange else { say("Aucune boucle active"); return }
        seek(max(L.0, L.1 - 3)); if !isPlaying { play() }
    }
    func setBpm(_ v: Double, enableLoop: Bool = true) {
        guard v >= 40 && v <= 250 else { say("BPM entre 40 et 250"); return }
        let had = s.bpm != nil || track?.bpm != nil
        var n = s
        n.bpm = (v * 100).rounded() / 100
        n.manualBars = false
        n.loopOn = n.loopOn || (!had && enableLoop)
        if n.loopOn { n.loopSet = true }
        s = n; refreshLoop()
        if let t = track { Tagger.shared.changed(t) }
    }
    func detectTempoNow() {
        guard let p = pcm, let t = track else { return }
        say("Analyse du tempo…", 30)
        let lib = Library.shared.tracks.filter { !$0.bpmInherited }.compactMap(\.bpm)
        analyzing = true
        DispatchQueue.global(qos: .userInitiated).async {
            let b = Analysis.detectTempo(p, lib: lib)
            DispatchQueue.main.async {
                self.analyzing = false
                guard self.track == t else { return }
                if b == 0 { self.say("Tempo introuvable : utilise Tap"); return }
                self.setBpm(b, enableLoop: false)
                self.say("Tempo détecté : \(fmtBpmPlain(b)) BPM (÷2 ou ×2 si c'est le double ou la moitié)", 4)
            }
        }
    }

    // Scratch (appelé par le disque)
    func scratchBegin() { if !engine.isRunning { try? engine.start() }; core?.touchDown(); kickUI() }
    func scratchMove(_ pts: [(Double, Double)]) { core?.fingerMoved(pts) }
    func scratchEnd(_ v0: Double) { core?.release(v0); kickUI() }

    private var idleSince: Date?
    private func tick() {
        if !retired.isEmpty { retired.removeAll { Date().timeIntervalSince($0.1) > 2 } }
        let now = time
        let moving = (core?.playing ?? false) || scratching || abs(now - lastTickTime) > 1e-4 || Date() < uiUntil
        lastTickTime = now
        if moving != animating { animating = moving }
        guard let c = core else { return }
        // moteur audio en veille après 30 s sans lecture (batterie), relancé au besoin
        if c.playing || c.scratching || holdAwake { idleSince = nil }
        else if idleSince == nil { idleSince = Date() }
        else if let d = idleSince, Date().timeIntervalSince(d) > 30, engine.isRunning { engine.pause() }
        if c.reachedEnd {
            c.reachedEnd = false
            if repeatMode == .one { c.seek(loopRange?.0 ?? 0); c.playing = true }
            else if let n = neighbor(1) { load(n, in: [], autoplay: true) }   // fin du son : la suite repart du début
            else { isPlaying = false; updateNowPlaying() }
        }
        if isPlaying != c.playing { isPlaying = c.playing }
        if case .timed = mute, !c.muteActive { mute = .off }
    }

    // MARK: écran verrouillé / AirPods
    private func setupRemote() {
        let rc = MPRemoteCommandCenter.shared()
        rc.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        rc.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        rc.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        rc.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        rc.previousTrackCommand.addTarget { [weak self] _ in self?.prev(); return .success }
        rc.changePlaybackPositionCommand.addTarget { [weak self] e in
            if let e = e as? MPChangePlaybackPositionCommandEvent { self?.seek(e.positionTime) }
            return .success
        }
    }
    func updateNowPlaying() {
        guard let t = track else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: Library.shared.project(of: t)?.name ?? t.title,
            MPMediaItemPropertyArtist: Library.shared.artistLine(t),
            MPMediaItemPropertyAlbumTitle: versionInfo ?? t.folder,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? s.rate : 0,
        ]
        if let img = cover { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img } }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    static func loadImage(_ url: URL) -> UIImage? {
        var img: UIImage?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in img = UIImage(contentsOfFile: u.path) }
        return img
    }
}

func fmtPct(_ r: Double) -> String { "\(String(format: "%g", (r * 1000).rounded() / 10).replacingOccurrences(of: ".", with: ",")) %" }
func fmtDb(_ d: Double) -> String { (d > 0 ? "+" : "") + String(format: "%.1f", d).replacingOccurrences(of: ".", with: ",") }
func fmtBpmPlain(_ b: Double) -> String { b == b.rounded() ? "\(Int(b))" : String(format: "%.1f", b).replacingOccurrences(of: ".", with: ",") }
