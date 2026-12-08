// La platine : charge un son, le décode, le joue via le moteur temps réel (DeckCore),
// garde les réglages de chaque son (vitesse, mode, sens, boucle, downbeat, volume).
// Les autres versions du projet en cours sont décodées d'avance en mémoire :
// passer de l'une à l'autre est instantané, à la même mesure, sans coupure.
import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import Combine

/// Réglages mémorisés pour chaque son (comme dans le prototype)
struct TrackSettings: Codable, Equatable {
    var rate: Double = 1
    var tempo = false            // false = Varispeed (vitesse + hauteur), true = Tempo (hauteur gardée)
    var reverse = false
    var gain: Double = 1
    var loopOn = false           // boucle sur les mesures entières
    var loopSet: Bool?           // true = l'utilisateur a choisi lui-même (sinon : loop dès que le BPM est connu)
    var downbeat: Double = 0     // début de la 1re mesure
    var a: Double?               // boucle A/B manuelle
    var b: Double?
    var bpm: Double?             // BPM corrigé à la main
}

enum RepeatMode: String { case off, all, one }

/// Un son décodé en mémoire (gauche / droite en Float), libéré quand plus personne ne le garde
final class PCM {
    let L: UnsafeMutablePointer<Float>, R: UnsafeMutablePointer<Float>
    let frames: Int, sr: Double, peaks: [Float]
    init(L: UnsafeMutablePointer<Float>, R: UnsafeMutablePointer<Float>, frames: Int, sr: Double, peaks: [Float]) {
        self.L = L; self.R = R; self.frames = frames; self.sr = sr; self.peaks = peaks
    }
    var bytes: Int { frames * 8 }
    var duration: Double { Double(frames) / sr }
    deinit { L.deallocate(); R.deallocate() }
}

final class Deck: ObservableObject {
    static let shared = Deck()

    private let engine = AVAudioEngine()
    private let pitch = AVAudioUnitTimePitch()
    private var node: AVAudioSourceNode?
    private(set) var core: DeckCore?

    @Published var track: Track?
    @Published var queue: [Track] = []
    @Published var peaks: [Float] = []
    @Published var loading = false
    @Published var isPlaying = false
    @Published var cover: UIImage?
    @Published var error: String?
    @Published var s = TrackSettings() { didSet { if !quiet { apply() }; save() } }
    @Published var repeatMode: RepeatMode = .off

    private var quiet = false
    private var loadID = 0
    private var ticker: Timer?

    // Mémoire des sons décodés
    private var pcm: PCM?                                // son en cours
    private var cache: [String: PCM] = [:]
    private var lru: [String] = []
    private var retired: [(PCM, Date)] = []              // gardés 2 s le temps du fondu
    private var waiters: [String: [(Result<PCM, Error>) -> Void]] = [:]
    private var prefetchList: [Track] = []
    private var prefetching = false
    private static let cacheCap = 650 * 1024 * 1024

