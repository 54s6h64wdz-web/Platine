// Platine — app iPhone native.
// L'interface est la même que la web app (HTML/JS), affichée dans une vue web,
// mais avec un vrai accès aux dossiers iCloud (lecture des sons, écriture des pochettes).
import SwiftUI
import AVFoundation

@main
struct PlatineApp: App {
    init() {
        // Le son sort même avec l'iPhone en silencieux, et continue en arrière-plan
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
    }
    var body: some Scene {
        WindowGroup {
            PlatineView()
                .ignoresSafeArea()
                .preferredColorScheme(.dark)
                .background(Color(red: 0.059, green: 0.059, blue: 0.063))
        }
    }
}
