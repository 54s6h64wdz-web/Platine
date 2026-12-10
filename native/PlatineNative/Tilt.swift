// Reflets du CD qui suivent l'inclinaison du téléphone, comme un vrai disque qu'on tient dans la main.
// Mode expérimental (Paramètres). Léger : capteurs à 60 Hz, seulement quand le lecteur est ouvert, coupé en mode Économie d'énergie
// et en arrière-plan. Une zone morte évite que les tremblements de la main réveillent l'écran :
// seules les deux images de reflets tournent, le reste du disque ne bouge pas.
import SwiftUI
import CoreMotion
import Combine

final class Tilt: ObservableObject {
    static let shared = Tilt()
    /// Rotation des reflets arc-en-ciel (degrés)
    @Published private(set) var angle: Double = 0
    private let mm = CMMotionManager()
    private var users = 0
    private var gx = 0.0, gy = 0.0              // gravité lissée
    private var rx = 0.0, ry = 0.0              // position « neutre » (celle où on tient le téléphone), qui suit lentement
    private var fresh = true
    private var bag: Set<AnyCancellable> = []

    private init() {
        let nc = NotificationCenter.default
        nc.publisher(for: UIApplication.willResignActiveNotification).sink { [weak self] _ in self?.pause() }.store(in: &bag)
        nc.publisher(for: UIApplication.didBecomeActiveNotification).sink { [weak self] _ in self?.resume() }.store(in: &bag)
        nc.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.resume() }.store(in: &bag)
    }

    /// Le lecteur s'ouvre / se ferme
    func start() { users += 1; resume() }
    /// Le réglage a changé
    func refresh() { resume() }
    func stop() { users = max(0, users - 1); if users == 0 { pause() } }

    private var allowed: Bool { users > 0 && Prefs.shared.tilt && !ProcessInfo.processInfo.isLowPowerModeEnabled && mm.isDeviceMotionAvailable }

    private func resume() {
        guard allowed else { pause(); return }
        guard !mm.isDeviceMotionActive else { return }
        fresh = true
        mm.deviceMotionUpdateInterval = 1 / 60         // latence réduite : un relevé toutes les 17 ms
        mm.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let g = m?.gravity else { return }
            self.update(g.x, g.y)
        }
    }

    private func pause() {
        if mm.isDeviceMotionActive { mm.stopDeviceMotionUpdates() }
        if angle != 0 { withAnimation(.easeOut(duration: 0.4)) { angle = 0 } }
    }

    private func update(_ x: Double, _ y: Double) {
        if fresh { gx = x; gy = y; rx = x; ry = y; fresh = false }
        gx += (x - gx) * 0.6; gy += (y - gy) * 0.6           // lissage léger : suit le geste presque tout de suite
        rx += (gx - rx) * 0.004; ry += (gy - ry) * 0.004        // la position de repos se recale en ~8 s
        // incliner à gauche / à droite fait tourner l'arc-en-ciel, pencher vers soi / vers l'avant aussi (moins)
        let a = max(-70, min(70, (gx - rx) * 110 + (gy - ry) * 70))
        if abs(a - angle) > 0.3 { angle = a }                     // zone morte : pas de redessin pour un tremblement
    }
}

/// Une image du disque (arc-en-ciel ou reflets) qui tourne avec l'inclinaison ; seule cette vue se redessine
struct TiltImage: View {
    let image: UIImage
    let d: CGFloat
    var factor: Double = 1
    @ObservedObject private var tilt = Tilt.shared
    var body: some View {
        Image(uiImage: image).resizable().frame(width: d, height: d)
            .rotationEffect(.degrees(tilt.angle * factor))
            .allowsHitTesting(false)
    }
}
