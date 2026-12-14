// Export vidéo pour les réseaux (Instagram, TikTok…) : 9:16, 1080 × 1920, 30 i/s.
// Le disque tourne, le fond s'anime plus vite que dans l'app et respire avec le son,
// un oscilloscope flou se fond dans les couleurs derrière le disque, titre en bas.
// Avec une loop : la vidéo dure un nombre entier de passages, le son ne s'arrête jamais
// et la vidéo repart sans coupure quand le réseau la rejoue en boucle (le disque aussi fait des tours entiers).
import SwiftUI
import AVFoundation
import CoreImage
import Combine
import AVKit

/// Ce qu'on exporte, figé au moment où on lance l'export
struct VideoJob {
    /// loop : `from` = point de départ dans la loop ; `whole` = nombre entier de passages (vidéo qui reboucle sans coupure)
    enum Mode { case loop(a: Double, b: Double, tail: Int, from: Double, whole: Bool), range(start: Double, end: Double) }
    var pcm: PCM
    var mode: Mode
    var seconds: Double                 // durée voulue (une loop : arrondie à un nombre entier de passages)
    var step: Double                    // vitesse de lecture (1 = normale)
    var gain: Float
    var amb: Ambiance
    var print: UIImage
    var title: String
    var artist: String
    var showTitle = false
    /// fréquence du son donné à VideoFrames quand ce n'est pas celle du fichier (son enregistré à la sortie)
    var rate: Double? = nil

    /// Prépare l'export depuis la platine : depuis le début de la loop (s'il y en a une et qu'on l'a choisie), sinon depuis le début du son
    @MainActor static func from(_ deck: Deck, seconds: Double, whole: Bool, fromLoop: Bool = true, amb: Ambiance, print: UIImage, title: String, artist: String) -> VideoJob? {
        guard let p = deck.currentPCM else { return nil }
        let sr = p.sr
        let step = deck.s.tempo ? 1 : max(0.25, deck.s.rate)
        let mode: Mode
        if whole { mode = .range(start: 0, end: Double(p.frames)) }
        else if fromLoop, let L = deck.loopRange {
            let tail = deck.bpm != nil ? (deck.loopInfo?.tail ?? 0) : 0
            let a = L.0 * sr, b = L.1 * sr
            // loop plus courte que la durée voulue : des passages entiers ; plus longue : la durée voulue depuis son début
            let short = (b - a) / step / sr <= seconds * 1.1
            mode = .loop(a: a, b: b, tail: tail, from: a, whole: short)
        } else {
            mode = .range(start: 0, end: min(Double(p.frames), seconds * step * sr))
        }
        return VideoJob(pcm: p, mode: mode, seconds: seconds, step: step, gain: Float(pow(10, deck.gainDb / 20)),
                        amb: amb, print: print, title: title, artist: artist)
    }

    /// Nombre de passages de la loop pour approcher la durée voulue
    var loopCount: Int? {
        guard case .loop(let a, let b, _, _, true) = mode else { return nil }
        return max(1, Int((seconds * pcm.sr * step / (b - a)).rounded()))
    }
    /// Durée réelle de la vidéo (s)
    var duration: Double {
        switch mode {
        case .loop(let a, let b, _, _, let whole): return whole ? Double(loopCount ?? 1) * (b - a) / step / pcm.sr : seconds
        case .range(let s, let e): return (e - s) / step / pcm.sr
        }
    }

