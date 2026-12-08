// Banc d'essai des noms : lit noms.tsv, passe chaque nom dans Names (comme l'app), compare.
// Lancer : ./lancer.sh (compile Names.swift de l app + ce fichier, puis l exécute)
import Foundation

struct Cas { let nom: String; let bpm: String; let ton: String; let groupe: String; let ligne: Int }
let chemin = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "noms.tsv"
let texte = try! String(contentsOfFile: chemin, encoding: .utf8)
var cas: [Cas] = []
for (i, l) in texte.components(separatedBy: "\n").enumerated() {
    if l.hasPrefix("#") || l.trimmingCharacters(in: .whitespaces).isEmpty { continue }
    let c = l.components(separatedBy: "\t")
    func f(_ k: Int) -> String { k < c.count ? c[k].trimmingCharacters(in: .whitespaces) : "" }
    cas.append(Cas(nom: f(0), bpm: f(1), ton: f(2), groupe: f(3), ligne: i + 1))
}

var ok = 0, total = 0
var erreurs: [String] = []
func verifie(_ bon: Bool, _ msg: String) { total += 1; if bon { ok += 1 } else { erreurs.append(msg) } }

// 1) BPM et tonalité
for c in cas {
    let m = Names.meta(c.nom)
    if !c.bpm.isEmpty {
        let attendu = c.bpm == "-" ? nil : Double(c.bpm)
        verifie(m.bpm == attendu, "BPM   « \(c.nom) » : attendu \(c.bpm), lu \(m.bpm.map { String($0) } ?? "-")")
    }
    if !c.ton.isEmpty {
        let attendu = c.ton == "-" ? nil : c.ton
        verifie(m.key == attendu, "TON   « \(c.nom) » : attendu \(c.ton), lu \(m.key ?? "-")")
    }
}

// 2) Regroupement en projets (même règle que Library.group : clé de version + sameWork)
let keys = cas.map { Names.vKey($0.nom) }
var parent = Array(0..<cas.count)
func find(_ x: Int) -> Int { var x = x; while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }; return x }
for a in 0..<cas.count { for b in (a + 1)..<cas.count where keys[a] == keys[b] && !keys[a].isEmpty || Names.sameWork(keys[a], keys[b]) {
    let ra = find(a), rb = find(b); if ra != rb { parent[ra] = rb }
} }
let avecGroupe = cas.indices.filter { !cas[$0].groupe.isEmpty }
for g in Set(avecGroupe.map { cas[$0].groupe }).sorted() {
    let membres = avecGroupe.filter { cas[$0].groupe == g }
    // tous ensemble ?
    let racines = Set(membres.map { find($0) })
    if membres.count > 1 {
        verifie(racines.count == 1, "GROUPE « \(g) » coupé en \(racines.count) : " + racines.map { r in membres.filter { find($0) == r }.map { "« \(cas[$0].nom) » [\(keys[$0])]" }.joined(separator: ", ") }.joined(separator: "  |  "))
    }
    // rien d'étranger mélangé ?
    let intrus = cas.indices.filter { racines.contains(find($0)) && cas[$0].groupe != g && !cas[$0].groupe.isEmpty }
    verifie(intrus.isEmpty, "MÉLANGE « \(g) » avec : " + intrus.map { "« \(cas[$0].nom) » [\(keys[$0])]" }.joined(separator: ", "))
}
// les noms par défaut (groupe vide et section « ne doivent rien regrouper ») : seuls
for i in cas.indices where cas[i].groupe.isEmpty && cas[i].bpm == "-" && cas[i].ton == "-" {
    let avec = cas.indices.filter { $0 != i && find($0) == find(i) }
    verifie(avec.isEmpty, "SEUL  « \(cas[i].nom) » est regroupé avec : " + avec.map { "« \(cas[$0].nom) »" }.joined(separator: ", "))
}

for e in erreurs { print("✗ " + e) }
print("\n\(ok) / \(total) vérifications réussies (\(cas.count) noms)")
