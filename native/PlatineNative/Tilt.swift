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
    let id: String, section: String, name: String, hint: String, min: Double, max: Double, def: Double, step: Double
    static let all: [CDParam] = [
        // valeurs de départ = celles retenues par Mounir le 10 déc. (« c'est beaucoup mieux »)
        .init(id: "wInt", section: "Reflets droits", name: "Intensité", hint: "Cônes arc-en-ciel aux bords droits qui partent du centre. 0 : éteints.", min: 0, max: 1.5, def: 0.45, step: 0.05),
        .init(id: "wWidth", section: "Reflets droits", name: "Angle du cône (°)", hint: "Ouverture du cône quand le téléphone est à sa position de repos.", min: 4, max: 120, def: 30, step: 1),
        .init(id: "wWidthGain", section: "Reflets droits", name: "Ouverture avec l'inclinaison", hint: "Pencher vers toi / vers l'avant ouvre ou referme le cône (négatif = sens inverse).", min: -8, max: 8, def: -0.75, step: 0.25),
        .init(id: "wRot", section: "Reflets droits", name: "Direction du cône (°)", hint: "0 : vers la droite, 90 : vers le bas, 270 : vers le haut.", min: 0, max: 360, def: 135, step: 5),
        .init(id: "wRotGain", section: "Reflets droits", name: "Rotation avec l'inclinaison (°)", hint: "Pencher à gauche / à droite fait tourner les cônes autour du centre.", min: -300, max: 300, def: 60, step: 5),
        .init(id: "wCount", section: "Reflets droits", name: "Nombre de cônes", hint: "2 : face à face, comme sur un vrai CD.", min: 1, max: 4, def: 2, step: 1),
        .init(id: "intensity", section: "Reflets arrondis (calcul réaliste)", name: "Intensité des couleurs", hint: "0 : éteints, il ne reste que les reflets droits.", min: 0, max: 2, def: 0.55, step: 0.05),
        .init(id: "spacing", section: "Reflets arrondis (calcul réaliste)", name: "Finesse des sillons", hint: "Petit : cône large et un seul arc-en-ciel. Grand : arcs-en-ciel serrés et nombreux. Vrai CD : 1600.", min: 600, max: 4000, def: 750, step: 50),
        .init(id: "orders", section: "Reflets arrondis (calcul réaliste)", name: "Arcs-en-ciel superposés", hint: "Nombre de reflets colorés (un vrai CD en montre 2 ou 3).", min: 1, max: 8, def: 1, step: 1),
        .init(id: "spec", section: "Reflets arrondis (calcul réaliste)", name: "Reflet blanc", hint: "L'éclat blanc là où la lumière revient tout droit.", min: 0, max: 1.5, def: 0.55, step: 0.05),
        .init(id: "gloss", section: "Autocollant (pochette)", name: "Brillance", hint: "Reflet de la même lampe sur l'autocollant imprimé, comme un papier brillant. 0 : mat.", min: 0, max: 1.5, def: 0.2, step: 0.05),
        .init(id: "shine", section: "Autocollant (pochette)", name: "Netteté du reflet", hint: "Petit : papier satiné, reflet large et doux. Grand : vernis, petit éclat net.", min: 5, max: 600, def: 445, step: 5),
        .init(id: "eye", section: "Lumière (pour tous les reflets)", name: "Distance des yeux (mm)", hint: "Proche : reflets qui s'ouvrent et se courbent. Loin : plus droits.", min: 80, max: 1000, def: 840, step: 10),
        .init(id: "lightH", section: "Lumière (pour tous les reflets)", name: "Hauteur de la lumière (mm)", hint: "Basse : reflets vers les bords. Haute : vers le centre.", min: 30, max: 1500, def: 830, step: 10),
        .init(id: "lightAng", section: "Lumière (pour tous les reflets)", name: "Direction de la lumière (°)", hint: "D'où vient la lumière autour du disque.", min: 0, max: 360, def: 300, step: 5),
        .init(id: "lightDist", section: "Lumière (pour tous les reflets)", name: "Décalage de la lumière (mm)", hint: "0 : lampe juste au-dessus. Plus : lampe sur le côté.", min: 0, max: 800, def: 250, step: 10),
        .init(id: "gain", section: "Lumière (pour tous les reflets)", name: "Sensibilité à l'inclinaison", hint: "Combien la lumière bouge quand tu penches (négatif = sens inverse).", min: -2000, max: 2000, def: -625, step: 25),
        .init(id: "smooth", section: "Mouvement et fond", name: "Douceur du mouvement", hint: "0 : suit le geste instantanément. Plus : plus doux, un peu en retard.", min: 0, max: 0.95, def: 0.4, step: 0.05),
        .init(id: "base", section: "Mouvement et fond", name: "Fond du disque", hint: "0 : argent neutre (seuls les reflets font les couleurs). 1 : l'arc-en-ciel dessiné d'avant, en plus.", min: 0, max: 1, def: 0, step: 1),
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
                .float(c("intensity")), .float(c("spec")), .float(0.102),
                .float(c("wInt")), .float(c("wWidth")), .float(c("wWidthGain")), .float(c("wRot")), .float(c("wRotGain")), .float(c("wCount"))))
            .allowsHitTesting(false)
    }
}