    var time: Double { core?.time ?? 0 }
    var duration: Double { pcm?.duration ?? (track?.duration ?? 0) }
    var scratching: Bool { core?.scratching ?? false }
    var bpm: Double? { s.bpm ?? track?.bpm }
    var bar: Double? { bpm.map { 240 / $0 } }
    /// Boucle active (début, fin) en secondes
    var loopRange: (Double, Double)? {
        if let a = s.a, let b = s.b, b > a + 0.05 { return (a, b) }
        guard s.loopOn, let bar = bar, duration > 0 else { return nil }
        let n = floor((duration - s.downbeat) / bar + 0.02)
        guard n >= 1 else { return nil }
        return (s.downbeat, s.downbeat + n * bar)
    }

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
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
    }

    // MARK: réglages
    private static func settingsKey(_ t: Track) -> String { "platine.native.s." + t.id }
    private func save() {
        guard let t = track, let d = try? JSONEncoder().encode(s) else { return }
        UserDefaults.standard.set(d, forKey: Self.settingsKey(t))
    }
    private static func stored(_ t: Track) -> TrackSettings {
        guard let d = UserDefaults.standard.data(forKey: settingsKey(t)), let v = try? JSONDecoder().decode(TrackSettings.self, from: d) else { return TrackSettings() }
        return v
    }
    /// Réglages d'un son, avec la loop active par défaut dès que le BPM est connu (comme le prototype)
    private static func settings(for t: Track) -> TrackSettings {
        var n = stored(t)
        if n.loopSet != true { n.loopOn = (n.bpm ?? t.bpm) != nil }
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
        c.gain = Float(s.gain)
        if let L = loopRange { c.setLoop(L.0 * c.sr, L.1 * c.sr) } else { c.setLoop(-1, -1) }
    }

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

    /// Autre version du même projet, à la même mesure, sans coupure (comme dans le prototype)
    func switchVersion(_ t: Track) {
        guard let from = track, t != from else { return }
        let bf = bpm, df = s.downbeat, keep = s
        loadID += 1
        let id = loadID
        error = nil
        if cache[t.id] == nil { loading = true }
        // l'ancienne version continue de jouer pendant le décodage
        fetch(t, urgent: true) { [weak self] r in
            guard let self, id == self.loadID else { return }
            self.loading = false
            switch r {
            case .failure(let e): self.error = "Lecture impossible : \(e.localizedDescription)"
            case .success(let p):
                self.commit(t, keep: keep, peaks: p.peaks)
                var map = Map.same
                if let bf, let bt = self.bpm, bf > 0, bt > 0 { map = .bars(k: bf / bt, df: df, dt: self.s.downbeat) }
                self.present(p, autoplay: nil, map: map)
            }
        }
    }

    private enum Map { case at(Double), same, bars(k: Double, df: Double, dt: Double) }

    /// Le son devient le son en cours (titre, réglages, pochette, waveform)
    private func commit(_ t: Track, keep: TrackSettings?, peaks: [Float]) {
        track = t
        var ns = Self.settings(for: t)
        if let k = keep { ns.rate = k.rate; ns.tempo = k.tempo; ns.reverse = k.reverse }   // bascule de version : même vitesse
        quiet = true; s = ns; quiet = false
        self.peaks = peaks
        let u = t.coverURL ?? Library.shared.project(of: t)?.cover
        if u != coverURL || (u != nil && cover == nil) {         // même pochette (versions d'un projet) : on ne touche à rien
            coverURL = u
            cover = u.flatMap { Self.loadImage($0) }
        }
    }
    private var coverURL: URL?

    /// Envoie le son au moteur : bascule en fondu si possible, sinon nouveau moteur
    private func present(_ p: PCM, autoplay: Bool?, map: Map) {
        let old = pcm
        if let o = old, o !== p { retired.append((o, Date())) }
        pcm = p
        if let c = core, c.sr == p.sr {
            let sr = p.sr
            var k = 0.0, off = 0.0, df = 0.0, dt = 0.0
            switch map {
            case .at(let x): off = x * sr
            case .same: k = 1
            case .bars(let kk, let a, let b): k = kk; df = a * sr; dt = b * sr
            }
            let L = loopRange
            c.reachedEnd = false
            c.swap(.init(L: p.L, R: p.R, frames: p.frames, k: k, off: off, df: df, dt: dt,
                         la: L.map { $0.0 * sr } ?? -1, lb: L.map { $0.1 * sr } ?? -1))
            apply()
        } else {
            // première fois, ou fréquence d'échantillonnage différente : nouveau moteur
            let prevTime = core?.time ?? 0
            let was = core?.playing ?? false
            var start: Double
            switch map {
            case .at(let x): start = x
            case .same: start = prevTime
            case .bars(let k, let df, let dt): start = prevTime < df ? min(prevTime, dt) : dt + (prevTime - df) * k
            }
            if let L = loopRange, start >= L.1 { start = L.0 + fmod(start - L.0, L.1 - L.0) }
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
        if let a = autoplay { if a { play() } else { pause() } }
        updateNowPlaying()
        if let t = track { schedulePrefetch(t) }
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
                let cols = 2400, step = max(1, n / cols)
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
                return PCM(L: L, R: R, frames: n, sr: fmt.sampleRate, peaks: peaks)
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
        if c.reachedEnd || (!s.reverse && c.time >= duration - 0.05) { c.seek(loopRange?.0 ?? 0) }
        if !engine.isRunning { try? engine.start() }
        c.playing = true; isPlaying = true; updateNowPlaying()
    }
    func pause() { core?.playing = false; isPlaying = false; updateNowPlaying() }
    func toggle() { isPlaying ? pause() : play() }
    func seek(_ t: Double) { core?.seek(max(0, min(duration, t))); updateNowPlaying() }

    func next() { step(1) }
    func prev() { if time > 3 { seek(loopRange?.0 ?? 0); return }; step(-1) }
    private func step(_ d: Int) {
        guard let t = track else { return }
        let i = queue.firstIndex(of: t) ?? queue.firstIndex { Library.shared.project(of: $0)?.list.contains(t) ?? false } ?? 0
        var j = i + d
        if !queue.indices.contains(j) { guard repeatMode == .all, !queue.isEmpty else { return }; j = (j + queue.count) % queue.count }
        load(queue[j], in: queue, autoplay: true)
    }

    func toggleLoop() { var n = s; n.loopOn.toggle(); n.loopSet = true; if n.loopOn { n.a = nil; n.b = nil }; s = n }
    func setLoopOn(_ on: Bool) { var n = s; n.loopOn = on; n.loopSet = true; s = n }
    func setA() { var n = s; n.a = time; if let b = n.b, b <= time { n.b = nil }; s = n }
    func setB() { var n = s; if let a = n.a, time > a + 0.05 { n.b = time } else if n.a == nil { n.a = 0; n.b = time }; s = n }
    func clearAB() { var n = s; n.a = nil; n.b = nil; s = n }
    func setDownbeat() { var n = s; n.downbeat = time; s = n }

    // Scratch (appelé par le disque)
    func scratchBegin() { if !engine.isRunning { try? engine.start() }; core?.touchDown() }
    func scratchMove(_ pts: [(Double, Double)]) { core?.fingerMoved(pts) }
    func scratchEnd(_ v0: Double) { core?.release(v0) }

    private func tick() {
        if !retired.isEmpty { retired.removeAll { Date().timeIntervalSince($0.1) > 2 } }
        guard let c = core else { return }
        if c.reachedEnd {
            c.reachedEnd = false
            if repeatMode == .one { c.seek(loopRange?.0 ?? 0); c.playing = true }
            else if let t = track, let i = queue.firstIndex(of: t), i + 1 < queue.count || repeatMode == .all { _ = i; next() }
            else { isPlaying = false; updateNowPlaying() }
        }
        if isPlaying != c.playing { isPlaying = c.playing }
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
            MPMediaItemPropertyArtist: "genetic",
            MPMediaItemPropertyAlbumTitle: t.folder,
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
