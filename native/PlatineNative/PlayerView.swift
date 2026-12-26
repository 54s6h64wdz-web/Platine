// Lecteur plein écran, disposé comme la V1 :
// titre + versions, CD (scratch), forme d'onde à mesures, A · Downbeat · temps · B, transport, Edit.
import SwiftUI
import UniformTypeIdentifiers

/// État du disque (hors SwiftUI pour ne pas redessiner tout l'écran à chaque image)
final class DiscState {
    var angle: Double = 0
    var lastTime: Double = 0
    var touching = false
    var base: Double = 0, acc: Double = 0, lastFinger: Double = 0
    var hist: [(Double, Double)] = []
    var start: CGPoint = .zero, t0: Double = 0
    var swipe = false                      // grand geste vers le bas parti du disque : on ferme au lieu de scratcher
    static let turnSeconds = 10.0          // un tour visuel = 10 s de son
    /// au doigt : son qui défile par degré de disque (×0,4 → 0,72 s par tour)
    static var secPerDeg: Double { 1.8 * Prefs.shared.disc.fling / 360 }
}

struct PlayerView: View {
    @ObservedObject var deck: Deck
    @ObservedObject private var lib = Library.shared
    var close: () -> Void
    @State private var disc = DiscState()
    @State private var viewDrag: (start: Double, cur: Double)?
    @State private var zoom = ZoomState()              // secondes visibles sur la forme d'onde (zoom animé)
    private var window: Double { zoom.shown }
    @State private var pinchBase: Double?
    @State private var editPage: EditPage?               // Vitesse (bouton speed), Volume (bouton volume), Tempo (toucher le BPM)
    @State private var editingTrack = false
    @State private var editingArtists = false
    @State private var markEdit: MarkEdit?              // marqueur en cours de création / modification
    @State private var renaming: Track?
    @State private var editingProject = false
    @State private var joinItem: JoinItem?
    @State private var draggingChip: String?
    @State private var exportingVideo = false
    @ObservedObject private var mirror = MirrorRec.shared
    @State private var dragDown: CGFloat = 0
    @State private var downDir = 0                     // grand geste vers le bas : 0 pas décidé, 1 vers le bas, -1 autre sens
    @State private var waveMode = 0                    // geste sur la forme d'onde : 0 pas encore décidé, 1 défiler, 2 fermer (vers le bas)
    @State private var screenW: CGFloat = 390
    @State private var screenH: CGFloat = 844
    @Environment(\.verticalSizeClass) private var vClass
    // iPhone couché, ou fenêtre Mac plus large que haute : disque à gauche, commandes à droite
    private var landscape: Bool { vClass == .compact || (Mac.on && screenW > screenH) }

    private var project: Project? { deck.track.flatMap { lib.project(of: $0) } }
    private var amb: Ambiance {
        if let c = deck.cover, let a = AmbCache.shared.fromCover(c) { return a }
        return Ambiance.forKey(project?.id ?? deck.track?.id ?? "")
    }

