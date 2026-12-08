// Lecteur plein écran, disposé comme le prototype :
// titre + versions, CD (scratch), waveform à mesures, A · Downbeat · temps · B, transport, Edit.
import SwiftUI

/// État du disque (hors SwiftUI pour ne pas redessiner tout l'écran à chaque image)
final class DiscState {
    var angle: Double = 0
    var lastTime: Double = 0
    var touching = false
    var base: Double = 0, acc: Double = 0, lastFinger: Double = 0
    var hist: [(Double, Double)] = []
    static let turnSeconds = 10.0          // un tour visuel = 10 s de son
    static let secPerDeg = 1.8 * 0.4 / 360 // au doigt : 0,72 s de son par tour
}

struct PlayerView: View {
    @ObservedObject var deck: Deck
    @ObservedObject private var lib = Library.shared
    var close: () -> Void
    @State private var disc = DiscState()
    @State private var waveDrag: Double?
    @State private var zoom = 2                  // index dans zooms
    @State private var editing = false
    @State private var dragDown: CGFloat = 0
    @State private var screenW: CGFloat = 390
    private let zooms: [Double] = [2, 4, 8, 16, 32]

    private var project: Project? { deck.track.flatMap { lib.project(of: $0) } }
    private var amb: Ambiance {
        if let c = deck.cover, let a = Ambiance.fromCover(c) { return a }
        return Ambiance.forKey(project?.id ?? deck.track?.id ?? "")
    }