/// L'impression du CD (qui tourne) ; avec une pochette et le mode expérimental, l'autocollant brille sous la lampe
struct PrintLayer: View {
    let image: UIImage
    let d: CGFloat
    let angle: Double
    let sticker: Bool
    @ObservedObject private var tilt = Tilt.shared
    @ObservedObject private var prefs = Prefs.shared
    var force = false                                   // Atelier : même si le réglage est éteint
    var body: some View {
        let img = Image(uiImage: image).resizable().interpolation(.high).frame(width: d, height: d).rotationEffect(.degrees(angle))
        if sticker && (prefs.tilt || force) && prefs.cd("gloss") > 0.001 {
            let c = prefs.cd
            img.layerEffect(ShaderLibrary.stickerGloss(
                .float2(d, d), .float2(tilt.v.x, tilt.v.y), .float(c("eye")), .float(c("lightH")),
                .float(c("lightAng") * .pi / 180), .float(c("lightDist")), .float(c("gain")),
                .float(c("gloss")), .float(c("shine"))), maxSampleOffset: .zero)
        } else {
            img
        }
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
                .zIndex(1)
            // disque en grand, toujours visible pendant qu'on règle
            ZStack {
                let d: CGFloat = 270
                Image(uiImage: DiscArt.shadow(d)).resizable().frame(width: d + 2 * DiscArt.shadowPad, height: d + 2 * DiscArt.shadowPad)
                CDSurface(d: d)
                if withPrint, let p = print { PrintLayer(image: p, d: d, angle: 0, sticker: Deck.shared.cover != nil, force: true) }
                Image(uiImage: DiscArt.sheen(d)).resizable().frame(width: d, height: d)
            }
            .frame(width: 300, height: 300)
            .allowsHitTesting(false)                        // l'ombre déborde du cadre : elle ne doit pas cacher le bouton OK
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            Text(String(format: "Inclinaison  %+.2f · %+.2f", tilt.v.x, tilt.v.y)).font(.system(size: 11, design: .monospaced)).opacity(0.45)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle("Avec l'impression du son en cours", isOn: $withPrint).tint(Theme.lime)
                    ForEach(Array(CDParam.all.enumerated()), id: \.1.id) { i, p in
                        if i == 0 || CDParam.all[i - 1].section != p.section {
                            Text(p.section.uppercased()).font(.system(size: 12, weight: .bold)).kerning(1).foregroundStyle(Theme.lime.opacity(0.8)).padding(.top, 10)
                        }
                        slider(p)
                    }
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