    var body: some View {
        let a = amb
        ZStack {
            AuraBackground(amb: a, playing: true)
            Grain(opacity: 0.1, animated: deck.isPlaying)
            if landscape {
                // paysage : disque à gauche, commandes à droite (comme la V1)
                HStack(spacing: 22) {
                    discView.frame(maxWidth: screenW * 0.36)
                    VStack(spacing: 0) {
                        topBar
                        meta(a).padding(.top, 4)
                        Spacer(minLength: 4)
                        waveform.frame(height: 70)
                        timesRow(a).padding(.top, 6)
                        transport(a).padding(.top, 6)
                        bottomRow.padding(.top, 4)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 4)
            } else {
                VStack(spacing: 0) {
                    topBar
                    meta(a).padding(.top, 6)
                    Spacer(minLength: Mac.on ? 72 : 8)
                    discView.layoutPriority(Mac.on ? 1 : 0)     // Mac : le disque prend la place libre, avec de l'air dessus et dessous
                    Spacer(minLength: Mac.on ? 72 : 8)
                    waveform.frame(height: 92)
                    timesRow(a).padding(.top, 8)
                    transport(a).padding(.top, 10)
                    bottomRow.padding(.top, 8)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, Mac.on ? 22 : 6)
            }
            if let t = deck.toast {
                VStack {
                    Spacer()
                    Text(t).font(.system(size: Theme.fs * 14, weight: .medium)).multilineTextAlignment(.center)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.black.opacity(0.72), in: Capsule())
                        .padding(.bottom, 150).padding(.horizontal, 24)
                }
                .transition(.opacity).allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: deck.toast)
        .foregroundStyle(.white)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { screenW = $0.width; screenH = $0.height }
        .mask { RoundedRectangle(cornerRadius: min(34, max(0, dragDown) / 4)).ignoresSafeArea() }
        .scaleEffect(1 - min(max(0, dragDown), 400) / 4000)
        .offset(y: max(0, dragDown))
        .edgeBack(!Mac.on) { close() }
        // grand geste vers le bas, partout sauf sur le disque (qui a le sien) : le sens est décidé dès 8 pt,
        // puis on suit le doigt jusqu'au bout même s'il dévie.
        // - « simultané » : il marche aussi en partant de la forme d'onde ou de la rangée des versions ;
        // - mesuré dans l'écran (.global) et pas dans le lecteur qui descend, sinon le doigt semble
        //   avoir fait moitié moins de chemin et ça « accroche ».
        .simultaneousGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global).onChanged { v in
            if Mac.on { return }        // Mac : le lecteur est un panneau, pas de geste pour le fermer
            if disc.touching || waveMode == 1 || pinchBase != nil { if downDir == 1 { dragDown = 0 }; downDir = -1; return }
            if downDir == 0 { downDir = isDownward(v) ? 1 : -1 }
            if downDir == 1 { dragDown = max(0, v.translation.height) }
        }.onEnded { v in
            if downDir == 1 { endDragDown(v) }
            downDir = 0
        })
        .sheet(item: $editPage) { pg in
            EditSheet(deck: deck, page: pg, accent: a.play, accentFg: a.playFg)
                .presentationDetents(pg == .tempo ? [.medium, .large] : [.medium])
                .presentationBackground { ZStack { Rectangle().fill(.ultraThinMaterial); Color(red: 16 / 255, green: 16 / 255, blue: 22 / 255).opacity(0.6) } }
        }
        .sheet(item: $joinItem) { j in AttachView(item: j) { deck.say($0) } }
        .sheet(isPresented: $editingProject) {
            if let t = deck.track { ProjectEditView(anchor: t) }
        }
        .sheet(isPresented: $editingTrack) {
            if let t = deck.track { TrackEditView(track: t) }
        }
        .sheet(item: $markEdit) { e in MarkSheet(edit: e, deck: deck) }
        .sheet(isPresented: $editingArtists) {
            if let t = deck.track { ArtistsSheet(track: t).presentationDetents([.medium, .large]) }
        }
        .versionRename($renaming)
        .sheet(isPresented: $exportingVideo) {
            VideoExportView(deck: deck, amb: amb, print: printImage, title: project?.name ?? deck.track?.title ?? "Platine",
                            artist: lib.artistLine(deck.track))
        }
        .sheet(isPresented: Binding(get: { mirror.showsResult }, set: { if !$0 { mirror.leave() } })) {
            MirrorResultView()
        }
        .onDisappear { mirror.leave() }
        .preferredColorScheme(.dark)
    }

    /// le premier mouvement part vers le bas (jusqu'à ~55° de la verticale : un geste en biais compte)
    private func isDownward(_ v: DragGesture.Value) -> Bool {
        v.translation.height > 0 && v.translation.height >= 0.7 * abs(v.translation.width)
    }
    /// fin du grand geste vers le bas : on ferme dès ~70 pt (1/12 de l'écran) ou sur un petit coup
    /// vers le bas (> 350 pt/s), sauf si le doigt remontait au moment de lâcher
    private func endDragDown(_ v: DragGesture.Value) {
        let vy = v.velocity.height
        if vy > -100 && (dragDown > 70 || vy > 350 || v.predictedEndTranslation.height > 160) { close() }
        withAnimation(.spring(duration: 0.3)) { dragDown = 0 }
    }

    // MARK: haut
    private var topBar: some View {
        GlassGroup(spacing: 10) { topBarRow }
            .padding(.top, 4)
    }
    private var topBarRow: some View {
        HStack(spacing: 10) {
            if Mac.on {
                // Mac : rabattre le lecteur sur le côté (le mini-lecteur le rouvre)
                Button(action: close) {
                    HStack(spacing: 6) { Image(systemName: "chevron.right.2"); Text("Rabattre") }
                        .font(.system(size: Theme.fs * 14, weight: .semibold)).padding(.horizontal, 14).frame(height: 40)
                        .glass(Capsule())
                }
                .help("Rabattre le lecteur")
            } else {
                Button(action: close) { roundIcon("chevron.down") }
            }
            Spacer()
            if mirror.on {
                // vidéo miroir : seulement Enregistrer / Arrêter et Quitter
                MirrorControls {
                    mirror.record(amb: amb, title: project?.name ?? deck.track?.title ?? "Platine", artist: lib.artistLine(deck.track), print: printPlain)
                }
            } else {
            if let u = deck.track?.url {
                Menu {
                    Button { exportingVideo = true } label: { Label("Vidéo pour les réseaux (9:16)", systemImage: "film") }
                    Button { mirror.enter() } label: { Label("Vidéo miroir (caméra selfie)", systemImage: "person.crop.circle") }
                    ShareLink(item: u) { Label("Partager le fichier audio", systemImage: "waveform") }
                } label: { roundIcon("square.and.arrow.up") }
            }
            Menu {
                Button { editingTrack = true } label: { Label("Cette version", systemImage: "waveform") }
                Button { editingProject = true } label: { Label("Le projet (nom, artistes, pochette, versions)", systemImage: "square.stack") }
                Button { editingArtists = true } label: { Label("Artistes", systemImage: "person.2") }
                if let t = deck.track {
                    Button { joinItem = JoinItem(track: t, whole: true) } label: { Label("Ajouter le projet à un autre projet…", systemImage: "arrow.triangle.merge") }
                }
            } label: {
                Text("Modifier").font(.system(size: Theme.fs * 15, weight: .semibold))
                    .padding(.horizontal, 16).frame(height: 40)
                    .glass(Capsule(), fallback: 0.14)
            }
            }
        }
    }
    private func roundIcon(_ n: String) -> some View {
        Image(systemName: n).font(.system(size: Theme.fs * 17, weight: .semibold))
            .frame(width: 42, height: 42).glass(Circle(), fallback: 0.14)
    }

    private func meta(_ a: Ambiance) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Marquee(text: project?.name ?? deck.track.map { lib.displayTitle($0) } ?? "—", font: Theme.display(26), color: a.title)
                .frame(height: 34)
                .macFileDrag { deck.track }          // Mac : attraper le titre = glisser la version jouée
            HStack(spacing: 6) {
                Button { editingArtists = true } label: {
                    Text(lib.artistLine(deck.track)).font(.system(size: Theme.fs * 14, weight: .medium)).foregroundStyle(a.sub).lineLimit(1)
                }
                .disabled(deck.track == nil)
                .accessibilityHint("Choisir les artistes")
                // toucher le BPM : le régler à la main, le détecter, la loop
                if deck.track != nil {
                    Button { editPage = .tempo } label: { Chip(text: fmtBpm(deck.bpm) ?? "BPM ?") }
                        .accessibilityHint("Régler le BPM et la loop")
                }
                if let k = deck.track.flatMap({ lib.meta($0).key ?? $0.key ?? Families.shared.keys[$0.id] }) { KeyChip(key: k) }
                if deck.loading || deck.analyzing { ProgressView().tint(.white).scaleEffect(0.8) }
            }
            if let p = project, p.list.count > 1 {
                ScrollViewReader { sp in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            // étoile : la version jouée devient la favorite (celle qui se lance par défaut)
                            let fav = deck.track == p.main
                            Button {
                                guard let t = deck.track, !fav else { return }
                                lib.setMain(t)
                                deck.say("« \(p.label(t)) » se lance par défaut")
                            } label: {
                                Image(systemName: fav ? "star.fill" : "star").font(.system(size: Theme.fs * 15, weight: .semibold))
                                    .frame(width: 32, height: 30)
                                    .foregroundStyle(fav ? Theme.main : .white.opacity(0.75))
                                    .background(.white.opacity(fav ? 0 : 0.08), in: Capsule())
                            }
                            .accessibilityLabel(fav ? "Version favorite" : "Faire de cette version la favorite")
                            ForEach(p.list) { t in
                                Button { deck.switchVersion(t) } label: {
                                    Chip(text: (t == p.main ? "★ " : "") + p.label(t), on: t == deck.track)
                                }
                                .id(t.id)
                                .contextMenu {
                                    if t != p.main {
                                        Button { lib.setMain(t); deck.say("« \(p.label(t)) » se lance par défaut") } label: {
                                            Label("Version favorite (se lance par défaut)", systemImage: "star")
                                        }
                                    }
                                    Button { renaming = t } label: { Label("Renommer la version", systemImage: "pencil") }
                                    Button { lib.setHidden(t, true); deck.say("« \(p.label(t)) » masquée (Modifier le projet pour la remettre)") } label: {
                                        Label("Masquer cette version", systemImage: "eye.slash")
                                    }
                                    Button(role: .destructive) {
                                        let label = p.label(t)
                                        if lib.detach(t) != nil { deck.say("« \(label) » sorti du projet") }
                                    } label: {
                                        Label("Sortir du projet (erreur)", systemImage: "arrow.up.forward.square")
                                    }
                                    Button { joinItem = JoinItem(track: t, whole: false) } label: {
                                        Label("Ajouter cette version à un autre projet…", systemImage: "arrow.triangle.merge")
                                    }
                                    Button { editingProject = true } label: { Label("Modifier le projet", systemImage: "square.stack") }
                                }
                                // appui long puis glisser à gauche / à droite : changer l'ordre (la favorite reste première)
                                .onDrag { draggingChip = t.id; return NSItemProvider(object: t.id as NSString) }
                                .onDrop(of: [.text], delegate: ChipDrop(target: t, dragging: $draggingChip))
                            }
                        }
                    }
                    .onAppear { if let id = deck.track?.id { sp.scrollTo(id, anchor: .center) } }
                }
            }
            if let e = deck.error { Text(e).font(.system(size: Theme.fs * 13)).foregroundStyle(.orange) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: disque
    private var printImage: UIImage {
        let t = deck.track
        let year = Calendar.current.component(.year, from: t?.modified ?? Date())
        return DiscPrint.image(title: project?.name ?? t?.title ?? "Platine", artist: lib.artistLine(t), bpm: deck.bpm, year: year,
                               cover: deck.cover, coverKey: (t?.coverURL?.path ?? project?.cover?.path ?? "") + "\(lib.coverStamp)", file: t?.stem ?? "")
    }
    /// L'impression sans pochette (vidéo miroir : pas d'autocollant)
    private var printPlain: UIImage {
        let t = deck.track
        let year = Calendar.current.component(.year, from: t?.modified ?? Date())
        return DiscPrint.image(title: project?.name ?? t?.title ?? "Platine", artist: lib.artistLine(t), bpm: deck.bpm, year: year,
                               cover: nil, coverKey: "", file: t?.stem ?? "")
    }
    /// Taille du disque comme la V1 : 74 % de la largeur, 320 pt maximum
    /// Mac : pas de plafond, le disque suit la taille du lecteur (largeur et hauteur)
    private var discMax: CGFloat {
        if Mac.on { return landscape ? max(160, screenW * 0.38) : max(160, screenW * 0.72) }
        return landscape ? min(320, screenW * 0.36) : min(320, max(160, screenW * 0.74))
    }
    private var discView: some View {
        GeometryReader { g in
            let d = floor(min(g.size.width, g.size.height))
            let img = printImage
            ZStack {
                // parties fixes : images calculées une seule fois
                Image(uiImage: DiscArt.shadow(d)).resizable()
                    .frame(width: d + 2 * DiscArt.shadowPad, height: d + 2 * DiscArt.shadowPad)
                    .allowsHitTesting(false)
                if mirror.on {
                    // vidéo miroir : disque argent sans autocollant, la caméra selfie s'y reflète
                    Image(uiImage: DiscArt.plainBase(d)).resizable().frame(width: d, height: d)
                    CameraMirror(session: mirror.session)
                        .frame(width: d, height: d).saturation(0.88).opacity(0.82)
                        .mask { Image(uiImage: DiscArt.plainBase(d)).resizable() }
                        .allowsHitTesting(false)
                    TimelineView(.animation(paused: !deck.animating)) { _ in
                        PrintLayer(image: printPlain, d: d, angle: currentAngle(), sticker: false)
                    }
                } else {
                // expérimental : arc-en-ciel calculé comme un vrai CD, qui suit l'inclinaison
                DiscBaseLayer(d: d)
                // seule l'impression tourne (120 images/s), et seulement quand le disque bouge
                TimelineView(.animation(paused: !deck.animating)) { _ in
                    PrintLayer(image: img, d: d, angle: currentAngle(), sticker: deck.cover != nil)
                }
                }
                Image(uiImage: DiscArt.sheen(d)).resizable().frame(width: d, height: d).allowsHitTesting(false)
            }
            .frame(width: g.size.width, height: g.size.height)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { v in let f = g.frame(in: .global); fingerChanged(v, center: CGPoint(x: f.midX, y: f.midY)) }
                    .onEnded { v in fingerEnded(v) }
            )
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: discMax)
        .onAppear { Tilt.shared.start() }
        .onDisappear { Tilt.shared.stop() }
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
            disc.touching = true; disc.swipe = false
            disc.base = disc.angle; disc.acc = 0; disc.lastFinger = ang; disc.hist = [(t, 0)]
            disc.start = v.startLocation; disc.t0 = t
            deck.scratchBegin()
            return
        }
        // Grand geste bien droit vers le bas (loin ou vite) : on lâche le scratch et on referme la platine
        let tdx = v.location.x - disc.start.x, tdy = v.location.y - disc.start.y
        if !disc.swipe {
            let vel = Double(tdy) / max(1, (t - disc.t0) * 1000)      // pt par ms
            if tdy > 1.5 * abs(tdx) && (tdy > 80 || (tdy > 45 && vel > 0.6)) {
                disc.swipe = true
                deck.scratchEnd(deck.isPlaying ? deck.signedSpeed : 0)   // le son repart normalement
            }
        }
        if disc.swipe { dragDown = max(0, tdy - 30); return }
        var d = ang - disc.lastFinger
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        disc.lastFinger = ang; disc.acc += d
        disc.hist.append((t, disc.acc)); if disc.hist.count > 30 { disc.hist.removeFirst(disc.hist.count - 30) }
        deck.scratchMove([(t, disc.acc * DiscState.secPerDeg)])
    }
    private func fingerEnded(_ v: DragGesture.Value) {
        if disc.swipe {
            disc.swipe = false; disc.touching = false; disc.lastTime = deck.time
            let vy = v.velocity.height
            if vy > -100 && (dragDown > 40 || vy > 350) { close() }
            withAnimation(.spring(duration: 0.3)) { dragDown = 0 }
            return
        }
        let t = v.time.timeIntervalSinceReferenceDate
        let recent = disc.hist.filter { t - $0.0 < 0.1 }
        var w = 0.0
        if let f = recent.first, let l = recent.last, l.0 - f.0 > 0.01 { w = (l.1 - f.1) / (l.0 - f.0) }
        disc.touching = false
        disc.lastTime = deck.time
        let cap = Prefs.shared.disc.cap
        deck.scratchEnd(abs(disc.acc) < 0.5 && recent.count < 2 ? 0 : max(-cap, min(cap, w * DiscState.secPerDeg)))
    }

    // MARK: forme d'onde (le son défile sous le trait central, mesures en lignes verticales)
    private var waveform: some View {
        GeometryReader { g in
            ZStack(alignment: .topTrailing) {
                // le Canvas ne se redessine que si ce qu'il capture change : on lui passe le temps
                TimelineView(.animation(paused: !deck.animating && viewDrag == nil && pinchBase == nil)) { ctx in
                    let now = ctx.date
                    let t = deck.time
                    let center = viewDrag?.cur ?? deck.dbCand ?? t
                    let w = zoom.step(now.timeIntervalSinceReferenceDate)
                    let marks = deck.marks
                    Canvas { c, size in drawWave(c, size, center: center, play: t, window: w, marks: marks) }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { v in
                        // vers le bas : c'est le geste pour fermer le lecteur, pas pour faire défiler le son
                        if waveMode == 0 {
                            let w = v.translation.width, h = v.translation.height
                            guard hypot(w, h) > 10 else { return }
                            waveMode = isDownward(v) ? 2 : 1
                        }
                        if waveMode == 2 { return }          // vers le bas : géré par le geste général du lecteur
                        let start = viewDrag?.start ?? (deck.dbCand ?? deck.time)
                        let cur = max(0, min(deck.duration, start - Double(v.translation.width / g.size.width) * window))
                        viewDrag = (start, cur)
                        if deck.dbCand != nil { deck.dbCand = cur }
                    }
                    .onEnded { v in
                        defer { waveMode = 0 }
                        if waveMode == 2 { return }
                        if let d = viewDrag {
                            if deck.dbCand != nil { deck.previewDown(d.cur) } else { deck.seek(d.cur) }
                        }
                        viewDrag = nil
                    })
                // appui long : marqueur à la tête de lecture (ou modifier celui qui y est déjà)
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                    guard waveMode != 2, deck.track != nil, deck.dbCand == nil else { return }
                    let tol = max(0.15, zoom.shown / Double(max(1, g.size.width)) * 14)
                    let here = viewDrag?.cur ?? deck.time
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    // pendant la lecture, le doigt s'est posé un peu avant
                    let lag = viewDrag == nil && deck.isPlaying ? 0.45 * deck.s.rate * (deck.s.reverse ? -1 : 1) : 0
                    let at = deck.markTime(here - lag)
                    if let m = deck.mark(near: at, within: 0.05) ?? deck.mark(near: here, within: tol) { markEdit = MarkEdit(t: m.t, old: m); return }
                    markEdit = MarkEdit(t: at, old: nil)
                })
                // toucher l'étiquette d'un marqueur : on y va
                .simultaneousGesture(SpatialTapGesture().onEnded { v in
                    guard v.location.y < 26, !deck.marks.isEmpty else { return }
                    let pps = Double(g.size.width) / zoom.shown, cx = Double(g.size.width) / 2
                    for m in deck.marks.reversed() {
                        let x = cx + (m.t - deck.time) * pps
                        if v.location.x >= x - 10 && v.location.x <= x + Double(MarkLabel.width(m.name)) + 6 { deck.seek(m.t); return }
                    }
                })
                .simultaneousGesture(MagnifyGesture()
                    .onChanged { v in
                        let b = pinchBase ?? zoom.shown
                        pinchBase = b
                        zoom.set(b / Double(v.magnification), max: maxWindow)
                    }
                    .onEnded { _ in pinchBase = nil; deck.kickUI(0.8) })
                HStack(spacing: 14) {
                    Button { zoom.by(2, max: maxWindow); deck.kickUI(0.8) } label: { Text("−").font(.system(size: Theme.fs * 18, weight: .semibold)) }
                    Button { zoom.by(0.5, max: maxWindow); deck.kickUI(0.8) } label: { Text("+").font(.system(size: Theme.fs * 18, weight: .semibold)) }
                }
                .foregroundStyle(.white.opacity(0.55)).offset(y: -26)
            }
        }
    }
    /// Zoom max : tout le son (+10 %), au moins 4 s
    private var maxWindow: Double { max(4, deck.duration * 1.1) }
    private func drawWave(_ c: GraphicsContext, _ size: CGSize, center t: Double, play: Double, window: Double, marks: [Mark]) {
        let peaks = deck.peaks, dur = deck.duration
        guard !peaks.isEmpty, dur > 0 else { return }
        let cx = size.width / 2
        let pxPerSec = size.width / window
        // pas de fond (comme la V1) : à l'envers, ce sont la tête de lecture et les barres jouées qui passent en bleu
        // barres (comme la V1) : posées sur une grille de temps fixe, elles glissent avec le son
        // sans changer de hauteur ; hauteur = crête de toute la tranche de son couverte
        let rev = deck.s.reverse
        let step: CGFloat = 6, bw: CGFloat = 3
        let tPerPx = window / Double(size.width)
        let stepT = Double(step) * tPerPx
        let tickH: CGFloat = 9, wh = size.height - tickH - 2, wmid = wh / 2
        let L = deck.loopRange
        var played = Path(), ahead = Path(), out = Path(), silent = Path()
        let MZ = deck.muteZone
        var k = Int(floor((t - Double(cx) * tPerPx) / stepT)) - 1
        while true {
            let t0 = Double(k) * stepT, t1 = t0 + stepT
            let x = cx + CGFloat((t0 - t) / tPerPx)
            if x > size.width { break }
            k += 1
            if t1 < 0 || t0 > dur || x + bw < 0 { continue }
            let a = max(0, Int(floor(max(0, t0) / dur * Double(peaks.count))))
            let b = min(peaks.count, max(a + 1, Int(ceil(min(dur, t1) / dur * Double(peaks.count)))))
            var m: Float = 0
            if a < b { for j in a..<b where peaks[j] > m { m = peaks[j] } }
            let bh = max(3, CGFloat(m) * wh * 0.95)
            let r = CGRect(x: x, y: wmid - bh / 2, width: bw, height: bh)
            let outLoop = L.map { t1 < $0.0 || t0 > $0.1 } ?? false
            let isPlayed = rev ? x >= cx : x + bw <= cx      // à l'envers : la partie jouée est à droite
            if let z = MZ, t1 > z.0, t0 < z.1 { silent.addRoundedRect(in: r, cornerSize: CGSize(width: bw / 2, height: bw / 2)) }
            else if outLoop { out.addRoundedRect(in: r, cornerSize: CGSize(width: bw / 2, height: bw / 2)) }
            else if isPlayed { played.addRoundedRect(in: r, cornerSize: CGSize(width: bw / 2, height: bw / 2)) }
            else { ahead.addRoundedRect(in: r, cornerSize: CGSize(width: bw / 2, height: bw / 2)) }
        }
        c.fill(out, with: .color(.white.opacity(0.26)))
        c.fill(ahead, with: .color(.white.opacity(0.62)))
        c.fill(played, with: .color(rev ? Theme.rev : .white))
        // mute : la zone muette est éteinte, un trait orange montre où le son repart
        if let z = MZ {
            c.fill(silent, with: .color(.white.opacity(0.13)))
            if !deck.muteHeld {
                let back = rev ? z.0 : z.1
                let xb = cx + CGFloat(back - t) * pxPerSec
                if xb >= 0 && xb <= size.width {
                    c.fill(Path(CGRect(x: xb - 1, y: 0, width: 2, height: wh)), with: .color(Theme.accent))
                }
            }
        }
        // mesures par-dessus les barres (comme la V1) : lignes sur toute la hauteur, plus marquées
        // toutes les 4 mesures avec leur numéro en bas ; on en saute quand elles sont trop serrées
        if let g = deck.grid {
            let pxBar = g.bar * pxPerSec
            var every = 1
            while pxBar * Double(every) < 6 { every *= 2 }
            let first = max(0, Int(floor((t - window / 2 - g.start) / g.bar)))
            let last = Int(ceil((t + window / 2 - g.start) / g.bar))
            if first <= last {
                for i in first...last where i % every == 0 {
                    let bt = g.start + Double(i) * g.bar
                    if bt > dur { break }
                    let x = cx + CGFloat(bt - t) * pxPerSec
                    let strong = i % (4 * every) == 0
                    c.fill(Path(CGRect(x: x - 0.5, y: 0, width: strong ? 1.5 : 1, height: size.height)), with: .color(.white.opacity(strong ? 0.7 : 0.32)))
                    if strong && pxBar * Double(every) > 22 {
                        // numéro en image gardée en mémoire : écrire du texte à chaque image coûtait cher
                        c.draw(BarLabel.image(i + 1), at: CGPoint(x: x + 3, y: size.height - 1), anchor: .bottomLeading)
                    }
                }
            }
        }
        // boucle : deux traits orange épais, sans fond
        if let L = deck.loopRange {
            for tt in [L.0, L.1] {
                let xx = cx + CGFloat(tt - t) * pxPerSec
                if xx >= -2 && xx <= size.width + 2 {
                    c.fill(Path(roundedRect: CGRect(x: xx - 1.5, y: 0, width: 3, height: wh), cornerRadius: 1.5), with: .color(Color(red: 1, green: 0.54, blue: 0.24)))
                }
            }
        }
        // marqueurs (couplet, refrain…) : un trait et une étiquette en haut, comme un fanion
        for m in marks {
            let x = cx + CGFloat(m.t - t) * pxPerSec
            if x + MarkLabel.width(m.name) < 0 || x - 2 > size.width { continue }
            c.fill(Path(CGRect(x: x - 0.75, y: 0, width: 1.5, height: wh)), with: .color(Theme.main))
            c.draw(MarkLabel.image(m.name), at: CGPoint(x: x - 0.75, y: 0), anchor: .topLeading)
        }
        // début et fin du morceau
        for tt in [0, dur] {
            let xx = cx + CGFloat(tt - t) * pxPerSec
            if xx >= 0 && xx <= size.width { c.fill(Path(CGRect(x: xx - 0.5, y: 0, width: 1, height: wh)), with: .color(.white.opacity(0.18))) }
        }
        // downbeat en cours de choix : ligne d'aperçu qui avance pendant l'écoute
        if deck.dbCand != nil && viewDrag == nil {
            let xp = cx + CGFloat(play - t) * pxPerSec
            if xp >= 0 && xp <= size.width { c.fill(Path(CGRect(x: xp - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(Theme.main.opacity(0.8))) }
        }
        c.fill(Path(CGRect(x: cx - 1, y: -4, width: 2, height: size.height + 8)), with: .color(deck.dbCand != nil ? Theme.main : deck.s.reverse ? Theme.rev : .white))
    }

    // MARK: A · Downbeat · temps · B
    private func timesRow(_ a: Ambiance) -> some View {
        // pas de GlassGroup ici : le temps change 10 fois/s et ferait recalculer toute la rangée (mesuré : +3 points de processeur)
        HStack(spacing: 8) {
            abButton("A", on: deck.loopRange != nil) { deck.mark("a", at: viewDrag?.cur) }
            Button { deck.downbeatButton() } label: {
                Text(deck.dbCand != nil ? "OK" : "Downbeat").font(.system(size: Theme.fs * 14, weight: .semibold))
                    .padding(.horizontal, 14).frame(height: 40)
                    .foregroundStyle(deck.dbCand != nil ? Theme.bg : .white)
                    .glass(Capsule(), tint: deck.dbCand != nil ? Theme.main : nil, fallback: 0.14)
            }
            Spacer()
            TimelineView(.animation(minimumInterval: 0.1, paused: !deck.animating)) { _ in
                HStack(spacing: 6) {
                    Text(fmtTime(deck.time)).fontWeight(.bold)
                    Text("/").opacity(0.4)
                    Text(fmtTime(deck.duration)).opacity(0.75)
                }
                .font(.system(size: Theme.fs * 15).monospacedDigit())
            }
            Spacer()
            abButton("B", on: deck.loopRange != nil) { deck.mark("b", at: viewDrag?.cur) }
        }
    }
    private func abButton(_ s: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(s).font(.system(size: Theme.fs * 16, weight: .bold))
                .frame(width: 42, height: 42)
                .foregroundStyle(on ? .white : Theme.accent)
                .glass(Circle(), tint: on ? Theme.accent : nil, fallback: 0.06)
                .overlay(Circle().stroke(Theme.accent.opacity(on ? 0 : 0.9), lineWidth: 1.6))
        }
    }

    // MARK: transport
    private func transport(_ a: Ambiance) -> some View {
        HStack {        // pas de GlassGroup : le bouton play change à chaque toucher
            Button { deck.s.reverse.toggle() } label: {
                Image(systemName: "backward.fill").font(.system(size: Theme.fs * 17, weight: .bold))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(deck.s.reverse ? .white : .white.opacity(0.8))
                    .glass(Circle(), tint: deck.s.reverse ? Theme.rev : nil)
            }
            Spacer()
            Button { deck.prev() } label: { Image(systemName: "backward.end.fill").font(.system(size: Theme.fs * 28)) }
            Spacer()
            Button { deck.toggle() } label: {
                Image(systemName: deck.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: Theme.fs * 30, weight: .bold))
                    .foregroundStyle(a.playFg)
                    .frame(width: 80, height: 80)
                    .background(a.play, in: Circle())
                    .overlay(Circle().stroke(deck.loopRange != nil ? Theme.accent : .clear, lineWidth: 3).padding(-4))
                    .shadow(color: a.play.opacity(0.35), radius: 16)
                    .contentTransition(.identity)
            }
            .buttonStyle(Snap())
            Spacer()
            Button { deck.next() } label: { Image(systemName: "forward.end.fill").font(.system(size: Theme.fs * 28)) }
            Spacer()
            Button { deck.toggleLoop() } label: {
                Image(systemName: "repeat").font(.system(size: Theme.fs * 17, weight: .bold))
                    .frame(width: 46, height: 46)
                    .foregroundStyle(deck.loopRange != nil ? .white : .white.opacity(0.8))
                    .glass(Circle(), tint: deck.loopRange != nil ? Theme.accent : nil)
            }
        }
    }

    @State private var addingToPlaylist = false
    private var bottomRow: some View {
        GlassGroup(spacing: 10) { HStack(spacing: 10) {
            Button { addingToPlaylist = true } label: {
                Image(systemName: "text.badge.plus").font(.system(size: Theme.fs * 17, weight: .semibold))
                    .frame(width: 44, height: 44).foregroundStyle(.white.opacity(0.8))
                    .glass(Circle(), fallback: 0.1)
            }
            // (bouton « répéter » retiré le 10 déc. : la loop orange fait déjà ce travail)
            MutePad(deck: deck)
            Spacer()
            SpeedPad(deck: deck) { editPage = .speed }
            Button { editPage = .volume } label: {
                Image(systemName: deck.s.gainDb == nil ? "speaker.wave.2.fill" : "speaker.wave.3.fill").font(.system(size: Theme.fs * 16, weight: .semibold))
                    .frame(width: 44, height: 44).foregroundStyle(.white.opacity(0.8))
                    .glass(Circle(), fallback: 0.1)
            }
            .accessibilityLabel("Volume")
        } }
        .sheet(isPresented: $addingToPlaylist) { if let t = deck.track { AddToPlaylistView(tracks: [t]) } }
    }
}

