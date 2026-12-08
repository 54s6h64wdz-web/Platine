// Sert la page Platine sous l'adresse platine://localhost/ :
//  - /index.html, /fonts/…    → copie locale du site (WebStore)
//  - /__file?p=<chemin>       → un son ou une image de tes dossiers (téléchargé d'iCloud si besoin)
//  - /__img?u=<adresse web>   → une image du web (pochette), sans blocage « autre site »
import Foundation
import WebKit
import UniformTypeIdentifiers

final class SchemeHandler: NSObject, WKURLSchemeHandler {
    private var live = Set<ObjectIdentifier>()
    private let lock = NSLock()

    private func isLive(_ t: WKURLSchemeTask) -> Bool { lock.lock(); defer { lock.unlock() }; return live.contains(ObjectIdentifier(t)) }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        lock.lock(); live.insert(ObjectIdentifier(task)); lock.unlock()
        guard let url = task.request.url, let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return finish(task, status: 400, data: Data(), mime: "text/plain")
        }
        let q = Dictionary((comps.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        let path = comps.path

        if path == "/__file" {
            DispatchQueue.global(qos: .userInitiated).async {
                guard let real = Roots.shared.realURL(q["p"] ?? "") else { return self.finish(task, status: 403, data: Data(), mime: "text/plain") }
                do {
                    let data = try Self.coordinatedRead(real)
                    self.finish(task, status: 200, data: data, mime: Self.mime(real.pathExtension))
                } catch {
                    self.finish(task, status: 404, data: Data(error.localizedDescription.utf8), mime: "text/plain")
                }
            }
            return
        }
        if path == "/__img" {
            guard let u = URL(string: q["u"] ?? ""), ["http", "https"].contains(u.scheme ?? "") else {
                return finish(task, status: 400, data: Data(), mime: "text/plain")
            }
            var req = URLRequest(url: u); req.timeoutInterval = 25
            req.setValue("Mozilla/5.0 (iPhone) Platine", forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: req) { data, resp, _ in
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 502
                let mime = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "image/jpeg"
                self.finish(task, status: data == nil ? 502 : code, data: data ?? Data(), mime: mime)
            }.resume()
            return
        }
        // fichiers du site
        var rel = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if rel.isEmpty || rel.hasSuffix("/") { rel += "index.html" }
        let file = WebStore.dir.appendingPathComponent(rel).standardizedFileURL
        guard file.path.hasPrefix(WebStore.dir.standardizedFileURL.path),
              let data = try? Data(contentsOf: file) else {
            return finish(task, status: 404, data: Data("introuvable".utf8), mime: "text/plain")
        }
        finish(task, status: 200, data: data, mime: Self.mime(file.pathExtension))
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        lock.lock(); live.remove(ObjectIdentifier(task)); lock.unlock()
    }

    private func finish(_ task: WKURLSchemeTask, status: Int, data: Data, mime: String) {
        DispatchQueue.main.async {
            guard self.isLive(task), let url = task.request.url else { return }
            let headers = ["Content-Type": mime, "Content-Length": "\(data.count)",
                           "Access-Control-Allow-Origin": "*", "Cache-Control": "no-store"]
            let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            task.didReceive(resp)
            task.didReceive(data)
            task.didFinish()
            self.lock.lock(); self.live.remove(ObjectIdentifier(task)); self.lock.unlock()
        }
    }

    /// Lecture « coordonnée » : si le fichier n'est que dans iCloud, iOS le télécharge d'abord.
    nonisolated static func coordinatedRead(_ url: URL) throws -> Data {
        var coordErr: NSError?
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordErr) { u in
            result = Result { try Data(contentsOf: u, options: .mappedIfSafe) }
        }
        if let e = coordErr { throw e }
        return try result.get()
    }

    nonisolated static func mime(_ ext: String) -> String {
        switch ext.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        case "webmanifest": return "application/manifest+json"
        case "woff": return "font/woff"
        case "woff2": return "font/woff2"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "svg": return "image/svg+xml"
        case "wav", "wave": return "audio/wav"
        case "aif", "aiff": return "audio/aiff"
        case "mp3": return "audio/mpeg"
        case "m4a", "aac": return "audio/mp4"
        case "flac": return "audio/flac"
        case "caf": return "audio/x-caf"
        default: return UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        }
    }
}
