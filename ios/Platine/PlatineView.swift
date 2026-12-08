// L'écran unique de l'app : la page Platine + le « pont » vers iOS.
// La page voit un objet window.platineDesktop (le même que dans l'app Mac),
// donc toutes les fonctions dossier/pochettes de l'app Mac marchent ici aussi.
import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct PlatineView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> PlatineViewController { PlatineViewController() }
    func updateUIViewController(_ vc: PlatineViewController, context: Context) {}
}

final class PlatineViewController: UIViewController, WKScriptMessageHandlerWithReply, WKNavigationDelegate, WKUIDelegate, UIDocumentPickerDelegate {
    private var web: WKWebView!
    private let schemes = SchemeHandler()
    private var pickReply: ((Any?, String?) -> Void)?
    private let bg = UIColor(red: 0.059, green: 0.059, blue: 0.063, alpha: 1)
    private static let start = URL(string: "platine://localhost/index.html")!

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = bg

        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(schemes, forURLScheme: "platine")
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let ucc = cfg.userContentController
        ucc.addScriptMessageHandler(self, contentWorld: .page, name: "platine")
        ucc.addUserScript(WKUserScript(source: Self.bridgeJS, injectionTime: .atDocumentStart, forMainFrameOnly: true))

        web = WKWebView(frame: view.bounds, configuration: cfg)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.isOpaque = true                            // vue opaque : bien plus rapide à afficher
        web.backgroundColor = bg
        web.underPageBackgroundColor = bg
        web.scrollView.backgroundColor = bg
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        web.allowsLinkPreview = false
        web.isInspectable = true                       // débogage possible depuis Safari sur Mac
        web.navigationDelegate = self
        web.uiDelegate = self
        view.addSubview(web)

        NotificationCenter.default.addObserver(self, selector: #selector(becameActive), name: UIApplication.didBecomeActiveNotification, object: nil)

        Task { @MainActor in
            if WebStore.hasCopy {
                web.load(URLRequest(url: Self.start))
                if await WebStore.update() { reloadIfIdle() }     // nouvelle version : rechargée si rien ne joue
            } else {
                web.loadHTMLString(Self.waitHTML("Premier lancement : téléchargement de Platine…"), baseURL: nil)
                if await WebStore.update() || WebStore.hasCopy { web.load(URLRequest(url: Self.start)) }
                else { web.loadHTMLString(Self.waitHTML("Pas de connexion. Connecte-toi à Internet puis relance Platine."), baseURL: nil) }
            }
        }
    }

    // Retour dans l'app : on relit les dossiers (nouveaux sons, pochettes) et on regarde s'il y a une mise à jour
    @objc private func becameActive() {
        guard web.url?.scheme == "platine" else { return }
        for p in Roots.shared.paths {
            if let js = try? String(data: JSONSerialization.data(withJSONObject: [p]), encoding: .utf8) {
                web.evaluateJavaScript("window.__platineChanged && window.__platineChanged(\(js)[0])")
            }
        }
        Task { @MainActor in if await WebStore.update() { reloadIfIdle() } }
    }

    private func reloadIfIdle() {
        web.evaluateJavaScript("!!(window.E && (E.playing || E.scratching))") { [weak self] res, _ in
            if (res as? Bool) != true { self?.web.load(URLRequest(url: Self.start)) }
        }
    }