/// Gestes du mute : le son est coupé dès que le doigt se pose.
/// Toucher = coupé jusqu'à la mesure suivante ; double toucher = tenu ;
/// appui long = coupé tant que le doigt reste posé, puis le son revient à la mesure suivante
struct MutePad: View {
    @ObservedObject var deck: Deck
    @State private var down: Date?
    var body: some View {
        MuteButton(deck: deck)
            // contact lu directement (UIKit) : coupé à l'instant où le doigt se pose, sans attendre
            // que SwiftUI décide à quel geste donner le doigt
            .overlay(TouchDown(onDown: {
                guard down == nil else { return }
                down = Date()
                deck.mutePressBegin()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }, onUp: {
                let long = down.map { Date().timeIntervalSince($0) >= 0.3 } ?? false
                down = nil
                deck.mutePressEnd(long: long)
            }).clipShape(Circle()))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { deck.muteTap() }
    }
}

/// Bouton mute : un toucher = coupé jusqu'à la mesure suivante (anneau qui se vide jusqu'au retour du son),
/// deux touchers rapides = mute tenu (bouton plein)
/// Zone qui signale le contact du doigt dès qu'il se pose (touchesBegan), et quand il se lève
struct TouchDown: UIViewRepresentable {
    var onDown: () -> Void
    var onUp: () -> Void
    final class V: UIView {
        var onDown: () -> Void = {}, onUp: () -> Void = {}
        override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { onDown() }
        override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { onUp() }
        override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { onUp() }
    }
    func makeUIView(context: Context) -> V { let v = V(); v.backgroundColor = .clear; v.isMultipleTouchEnabled = false; return v }
    func updateUIView(_ v: V, context: Context) { v.onDown = onDown; v.onUp = onUp }
}