    /// Le son de la vidéo (même lecture que la platine : interpolation, queue de reverb recollée, coupe propre)
    func renderAudio() -> (L: [Float], R: [Float]) {
        let L = pcm.L, R = pcm.R, last = Double(pcm.frames - 2), sr = pcm.sr
        func at(_ pos: Double) -> (Float, Float) {
            let q = max(0, min(last, pos)), i = Int(q), f = Float(q - Double(i))
            return (L[i] + (L[i + 1] - L[i]) * f, R[i] + (R[i + 1] - R[i]) * f)
        }
        var outL: [Float], outR: [Float]
        switch mode {
        case .loop(let a, let b, let tail, let from, let whole):
            let len = b - a
            let n = whole ? Int((Double(loopCount ?? 1) * len / step).rounded()) : Int(seconds * sr)
            outL = [Float](repeating: 0, count: n); outR = outL
            let cutFade = max(1.0, 0.004 * sr)
            let fadeIn = whole ? 0 : Int(0.005 * sr), fadeOut = whole ? 0 : Int(0.4 * sr)
            var pos = from
            for k in 0..<n {
                var (l, r) = at(pos)
                let j = pos - a
                if tail > 0 {
                    if j < Double(tail) {                   // queue de reverb du passage d'avant
                        let g = Float(0.5 + 0.5 * cos(Double.pi * j / Double(tail)))
                        let (ql, qr) = at(pos - a + b)
                        l += ql * g; r += qr * g
                    }
                } else {
                    let e = b - pos
                    if e >= 0 && e < cutFade { let g = Float(e / cutFade); l *= g; r *= g }
                }
                var g = gain
                if k < fadeIn { g *= Float(k) / Float(fadeIn) }
                if n - k < fadeOut { g *= Float(n - k) / Float(fadeOut) }
                outL[k] = l * g; outR[k] = r * g
                pos += step
                if pos >= b { pos -= len }
            }
        case .range(let s, let e):
            let n = max(1, Int(((e - s) / step).rounded()))
            outL = [Float](repeating: 0, count: n); outR = outL
            let fadeIn = Int(0.005 * sr), fadeOut = Int(0.4 * sr)
            let toEnd = e >= Double(pcm.frames) - 1                 // jusqu'à la fin du fichier : pas de fondu
            var pos = s
            for k in 0..<n {
                var (l, r) = at(pos)
                var g: Float = 1
                if k < fadeIn { g = Float(k) / Float(fadeIn) }
                if !toEnd && n - k < fadeOut { g = min(g, Float(n - k) / Float(fadeOut)) }
                l *= g; r *= g
                outL[k] = l * gain; outR[k] = r * gain
                pos += step
            }
        }
        return (outL, outR)
    }
}

// MARK: - Dessin d'une image de la vidéo
@MainActor final class VideoFrames {
    static let W = 1080, H = 1920, fps = 30
    let job: VideoJob
    private let disc: CGFloat = 780                         // diamètre du disque (px)
    private let discY: CGFloat                              // centre du disque (repère Core Image, origine en bas)
    private let shadow, base, sheen, print, title, brand, grain: CIImage
    private let bassFast, bassSlow, levFast, levSlow: [Float] // basses et niveau du son par image (0…1), suivi vif ou lent
    private let tideCols: [CIColor]                          // couleurs des nappes (celles de l'ambiance du projet)
    private let baseCol: CIColor
    private let peaks: [Float]                              // forme d'onde : crête de chaque barre (0…1)
    private let barDur: Double                              // durée d'une barre (s), divise exactement la vidéo
    private let turns: Double                               // tours entiers du disque sur toute la vidéo
    private let duration: Double
    let ctx = CIContext(options: [.cacheIntermediates: false])
    /// Vidéo miroir : la caméra selfie se reflète sur le disque argent (sans autocollant) ; t (s) → image, angle (radians)
    struct Mirror { var cam: (Double) -> CIImage?; var angle: (Double) -> Double }
    var mirror: Mirror?
    private lazy var plain: CIImage = { DiscArt.plainBase(disc / 3).cgImage.map { CIImage(cgImage: $0) } ?? .empty() }()

