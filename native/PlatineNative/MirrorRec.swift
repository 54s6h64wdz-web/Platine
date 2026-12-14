// Vidéo miroir pour les réseaux : la caméra selfie se reflète sur le disque (argent, sans autocollant)
// pendant qu'on joue. On enregistre ce qu'on entend (la sortie de la platine, jamais le micro), la caméra
// et la position du son ; à l'arrêt, la vidéo 9:16 est fabriquée comme l'export (fond Marée, forme d'onde,
// « powered by PLATINE »), avec le reflet sur le disque et le disque qui tourne comme il a tourné.
import SwiftUI
import AVFoundation
import CoreImage
import Combine

@MainActor final class MirrorRec: ObservableObject {
    static let shared = MirrorRec()
    enum Phase: Equatable { case off, ready, recording, rendering, done, failed }
    @Published private(set) var phase: Phase = .off
    @Published private(set) var output: URL?
    @Published private(set) var message: String?
    /// avancement de la fabrication, à part pour ne pas redessiner le lecteur à chaque image
    final class Progress: ObservableObject { @Published var value = 0.0 }
    let prog = Progress()
    private(set) var startDate = Date()
    static let maxSeconds = 180.0
    /// sens de la caméra : donné par iOS (`RotationCoordinator`), qui suit la façon dont on tient le téléphone
    private var device: AVCaptureDevice?
    private var dataOut: AVCaptureVideoDataOutput?
    private var coord: AVCaptureDevice.RotationCoordinator?
    private var watch: [NSKeyValueObservation] = []
    private weak var previewLayer: AVCaptureVideoPreviewLayer?

    let session = AVCaptureSession()
    private let cam = CamRecorder()
    private var audio: AudioRecorder?
    private var log: [(host: Double, pos: Double)] = []   // heure machine, position du son (s)
    private var logTimer: Timer?
    private var info: (amb: Ambiance, title: String, artist: String, print: UIImage)?
    private var configured = false