struct MuteButton: View {
    @ObservedObject var deck: Deck
    var body: some View {
        let held = deck.muteHeld
        ZStack {
            if case .timed = deck.mute {
                Circle().fill(Theme.accent.opacity(0.18))
                TimelineView(.animation) { _ in
                    let p = deck.muteProgress ?? 1
                    Circle().trim(from: 0, to: 1 - p)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(1.5)
                }
            }
            Image(systemName: "speaker.slash.fill")     // logo mute, toujours le même : la couleur dit l'état
                .font(.system(size: Theme.fs * 16, weight: .semibold))
                .foregroundStyle(held ? Theme.bg : deck.mute == .off ? .white.opacity(0.8) : Theme.accent)
        }
        .frame(width: 44, height: 44)
        .glass(Circle(), tint: held ? Theme.accent : nil, fallback: 0.1)
        .animation(.easeOut(duration: 0.15), value: deck.mute)
    }
}

/// Zoom de la forme d'onde : la fenêtre affichée rejoint la fenêtre visée en douceur (comme la V1)
final class ZoomState {
    var shown: Double = 8, target: Double = 8
    private var last: Double = 0
    func by(_ f: Double, max hi: Double) { target = min(hi, Swift.max(1, target * f)) }
    func set(_ v: Double, max hi: Double) { target = min(hi, Swift.max(1, v)); shown = target }
    /// Avance l'animation d'une image ; renvoie la fenêtre à dessiner
    func step(_ now: Double) -> Double {
        let dt = last == 0 ? 1 / 60 : min(0.1, now - last)
        last = now
        if abs(target - shown) > 0.0005 { shown += (target - shown) * min(1, dt * 12) } else { shown = target }
        return shown
    }
}