    var body: some View {
        let a = amb
        ZStack {
            AuraBackground(amb: a, playing: true)
            Grain(opacity: 0.1)
            VStack(spacing: 0) {
                topBar
                meta(a).padding(.top, 6)
                Spacer(minLength: 8)
                discView
                Spacer(minLength: 8)
                waveform.frame(height: 92)
                timesRow(a).padding(.top, 8)
                transport(a).padding(.top, 10)
                bottomRow.padding(.top, 8)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 6)
        }
        .foregroundStyle(.white)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { screenW = $0 }
        .offset(y: max(0, dragDown))
        .gesture(DragGesture(minimumDistance: 30).onChanged { v in
            if v.translation.height > abs(v.translation.width) * 1.5 && !disc.touching { dragDown = v.translation.height }
        }.onEnded { v in
            if dragDown > 140 || v.predictedEndTranslation.height > 400 { close() }
            withAnimation(.spring(duration: 0.3)) { dragDown = 0 }
        })
        .sheet(isPresented: $editing) {
            EditSheet(deck: deck).presentationDetents([.medium, .large]).presentationBackground(.ultraThinMaterial)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: haut
    private var topBar: some View {
        HStack(spacing: 10) {
            Button(action: close) { roundIcon("chevron.down") }
            Spacer()
            if let u = deck.track?.url { ShareLink(item: u) { roundIcon("square.and.arrow.up") } }
            Button { editing = true } label: {
                Text("Modifier").font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 16).frame(height: 40)
                    .background(.white.opacity(0.14), in: Capsule())
            }
        }
        .padding(.top, 4)
    }
    private func roundIcon(_ n: String) -> some View {
        Image(systemName: n).font(.system(size: 17, weight: .semibold))
            .frame(width: 42, height: 42).background(.white.opacity(0.14), in: Circle())
    }

    private func meta(_ a: Ambiance) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(project?.name ?? deck.track?.title ?? "—")
                .font(Theme.display(26)).foregroundStyle(a.title).lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 6) {
                Text("genetic").font(.system(size: 14, weight: .medium)).foregroundStyle(a.sub)
                if let b = fmtBpm(deck.bpm) { Chip(text: b) }
                if let k = deck.track?.key { Chip(text: k) }
                if deck.loading { ProgressView().tint(.white).scaleEffect(0.8) }
            }
            if let p = project, p.list.count > 1 {
                ScrollViewReader { sp in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text("Versions").font(.system(size: 12, weight: .semibold)).opacity(0.6)
                            ForEach(p.list) { t in
                                Button { deck.switchVersion(t) } label: {
                                    Chip(text: (t == p.main ? "★ " : "") + p.label(t), on: t == deck.track)
                                }
                                .id(t.id)
                            }
                        }
                    }
                    .onAppear { if let id = deck.track?.id { sp.scrollTo(id, anchor: .center) } }
                }
            }
            if let e = deck.error { Text(e).font(.system(size: 13)).foregroundStyle(.orange) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: disque
    private var printImage: UIImage {
        let t = deck.track
        let year = Calendar.current.component(.year, from: t?.modified ?? Date())
        return DiscPrint.image(title: project?.name ?? t?.title ?? "Platine", artist: "genetic", bpm: deck.bpm, year: year,
                               cover: deck.cover, coverKey: t?.coverURL?.path ?? project?.cover?.path ?? "")
    }
    /// Taille du disque comme le prototype : 74 % de la largeur, 320 pt maximum
    private var discMax: CGFloat { min(320, max(160, screenW * 0.74)) }
    private var discView: some View {
        GeometryReader { g in
            let d = floor(min(g.size.width, g.size.height))
            let center = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            let img = printImage
            ZStack {
                // parties fixes : images calculées une seule fois
                Image(uiImage: DiscArt.shadow(d)).resizable()
                    .frame(width: d + 2 * DiscArt.shadowPad, height: d + 2 * DiscArt.shadowPad)
                    .allowsHitTesting(false)
                Image(uiImage: DiscArt.base(d)).resizable().frame(width: d, height: d)
                // seule l'impression tourne (120 images/s)
                TimelineView(.animation) { _ in
                    Image(uiImage: img).resizable().interpolation(.high)
                        .frame(width: d, height: d)
                        .rotationEffect(.degrees(currentAngle()))
                }
                Image(uiImage: DiscArt.sheen(d)).resizable().frame(width: d, height: d).allowsHitTesting(false)
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in fingerChanged(v, center: center) }
                    .onEnded { v in fingerEnded(v) }
            )
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: discMax)
    }
    private func currentAngle() -> Double {
        let t = deck.time
        if disc.touching { disc.angle = disc.base + disc.acc }
        else if disc.lastTime != 0 { disc.angle += (t - disc.lastTime) * 360 / DiscState.turnSeconds }
        disc.lastTime = t
        return disc.angle
    }
    private func fingerChanged(_ v: DragGesture.Value, center: CGPoint) {
        let ang = atan2(v.location.y - center.y, v.location.x - center.x) * 180 / .pi
        let t = v.time.timeIntervalSinceReferenceDate
        if !disc.touching {
            disc.touching = true
            disc.base = disc.angle; disc.acc = 0; disc.lastFinger = ang; disc.hist = [(t, 0)]
            deck.scratchBegin()
            return
        }
        var d = ang - disc.lastFinger
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        disc.lastFinger = ang; disc.acc += d
        disc.hist.append((t, disc.acc)); if disc.hist.count > 30 { disc.hist.removeFirst(disc.hist.count - 30) }
        deck.scratchMove([(t, disc.acc * DiscState.secPerDeg)])
    }
    private func fingerEnded(_ v: DragGesture.Value) {
        let t = v.time.timeIntervalSinceReferenceDate
        let recent = disc.hist.filter { t - $0.0 < 0.1 }
        var w = 0.0
        if let f = recent.first, let l = recent.last, l.0 - f.0 > 0.01 { w = (l.1 - f.1) / (l.0 - f.0) }
        disc.touching = false
        disc.lastTime = deck.time
        deck.scratchEnd(abs(disc.acc) < 0.5 && recent.count < 2 ? 0 : w * DiscState.secPerDeg)
    }

    // MARK: waveform (le son défile sous le trait central, mesures en lignes verticales)
    private var waveform: some View {
        GeometryReader { g in
            ZStack(alignment: .topTrailing) {
                // le Canvas ne se redessine que si ce qu'il capture change : on lui passe le temps de lecture
                TimelineView(.animation) { ctx in
                    let now = ctx.date
                    let t = deck.time
                    Canvas { c, size in _ = now; drawWave(c, size, t) }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { v in
                        if waveDrag == nil { waveDrag = deck.time }
                        deck.seek((waveDrag ?? 0) - Double(v.translation.width / g.size.width) * zooms[zoom])
                    }
                    .onEnded { _ in waveDrag = nil })
                HStack(spacing: 14) {
                    Button { zoom = min(zooms.count - 1, zoom + 1) } label: { Text("−").font(.system(size: 18, weight: .semibold)) }
                    Button { zoom = max(0, zoom - 1) } label: { Text("+").font(.system(size: 18, weight: .semibold)) }
                }
                .foregroundStyle(.white.opacity(0.55)).offset(y: -26)
            }
        }
    }
    private func drawWave(_ c: GraphicsContext, _ size: CGSize, _ t: Double) {
        let peaks = deck.peaks, dur = deck.duration
        guard !peaks.isEmpty, dur > 0 else { return }
        let window = zooms[zoom]
        let cx = size.width / 2, mid = size.height / 2
        let pxPerSec = size.width / window
        // mesures
        if let bar = deck.bar, bar * pxPerSec > 6 {
            let db = deck.s.downbeat
            var k = Int(floor((t - window / 2 - db) / bar))
            let every = bar * pxPerSec < 26 ? 4 : 1
            while true {
                let bt = db + Double(k) * bar
                let x = cx + CGFloat(bt - t) * pxPerSec
                if x > size.width { break }
                if x >= 0 && bt >= 0 && bt <= dur {
                    let strong = k % 4 == 0
                    c.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(strong ? 0.28 : 0.14)))
                    if k >= 0 && k % every == 0 {
                        c.draw(Text("\(k + 1)").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.5)),
                               at: CGPoint(x: x + 3, y: size.height - 2), anchor: .bottomLeading)
                    }
                }
                k += 1
            }
        }
        // barres
        var played = Path(), ahead = Path()
        var x: CGFloat = 0
        while x < size.width {
            let tt = t + Double((x - cx) / pxPerSec)
            if tt >= 0 && tt <= dur {
                let i = min(peaks.count - 1, Int(tt / dur * Double(peaks.count)))
                let h = max(1.5, CGFloat(peaks[i]) * size.height * 0.44)
                let r = CGRect(x: x, y: mid - h, width: 2.4, height: h * 2)
                if x < cx { played.addRoundedRect(in: r, cornerSize: CGSize(width: 1.2, height: 1.2)) }
                else { ahead.addRoundedRect(in: r, cornerSize: CGSize(width: 1.2, height: 1.2)) }
            }
            x += 4.5
        }
        c.fill(played, with: .color(.white.opacity(0.95)))
        c.fill(ahead, with: .color(.white.opacity(0.5)))
        // boucle
        if let L = deck.loopRange {
            let x0 = cx + CGFloat(L.0 - t) * pxPerSec, x1 = cx + CGFloat(L.1 - t) * pxPerSec
            let r = CGRect(x: max(0, x0), y: 0, width: max(0, min(size.width, x1) - max(0, x0)), height: size.height)
            c.fill(Path(r), with: .color(Theme.accent.opacity(0.10)))
            for xx in [x0, x1] where xx >= 0 && xx <= size.width {
                c.fill(Path(CGRect(x: xx - 1, y: 0, width: 2, height: size.height)), with: .color(Theme.accent))
            }
        }
        c.fill(Path(CGRect(x: cx - 1, y: -4, width: 2, height: size.height + 8)), with: .color(.white))
    }

    // MARK: A · Downbeat · temps · B
    private func timesRow(_ a: Ambiance) -> some View {
        HStack(spacing: 8) {
            abButton("A", on: deck.s.a != nil) { deck.s.a != nil && deck.s.b != nil ? deck.clearAB() : deck.setA() }
            Button { deck.setDownbeat() } label: {
                Text("Downbeat").font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 14).frame(height: 40)
                    .background(.white.opacity(0.14), in: Capsule())
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                HStack(spacing: 6) {
                    Text(fmtTime(deck.time)).fontWeight(.bold)
                    Text("/").opacity(0.4)
                    Text(fmtTime(deck.duration)).opacity(0.75)
                }
                .font(.system(size: 15).monospacedDigit())
            }
            Spacer()
            abButton("B", on: deck.s.b != nil) { deck.setB() }
        }
    }
    private func abButton(_ s: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(s).font(.system(size: 16, weight: .bold))
                .frame(width: 42, height: 42)
                .foregroundStyle(on ? .white : Theme.accent)
                .background(on ? Theme.accent : .clear, in: Circle())
                .overlay(Circle().stroke(Theme.accent, lineWidth: 1.6))
        }
    }

    // MARK: transport
    private func transport(_ a: Ambiance) -> some View {
        HStack {
            Button { deck.s.reverse.toggle() } label: {
                Image(systemName: "backward.fill").font(.system(size: 17, weight: .bold))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(deck.s.reverse ? .white : .white.opacity(0.8))
                    .background(deck.s.reverse ? Color(red: 0.23, green: 0.51, blue: 0.96) : .white.opacity(0.12), in: Circle())
            }
            Spacer()
            Button { deck.prev() } label: { Image(systemName: "backward.end.fill").font(.system(size: 28)) }
            Spacer()
            Button { deck.toggle() } label: {
                Image(systemName: deck.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(a.playFg)
                    .frame(width: 80, height: 80)
                    .background(a.play, in: Circle())
                    .overlay(Circle().stroke(deck.loopRange != nil ? Theme.accent : .clear, lineWidth: 3).padding(-4))
                    .shadow(color: a.play.opacity(0.35), radius: 16)
            }
            Spacer()
            Button { deck.next() } label: { Image(systemName: "forward.end.fill").font(.system(size: 28)) }
            Spacer()
            Button { deck.toggleLoop() } label: {
                Image(systemName: "repeat").font(.system(size: 17, weight: .bold))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(deck.s.loopOn ? .white : .white.opacity(0.8))
                    .background(deck.s.loopOn ? Theme.accent : .white.opacity(0.12), in: Circle())
            }
        }
    }

    private var bottomRow: some View {
        HStack(spacing: 10) {
            Button {
                deck.repeatMode = deck.repeatMode == .off ? .all : deck.repeatMode == .all ? .one : .off
            } label: {
                Image(systemName: deck.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(deck.repeatMode == .off ? .white.opacity(0.6) : Theme.lime)
                    .background(.white.opacity(0.1), in: Circle())
            }
            Spacer()
            Button { editing = true } label: {
                HStack(spacing: 8) { Image(systemName: "slider.horizontal.3"); Text("Edit") }
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.horizontal, 18).frame(height: 44)
                    .background(.white.opacity(0.14), in: Capsule())
            }
        }
    }
}

