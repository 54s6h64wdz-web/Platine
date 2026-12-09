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

    /// Prépare l'export depuis la platine : loop si elle tourne, sinon depuis la position actuelle
    @MainActor static func from(_ deck: Deck, seconds: Double, whole: Bool, amb: Ambiance, print: UIImage, title: String, artist: String) -> VideoJob? {
        guard let p = deck.currentPCM else { return nil }
        let sr = p.sr
        let step = deck.s.tempo ? 1 : max(0.25, deck.s.rate)
        let mode: Mode
        if whole { mode = .range(start: 0, end: Double(p.frames)) }
        else if let L = deck.loopRange {
            let tail = deck.bpm != nil ? (deck.loopInfo?.tail ?? 0) : 0
            let a = L.0 * sr, b = L.1 * sr
            // loop plus courte que la durée voulue : des passages entiers depuis son début ;
            // plus longue : la durée voulue depuis l'endroit où tu es, le son continue à travers la loop
            if (b - a) / step / sr <= seconds * 1.1 { mode = .loop(a: a, b: b, tail: tail, from: a, whole: true) }
            else {
                let here = deck.time * sr
                mode = .loop(a: a, b: b, tail: tail, from: here >= a && here < b ? here : a, whole: false)
            }
        } else {
            let s = deck.time >= deck.duration - 1 ? 0 : deck.time
            mode = .range(start: s * sr, end: min(Double(p.frames), (s + seconds * step) * sr))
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
    private let shadow, base, sheen, print, title, grain: CIImage
    private let env: [Float]                                // niveau du son par image (0…1)
    private let scope: [Float]                              // son mono pour l'oscilloscope
    private let scopePeak: Float
    private let turns: Double                               // tours entiers du disque sur toute la vidéo
    private let duration: Double
    let ctx = CIContext(options: [.cacheIntermediates: false])

    init(job: VideoJob, audio: (L: [Float], R: [Float])) {
        self.job = job
        duration = Double(audio.L.count) / job.pcm.sr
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
        grain = ci(Grain.tile)
        // son mono et niveau par image (montée rapide, descente douce)
        let n = audio.L.count
        var mono = [Float](repeating: 0, count: n)
        for i in 0..<n { mono[i] = 0.5 * (audio.L[i] + audio.R[i]) }
        scope = mono
        scopePeak = max(0.05, mono.reduce(0) { max($0, abs($1)) })
        let per = Int(job.pcm.sr) / Self.fps
        let frames = Int(ceil(duration * Double(Self.fps)))
        var e = [Float](repeating: 0, count: frames), lvl: Float = 0, top: Float = 0.0001
        for f in 0..<frames {
            let a = min(n, f * per), b = min(n, a + per)
            var s: Float = 0
            if b > a { for i in a..<b { s += mono[i] * mono[i] }; s = sqrt(s / Float(b - a)) }
            lvl = s > lvl ? lvl + (s - lvl) * 0.6 : lvl + (s - lvl) * 0.12
            e[f] = lvl; top = max(top, lvl)
        }
        env = e.map { $0 / top }
    }

    var frameCount: Int { Int((duration * Double(Self.fps)).rounded()) }

    /// Image n° i
    func frame(_ i: Int) -> CIImage {
        let t = Double(i) / Double(Self.fps)
        let W = CGFloat(Self.W), H = CGFloat(Self.H)
        let e = CGFloat(i < env.count ? env[i] : 0)
        // 1. fond : l'ambiance de l'app, 2,5× plus vive, qui respire avec le son
        let bgR = ImageRenderer(content: AuraScene(amb: job.amb, t: 1000 + t * 2.5, w: 360, h: 640))
        bgR.scale = 1
        var bg = bgR.cgImage.map { CIImage(cgImage: $0) } ?? CIImage(color: .black)
        let z = 3 * (1 + 0.035 * e)
        bg = bg.transformed(by: CGAffineTransform(translationX: -180, y: -320).concatenating(CGAffineTransform(scaleX: z, y: z))
            .concatenating(CGAffineTransform(translationX: W / 2, y: H / 2)))
        var img = bg.cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        // 2. oscilloscope flou, en mode « écran », derrière le disque
        img = scopeImage(t: t, e: e).composited(over: img)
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
        img = centered(base, disc).composited(over: img)
        img = centered(print, disc, rot: angle).composited(over: img)
        img = centered(sheen, disc).composited(over: img)
        // 4. titre
        let te = title.extent
        img = title.transformed(by: CGAffineTransform(translationX: (W - te.width) / 2, y: H * 0.17 - te.height / 2)).composited(over: img)
        // 5. grain de pellicule (bouge à chaque image, comme dans l'app)
        let k = i % 8
        let g = grain.transformed(by: CGAffineTransform(scaleX: 2.6, y: 2.6)).applyingFilter("CIAffineTile")
            .transformed(by: CGAffineTransform(translationX: CGFloat((k * 61) % 192) * 2.6, y: CGFloat((k * 113) % 192) * 2.6))
            .cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.09)])
        img = g.applyingFilter("CIOverlayBlendMode", parameters: [kCIInputBackgroundImageKey: img])
        return img.cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    }

    /// Le son qui ondule en anneau autour du disque (les deux moitiés en miroir), flouté et fondu dans les couleurs
    private func scopeImage(t: Double, e: CGFloat) -> CIImage {
        let w = 540, h = 960                                     // demi-définition : il est flou de toute façon
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .empty() }
        let sr = job.pcm.sr, n = scope.count
        let center = Int(t * sr), span = Int(0.035 * sr)        // 35 ms de son sur chaque moitié
        let cx = CGFloat(w) / 2, cy = discY / 2                 // même centre que le disque (repère CG = repère CI)
        let r0 = disc / 4 + 22, amp = CGFloat(46 + 40 * e)
        let pts = 160
        var right: [CGPoint] = []
        for k in 0...pts {
            let idx = center - span / 2 + k * span / pts
            let v = idx >= 0 && idx < n ? scope[idx] / scopePeak : 0
            let win = sin(Double.pi * Double(k) / Double(pts))     // s'éteint en haut et en bas : l'anneau se referme
            let r = r0 + CGFloat(v) * amp * CGFloat(win)
            let th = Double.pi / 2 - Double.pi * Double(k) / Double(pts)   // de haut en bas, côté droit
            right.append(CGPoint(x: cx + r * CGFloat(cos(th)), y: cy + r * CGFloat(sin(th))))
        }
        let path = CGMutablePath()
        path.addLines(between: right)
        path.addLines(between: right.reversed().map { CGPoint(x: 2 * cx - $0.x, y: $0.y) })   // miroir à gauche
        path.closeSubpath()
        let col = UIColor(job.amb.title)
        c.setLineJoin(.round); c.setLineCap(.round)
        for (lw, a) in [(CGFloat(26), CGFloat(0.2)), (12, 0.4), (4, 0.95)] {
            c.addPath(path); c.setStrokeColor(col.withAlphaComponent(a).cgColor); c.setLineWidth(lw); c.strokePath()
        }
        guard let cg = c.makeImage() else { return .empty() }
        let line = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: 2, y: 2))
        let soft = line.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 10]).cropped(to: line.extent)
        let alpha = 0.55 + 0.4 * e
        return soft.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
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
                if cancelled { writer.cancelWriting(); progress = nil; return }
                while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
                guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
                var pb: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
                guard let pb else { throw CocoaError(.fileWriteUnknown) }
                autoreleasepool {
                    frames.ctx.render(frames.frame(i), to: pb, bounds: CGRect(x: 0, y: 0, width: VideoFrames.W, height: VideoFrames.H), colorSpace: srgb)
                }
                adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(VideoFrames.fps)))
                progress = 0.05 + 0.9 * Double(i + 1) / Double(total)
                await Task.yield()
            }
            input.markAsFinished()
            await writer.finishWriting()
            if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }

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
    @State private var preview: UIImage?

    private var job: VideoJob? { VideoJob.from(deck, seconds: seconds, whole: whole, amb: amb, print: print, title: title, artist: artist) }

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
                    Toggle("Morceau entier", isOn: $whole).tint(Theme.lime)
                        .padding(.horizontal, 16).padding(.vertical, 10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                    if !whole {
                        Stepper(value: $seconds, in: 5...180, step: 5) {
                            Text("Durée : \(Int(seconds)) s").font(.system(size: 16, weight: .semibold))
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                    }
                    if let j = job { Text(info(j)).font(.system(size: 13)).opacity(0.6) }
                    if let p = ex.progress {
                        ProgressView(value: p).tint(Theme.lime)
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
                                .foregroundStyle(Theme.bg).background(Theme.lime, in: Capsule())
                        }
                        .disabled(job == nil)
                    }
                } else if let u = ex.output {
                    ShareLink(item: u) {
                        Label("Partager la vidéo", systemImage: "square.and.arrow.up").font(.system(size: 17, weight: .bold))
                            .frame(maxWidth: .infinity).frame(height: 52).foregroundStyle(Theme.bg).background(Theme.lime, in: Capsule())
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
        .onAppear { makePreview() }
        .interactiveDismissDisabled(ex.progress != nil)
    }

    private func info(_ j: VideoJob) -> String {
        let d = String(format: "%.1f", j.duration).replacingOccurrences(of: ".", with: ",")
        if let n = j.loopCount {
            return "La loop tourne \(n) fois : \(d) s. Le son ne s'arrête jamais et la vidéo repart sans coupure quand elle est rejouée en boucle."
        }
        if case .loop = j.mode { return "\(d) s de la loop à partir de l'endroit où tu es (la loop dure plus longtemps)." }
        return whole ? "Tout le son : \(d) s." : "\(d) s à partir de l'endroit où tu es dans le son (pas de loop active)."
    }

    private func makePreview() {
        guard preview == nil, let j = VideoJob.from(deck, seconds: 2, whole: false, amb: amb, print: print, title: title, artist: artist) else { return }
        var short = j
        if case .loop = j.mode {} else { short.mode = .range(start: deck.time * j.pcm.sr, end: min(Double(j.pcm.frames), (deck.time + 1) * j.pcm.sr)) }
        let audio = short.renderAudio()
        let f = VideoFrames(job: short, audio: audio)
        let img = f.frame(min(8, max(0, f.frameCount - 1)))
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
