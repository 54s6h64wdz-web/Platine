// Banc de mesure (« benchmark ») : lancé seulement avec l'argument -PlatineBench (depuis le Mac),
// jamais pendant un usage normal. Il passe par plusieurs écrans, mesure chaque seconde
// le processeur, la mémoire, les images/s et la chauffe, puis écrit Documents/bench-<nom>.json.
import SwiftUI
import QuartzCore

enum Bench {
    static let on = ProcessInfo.processInfo.arguments.contains("-PlatineBench")
    static var label: String {
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-PlatineBenchLabel"), i + 1 < a.count { return a[i + 1] }
        return "mesure"
    }
    static let showPlayer = Notification.Name("PlatineBenchShowPlayer")

    struct Sample: Codable { var fps: Int; var cpu: Double; var mem: Double; var thermal: Int }
    struct Result: Codable { var name: String; var samples: [Sample]; var cpuAvg: Double; var cpuMax: Double; var fpsMin: Int; var memAvg: Double; var thermalMax: Int }

    private static var started = false
    static let videoTest = ProcessInfo.processInfo.arguments.contains("-PlatineVideoTest")
    /// Vidéo miroir sans caméra (simulateur) : 8 s de prise, puis fabrication → Documents/mirror-test.mp4 et .txt
    static let mirrorTest = ProcessInfo.processInfo.arguments.contains("-PlatineMirrorTest")
    @MainActor static func runMirrorTest() async {
        let lib = Library.shared, deck = Deck.shared, rec = MirrorRec.shared
        for _ in 0..<60 where lib.tracks.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
        guard let t = lib.tracks.first(where: { !$0.cloud }) else { return }
        deck.load(t, in: [t], autoplay: false)
        for _ in 0..<60 where deck.currentPCM == nil { try? await Task.sleep(nanoseconds: 500_000_000) }
        let img = DiscPrint.image(title: t.title, artist: "genetic", bpm: deck.bpm, year: 2026, cover: nil, coverKey: "")
        rec.testReady()
        rec.record(amb: Ambiance.forKey(t.id), title: t.title, artist: "genetic", print: img)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        deck.seek(1)                                   // un saut au milieu : le disque ne doit pas sauter
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        let t0 = Date()
        rec.stop()
        while rec.phase == .rendering { try? await Task.sleep(nanoseconds: 200_000_000) }
        deck.pause()
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dst = docs.appendingPathComponent("mirror-test.mp4")
        try? FileManager.default.removeItem(at: dst)
        if let u = rec.output { try? FileManager.default.copyItem(at: u, to: dst) }
        let txt = "phase \(rec.phase), fabrication \(Date().timeIntervalSince(t0)) s, message \(rec.message ?? "aucun")"
        try? txt.write(to: docs.appendingPathComponent("mirror-test.txt"), atomically: true, encoding: .utf8)
    }
    /// Essai de l'export vidéo : un son, 10 s, le fichier et le temps mis dans Documents
    @MainActor static func runVideoTest() async {
        let lib = Library.shared, deck = Deck.shared
        for _ in 0..<60 where lib.tracks.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
        guard let p = lib.projects.first(where: { !$0.main.cloud && ($0.main.duration ?? 0) > 60 && $0.main.bpm != nil }) else { return }
        deck.load(p.main, in: [p.main], autoplay: false)
        for _ in 0..<60 where deck.currentPCM == nil || deck.loopRange == nil { try? await Task.sleep(nanoseconds: 500_000_000) }
        let amb = Ambiance.forKey(p.id)
        let year = Calendar.current.component(.year, from: p.main.modified)
        let img = DiscPrint.image(title: p.name, artist: "genetic", bpm: deck.bpm, year: year, cover: deck.cover, coverKey: p.main.coverURL?.path ?? "")
        guard let job = VideoJob.from(deck, seconds: 10, whole: false, amb: amb, print: img, title: p.name, artist: "genetic") else { return }
        let ex = VideoExporter()
        let t0 = Date()
        await ex.run(job)
        let dt = Date().timeIntervalSince(t0)
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dst = docs.appendingPathComponent("video-test.mp4")
        try? FileManager.default.removeItem(at: dst)
        if let u = ex.output { try? FileManager.default.copyItem(at: u, to: dst) }
        let txt = "durée vidéo \(job.duration) s, passages \(job.loopCount ?? 0), fabrication \(dt) s, erreur \(ex.error ?? "aucune")"
        try? txt.write(to: docs.appendingPathComponent("video-test.txt"), atomically: true, encoding: .utf8)
    }
    static func start() {
        if videoTest && !started { started = true; Task { @MainActor in await runVideoTest() }; return }
        if mirrorTest && !started { started = true; Task { @MainActor in await runMirrorTest() }; return }
        guard on, !started else { return }
        started = true
        UIApplication.shared.isIdleTimerDisabled = true
        Thread.detachNewThread { run() }
    }

    private static func main(_ f: @escaping () -> Void) { DispatchQueue.main.sync(execute: f) }

    private static func run() {
        let lib = Library.shared, deck = Deck.shared
        // attendre la bibliothèque
        for _ in 0..<60 { var n = 0; main { n = lib.tracks.count }; if n > 0 { break }; Thread.sleep(forTimeInterval: 0.5) }
        var track: Track?
        main { track = lib.projects.map(\.main).first { !$0.cloud && ($0.duration ?? 0) > 60 } ?? lib.tracks.first { !$0.cloud } }
        guard let t = track else { write([]); return }
        main { deck.benchSilent = true }
        var results: [Result] = []
        func scenario(_ name: String, _ setup: @escaping () -> Void) {
            main(setup)
            Thread.sleep(forTimeInterval: 4)                       // on laisse se poser
            results.append(measure(name, seconds: 20))
        }
        scenario("1. Bibliothèque, rien ne joue") { NotificationCenter.default.post(name: showPlayer, object: false) }
        scenario("2. Lecteur ouvert, en pause") { deck.load(t, in: [t], autoplay: false); NotificationCenter.default.post(name: showPlayer, object: true) }
        scenario("3. Lecteur, lecture") { deck.play() }
        scenario("4. Bibliothèque + mini-lecteur, lecture") { NotificationCenter.default.post(name: showPlayer, object: false) }
        scenario("5. Bibliothèque, en pause (mini-lecteur visible)") { deck.pause() }
        main { deck.pause(); deck.benchSilent = false; UIApplication.shared.isIdleTimerDisabled = false }
        write(results)
    }

    private static func measure(_ name: String, seconds: Int) -> Result {
        var fpsCounter: FPSCounter!
        main { fpsCounter = FPSCounter() }
        var s: [Sample] = []
        for _ in 0..<seconds {
            Thread.sleep(forTimeInterval: 1)
            var fps = 0
            main { fps = fpsCounter.fps }
            s.append(Sample(fps: fps, cpu: MonitorOverlay.cpu(), mem: MonitorOverlay.memMB(), thermal: ProcessInfo.processInfo.thermalState.rawValue))
        }
        main { fpsCounter.stop() }
        let body = s.dropFirst()
        return Result(name: name, samples: s,
                      cpuAvg: body.map(\.cpu).reduce(0, +) / Double(max(1, body.count)), cpuMax: body.map(\.cpu).max() ?? 0,
                      fpsMin: body.map(\.fps).min() ?? 0, memAvg: body.map(\.mem).reduce(0, +) / Double(max(1, body.count)),
                      thermalMax: s.map(\.thermal).max() ?? 0)
    }

    private static func write(_ r: [Result]) {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(r).write(to: dir.appendingPathComponent("bench-\(label).json"))
    }
}