    var on: Bool { phase != .off }
    var showsResult: Bool { phase == .rendering || phase == .done || phase == .failed }

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if MirrorRec.shared.phase == .recording { MirrorRec.shared.stop() } }
        }
    }

    /// Mode miroir : la caméra s'allume et le disque devient un miroir
    func enter() {
        guard phase == .off else { return }
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                Deck.shared.say("Caméra refusée : Réglages → Platine → Caméra", 3.5); return
            }
            if !configured {
                guard let (d, o) = Self.configure(session, cam) else { Deck.shared.say("Pas de caméra trouvée"); return }
                device = d; dataOut = o
                configured = true
            }
            Orientation.portraitOnly(true)          // la vidéo est en 9:16 : le mode miroir reste en portrait
            output = nil; message = nil
            phase = .ready
            startCamera()
        }
    }

    /// Banc d'essai (simulateur, sans caméra)
    func testReady() { phase = .ready }

    /// Quitter le mode miroir (caméra éteinte)
    func leave() {
        if phase == .off { return }
        logTimer?.invalidate(); logTimer = nil
        if phase == .recording { Deck.shared.tapOutput(nil); audio?.close() }
        phase = .off
        Task { _ = await cam.finish() }
        stopCamera()
        Orientation.portraitOnly(false)
    }

    /// Le disque du lecteur montre la caméra : iOS dit dans quel sens la tourner
    func attach(_ layer: AVCaptureVideoPreviewLayer) {
        guard let device, layer !== previewLayer else { applyRotation(); return }
        previewLayer = layer
        let c = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        coord = c
        watch = [
            c.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { _, _ in
                DispatchQueue.main.async { MirrorRec.shared.applyRotation() } },
            c.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { _, _ in
                DispatchQueue.main.async { MirrorRec.shared.applyRotation() } },
        ]
        applyRotation()
    }
    func applyRotation() {
        guard let c = coord else { return }
        let p = c.videoRotationAngleForHorizonLevelPreview
        if let pc = previewLayer?.connection, pc.isVideoRotationAngleSupported(p), pc.videoRotationAngle != p { pc.videoRotationAngle = p }
        // pendant une prise, l'image enregistrée garde son sens (sinon le fichier change de taille en route)
        let k = c.videoRotationAngleForHorizonLevelCapture
        if phase != .recording, let oc = dataOut?.connection(with: .video), oc.isVideoRotationAngleSupported(k), oc.videoRotationAngle != k {
            oc.videoRotationAngle = k
        }
    }

    /// Refaire une prise
    func again() {
        output = nil; message = nil
        phase = .ready
        startCamera()
    }

    /// Lance l'enregistrement (et la lecture si elle était en pause)
    func record(amb: Ambiance, title: String, artist: String, print: UIImage) {
        guard phase == .ready else { return }
        let deck = Deck.shared
        guard deck.currentPCM != nil else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Miroir", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let ar = try? AudioRecorder(url: dir.appendingPathComponent("son.caf"), format: deck.outputFormat) else {
            deck.say("Enregistrement impossible"); return
        }
        info = (amb, title, artist, print)
        audio = ar
        log = []
        cam.start(url: dir.appendingPathComponent("camera.mov"), clock: session.synchronizationClock)
        deck.tapOutput { buf, when in ar.write(buf, when) }
        let tm = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
            MainActor.assumeIsolated { MirrorRec.shared.tick() }
        }
        RunLoop.main.add(tm, forMode: .common)        // continue pendant un geste ou un défilement
        logTimer = tm
        if !deck.isPlaying { deck.play() }
        startDate = Date()
        phase = .recording
    }

    private func tick() {
        log.append((CACurrentMediaTime(), Deck.shared.time))
        if Date().timeIntervalSince(startDate) >= Self.maxSeconds { stop() }
    }

    /// Fin de la prise : la vidéo est fabriquée
    func stop() {
        guard phase == .recording else { return }
        logTimer?.invalidate(); logTimer = nil
        Deck.shared.tapOutput(nil)
        audio?.close()
        prog.value = 0
        phase = .rendering
        stopCamera()
        Task { await render() }
    }

    private func fail(_ m: String) { message = m; phase = .failed }

    private func render() async {
        guard let ar = audio, let info, let pcm = Deck.shared.currentPCM else { fail("Vidéo non créée."); return }
        let camRes = await cam.finish()
        guard let a0 = ar.firstHost else { fail("Aucun son enregistré."); return }
        do {
            let dir = ar.url.deletingLastPathComponent()
            let url = ar.url, sr = ar.sr
            // 1. le son tel qu'on l'a entendu
            let pcmAudio = try await Task.detached(priority: .userInitiated) { try Self.readAudio(url) }.value
            guard pcmAudio.L.count > Int(sr / 2) else { fail("Prise trop courte."); return }
            let audioURL = dir.appendingPathComponent("son.m4a")
            try await Task.detached(priority: .userInitiated) { try VideoExporter.writeAudio(pcmAudio, sr: sr, to: audioURL) }.value
            prog.value = 0.05
            // 2. les images : même dessin que l'export, disque miroir
            var job = VideoJob(pcm: pcm, mode: .range(start: 0, end: 1), seconds: 0, step: 1, gain: 1,
                               amb: info.amb, print: info.print, title: info.title, artist: info.artist)
            job.rate = sr
            let frames = VideoFrames(job: job, audio: pcmAudio)
            let angles = Self.angles(log, start: a0, count: frames.frameCount)
            var reader: CamReader?
            if let c = camRes { reader = try? await CamReader.open(c.0, offset: c.1 - a0) }
            frames.mirror = .init(cam: { t in reader?.image(at: t) },
                                  angle: { t in angles.isEmpty ? 0 : angles[min(angles.count - 1, max(0, Int((t * Double(VideoFrames.fps)).rounded())))] })
            let videoURL = dir.appendingPathComponent("image.mp4")
            try await VideoExporter.encode(frames, to: videoURL, cancelled: { MirrorRec.shared.phase != .rendering }) { f in
                MirrorRec.shared.prog.value = 0.05 + 0.9 * f
            }
            guard phase == .rendering else { return }
            // 3. image + son
            let safe = info.title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|")).joined(separator: " ").prefix(60)
            let out = dir.appendingPathComponent("\(safe) - Platine miroir.mp4")
            try await VideoExporter.mux(video: videoURL, audio: audioURL, to: out)
            for f in [audioURL, videoURL, url] { try? FileManager.default.removeItem(at: f) }
            if let c = camRes { try? FileManager.default.removeItem(at: c.0) }
            output = out
            phase = .done
        } catch {
            fail("Vidéo non créée : \(error.localizedDescription)")
        }
    }

    /// Angle du disque à chaque image (radians, sens des aiguilles) : un tour = 10 s de son, comme au lecteur ;
    /// suit le scratch et la vitesse ; un saut (retour de loop, autre endroit) ne fait pas sauter le disque
    private static func angles(_ log: [(host: Double, pos: Double)], start: Double, count: Int) -> [Double] {
        guard log.count > 1 else { return [] }
        var cum = [Double](repeating: 0, count: log.count)
        for k in 1..<log.count {
            let d = log[k].pos - log[k - 1].pos
            cum[k] = cum[k - 1] + (abs(d) > 0.5 ? 0 : d)
        }
        var out = [Double](repeating: 0, count: count), k = 0
        for i in 0..<count {
            let h = start + Double(i) / Double(VideoFrames.fps)
            while k < log.count - 2 && log[k + 1].host <= h { k += 1 }
            let a = log[k], b = log[k + 1]
            let f = max(0, min(1, (h - a.host) / max(0.001, b.host - a.host)))
            out[i] = -2 * Double.pi * (cum[k] + (cum[k + 1] - cum[k]) * f) / DiscState.turnSeconds
        }
        return out
    }

    nonisolated private static func readAudio(_ url: URL) throws -> (L: [Float], R: [Float]) {
        let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let n = Int(f.length)
        guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(n)) else { return ([], []) }
        try f.read(into: buf)
        let m = Int(buf.frameLength)
        guard let ch = buf.floatChannelData else { return ([], []) }
        let L = Array(UnsafeBufferPointer(start: ch[0], count: m))
        let R = buf.format.channelCount > 1 ? Array(UnsafeBufferPointer(start: ch[1], count: m)) : L
        return (L, R)
    }

    // MARK: caméra
    nonisolated private static func configure(_ s: AVCaptureSession, _ cam: CamRecorder) -> (AVCaptureDevice, AVCaptureVideoDataOutput)? {
        s.beginConfiguration()
        defer { s.commitConfiguration() }
        #if !targetEnvironment(macCatalyst)
        s.automaticallyConfiguresApplicationAudioSession = false     // vidéo seule : on ne touche pas au son de la platine
        #endif
        if s.canSetSessionPreset(.hd1280x720) { s.sessionPreset = .hd1280x720 }
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: dev), s.canAddInput(input) else { return nil }
        s.addInput(input)
        let out = AVCaptureVideoDataOutput()
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(cam, queue: cam.queue)
        guard s.canAddOutput(out) else { return nil }
        s.addOutput(out)
        if let c = out.connection(with: .video), c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = true      // comme un miroir
        }
        return (dev, out)
    }
    private func startCamera() {
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { if !s.isRunning { s.startRunning() } }
    }
    private func stopCamera() {
        let s = session
        DispatchQueue.global(qos: .utility).async { if s.isRunning { s.stopRunning() } }
    }
}