/// Titre trop long : il défile, avec un fondu des deux côtés (comme la V1)
struct Marquee: View {
    var text: String
    var font: Font
    var color: Color
    @State private var textW: CGFloat = 0
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            if textW <= w + 1 {
                Text(text).font(font).foregroundStyle(color).lineLimit(1).fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                let gap: CGFloat = 48, cycle = textW + gap
                TimelineView(.animation(minimumInterval: 1 / 60)) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    let period = Double(cycle) / 32 + 2.5            // 32 pt/s + pause de 2,5 s
                    let ph = t.truncatingRemainder(dividingBy: period)
                    let x = ph < 2.5 ? 0 : -CGFloat(ph - 2.5) * 32
                    HStack(spacing: gap) {
                        Text(text).font(font).foregroundStyle(color).lineLimit(1).fixedSize()
                        Text(text).font(font).foregroundStyle(color).lineLimit(1).fixedSize()
                    }
                    .offset(x: x)
                    .frame(width: w, alignment: .leading)
                }
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.05),
                                             .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
            }
        }
        .overlay(alignment: .leading) {
            Text(text).font(font).lineLimit(1).fixedSize().hidden()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textW = $0 }
        }
        .clipped()
    }
}

/// Ambiance tirée de la pochette, calculée une fois par image
final class AmbCache {
    static let shared = AmbCache()
    private var last: (UIImage, Ambiance?)?
    func fromCover(_ img: UIImage) -> Ambiance? {
        if let l = last, l.0 === img { return l.1 }
        let a = Ambiance.fromCover(img)
        last = (img, a)
        return a
    }
}