    // MARK: - Pont JavaScript → iOS
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else { return replyHandler(nil, "commande inconnue") }
        let reply: (Any?, String?) -> Void = { v, e in DispatchQueue.main.async { replyHandler(v, e) } }
        switch cmd {
        case "chooseFolder":
            pickReply = reply
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
            picker.delegate = self
            picker.directoryURL = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appendingPathComponent("Documents")
            present(picker, animated: true)
        case "roots":
            reply(Roots.shared.paths, nil)
        case "forgetRoot":
            Roots.shared.remove(body["path"] as? String ?? ""); reply(true, nil)
        case "scan":
            let root = body["path"] as? String ?? ""
            DispatchQueue.global(qos: .userInitiated).async { reply(Self.scan(root), nil) }
        case "writeCover":
            let dir = body["dir"] as? String ?? "", name = body["name"] as? String ?? ""
            let data = Data(base64Encoded: body["b64"] as? String ?? "") ?? Data()
            DispatchQueue.global(qos: .userInitiated).async {
                do { reply(try Self.writeCover(dir: dir, name: name, data: data), nil) }
                catch { reply(nil, error.localizedDescription) }
            }
        case "prefetch":
            if let u = Roots.shared.realURL(body["path"] as? String ?? "") { try? FileManager.default.startDownloadingUbiquitousItem(at: u) }
            reply(true, nil)
        case "share":
            let urls = (body["paths"] as? [String] ?? []).compactMap { Roots.shared.realURL($0) }
            guard !urls.isEmpty else { return reply(false, nil) }
            let vc = UIActivityViewController(activityItems: urls, applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = view
            vc.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
            present(vc, animated: true)
            reply(true, nil)
        default:
            reply(nil, "commande inconnue : \(cmd)")
        }
    }

