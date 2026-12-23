import Foundation

// MemoScribe's MCP server. Talks JSON-RPC over stdin/stdout (the "stdio" kind), so AI apps can launch it.
// It only reads the memos in ~/Documents/MemoScribe. No network, no key needed.

func reply(_ id: Any, result: Any? = nil, error: (Int, String)? = nil) {
    var o: [String: Any] = ["jsonrpc": "2.0", "id": id]
    if let e = error { o["error"] = ["code": e.0, "message": e.1] } else { o["result"] = result ?? [String: Any]() }
    guard let d = try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys]) else { return }
    var out = d; out.append(10)
    FileHandle.standardOutput.write(out)
}

while let line = readLine(strippingNewline: true) {
    let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, let data = t.data(using: .utf8), let msg = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
    let id = msg["id"]; let method = msg["method"] as? String ?? ""
    let params = msg["params"] as? [String: Any] ?? [:]
    guard let rid = id else { continue }   // notifications (like notifications/initialized) get no reply
    switch method {
    case "initialize":
        reply(rid, result: ["protocolVersion": (params["protocolVersion"] as? String) ?? "2025-03-26",
                            "capabilities": ["tools": ["listChanged": false]],
                            "serverInfo": ["name": "memoscribe", "version": "1.0"],
                            "instructions": "Reads voice memos transcribed by the MemoScribe Mac app: transcripts with speaker labels and timestamps, notes, summaries, to-dos, and search."])
    case "ping": reply(rid, result: [String: Any]())
    case "tools/list": reply(rid, result: ["tools": MemoStore.tools])
    case "resources/list": reply(rid, result: ["resources": [Any]()])
    case "prompts/list": reply(rid, result: ["prompts": [Any]()])
    case "tools/call":
        guard let name = params["name"] as? String, MemoStore.tools.contains(where: { $0["name"] as? String == name }) else {
            reply(rid, error: (-32602, "Unknown tool")); continue
        }
        do {
            let r = try MemoStore.call(name, params["arguments"] as? [String: Any] ?? [:])
            reply(rid, result: ["content": [["type": "text", "text": prettyJSON(r)]], "isError": false])
        } catch {
            reply(rid, result: ["content": [["type": "text", "text": error.localizedDescription]], "isError": true])
        }
    default: reply(rid, error: (-32601, "Method not found: \(method)"))
    }
}