/// Écrit le son qui sort de la platine (appelé par le moteur, hors du fil audio)
final class AudioRecorder: @unchecked Sendable {
    private var file: AVAudioFile?
    private let lock = NSLock()
    let url: URL
    let sr: Double
    private(set) var firstHost: Double?
    init(url: URL, format: AVAudioFormat) throws {
        self.url = url; sr = format.sampleRate
        file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }
    func write(_ b: AVAudioPCMBuffer, _ when: AVAudioTime) {
        lock.lock(); defer { lock.unlock() }
        guard let file else { return }
        if firstHost == nil {
            // heure de la 1re image du son (le dernier échantillon du bloc sort maintenant)
            firstHost = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime) : CACurrentMediaTime() - Double(b.frameLength) / sr
        }
        try? file.write(from: b)
    }
    func close() {
        lock.lock(); defer { lock.unlock() }
        file?.close(); file = nil
    }
}

/// Enregistre la caméra telle qu'elle arrive (déjà tournée et en miroir), en H.264
final class CamRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "platine.miroir.camera")
    private var url: URL?, clock: CMClock?
    private var writer: AVAssetWriter?, input: AVAssetWriterInput?
    private var firstHost: Double?
    private var recording = false

    func start(url: URL, clock: CMClock?) {
        queue.async { self.url = url; self.clock = clock; self.writer = nil; self.input = nil; self.firstHost = nil; self.recording = true }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard recording, let url else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        if writer == nil {
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
            let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
            let inp = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000]])
            inp.expectsMediaDataInRealTime = true
            guard let wr = try? AVAssetWriter(outputURL: url, fileType: .mov), wr.canAdd(inp) else { recording = false; return }
            wr.add(inp)
            guard wr.startWriting() else { recording = false; return }
            wr.startSession(atSourceTime: pts)
            writer = wr; input = inp
            let host = clock.map { CMSyncConvertTime(pts, from: $0, to: CMClockGetHostTimeClock()) } ?? pts
            firstHost = CMTimeGetSeconds(host)
        }
        if let input, input.isReadyForMoreMediaData { input.append(sb) }
    }

    /// Arrête ; rend le fichier et l'heure machine de sa 1re image
    func finish() async -> (URL, Double)? {
        await withCheckedContinuation { (k: CheckedContinuation<(URL, Double)?, Never>) in
            queue.async {
                self.recording = false
                guard let w = self.writer, let inp = self.input, let h = self.firstHost else { k.resume(returning: nil); return }
                self.writer = nil; self.input = nil
                inp.markAsFinished()
                w.finishWriting { k.resume(returning: w.status == .completed ? (w.outputURL, h) : nil) }
            }
        }
    }
}