// MARK: - Feuille Edit : Vitesse / Volume / Loop (mêmes réglages que la V1)
enum EditPage: Int, Identifiable {
    case speed, volume, tempo
    var id: Int { rawValue }
    var title: String { ["Vitesse", "Volume", "Tempo et loop"][rawValue] }
}

/// − SPEED + : un demi-ton par toucher (Varispeed : vitesse et hauteur ensemble), le disque ralentit ou accélère
/// en douceur (courbe dans le moteur). Toucher la valeur : réglages fins, Tempo, Reverse, enregistrer pour ce son
struct SpeedPad: View {
    @ObservedObject var deck: Deck
    var open: () -> Void
    var body: some View {
        let r = deck.s.rate, st = Int((12 * log2(max(0.25, r))).rounded())
        let changed = abs(r - 1) > 0.0005
        HStack(spacing: 0) {
            Button { deck.semitone(-1) } label: { Image(systemName: "minus").frame(width: 38, height: 44) }
                .accessibilityLabel("Un demi-ton plus bas")
            Button(action: open) {
                VStack(spacing: 0) {
                    Text("SPEED").font(.system(size: Theme.fs * 9, weight: .heavy)).kerning(1).opacity(0.55)
                    Text(changed ? (st != 0 && abs(pow(2, Double(st) / 12) - r) < 0.001 ? (st > 0 ? "+\(st) st" : "\(st) st") : fmtPct(r)) : "100 %")
                        .font(.system(size: Theme.fs * 14, weight: .bold).monospacedDigit())
                        .foregroundStyle(changed ? Theme.main : .white)
                }
                .frame(minWidth: 52)
            }
            .accessibilityLabel("Vitesse \(fmtPct(r)), réglages")
            Button { deck.semitone(1) } label: { Image(systemName: "plus").frame(width: 38, height: 44) }
                .accessibilityLabel("Un demi-ton plus haut")
        }
        .font(.system(size: Theme.fs * 15, weight: .bold))
        .foregroundStyle(.white.opacity(0.85))
        .padding(.horizontal, 2)
        .glass(Capsule(), fallback: 0.1)
    }
}

