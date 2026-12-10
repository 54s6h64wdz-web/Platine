// Mode expérimental (Paramètres → Expérimental) : l'arc-en-ciel du CD calculé comme sur un vrai disque
// (shader Metal `cdLight`, voir CDLight.metal), qui bouge avec l'inclinaison du téléphone.
// Léger : capteurs à 60 Hz seulement quand le lecteur (ou l'Atelier reflets) est ouvert, coupés en
// arrière-plan et en mode Économie d'énergie ; une zone morte évite que les tremblements de la main
// réveillent l'écran ; seule la couche arc-en-ciel se redessine (sur la puce graphique).
import SwiftUI
import CoreMotion
import Combine

final class Tilt: ObservableObject {
    static let shared = Tilt()
    /// Inclinaison par rapport à la position de repos (gauche/droite, avant/arrière), en « g »
    @Published private(set) var v: CGPoint = .zero
    private let mm = CMMotionManager()
    private var users = 0, forced = 0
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
    func stop() { users = max(0, users - 1); if users == 0 && forced == 0 { pause() } }
    /// L'Atelier reflets : marche même si le réglage est éteint
    func startLab() { forced += 1; resume() }
    func stopLab() { forced = max(0, forced - 1); resume() }
    /// Le réglage a changé
    func refresh() { resume() }

    private var allowed: Bool {
        mm.isDeviceMotionAvailable && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && (forced > 0 || (users > 0 && Prefs.shared.tilt))
    }

    private func resume() {
        guard allowed else { pause(); return }
        guard !mm.isDeviceMotionActive else { return }
        fresh = true
        mm.deviceMotionUpdateInterval = 1 / 60
        mm.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let self, let g = m?.gravity else { return }
            self.update(g.x, g.y)
        }
    }

    private func pause() {
        if mm.isDeviceMotionActive { mm.stopDeviceMotionUpdates() }
        if v != .zero { withAnimation(.easeOut(duration: 0.4)) { v = .zero } }
    }

    private func update(_ x: Double, _ y: Double) {
        if fresh { gx = x; gy = y; rx = x; ry = y; fresh = false }
        let k = 1 - Prefs.shared.cd("smooth")                     // réactivité (Atelier)
        gx += (x - gx) * k; gy += (y - gy) * k
        rx += (gx - rx) * 0.004; ry += (gy - ry) * 0.004         // la position de repos se recale en ~8 s
        let n = CGPoint(x: gx - rx, y: -(gy - ry))
        if abs(n.x - v.x) + abs(n.y - v.y) > 0.002 { v = n }     // zone morte : pas de redessin pour un tremblement
    }
}

// MARK: - Réglages de l'effet (Atelier reflets)
struct CDParam: Identifiable {
    let id: String, name: String, hint: String, min: Double, max: Double, def: Double, step: Double
    static let all: [CDParam] = [
        .init(id: "spacing", name: "Finesse des sillons", hint: "Petit : cône large et un seul arc-en-ciel. Grand : arcs-en-ciel serrés et nombreux. Vrai CD : 1600.", min: 600, max: 4000, def: 1600, step: 50),
        .init(id: "orders", name: "Arcs-en-ciel superposés", hint: "Nombre de reflets colorés (un vrai CD en montre 2 ou 3).", min: 1, max: 8, def: 3, step: 1),
        .init(id: "eye", name: "Distance des yeux (mm)", hint: "Proche : le cône s'ouvre et se courbe. Loin : bandes plus droites.", min: 80, max: 1000, def: 320, step: 10),
        .init(id: "lightH", name: "Hauteur de la lumière (mm)", hint: "Basse : couleurs vers les bords. Haute : vers le centre.", min: 30, max: 1500, def: 450, step: 10),
        .init(id: "lightAng", name: "Direction de la lumière (°)", hint: "D'où vient la lumière autour du disque.", min: 0, max: 360, def: 300, step: 5),
        .init(id: "lightDist", name: "Décalage de la lumière (mm)", hint: "0 : lampe juste au-dessus. Plus : lampe sur le côté.", min: 0, max: 800, def: 260, step: 10),
        .init(id: "gain", name: "Sensibilité à l'inclinaison", hint: "Combien la lumière bouge quand tu penches (négatif = sens inverse).", min: -2000, max: 2000, def: 700, step: 25),
        .init(id: "intensity", name: "Intensité des couleurs", hint: "", min: 0, max: 2, def: 0.6, step: 0.05),
        .init(id: "spec", name: "Reflet blanc", hint: "L'éclat blanc là où la lumière revient tout droit.", min: 0, max: 1.5, def: 0.6, step: 0.05),
        .init(id: "smooth", name: "Douceur du mouvement", hint: "0 : suit le geste instantanément. Plus : plus doux, un peu en retard.", min: 0, max: 0.95, def: 0.4, step: 0.05),
        .init(id: "base", name: "Fond du disque", hint: "0 : argent neutre (seul le calcul fait les couleurs). 1 : l'arc-en-ciel dessiné d'avant, en plus.", min: 0, max: 1, def: 0, step: 1),
    ]
    static func byId(_ k: String) -> CDParam? { all.first { $0.id == k } }
}