    init(job: VideoJob, audio: (L: [Float], R: [Float])) {
        self.job = job
        let sr = job.rate ?? job.pcm.sr
        duration = Double(audio.L.count) / sr
        turns = max(1, (duration / 6).rounded())               // environ un tour toutes les 6 s
        discY = CGFloat(Self.H) * 0.55
        let d = disc / 3                                       // DiscArt travaille en points (×3)
        func ci(_ u: UIImage) -> CIImage { u.cgImage.map { CIImage(cgImage: $0) } ?? CIImage.empty() }
        shadow = ci(DiscArt.shadow(d)); base = ci(DiscArt.base(d)); sheen = ci(DiscArt.sheen(d)); print = ci(job.print)
        // titre et artiste, rendus une fois
        let t = ImageRenderer(content: VStack(spacing: 8) {
            Text(job.title).font(Theme.display(26)).foregroundStyle(job.amb.title).lineLimit(2).multilineTextAlignment(.center)
            Text("prod. \(job.artist)").font(.system(size: 15, weight: .semibold)).kerning(1.2).foregroundStyle(job.amb.sub.opacity(0.9))
        }.frame(width: 320))
        t.scale = 3
        title = ci(t.uiImage ?? UIImage())
        // « powered by PLATINE », toujours là
        let br = ImageRenderer(content: HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text("powered by").font(.system(size: 12, weight: .medium)).kerning(1.4).foregroundStyle(.white.opacity(0.72))
            Text("PLATINE").font(Theme.display(15)).kerning(1).foregroundStyle(.white)
        }.shadow(color: .black.opacity(0.35), radius: 6))
        br.scale = 3
        brand = ci(br.uiImage ?? UIImage())
        grain = ci(Grain.tile)
        // son mono et niveau par image (montée rapide, descente douce)
        let n = audio.L.count
        var mono = [Float](repeating: 0, count: n)
        for i in 0..<n { mono[i] = 0.5 * (audio.L[i] + audio.R[i]) }
        // forme d'onde : une barre toutes les ~55 ms, sur une grille qui tombe juste sur la fin (la vidéo reboucle sans saut)
        let bars = max(1, Int((Double(n) / (0.055 * sr)).rounded()))
        barDur = duration / Double(bars)
        var pk = [Float](repeating: 0, count: bars), pmax: Float = 0.0001
        for b in 0..<bars {
            let a = b * n / bars, z = min(n, (b + 1) * n / bars)
            var m: Float = 0                                   // niveau (RMS) : plus de relief que la crête sur un son compressé
            if z > a { for i in a..<z { m += mono[i] * mono[i] }; m = sqrt(m / Float(z - a)) }
            pk[b] = m; pmax = max(pmax, m)
        }
        let floor = pk.sorted()[pk.count / 10]                  // le 10e centile devient le bas : les attaques ressortent
        peaks = pk.map { pow(max(0, ($0 - floor) / max(0.0001, pmax - floor)), 1.4) }
        // basses (filtre passe-bas ~120 Hz) et niveau global, une valeur par image
        let lp = Float(1 - exp(-2 * Double.pi * 120 / sr))
        var low: Float = 0
        var bass = [Float](repeating: 0, count: n)
        if job.loopCount != nil { for i in 0..<n { low += lp * (mono[i] - low) } }   // loop : un tour d'avance, la fin enchaîne sur le début
        for i in 0..<n { low += lp * (mono[i] - low); bass[i] = low }
        let per = max(1, Int(sr) / Self.fps)
        let frames = Int(ceil(duration * Double(Self.fps)))
        func rms(_ x: [Float]) -> [Float] {
            (0..<frames).map { f in
                let a = min(n, f * per), b = min(n, a + per)
                guard b > a else { return 0 }
                var s: Float = 0
                for i in a..<b { s += x[i] * x[i] }
                return sqrt(s / Float(b - a))
            }
        }
        /// suiveur (montée, descente par image), normalisé de 0 à 1, le bas coupé pour que les coups ressortent
        func follow(_ r: [Float], up: Float, down: Float) -> [Float] {
            var o = [Float](repeating: 0, count: r.count), l: Float = 0
            for pass in 0..<(job.loopCount != nil ? 2 : 1) {
                for f in 0..<r.count { l += (r[f] > l ? up : down) * (r[f] - l); if pass == 1 || job.loopCount == nil { o[f] = l } }
            }
            guard let mx = o.max(), mx > 0 else { return o }
            let lo = o.sorted()[o.count / 8]
            return o.map { min(1, max(0, ($0 - lo) / max(0.0001, mx - lo))) }
        }
        let rb = rms(bass), rl = rms(mono)
        bassFast = follow(rb, up: 0.75, down: 0.22); bassSlow = follow(rb, up: 0.3, down: 0.07)
        levFast = follow(rl, up: 0.7, down: 0.2); levSlow = follow(rl, up: 0.25, down: 0.06)
        let bl = job.amb.blobs.map { CIColor(color: UIColor($0.opacity(1))) }
        tideCols = [bl[1], bl[2], bl[0], bl[1]]
        baseCol = CIColor(color: UIColor(job.amb.base))
    }

    var frameCount: Int { Int((duration * Double(Self.fps)).rounded()) }

    /// Image n° i
    func frame(_ i: Int) -> CIImage {
        let t = Double(i) / Double(Self.fps)
        let W = CGFloat(Self.W), H = CGFloat(Self.H)
        // 1. fond « Marée » : des nappes très larges montent du bas avec les basses et descendent du haut avec le son
        var img = CIImage(color: baseCol).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        func v(_ a: [Float]) -> CGFloat { CGFloat(i < a.count ? a[i] : 0) }
        let k = max(1, (duration / 9).rounded())                 // dérive lente, un nombre entier d'allers-retours
        func drift(_ ph: Double, _ amp: CGFloat) -> CGFloat { amp * CGFloat(sin(2 * Double.pi * k * t / max(0.001, duration) + ph)) }
        let tides: [(x: CGFloat, y: CGFloat, r: CGFloat, c: Int)] = [
            (540 + drift(0, 90), -260 + 140 + 520 * v(bassSlow), 880, 0),        // bas, grande : les basses, lent
            (540 + drift(2, 120), -300 + 100 + 480 * v(bassFast), 680, 1),       // bas, petite : les basses, vif
            (540 + drift(4, 100), 2150 - 140 - 520 * v(levSlow), 920, 2),        // haut, grande : le son, lent
            (660 + drift(1, 130), 2240 - 100 - 480 * v(levFast), 660, 3),        // haut, petite : le son, vif
        ]
        for tide in tides {
            let c = tideCols[tide.c]
            let g = CIFilter(name: "CIGaussianGradient", parameters: [
                "inputCenter": CIVector(x: tide.x, y: tide.y), "inputRadius": tide.r,
                "inputColor0": CIColor(red: c.red, green: c.green, blue: c.blue, alpha: 0.92),
                "inputColor1": CIColor(red: c.red, green: c.green, blue: c.blue, alpha: 0)])!.outputImage!
            img = g.cropped(to: img.extent).composited(over: img)
        }
        // 3. disque : ombre, base, impression qui tourne, reflets fixes
        func centered(_ c: CIImage, _ size: CGFloat, rot: Double = 0) -> CIImage {
            let ext = c.extent
            let s = size / ext.width
            var tr = CGAffineTransform(translationX: -ext.midX, y: -ext.midY).concatenating(CGAffineTransform(scaleX: s, y: s))
            if rot != 0 { tr = tr.concatenating(CGAffineTransform(rotationAngle: CGFloat(rot))) }
            return c.transformed(by: tr.concatenating(CGAffineTransform(translationX: W / 2, y: discY)))
        }
        let angle = -2 * Double.pi * turns * t / max(0.001, duration)     // sens des aiguilles d'une montre
        img = centered(shadow, disc + 2 * DiscArt.shadowPad * 3).composited(over: img)
        if let m = mirror {
            // disque miroir : argent, puis le reflet de la caméra (un peu terni, forme du disque avec son trou), impression sans pochette
            let silver = centered(plain, disc)
            img = silver.composited(over: img)
            if let cam = m.cam(t) {
                let e = cam.extent, s = disc / max(1, min(e.width, e.height))
                let c = cam.transformed(by: CGAffineTransform(translationX: -e.midX, y: -e.midY)
                    .concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: W / 2, y: discY)))
                    .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.88, kCIInputBrightnessKey: -0.02, kCIInputContrastKey: 1.04])
                    .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.82)])
                    .applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: silver])
                img = c.composited(over: img)
            }
            img = centered(print, disc, rot: m.angle(t)).composited(over: img)
        } else {
            img = centered(base, disc).composited(over: img)
            img = centered(print, disc, rot: angle).composited(over: img)
        }
        img = centered(sheen, disc).composited(over: img)
        // 4. titre (masqué par défaut), forme d'onde qui défile, « powered by PLATINE »
        if job.showTitle {
            let te = title.extent
            img = title.transformed(by: CGAffineTransform(translationX: (W - te.width) / 2, y: H * 0.255 - te.height / 2)).composited(over: img)
        }
        img = waveImage(t: t).transformed(by: CGAffineTransform(translationX: 0, y: (job.showTitle ? H * 0.155 : H * 0.27) - 80)).composited(over: img)
        let be = brand.extent
        img = brand.transformed(by: CGAffineTransform(translationX: (W - be.width) / 2, y: 110)).composited(over: img)
        // 5. grain de pellicule, bien marqué (fin + gros), tiré au hasard à chaque image
        var seed = UInt64(i &* 2654435761 &+ 97)
        func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
        func grainLayer(_ scale: CGFloat, _ alpha: CGFloat) -> CIImage {
            grain.transformed(by: CGAffineTransform(scaleX: scale, y: scale)).applyingFilter("CIAffineTile")
                .transformed(by: CGAffineTransform(translationX: rnd() * 192 * scale, y: rnd() * 192 * scale))
                .cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
        }
        img = grainLayer(2.6, 0.24).applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: img])
        img = grainLayer(5.5, 0.12).applyingFilter("CISoftLightBlendMode", parameters: [kCIInputBackgroundImageKey: img])
        return img.cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    }

    /// La forme d'onde qui défile sous le disque : barres sur une grille de temps fixe, tête de lecture au centre,
    /// ce qui est déjà joué en blanc plein, ce qui arrive plus pâle, bords qui s'effacent
    private func waveImage(t: Double) -> CIImage {
        let w = 1080, h = 160
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .empty() }
        let step: CGFloat = 14, bw: CGFloat = 8                  // une barre de 8 px tous les 14 px
        let cx = CGFloat(w) / 2, cy = CGFloat(h) / 2
        let pos = t / barDur                                     // barre sous la tête de lecture
        let first = Int(floor(pos - Double(cx / step))) - 1, last = Int(ceil(pos + Double(cx / step))) + 1
        let n = peaks.count
        let whole = job.loopCount != nil                          // loop en passages entiers : la forme d'onde boucle aussi
        for k in first...last {
            var j = k
            if whole { j = ((k % n) + n) % n } else if k < 0 || k >= n { continue }
            let x = cx + CGFloat(Double(k) - pos) * step
            let edge = min(1, max(0, min(x, CGFloat(w) - x) / 220))   // s'efface sur les bords
            if edge <= 0 { continue }
            let hh = max(6, CGFloat(peaks[j]) * CGFloat(h - 16))
            let played = x + bw / 2 < cx
            c.setFillColor(UIColor.white.withAlphaComponent((played ? 0.92 : 0.5) * edge).cgColor)
            c.addPath(CGPath(roundedRect: CGRect(x: x - bw / 2, y: cy - hh / 2, width: bw, height: hh), cornerWidth: bw / 2, cornerHeight: bw / 2, transform: nil))
            c.fillPath()
        }
        c.setFillColor(UIColor(Theme.main).cgColor)            // tête de lecture
        c.fill(CGRect(x: cx - 2, y: 4, width: 4, height: CGFloat(h) - 8))
        guard let cg = c.makeImage() else { return .empty() }
        return CIImage(cgImage: cg)
    }
}