struct EditSheet: View {
    @ObservedObject var deck: Deck
    var page: EditPage = .speed
    var accent: Color = .white
    var accentFg: Color = Theme.bg
    @Environment(\.dismiss) private var dismiss
    @State private var taps: [Date] = []
    @State private var bpmText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(page.title).font(.system(size: Theme.fs * 20, weight: .bold))
                Spacer()
                Button { dismiss() } label: {
                    Text("OK").font(.system(size: Theme.fs * 16, weight: .bold)).padding(.horizontal, 18).frame(height: 40)
                        .foregroundStyle(accentFg).background(accent, in: Capsule())
                }
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 4)
            switch page {
            case .speed: self.page { speedTab }
            case .volume: self.page { gainTab }
            case .tempo: self.page { loopTab }
            }
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }
    private func page<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        ScrollView { c().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 20) }
            .scrollIndicators(.hidden)
    }

    // ---- Vitesse
    private var speedTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("", selection: $deck.s.tempo) { Text("Varispeed").tag(false); Text("Tempo").tag(true) }
                .pickerStyle(.segmented)
            Text(deck.s.tempo ? "La vitesse change, la tonalité reste la même." : "Vitesse et tonalité bougent ensemble, comme sur une platine.")
                .font(.system(size: Theme.fs * 14)).opacity(0.7)
            card {
                HStack {
                    Text("Vitesse").opacity(0.8)
                    Spacer()
                    Text(fmtPct(deck.s.rate)).font(.system(size: Theme.fs * 22, weight: .bold).monospacedDigit())
                    pill("Réinitialiser") { deck.setRate(1); deck.say("Vitesse remise à 100 %") }
                }
                Slider(value: Binding(get: { deck.s.rate * 100 }, set: { v in deck.setRate((abs(v - 100) < 1.2 ? 100 : v) / 100) }), in: 50...150, step: 0.1)
                    .tint(accent)
                if let b = deck.bpm { Text("≈ \(Int((b * deck.s.rate).rounded())) BPM").font(.system(size: Theme.fs * 13)).opacity(0.6) }
            }
            row("Tonalité") {
                pill("−1 st") { deck.semitone(-1) }
                Text("\(Int((12 * log2(deck.s.rate)).rounded())) st").font(.system(size: Theme.fs * 16, weight: .bold).monospacedDigit()).frame(minWidth: 44)
                pill("+1 st") { deck.semitone(1) }
            }
            Toggle("Reverse", isOn: $deck.s.reverse).tint(Theme.rev)
                .padding(.horizontal, 4)
            Button { deck.saveSpeed() } label: {
                Text(deck.speedSaved ? "Enregistré pour cette version ✓" : "Enregistrer pour cette version")
                    .font(.system(size: Theme.fs * 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 46)
                    .background(.white.opacity(deck.speedSaved ? 0.06 : 0.12), in: RoundedRectangle(cornerRadius: 14))
            }
            Text("Sans enregistrement, chaque lancement repart à 100 %, à l'endroit.").font(.system(size: Theme.fs * 13)).opacity(0.55)
        }
    }

    // ---- Volume
    private var gainTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                HStack {
                    Text("Gain").opacity(0.8)
                    Spacer()
                    Text("\(fmtDb(deck.gainDb)) dB").font(.system(size: Theme.fs * 22, weight: .bold).monospacedDigit())
                    pill("Réinitialiser") { deck.resetGain() }
                }
                Slider(value: Binding(get: { deck.gainDb }, set: { deck.setGainDb($0) }), in: -24...12, step: 0.5).tint(accent)
            }
            HStack(spacing: 8) {
                ForEach([0.0, 3, 6, 9], id: \.self) { g in pill(g == 0 ? "0 dB" : "+\(Int(g))") { deck.setGainDb(g) } }
                Button { deck.normalize() } label: {
                    Text("Normaliser").font(.system(size: Theme.fs * 14, weight: .bold)).padding(.horizontal, 12).frame(height: 34)
                        .foregroundStyle(accentFg).background(accent, in: Capsule())
                }
            }
            Text(deck.s.gainDb == nil
                 ? (Prefs.shared.autoNorm ? "Normalisation auto : crête à −0,3 dB (Paramètres)." : "Volume d'origine.")
                 : "Réglage manuel, prioritaire sur la normalisation.")
                .font(.system(size: Theme.fs * 13)).opacity(0.6)
        }
    }

    // ---- Loop
    private var loopTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card {
                HStack(spacing: 8) {
                    Text("BPM").opacity(0.8)
                    Spacer()
                    pill("−") { deck.setBpm((deck.bpm ?? 121) - 1) }
                    TextField("–", text: $bpmText)
                        .keyboardType(.decimalPad).multilineTextAlignment(.center)
                        .font(.system(size: Theme.fs * 18, weight: .bold)).frame(width: 70)
                        .onSubmit { commitBpm() }
                        .onChange(of: bpmText) { _, v in if v.count >= 2, let b = Double(v.replacingOccurrences(of: ",", with: ".")), b >= 40, b <= 250, b != deck.bpm { deck.setBpm(b) } }
                    pill("+") { deck.setBpm((deck.bpm ?? 119) + 1) }
                    Button("Tap") { tap() }.font(.system(size: Theme.fs * 14, weight: .bold))
                        .padding(.horizontal, 14).frame(height: 34).background(.white.opacity(0.14), in: Capsule())
                }
                HStack(spacing: 8) {
                    Button { deck.detectTempoNow() } label: {
                        Text("Détecter le tempo").font(.system(size: Theme.fs * 14, weight: .bold)).padding(.horizontal, 12).frame(height: 34)
                            .foregroundStyle(accentFg).background(accent, in: Capsule())
                    }
                    pill("÷2") { if let b = deck.bpm { deck.setBpm(b / 2, enableLoop: false) } }
                    pill("×2") { if let b = deck.bpm { deck.setBpm(b * 2, enableLoop: false) } }
                }
            }
            Toggle("Loop", isOn: Binding(get: { deck.loopRange != nil }, set: { deck.setLoopOn($0) })).tint(accent)
                .padding(.horizontal, 4)
            Text(loopHint).font(.system(size: Theme.fs * 13)).opacity(0.65)
            Button { deck.testJoin() } label: {
                Text("▶ Tester la jonction (3 s avant la fin)").font(.system(size: Theme.fs * 15, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            }
            if deck.loopInfo != nil {
                row("Mesures") {
                    pill("−1") { deck.setBars(-1) }
                    Text(deck.loopInfo.map { "\($0.bars)" } ?? "–").font(.system(size: Theme.fs * 16, weight: .bold).monospacedDigit()).frame(minWidth: 36)
                    pill("+1") { deck.setBars(1) }
                }
                card {
                    HStack {
                        Text("Downbeat").opacity(0.8)
                        Spacer()
                        Text(String(format: "%.3f s", deck.s.downbeat).replacingOccurrences(of: ".", with: ",")).font(.system(size: Theme.fs * 17, weight: .semibold).monospacedDigit())
                        pill("Auto") { deck.downAuto() }
                    }
                    HStack(spacing: 8) {
                        Button { deck.downHere() } label: {
                            Text("Poser ici").font(.system(size: Theme.fs * 14, weight: .bold)).padding(.horizontal, 12).frame(height: 34)
                                .foregroundStyle(accentFg).background(accent, in: Capsule())
                        }
                        pill("−10 ms") { deck.nudgeDown(-0.01) }
                        pill("+10 ms") { deck.nudgeDown(0.01) }
                        pill("Début") { deck.downZero() }
                    }
                }
                Picker("", selection: Binding(get: { deck.s.wrap ?? true }, set: { deck.setWrap($0) })) {
                    Text("Recoller la queue").tag(true); Text("Couper la queue").tag(false)
                }
                .pickerStyle(.segmented)
            }
        }
        .onAppear { bpmText = deck.bpm.map { fmtBpmPlain($0) } ?? "" }
        .onChange(of: deck.bpm) { _, b in let t = b.map { fmtBpmPlain($0) } ?? ""; if Double(bpmText.replacingOccurrences(of: ",", with: ".")) != b { bpmText = t } }
    }
    private var loopHint: String {
        if let L = deck.loopInfo, deck.bpm != nil {
            var h = "\(L.bars) mesure\(L.bars > 1 ? "s" : "") · \(String(format: "%.2f", L.end - L.start).replacingOccurrences(of: ".", with: ",")) s"
            if L.start > 0.001 { h += " · intro de \(String(format: "%.2f", L.start).replacingOccurrences(of: ".", with: ",")) s jouée une fois" }
            h += L.tail > 0 ? " · queue de reverb recollée au début" : " · queue coupée"
            return h
        }
        if deck.bpm == nil { return "Indique le BPM (ou tape le tempo avec Tap) pour boucler en mesures." }
        return "Loop coupée sur cette version."
    }
    private func commitBpm() {
        if let b = Double(bpmText.replacingOccurrences(of: ",", with: ".")) { deck.setBpm(b) }
    }
    private func tap() {
        let now = Date()
        taps = taps.filter { now.timeIntervalSince($0) < 3 } + [now]
        guard taps.count >= 3 else { return }
        let ints = zip(taps.dropFirst(), taps).map { $0.timeIntervalSince($1) }
        let avg = ints.reduce(0, +) / Double(ints.count)
        deck.setBpm((60 / avg * 10).rounded() / 10)
    }

    private func pill(_ s: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(s).font(.system(size: Theme.fs * 14, weight: .semibold)).padding(.horizontal, 12).frame(height: 34)
                .background(.white.opacity(0.12), in: Capsule())
        }
    }
    private func row<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 8) { Text(label).opacity(0.8); Spacer(); c() }
            .padding(16).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
    }
    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10, content: c)
            .padding(16)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
    }
}