/// La couche arc-en-ciel calculée, posée sur le disque argent ; seule cette vue se redessine quand on penche
struct CDLight: View {
    let d: CGFloat
    @ObservedObject private var tilt = Tilt.shared
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        let c = prefs.cd
        Circle().fill(.white).frame(width: d, height: d)
            .colorEffect(ShaderLibrary.cdLight(
                .float2(d, d), .float2(tilt.v.x, tilt.v.y),
                .float(c("spacing")), .float(c("orders")), .float(c("eye")), .float(c("lightH")),
                .float(c("lightAng") * .pi / 180), .float(c("lightDist")), .float(c("gain")),
                .float(c("intensity")), .float(c("spec")), .float(0.102)))
            .allowsHitTesting(false)
    }
}

/// Le disque vu par l'effet expérimental : fond argent (ou l'ancien), arc-en-ciel calculé
struct CDSurface: View {
    let d: CGFloat
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        ZStack {
            Image(uiImage: prefs.cd("base") > 0.5 ? DiscArt.base(d) : DiscArt.plainBase(d)).resizable().frame(width: d, height: d)
            CDLight(d: d)
        }
        .frame(width: d, height: d)
    }
}

/// Fond du disque au lecteur : l'image habituelle, ou l'effet expérimental si le réglage est allumé
struct DiscBaseLayer: View {
    let d: CGFloat
    @ObservedObject private var prefs = Prefs.shared
    var body: some View {
        if prefs.tilt { CDSurface(d: d) } else { Image(uiImage: DiscArt.base(d)).resizable().frame(width: d, height: d) }
    }
}

// MARK: - Atelier reflets (Paramètres → Expérimental)
struct CDLab: View {
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var tilt = Tilt.shared
    @Environment(\.dismiss) private var dismiss
    @State private var withPrint = true
    @State private var print: UIImage?

    var body: some View {
        VStack(spacing: 0) {
            SheetHead(title: "Atelier reflets", left: nil, onRight: { dismiss() })
                .padding(.horizontal, 20).padding(.top, 20)
            // disque en grand, toujours visible pendant qu'on règle
            ZStack {
                let d: CGFloat = 270
                Image(uiImage: DiscArt.shadow(d)).resizable().frame(width: d + 2 * DiscArt.shadowPad, height: d + 2 * DiscArt.shadowPad)
                CDSurface(d: d)
                if withPrint, let p = print { Image(uiImage: p).resizable().interpolation(.high).frame(width: d, height: d) }
                Image(uiImage: DiscArt.sheen(d)).resizable().frame(width: d, height: d)
            }
            .frame(width: 300, height: 300)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            Text(String(format: "Inclinaison  %+.2f · %+.2f", tilt.v.x, tilt.v.y)).font(.system(size: 11, design: .monospaced)).opacity(0.45)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle("Avec l'impression du son en cours", isOn: $withPrint).tint(Theme.lime)
                    ForEach(CDParam.all) { p in slider(p) }
                    HStack {
                        Button("Valeurs de départ") { prefs.cdVals = [:] }.foregroundStyle(Theme.accent)
                        Spacer()
                        Button("Copier les valeurs") { UIPasteboard.general.string = summary }.foregroundStyle(Theme.accent)
                    }
                    Text(summary).font(.system(size: 11, design: .monospaced)).opacity(0.45).textSelection(.enabled)
                    Text("Tout est gardé dès que tu bouges un curseur, et sert au lecteur quand le réglage « Reflets du CD » est allumé.")
                        .font(.system(size: 12)).opacity(0.5)
                }
                .padding(20)
            }
        }
        .foregroundStyle(.white)
        .background(Theme.bg.ignoresSafeArea())
        .onAppear { Tilt.shared.startLab(); print = Self.currentPrint() }
        .onDisappear { Tilt.shared.stopLab() }
    }

    private func slider(_ p: CDParam) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(p.name).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(fmt(prefs.cd(p.id), p)).font(.system(size: 14, design: .monospaced)).foregroundStyle(Theme.lime)
            }
            Slider(value: Binding(get: { prefs.cd(p.id) }, set: { prefs.cdVals[p.id] = $0 }), in: p.min...p.max, step: p.step)
                .tint(Theme.lime)
            if !p.hint.isEmpty { Text(p.hint).font(.system(size: 12)).opacity(0.5) }
        }
    }

    private func fmt(_ v: Double, _ p: CDParam) -> String { p.step >= 1 ? String(Int(v.rounded())) : String(format: "%.2f", v) }
    private var summary: String { CDParam.all.map { "\($0.id) \(fmt(prefs.cd($0.id), $0))" }.joined(separator: " · ") }

    @MainActor private static func currentPrint() -> UIImage? {
        let deck = Deck.shared
        guard let t = deck.track else { return nil }
        let year = Calendar.current.component(.year, from: t.modified)
        return DiscPrint.image(title: t.title, artist: Library.shared.meta(t).artist ?? "genetic", bpm: deck.bpm, year: year,
                               cover: deck.cover, coverKey: (t.coverURL?.path ?? "") + "\(Library.shared.coverStamp)")
    }
}
