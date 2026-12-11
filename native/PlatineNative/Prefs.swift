// Paramètres de l'app (comme l'écran Paramètres de la V1), gardés sur l'iPhone
import Foundation
import Combine

final class Prefs: ObservableObject {
    static let shared = Prefs()
    private var ud: UserDefaults { .standard }

    @Published var autoNorm: Bool { didSet { ud.set(autoNorm, forKey: "p.autoNorm") } }
    @Published var loopDefault: Bool { didSet { ud.set(loopDefault, forKey: "p.loopDefault") } }
    @Published var autoBpm: Bool { didSet { ud.set(autoBpm, forKey: "p.autoBpm") } }
    /// "start" = début du fichier, "auto" = détection
    @Published var downDefault: String { didSet { ud.set(downDefault, forKey: "p.downDefault") } }
    /// "random" | "thermique" | "chrome"
    @Published var amb: String { didSet { ud.set(amb, forKey: "p.amb") } }
    @Published var coverAuto: Bool { didSet { ud.set(coverAuto, forKey: "p.coverAuto") } }
    @Published var monitor: Bool { didSet { ud.set(monitor, forKey: "p.monitor") } }
    /// Écrire titre, artiste, BPM, tonalité et pochette dans les fichiers audio (éteint par défaut)
    @Published var writeTags: Bool { didSet { ud.set(writeTags, forKey: "p.writeTags") } }
    /// Reflets du CD qui suivent l'inclinaison du téléphone
    @Published var tilt: Bool { didSet { ud.set(tilt, forKey: "p.tilt2"); Tilt.shared.refresh() } }
    /// Réglages de l'Atelier reflets (vide = valeurs de départ)
    @Published var cdVals: [String: Double] { didSet { ud.set(cdVals, forKey: "p.cdVals") } }
    func cd(_ k: String) -> Double { cdVals[k] ?? CDParam.byId(k)?.def ?? 0 }
    /// Familles de sons : retrouver les sons qui viennent de la même loop (empreintes calculées en fond)
    @Published var families: Bool { didSet { ud.set(families, forKey: "p.families"); if families { Families.shared.update(Library.shared.tracks) } } }
    /// Catégories affichées dans la bibliothèque
    @Published var tabs: [String: Bool] { didSet { ud.set(tabs, forKey: "p.tabs") } }
    /// Limiteur en sortie : le son ne sature jamais, même avec le volume poussé (allumé par défaut)
    @Published var limiter: Bool { didSet { ud.set(limiter, forKey: "p.limiter") } }
    /// Couleur principale de l'app (voir `Palette`, Theme.swift)
    @Published var mainColor: String { didSet { ud.set(mainColor, forKey: "p.mainColor"); Palette.current = Palette(rawValue: mainColor) ?? .citron } }
    @Published var disc: DiscConfig {
        didSet { if let d = try? JSONEncoder().encode(disc) { ud.set(d, forKey: "p.disc") } }
    }

    init() {
        let ud = UserDefaults.standard
        func b(_ k: String, _ d: Bool) -> Bool { ud.object(forKey: k) as? Bool ?? d }
        autoNorm = b("p.autoNorm", true)
        loopDefault = b("p.loopDefault", true)
        autoBpm = b("p.autoBpm", true)
        downDefault = ud.string(forKey: "p.downDefault") ?? "start"
        amb = ud.string(forKey: "p.amb") ?? "random"
        coverAuto = b("p.coverAuto", true)
        monitor = b("p.monitor", false)
        writeTags = b("p.writeTags", false)
        tilt = b("p.tilt2", true)                 // validé le 11 déc. : allumé par défaut (nouvelle clé pour l'allumer chez tous)
        cdVals = ud.dictionary(forKey: "p.cdVals") as? [String: Double] ?? [:]
        families = b("p.families", true)
        tabs = ud.dictionary(forKey: "p.tabs") as? [String: Bool] ?? [:]
        mainColor = ud.string(forKey: "p.mainColor") ?? Palette.citron.rawValue
        limiter = b("p.limiter", true)
        if let d = ud.data(forKey: "p.disc"), let v = try? JSONDecoder().decode(DiscConfig.self, from: d) { disc = v } else { disc = DiscConfig() }
    }

    func tabOn(_ k: String) -> Bool { tabs[k] ?? true }

    /// Paramètres repris de Platine.json (seulement ceux qui ont changé)
    func reload() {
        let n = Prefs()
        if autoNorm != n.autoNorm { autoNorm = n.autoNorm }
        if loopDefault != n.loopDefault { loopDefault = n.loopDefault }
        if autoBpm != n.autoBpm { autoBpm = n.autoBpm }
        if downDefault != n.downDefault { downDefault = n.downDefault }
        if amb != n.amb { amb = n.amb }
        if coverAuto != n.coverAuto { coverAuto = n.coverAuto }
        if writeTags != n.writeTags { writeTags = n.writeTags }
        if tilt != n.tilt { tilt = n.tilt }
        if cdVals != n.cdVals { cdVals = n.cdVals }
        if families != n.families { families = n.families }
        if tabs != n.tabs { tabs = n.tabs }
        if disc != n.disc { disc = n.disc }
    }
}
