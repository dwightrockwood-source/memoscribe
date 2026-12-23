import Foundation
import Network
import SwiftUI

/// A tiny web API on this Mac only (127.0.0.1). Off unless turned on in Settings > Connect to AI. Needs the API key.
final class APIServer: ObservableObject {
    static let shared = APIServer()
    @Published var status = "Off"
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "memoscribe.api")

    func start() {
        stop(); _ = Prefs.apiKey   // makes the key the first time
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: Prefs.apiPort)) else { return }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: port)   // this Mac only
        do {
            let l = try NWListener(using: params)
            l.stateUpdateHandler = { [weak self] st in
                switch st {
                case .ready: self?.set("On - http://127.0.0.1:\(port)")
                case .failed(let e): self?.set("Couldn't start (\(e.localizedDescription)). Is another app using port \(port)?")
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.accept(c) }
            l.start(queue: queue); listener = l
        } catch { set("Couldn't start: \(error.localizedDescription)") }
    }

    func stop() { listener?.cancel(); listener = nil; set("Off") }
    private func set(_ s: String) { DispatchQueue.main.async { self.status = s } }

    private func accept(_ c: NWConnection) { c.start(queue: queue); read(c, Data()) }

    private func read(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 32768) { [weak self] data, _, done, err in
            var b = buf; if let d = data { b.append(d) }
            if let r = b.range(of: Data("\r\n\r\n".utf8)) { self?.respond(c, String(decoding: b[..<r.lowerBound], as: UTF8.self)) }
            else if err != nil || done || b.count > 32768 { c.cancel() }
            else { self?.read(c, b) }
        }
    }

    private func send(_ c: NWConnection, _ code: Int, _ body: Any, extra: String = "") {
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed"][code] ?? "Error"
        let json = Data(prettyJSON(body).utf8)
        var head = "HTTP/1.1 \(code) \(reason)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(json.count)\r\nCache-Control: no-store\r\nConnection: close\r\n"
        head += extra + "\r\n"
        var out = Data(head.utf8); out.append(json)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }

    private func respond(_ c: NWConnection, _ head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let first = (lines.first ?? "").split(separator: " ").map(String.init)
        guard first.count >= 2 else { return send(c, 400, ["error": "Bad request"]) }
        var h: [String: String] = [:]
        for l in lines.dropFirst() { if let i = l.firstIndex(of: ":") { h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
        // Only talk to this Mac's own address names (blocks DNS-rebinding tricks from web pages).
        let host = (h["host"] ?? "").split(separator: ":").first.map(String.init)?.lowercased() ?? ""
        guard ["127.0.0.1", "localhost"].contains(host) else { return send(c, 403, ["error": "Use http://127.0.0.1:\(Prefs.apiPort)"]) }
        guard first[0] == "GET" else { return send(c, 405, ["error": "Only GET is supported"], extra: "Allow: GET\r\n") }
        guard let comp = URLComponents(string: "http://x" + first[1]) else { return send(c, 400, ["error": "Bad URL"]) }
        let parts = comp.percentEncodedPath.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let q: (String) -> String? = { n in comp.queryItems?.first(where: { $0.name == n })?.value }

        if parts == ["api", "health"] { return send(c, 200, ["ok": true, "app": "MemoScribe"]) }
        var given = h["x-api-key"] ?? ""
        if let a = h["authorization"], a.lowercased().hasPrefix("bearer ") { given = String(a.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
        guard !given.isEmpty, given == Prefs.apiKey else {
            return send(c, 401, ["error": "Missing or wrong API key. Send it as the header  Authorization: Bearer <key>  (copy it from MemoScribe > Settings > Connect to AI)."], extra: "WWW-Authenticate: Bearer\r\n")
        }
        do {
            var args: [String: Any] = [:]
            if let l = q("limit") { args["limit"] = l }
            var tool = ""
            switch parts {
            case ["api"]:
                return send(c, 200, ["app": "MemoScribe", "endpoints": [
                    "GET /api/memos?limit=20&query=", "GET /api/memos/latest", "GET /api/memos/{id}", "GET /api/memos/{id}/transcript",
                    "GET /api/memos/{id}/notes", "GET /api/memos/{id}/summary", "GET /api/memos/{id}/todos",
                    "GET /api/memos/{id}/speakers/{name}", "GET /api/search?q=words&limit=20", "GET /api/health (no key)"],
                    "note": "{id} can also be latest, or part of a title."])
            case ["api", "memos"]: tool = "list_memos"; if let s = q("query") ?? q("q") { args["query"] = s }
            case ["api", "search"]: tool = "search_memos"; args["query"] = q("q") ?? q("query") ?? ""
            default:
                guard parts.count >= 3, parts[0] == "api", parts[1] == "memos" else { return send(c, 404, ["error": "Not found. Try GET /api"]) }
                args["memo"] = parts[2]
                if parts.count == 3 { tool = "get_memo" }
                else if parts.count == 4, let t = ["transcript": "get_transcript", "notes": "get_notes", "summary": "get_summary", "todos": "get_todos"][parts[3]] { tool = t }
                else if parts.count == 5, parts[3] == "speakers" { tool = "get_speaker_lines"; args["speaker"] = parts[4] }
                else { return send(c, 404, ["error": "Not found. Try GET /api"]) }
            }
            send(c, 200, try MemoStore.call(tool, args))
        } catch { send(c, 404, ["error": error.localizedDescription]) }
    }
}