// MARK: - Feuille Edit : Vitesse / Volume / Loop
struct EditSheet: View {
    @ObservedObject var deck: Deck
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var taps: [Date] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 6) {
                ForEach(Array(["Vitesse", "Volume", "Loop"].enumerated()), id: \.offset) { i, n in
                    Button { tab = i } label: {
                        Text(n).font(.system(size: 16, weight: .semibold))
                            .padding(.horizontal, 16).frame(height: 40)
                            .foregroundStyle(tab == i ? Theme.bg : .white.opacity(0.8))
                            .background(tab == i ? Color.white : .clear, in: Capsule())
                    }
                }
                Spacer()
                Button { dismiss() } label: {
                    Text("OK").font(.system(size: 16, weight: .bold)).padding(.horizontal, 18).frame(height: 40)
                        .foregroundStyle(Theme.bg).background(Color.white, in: Capsule())
                }
            }
            switch tab {
            case 0: speedTab
            case 1: gainTab
            default: loopTab
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    private var speedTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("", selection: $deck.s.tempo) { Text("Varispeed").tag(false); Text("Tempo").tag(true) }
                .pickerStyle(.segmented)
            Text(deck.s.tempo ? "La vitesse change, la tonalité reste la même." : "Vitesse et tonalité bougent ensemble, comme sur une platine.")
                .font(.system(size: 14)).opacity(0.7)
            card {
                HStack {
                    Text("Vitesse").opacity(0.8)
                    Spacer()
                    Text("\(Int((deck.s.rate * 100).rounded())) %").font(.system(size: 22, weight: .bold).monospacedDigit())
                    Button("Réinitialiser") { deck.s.rate = 1 }.font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 12).frame(height: 32).background(.white.opacity(0.12), in: Capsule())
                }
                Slider(value: $deck.s.rate, in: 0.5...1.5, step: 0.01).tint(.white)
                if let b = deck.bpm { Text("≈ \(Int((b * deck.s.rate).rounded())) BPM").font(.system(size: 13)).opacity(0.6) }
            }
            Toggle("Lecture à l'envers", isOn: $deck.s.reverse).tint(Color(red: 0.23, green: 0.51, blue: 0.96))
        }
    }

    private var gainTab: some View {
        card {
            HStack {
                Text("Volume").opacity(0.8)
                Spacer()
                Text("\(Int((deck.s.gain * 100).rounded())) %").font(.system(size: 22, weight: .bold).monospacedDigit())
                Button("Réinitialiser") { deck.s.gain = 1 }.font(.system(size: 14, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 32).background(.white.opacity(0.12), in: Capsule())
            }
            Slider(value: $deck.s.gain, in: 0...2, step: 0.01).tint(.white)
        }
    }

    private var loopTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Loop sur les mesures", isOn: Binding(get: { deck.s.loopOn }, set: { deck.setLoopOn($0) })).tint(Theme.accent)
            card {
                HStack {
                    Text("BPM").opacity(0.8)
                    Spacer()
                    TextField("BPM", value: $deck.s.bpm, format: .number)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        .font(.system(size: 20, weight: .bold)).frame(width: 90)
                    Button("Tap") { tap() }.font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 14).frame(height: 34).background(.white.opacity(0.14), in: Capsule())
                }
                if deck.s.bpm == nil, let b = deck.track?.bpm { Text("Lu dans le nom : \(fmtBpm(b) ?? "")").font(.system(size: 13)).opacity(0.6) }
            }
            card {
                HStack {
                    Text("Downbeat").opacity(0.8)
                    Spacer()
                    Text(String(format: "%.3f s", deck.s.downbeat)).font(.system(size: 17, weight: .semibold).monospacedDigit())
                    Button("Ici") { deck.setDownbeat() }.font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 12).frame(height: 32).background(.white.opacity(0.14), in: Capsule())
                    Button("0") { deck.s.downbeat = 0 }.font(.system(size: 14, weight: .bold))
                        .padding(.horizontal, 12).frame(height: 32).background(.white.opacity(0.14), in: Capsule())
                }
            }
            if let L = deck.loopRange, let bar = deck.bar {
                let n = Int(((L.1 - L.0) / bar).rounded())
                Text("\(n) mesure\(n > 1 ? "s" : "") · \(String(format: "%.2f", L.1 - L.0)) s" + (L.0 > 0.001 ? " · intro de \(String(format: "%.2f", L.0)) s jouée une fois" : ""))
                    .font(.system(size: 14)).opacity(0.7)
            } else if deck.bpm == nil {
                Text("Indique le BPM (ou tape le tempo avec Tap) pour activer la loop.").font(.system(size: 14)).opacity(0.7)
            }
            if deck.s.a != nil || deck.s.b != nil {
                Button("Effacer la boucle A/B") { deck.clearAB() }.foregroundStyle(Theme.accent)
            }
        }
    }

    private func tap() {
        let now = Date()
        taps = taps.filter { now.timeIntervalSince($0) < 3 } + [now]
        guard taps.count >= 3 else { return }
        let ints = zip(taps.dropFirst(), taps).map { $0.timeIntervalSince($1) }
        let avg = ints.reduce(0, +) / Double(ints.count)
        deck.s.bpm = (60 / avg * 10).rounded() / 10
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10, content: c)
            .padding(16)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
    }
}
