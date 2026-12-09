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
    static func start() {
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