// MARK: - Fabrication du fichier
@MainActor final class VideoExporter: ObservableObject {
    @Published var progress: Double?
    @Published var output: URL?
    @Published var error: String?
    private var cancelled = false

    func cancel() { cancelled = true }

    func run(_ job: VideoJob) async {
        cancelled = false; output = nil; error = nil; progress = 0
        do {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Videos", isDirectory: true)
            try? FileManager.default.removeItem(at: dir)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let safe = job.title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: " ").prefix(60)
            let audioURL = dir.appendingPathComponent("son.m4a"), videoURL = dir.appendingPathComponent("image.mp4")
            let out = dir.appendingPathComponent("\(safe) - Platine.mp4")

            // 1. le son
            let audio = await Task.detached(priority: .userInitiated) { job.renderAudio() }.value
            try await Task.detached(priority: .userInitiated) { try Self.writeAudio(audio, sr: job.pcm.sr, to: audioURL) }.value
            progress = 0.05

            // 2. les images
            let frames = VideoFrames(job: job, audio: audio)
            try await Self.encode(frames, to: videoURL, cancelled: { [unowned self] in cancelled }) { [unowned self] f in progress = 0.05 + 0.9 * f }
            if cancelled { progress = nil; return }

            // 3. image + son dans un seul fichier
            try await Self.mux(video: videoURL, audio: audioURL, to: out)
            try? FileManager.default.removeItem(at: audioURL); try? FileManager.default.removeItem(at: videoURL)
            progress = nil
            output = out
        } catch {
            progress = nil
            self.error = "Vidéo non créée : \(error.localizedDescription)"
        }
    }

    /// Toutes les images de `frames` dans un fichier H.264 (arrêt si `cancelled`)
    static func encode(_ frames: VideoFrames, to videoURL: URL, cancelled: () -> Bool, progress: (Double) -> Void) async throws {
        let total = frames.frameCount
        let writer = try AVAssetWriter(outputURL: videoURL, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: VideoFrames.W, AVVideoHeightKey: VideoFrames.H,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 10_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                                              AVVideoExpectedSourceFrameRateKey: VideoFrames.fps, AVVideoMaxKeyFrameIntervalKey: VideoFrames.fps * 2]])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: VideoFrames.W, kCVPixelBufferHeightKey as String: VideoFrames.H,
            kCVPixelBufferMetalCompatibilityKey as String: true])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        for i in 0..<total {
            if cancelled() { writer.cancelWriting(); return }
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let pb else { throw CocoaError(.fileWriteUnknown) }
            autoreleasepool {
                frames.ctx.render(frames.frame(i), to: pb, bounds: CGRect(x: 0, y: 0, width: VideoFrames.W, height: VideoFrames.H), colorSpace: srgb)
            }
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(VideoFrames.fps)))
            progress(Double(i + 1) / Double(total))
            await Task.yield()
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    nonisolated static func writeAudio(_ a: (L: [Float], R: [Float]), sr: Double, to url: URL) throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sr, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 256_000]
        let f = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk = 32768
        var o = 0
        while o < a.L.count {
            let n = min(chunk, a.L.count - o)
            guard let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(n)) else { break }
            buf.frameLength = AVAudioFrameCount(n)
            a.L.withUnsafeBufferPointer { p in buf.floatChannelData![0].update(from: p.baseAddress! + o, count: n) }
            a.R.withUnsafeBufferPointer { p in buf.floatChannelData![1].update(from: p.baseAddress! + o, count: n) }
            try f.write(from: buf)
            o += n
        }
    }

    static func mux(video: URL, audio: URL, to out: URL) async throws {
        let comp = AVMutableComposition()
        let va = AVURLAsset(url: video), aa = AVURLAsset(url: audio)
        guard let vt = try await va.loadTracks(withMediaType: .video).first,
              let at = try await aa.loadTracks(withMediaType: .audio).first else { throw CocoaError(.fileReadCorruptFile) }
        let vd = try await va.load(.duration), ad = try await aa.load(.duration)
        let dur = CMTimeMinimum(vd, ad)
        let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        try cv?.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: vt, at: .zero)
        try ca?.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: at, at: .zero)
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { throw CocoaError(.fileWriteUnknown) }
        try await ex.export(to: out, as: .mp4)
    }
}