// MARK: - Réglages de la platine (on peut tester le disque pendant le réglage)
struct DiscSettingsView: View {
    @ObservedObject private var prefs = Prefs.shared
    @Environment(\.dismiss) private var dismiss
    private struct Item { let k: WritableKeyPath<DiscConfig, Double>; let name: String; let lo: Double; let hi: Double; let step: Double; let unit: String; let hint: String }
    private let items: [Item] = [
        .init(k: \.cap, name: "Vitesse max du disque", lo: 1, hi: 4, step: 0.1, unit: "×", hint: "Plafond en avant et en arrière quand tu lances ou fais tourner le disque."),
        .init(k: \.fling, name: "Sensibilité du disque", lo: 0.3, hi: 3, step: 0.1, unit: "×", hint: "Quantité de son qui défile quand tu tournes ou lances le disque. Plus haut : un petit geste va plus loin."),
        .init(k: \.smooth, name: "Lissage du scratch", lo: 0, hi: 0.15, step: 0.01, unit: "s", hint: "Gomme les petits à-coups du doigt pour un son plus fluide. Plus haut = plus doux, mais un peu plus de retard. 0 = brut."),
        .init(k: \.tapeStop, name: "Tape stop", lo: 0.05, hi: 1.5, step: 0.01, unit: "s", hint: "Temps pour que le son s'arrête quand tu poses le doigt sur le disque."),
        .init(k: \.torque, name: "Retour au tempo", lo: 0.05, hi: 3, step: 0.05, unit: "×/s", hint: "Force du moteur après un lancer. Plus bas = plus d'inertie, le disque garde son élan plus longtemps."),
        .init(k: \.brake, name: "Freinage en pause", lo: 0.1, hi: 3, step: 0.05, unit: "×/s", hint: "Lecture en pause : vitesse à laquelle un disque lancé s'arrête."),
        .init(k: \.ease, name: "Arrivée en douceur", lo: 0, hi: 1.5, step: 0.05, unit: "s", hint: "Douceur des derniers instants avant de retrouver la vitesse normale."),
    ]
    private func val(_ it: Item, _ v: Double) -> String {
        let n = String(format: it.step < 0.1 ? "%.2f" : "%.1f", v).replacingOccurrences(of: ".", with: ",")
        return it.unit == "×" ? "×" + n : n + " " + it.unit
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Button("Défaut") { prefs.disc = DiscConfig() }
                        .font(.system(size: Theme.fs * 15, weight: .semibold)).padding(.horizontal, 14).frame(height: 38).background(.white.opacity(0.12), in: Capsule())
                    Spacer()
                    Text("Platine").font(.system(size: Theme.fs * 17, weight: .bold))
                    Spacer()
                    Button("OK") { dismiss() }
                        .font(.system(size: Theme.fs * 15, weight: .bold)).padding(.horizontal, 18).frame(height: 38).foregroundStyle(Theme.bg).background(Theme.main, in: Capsule())
                }
                ForEach(items.indices, id: \.self) { i in
                    let it = items[i]
                    let v = prefs.disc[keyPath: it.k]
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(it.name).font(.system(size: Theme.fs * 15, weight: .semibold))
                            Spacer()
                            Text(val(it, v) + (v == DiscConfig()[keyPath: it.k] ? " · défaut" : "")).font(.system(size: Theme.fs * 14, weight: .bold).monospacedDigit())
                        }
                        Text(it.hint).font(.system(size: Theme.fs * 12)).opacity(0.6)
                        Slider(value: Binding(get: { prefs.disc[keyPath: it.k] }, set: { prefs.disc[keyPath: it.k] = $0 }), in: it.lo...it.hi, step: it.step).tint(Theme.main)
                    }
                    .padding(14).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                }
                Button("Copier mes réglages") {
                    UIPasteboard.general.string = "Réglages platine : " + items.map { "\($0.name) \(val($0, prefs.disc[keyPath: $0.k]))" }.joined(separator: " · ")
                }
                .font(.system(size: Theme.fs * 14, weight: .semibold)).padding(.horizontal, 14).frame(height: 36).background(.white.opacity(0.12), in: Capsule())
                Text("Les réglages s'appliquent tout de suite : fais tourner le disque au-dessus pour tester.").font(.system(size: Theme.fs * 12)).opacity(0.6)
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .edgeBack { dismiss() }
    }
}

/// Numéros de mesure de la forme d'onde, dessinés une fois puis réutilisés
/// Étiquette d'un marqueur, dessinée une fois puis gardée (texte noir sur la couleur principale)
enum MarkLabel {
    nonisolated(unsafe) private static var cache: [String: (Image, CGFloat)] = [:]
    private static func make(_ name: String) -> (Image, CGFloat) {
        let key = Palette.current.rawValue + "|" + name
        if let v = cache[key] { return v }
        let str = NSAttributedString(string: name, attributes: [
            .font: UIFont.systemFont(ofSize: 10, weight: .bold), .foregroundColor: UIColor.black])
        let ts = str.size()
        let sz = CGSize(width: ceil(ts.width) + 12, height: 16)
        let img = UIGraphicsImageRenderer(size: sz).image { _ in
            let r = CGRect(origin: .zero, size: sz)
            let p = UIBezierPath(roundedRect: r, byRoundingCorners: [.topRight, .bottomRight], cornerRadii: CGSize(width: 8, height: 8))
            UIColor(Theme.main).setFill(); p.fill()
            str.draw(at: CGPoint(x: 5, y: (sz.height - ts.height) / 2))
        }
        let v = (Image(uiImage: img), sz.width)
        cache[key] = v
        return v
    }
    static func image(_ name: String) -> Image { make(name).0 }
    static func width(_ name: String) -> CGFloat { make(name).1 }
}

struct MarkEdit: Identifiable {
    let id = UUID()
    let t: Double
    let old: Mark?
}

/// Nommer un marqueur : un toucher sur un nom proposé suffit, ou taper le sien
struct MarkSheet: View {
    let edit: MarkEdit
    @ObservedObject var deck: Deck
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focus: Bool

    private var place: String {
        var p = fmtTime(edit.t)
        if let g = deck.grid { p = "mesure \(Int(floor((edit.t - g.start) / g.bar + 1e-6)) + 1) · " + p }
        return p
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(edit.old == nil ? "Nouveau marqueur" : "Marqueur").font(.system(size: Theme.fs * 20, weight: .bold))
                Spacer()
                Text(place).font(.system(size: Theme.fs * 14).monospacedDigit()).foregroundStyle(.white.opacity(0.5))
            }
            HStack(spacing: 8) {
                TextField("Nom : couplet, refrain, piano…", text: $name)
                    .focused($focus).submitLabel(.done).onSubmit(save)
                    .padding(.horizontal, 14).frame(height: 44)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                Button(action: save) {
                    Text("OK").font(.system(size: Theme.fs * 15, weight: .bold)).foregroundStyle(.black)
                        .padding(.horizontal, 16).frame(height: 44).background(Theme.main, in: RoundedRectangle(cornerRadius: 14))
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(name.trimmingCharacters(in: .whitespaces).isEmpty ? 0.4 : 1)
            }
            Flow(spacing: 8) {
                ForEach(Mark.suggestions, id: \.self) { n in
                    let on = edit.old?.name == n
                    Button { name = n; save() } label: {
                        Text(n).font(.system(size: Theme.fs * 15, weight: .semibold))
                            .padding(.horizontal, 14).frame(height: 36)
                            .foregroundStyle(on ? .black : .white)
                            .background(on ? Theme.main : .white.opacity(0.1), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            if let old = edit.old {
                Button(role: .destructive) { deck.removeMark(old); dismiss() } label: {
                    Label("Supprimer le marqueur", systemImage: "trash").font(.system(size: Theme.fs * 15, weight: .semibold))
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(Color.red.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                }
                .foregroundStyle(.red)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .presentationDetents([.height(edit.old == nil ? 290 : 350)])
        .presentationDragIndicator(.visible)
        .onAppear { name = edit.old?.name ?? "" }
    }
    private func save() {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        deck.setMark(n, at: edit.t, replacing: edit.old)
        dismiss()
    }
}

enum BarLabel {
    nonisolated(unsafe) private static var cache: [Int: Image] = [:]
    static func image(_ n: Int) -> Image {
        if let i = cache[n] { return i }
        let str = NSAttributedString(string: "\(n)", attributes: [
            .font: UIFont.systemFont(ofSize: 9, weight: .medium),
            .foregroundColor: UIColor.white.withAlphaComponent(0.55)])
        let sz = str.size()
        let img = UIGraphicsImageRenderer(size: CGSize(width: ceil(sz.width), height: ceil(sz.height))).image { _ in str.draw(at: .zero) }
        let i = Image(uiImage: img)
        cache[n] = i
        return i
    }
}

/// Glisser une pastille de version sur une autre : elle prend sa place (ordre gardé partout)
struct ChipDrop: DropDelegate {
    let target: Track
    @Binding var dragging: String?
    func dropEntered(info: DropInfo) {
        let lib = Library.shared
        guard let d = dragging, d != target.id, let p = lib.project(of: target),
              d != p.main.id, target.id != p.main.id else { return }     // la favorite ne bouge pas, personne ne passe devant
        var ids = p.list.map(\.id)
        guard let from = ids.firstIndex(of: d), let to = ids.firstIndex(of: target.id) else { return }
        ids.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.easeOut(duration: 0.18)) { lib.setOrder(ids + p.hiddenList.map(\.id)) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}