/// Relit la caméra enregistrée, image après image, au rythme de la vidéo
final class CamReader {
    private let reader: AVAssetReader
    private let out: AVAssetReaderTrackOutput
    private let offset: Double                     // 1re image de la caméra par rapport au début du son (s)
    private var first: Double?
    private var cur: (t: Double, img: CIImage)?, next: (t: Double, img: CIImage)?
    private var started = false

    private init(reader: AVAssetReader, out: AVAssetReaderTrackOutput, offset: Double) {
        self.reader = reader; self.out = out; self.offset = offset
    }
    static func open(_ url: URL, offset: Double) async throws -> CamReader? {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let r = try AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.alwaysCopiesSampleData = false
        guard r.canAdd(o) else { return nil }
        r.add(o)
        guard r.startReading() else { return nil }
        return CamReader(reader: r, out: o, offset: offset)
    }
    /// Image de la caméra au temps t de la vidéo (s) ; avant la 1re : la 1re
    func image(at t: Double) -> CIImage? {
        if !started { started = true; cur = read(); next = read() }
        while let n = next, n.t <= t { cur = n; next = read() }
        return cur?.img
    }
    private func read() -> (t: Double, img: CIImage)? {
        guard let sb = out.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sb) else { return nil }
        let p = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb))
        if first == nil { first = p }
        return (p - (first ?? p) + offset, CIImage(cvPixelBuffer: pb))
    }
}