// MARK: - Écran d'export
struct VideoExportView: View {
    @ObservedObject var deck: Deck
    let amb: Ambiance
    let print: UIImage
    let title: String
    let artist: String
    @StateObject private var ex = VideoExporter()
    @Environment(\.dismiss) private var dismiss
    @State private var seconds = 30.0
    @State private var whole = false
    @State private var showTitle = false
    @State private var fromLoop = true
    @State private var preview: UIImage?

    private var job: VideoJob? {
        var j = VideoJob.from(deck, seconds: seconds, whole: whole, fromLoop: fromLoop, amb: amb, print: print, title: title, artist: artist)
        j?.showTitle = showTitle
        return j
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SheetHead(title: "Vidéo pour les réseaux", left: nil, onRight: { ex.cancel(); dismiss() })
                HStack {
                    Spacer()
                    Group {
                        if let u = ex.output { LoopingVideo(url: u) }
                        else if let p = preview { Image(uiImage: p).resizable() }
                        else { Color.white.opacity(0.06) }
                    }
                    .aspectRatio(9 / 16, contentMode: .fit)
                    .frame(height: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    Spacer()
                }
                if ex.output == nil {
                    Text("Format 9:16 (1080 × 1920), pour Instagram, TikTok, Shorts.").font(.system(size: 13)).opacity(0.6)
                    Toggle("Morceau entier", isOn: $whole).tint(Theme.main)
                        .padding(.horizontal, 16).padding(.vertical, 10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                    Toggle("Afficher le titre", isOn: $showTitle).tint(Theme.main)
                        .padding(.horizontal, 16).padding(.vertical, 10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                        .onChange(of: showTitle) { preview = nil; makePreview() }
                    if !whole {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("La vidéo commence au").font(.system(size: 14, weight: .semibold)).opacity(0.7)
                            Picker("La vidéo commence au", selection: $fromLoop) {
                                Text("Début du son").tag(false)
                                Text("Début de la loop").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .disabled(deck.loopRange == nil)
                            if deck.loopRange == nil {
                                Text("Pas de loop active : la vidéo part du début du son.").font(.system(size: 12)).opacity(0.5)
                            }
                        }
                        .onChange(of: fromLoop) { preview = nil; makePreview() }
                        Stepper(value: $seconds, in: 5...180, step: 5) {
                            Text("Durée : \(Int(seconds)) s").font(.system(size: 16, weight: .semibold))
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                    }
                    if let j = job { Text(info(j)).font(.system(size: 13)).opacity(0.6) }
                    if let p = ex.progress {
                        ProgressView(value: p).tint(Theme.main)
                        HStack {
                            Text("Création de la vidéo… \(Int(p * 100)) %").font(.system(size: 14))
                            Spacer()
                            Button("Annuler") { ex.cancel() }.foregroundStyle(Theme.accent)
                        }
                    } else {
                        Button {
                            if let j = job { Task { await ex.run(j) } }
                        } label: {
                            Text("Créer la vidéo").font(.system(size: 17, weight: .bold)).frame(maxWidth: .infinity).frame(height: 52)
                                .foregroundStyle(Theme.bg).background(Theme.main, in: Capsule())
                        }
                        .disabled(job == nil)
                    }
                } else if let u = ex.output {
                    ShareLink(item: u) {
                        Label("Partager la vidéo", systemImage: "square.and.arrow.up").font(.system(size: 17, weight: .bold))
                            .frame(maxWidth: .infinity).frame(height: 52).foregroundStyle(Theme.bg).background(Theme.main, in: Capsule())
                    }
                    Text("Instagram, TikTok, Enregistrer dans Photos… sont dans le menu de partage.").font(.system(size: 13)).opacity(0.6)
                    Button("Refaire avec d'autres réglages") { ex.output = nil }.foregroundStyle(Theme.accent)
                }
                if let e = ex.error { Text(e).font(.system(size: 13)).foregroundStyle(.orange) }
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .background(Theme.bg.ignoresSafeArea())
        .onAppear { if deck.loopRange == nil { fromLoop = false }; makePreview() }
        .interactiveDismissDisabled(ex.progress != nil)
    }

    private func info(_ j: VideoJob) -> String {
        let d = String(format: "%.1f", j.duration).replacingOccurrences(of: ".", with: ",")
        if let n = j.loopCount {
            return "La loop tourne \(n) fois : \(d) s. Le son ne s'arrête jamais et la vidéo repart sans coupure quand elle est rejouée en boucle."
        }
        if case .loop = j.mode { return "\(d) s depuis le début de la loop (elle dure plus longtemps, le son continue à travers)." }
        return whole ? "Tout le son : \(d) s." : "\(d) s depuis le début du son."
    }

    private func makePreview() {
        guard preview == nil, var short = VideoJob.from(deck, seconds: 8, whole: false, fromLoop: fromLoop, amb: amb, print: print, title: title, artist: artist) else { return }
        short.showTitle = showTitle
        let audio = short.renderAudio()
        let f = VideoFrames(job: short, audio: audio)
        let img = f.frame(min(Int(2.5 * Double(VideoFrames.fps)), max(0, f.frameCount - 1)))
        if let cg = f.ctx.createCGImage(img, from: CGRect(x: 0, y: 0, width: VideoFrames.W, height: VideoFrames.H)) { preview = UIImage(cgImage: cg) }
    }
}

/// Aperçu de la vidéo finie, qui tourne en boucle (muet : la platine continue de jouer)
struct LoopingVideo: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let item = AVPlayerItem(url: url)
        let p = AVQueuePlayer()
        context.coordinator.looper = AVPlayerLooper(player: p, templateItem: item)
        let vc = AVPlayerViewController()
        p.isMuted = true
        vc.player = p; vc.showsPlaybackControls = false; vc.videoGravity = .resizeAspect
        p.play()
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: Coord) { vc.player?.pause() }
    func makeCoordinator() -> Coord { Coord() }
    final class Coord { var looper: AVPlayerLooper? }
}
