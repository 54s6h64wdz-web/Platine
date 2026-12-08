// Aperçus Xcode (vérification visuelle sans iPhone)
import SwiftUI

private func fakeTrack(_ title: String, _ folder: String, days: Double, bpm: Double?) -> Track {
    Track(id: "/x/\(title).wav", url: URL(fileURLWithPath: "/x/\(title).wav"), title: title, stem: title, folder: folder,
          modified: Date().addingTimeInterval(-days * 86400), coverURL: nil, bpm: bpm, key: nil, duration: 27)
}

#Preview("Disque + ambiance") {
    ZStack {
        AuraBackground(amb: Ambiance.forKey("itscold"), playing: false)
        Grain(opacity: 0.1)
        VStack(alignment: .leading) {
            Text("itscold").font(Theme.display(26)).foregroundStyle(Ambiance.forKey("itscold").title)
            ZStack {
                DiscBase()
                Image(uiImage: DiscPrint.image(title: "itscold", artist: "genetic", bpm: 140, year: 2026, cover: nil, coverKey: ""))
                    .resizable().rotationEffect(.degrees(20))
            }
            .frame(width: 360, height: 360)
        }
    }
}

#Preview("Disque imprimé (pochette)") {
    let cover = ImageRenderer(content: LinearGradient(colors: [.purple, .orange, .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
        .overlay(Text("NOLAH").font(.system(size: 80, weight: .black)).foregroundStyle(.white)).frame(width: 600, height: 600)).uiImage
    return ZStack {
        AuraBackground(amb: Ambiance.fromCover(cover!) ?? .forKey("x"), playing: false)
        ZStack {
            DiscBase()
            Image(uiImage: DiscPrint.image(title: "Nolah", artist: "genetic", bpm: 140, year: 2026, cover: cover, coverKey: "nolah"))
                .resizable()
        }
        .frame(width: 360, height: 360)
    }
}

#Preview("Lignes bibliothèque") {
    let a = fakeTrack("itscold_140bpm", "AUDIO / LOOPS", days: 3, bpm: 140)
    let b = fakeTrack("itscold_NAS dead president", "AUDIO / LOOPS", days: 3, bpm: 140)
    let c = fakeTrack("itscold_pas screw", "AUDIO / LOOPS", days: 3, bpm: 140)
    let p = Project(id: a.id, name: "itscold", base: "itscold", list: [a, b, c], main: a, date: a.modified, bpm: 140)
    let d = fakeTrack("Le Feu (Prod GNetik)", "AUDIO / TRACKS", days: 3, bpm: 160)
    let q = Project(id: d.id, name: "Le Feu (Prod GNetik)", base: "", list: [d], main: d, date: d.modified, bpm: 160)
    return ZStack(alignment: .top) {
        Theme.bg.ignoresSafeArea()
        LibraryAura()
        VStack(alignment: .leading, spacing: 4) {
            Text("Platine").font(Theme.display(30)).foregroundStyle(Theme.lime).padding(.top, 60)
            ProjectRow(p: p, current: true, playing: true, open: {}, onPlay: {})
            ProjectRow(p: q, current: false, playing: false, open: {}, onPlay: {})
        }
        .padding(.horizontal, 20)
    }
}