// MARK: - Écrans
/// Le reflet de la caméra, en direct sur le disque du lecteur
struct CameraMirror: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> Preview {
        let v = Preview()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ v: Preview, context: Context) {}
    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            if window != nil { MirrorRec.shared.attach(preview) }
        }
    }
}

/// En haut du lecteur pendant le mode miroir : Enregistrer / Arrêter, Quitter
struct MirrorControls: View {
    @ObservedObject var rec = MirrorRec.shared
    let record: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            if rec.phase == .recording {
                Button { rec.stop() } label: {
                    HStack(spacing: 9) {
                        RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 12, height: 12)
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            let s = Int(Date().timeIntervalSince(rec.startDate))
                            Text(String(format: "%d:%02d", s / 60, s % 60)).monospacedDigit()
                        }
                    }
                    .font(.system(size: Theme.fs * 15, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 40).background(Color.red, in: Capsule())
                }
            } else {
                Button { rec.leave() } label: {
                    Image(systemName: "xmark").font(.system(size: Theme.fs * 16, weight: .semibold))
                        .frame(width: 42, height: 42).glass(Circle(), fallback: 0.14)
                }
                Button(action: record) {
                    HStack(spacing: 8) {
                        Circle().fill(.red).frame(width: 12, height: 12)
                        Text("Enregistrer")
                    }
                    .font(.system(size: Theme.fs * 15, weight: .semibold))
                    .padding(.horizontal, 16).frame(height: 40).glass(Capsule(), fallback: 0.14)
                }
            }
        }
    }
}

/// Après la prise : fabrication, aperçu, partage
struct MirrorResultView: View {
    @ObservedObject var rec = MirrorRec.shared
    @ObservedObject var prog = MirrorRec.shared.prog
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHead(title: "Vidéo miroir", left: nil, onRight: { rec.leave() })
            HStack {
                Spacer()
                Group {
                    if let u = rec.output { LoopingVideo(url: u) }
                    else { Color.white.opacity(0.06).overlay { if rec.phase == .rendering { ProgressView() } } }
                }
                .aspectRatio(9 / 16, contentMode: .fit)
                .frame(height: 380)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                Spacer()
            }
            switch rec.phase {
            case .rendering:
                ProgressView(value: prog.value).tint(Theme.main)
                Text("Création de la vidéo… \(Int(prog.value * 100)) %").font(.system(size: Theme.fs * 14))
            case .done:
                if let u = rec.output {
                    ShareLink(item: u) {
                        Label("Partager la vidéo", systemImage: "square.and.arrow.up").font(.system(size: Theme.fs * 17, weight: .bold))
                            .frame(maxWidth: .infinity).frame(height: 52).foregroundStyle(Theme.bg).background(Theme.main, in: Capsule())
                    }
                }
                Text("Instagram, TikTok, Enregistrer dans Photos… sont dans le menu de partage.").font(.system(size: Theme.fs * 13)).opacity(0.6)
                Button("Refaire une prise") { rec.again() }.foregroundStyle(Theme.accent)
            default:
                if let m = rec.message { Text(m).font(.system(size: Theme.fs * 13)).foregroundStyle(.orange) }
                Button("Refaire une prise") { rec.again() }.foregroundStyle(Theme.accent)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .foregroundStyle(.white)
        .background(Theme.bg.ignoresSafeArea())
        .interactiveDismissDisabled(rec.phase == .rendering)
    }
}

/// Bloquer l'écran en portrait (mode miroir) ou le libérer
@MainActor enum Orientation {
    static var mask: UIInterfaceOrientationMask = .allButUpsideDown
    static func portraitOnly(_ on: Bool) {
        if Mac.on { return }
        mask = on ? .portrait : .allButUpsideDown
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
            for w in scene.windows {
                var vc = w.rootViewController
                while let v = vc { v.setNeedsUpdateOfSupportedInterfaceOrientations(); vc = v.presentedViewController }
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { Orientation.mask }
    }
}