    func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let u = urls.first else { pickReply?(nil, nil); pickReply = nil; return }
        pickReply?(Roots.shared.add(u), nil); pickReply = nil
    }
    func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { pickReply?(nil, nil); pickReply = nil }

    // Liste des sons et images d'un dossier, au même format que l'app Mac
    nonisolated private static let audioExt: Set<String> = ["wav", "wave", "aif", "aiff", "mp3", "m4a", "aac", "flac", "caf"]
    nonisolated private static let imgExt: Set<String> = ["jpg", "jpeg", "png", "webp"]
    nonisolated static func scan(_ root: String) -> [String: Any] {
        guard let base = Roots.shared.realURL(root) else { return ["error": "Dossier non autorisé"] }
        let parent = (root as NSString).deletingLastPathComponent
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey]
        guard let en = FileManager.default.enumerator(at: base, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else {
            return ["error": "Dossier illisible"]
        }
        var out: [[String: Any]] = []
        let basePath = base.standardizedFileURL.path
        for case let u as URL in en {
            var name = u.lastPathComponent
            let v = try? u.resourceValues(forKeys: Set(keys))
            if v?.isDirectory == true { if name.hasPrefix(".") { en.skipDescendants() }; continue }
            var cloud = false
            if name.hasPrefix("."), name.hasSuffix(".icloud") {           // fichier resté dans iCloud
                name = String(name.dropFirst().dropLast(7)); cloud = true
            } else if name.hasPrefix(".") { continue }
            if let st = v?.ubiquitousItemDownloadingStatus, st != .current { cloud = true }
            let ext = (name as NSString).pathExtension.lowercased()
            let isImg = imgExt.contains(ext)
            guard audioExt.contains(ext) || isImg else { continue }
            let dirPath = u.deletingLastPathComponent().standardizedFileURL.path
            let sub = String(dirPath.dropFirst(basePath.count))           // sous-dossier depuis la racine
            let path = root + sub + "/" + name                            // chemin « web »
            let rel = String(path.dropFirst(parent.count + 1))
            var item: [String: Any] = ["path": path, "rel": rel, "size": cloud ? 0 : (v?.fileSize ?? 0),
                                       "mtime": ((v?.contentModificationDate ?? Date()).timeIntervalSince1970 * 1000).rounded(), "cloud": cloud]
            if isImg { item["cover"] = true }
            out.append(item)
        }
        return ["files": out]
    }

    nonisolated static func writeCover(dir: String, name: String, data: Data) throws -> [String: Any] {
        let ok = name.range(of: #"^[^/.][^/]*\.(jpe?g|png|webp)$"#, options: [.regularExpression, .caseInsensitive]) != nil
        guard ok, !data.isEmpty, let folder = Roots.shared.realURL(dir) else { throw CocoaError(.fileWriteNoPermission) }
        let dest = folder.appendingPathComponent(name)
        var coordErr: NSError?, writeErr: Error?
        NSFileCoordinator().coordinate(writingItemAt: dest, options: .forReplacing, error: &coordErr) { u in
            do { try data.write(to: u, options: .atomic) } catch { writeErr = error }
        }
        if let e = coordErr ?? writeErr as NSError? { throw e }
        let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
        let mtime = ((attrs?[.modificationDate] as? Date) ?? Date()).timeIntervalSince1970 * 1000
        return ["path": dir + "/" + name, "size": data.count, "mtime": mtime.rounded()]
    }

    // MARK: - Liens externes : ouverts dans Safari
    func webView(_ wv: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = action.request.url else { return decisionHandler(.cancel) }
        if u.scheme == "platine" || u.scheme == "about" || u.scheme == "blob" || u.scheme == "data" { return decisionHandler(.allow) }
        UIApplication.shared.open(u)
        decisionHandler(.cancel)
    }
    func webView(_ wv: WKWebView, createWebViewWith c: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = action.request.url { UIApplication.shared.open(u) }
        return nil
    }
    // La page plante (mémoire) : on la relance
    func webViewWebContentProcessDidTerminate(_ wv: WKWebView) { wv.load(URLRequest(url: Self.start)) }

    // MARK: - alert / confirm / prompt de la page
    func webView(_ wv: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: m, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }
    func webView(_ wv: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: m, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(a, animated: true)
    }
    func webView(_ wv: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText d: String?, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: nil, message: p, preferredStyle: .alert)
        a.addTextField { $0.text = d }
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        present(a, animated: true)
    }

    // MARK: - Code injecté dans la page (avant son chargement)
    static let bridgeJS = #"""
    (() => {
      const H = window.webkit.messageHandlers.platine;
      const call = (cmd, args) => H.postMessage(Object.assign({ cmd }, args || {}));
      const enc = encodeURIComponent;
      const b64 = buf => { const u = new Uint8Array(buf); let s = ''; for (let i = 0; i < u.length; i += 0x8000) s += String.fromCharCode.apply(null, u.subarray(i, i + 0x8000)); return btoa(s); };
      const bytes = (url, what) => fetch(url).then(r => { if (!r.ok) return r.text().then(t => { throw new Error(what + (t ? ' : ' + t : ' (' + r.status + ')')); }); return r.arrayBuffer(); });
      let onChange = null;
      window.platineDesktop = {
        platform: 'ios', version: 'ios-1.0',
        chooseFolder: () => call('chooseFolder'),
        roots: () => call('roots'),
        forgetRoot: p => call('forgetRoot', { path: p }),
        scan: root => call('scan', { path: root }),
        readFile: p => bytes('platine://localhost/__file?p=' + enc(p), 'Lecture impossible'),
        writeCover: (dir, name, buf) => call('writeCover', { dir, name, b64: b64(buf) }),
        fetchImage: u => bytes('platine://localhost/__img?u=' + enc(u), 'Image indisponible'),
        share: ps => call('share', { paths: ps }),
        prefetch: p => call('prefetch', { path: p }),
        reveal: () => {}, startDrag: () => {}, onDragMissing: () => {},
        watch: () => Promise.resolve(true),
        onChange: cb => { onChange = cb; },
      };
      window.__platineChanged = root => { if (onChange) onChange(root); };
    })();
    """#

    nonisolated static func waitHTML(_ msg: String) -> String {
        """
        <html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
        <body style="margin:0;background:#0f0f10;color:#ddd;font:600 17px -apple-system;display:flex;align-items:center;justify-content:center;height:100vh;text-align:center;padding:30px;box-sizing:border-box">\(msg)</body></html>
        """
    }
}
