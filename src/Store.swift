import Foundation

/// Reads the memos MemoScribe saved (Documents/MemoScribe/*.md) and answers questions about them.
/// Used by both the MCP server (memoscribe-mcp) and the local web API inside the app. Foundation only.

struct MemoError: LocalizedError { let msg: String; init(_ m: String) { msg = m }; var errorDescription: String? { msg } }

struct MemoTurn {
    var time: String; var speaker: String; var text: String
    var json: [String: Any] { ["time": time, "speaker": speaker, "text": text] }
}

struct MemoDoc {
    var id = "", title = "", meta = ""
    var summary: String? = nil
    var keyPoints: [String] = []
    var todos: [(text: String, done: Bool)] = []
    var otherNotes: String? = nil
    var turns: [MemoTurn] = []

    var date: String {   // "2026-12-15T00:07" (Mac's local time) from the file name
        let p = Array(id.prefix(15))
        guard p.count == 15, p[4] == "-", p[7] == "-", p[10] == " " else { return "" }
        return String(p[0..<10]) + "T" + String(p[11..<13]) + ":" + String(p[13..<15])
    }
    var duration: String? { firstMatch(#"(\d{2}:\d{2}:\d{2}) long"#, in: meta) }
    var speakerCount: Int? { firstMatch(#"(\d+) speakers?"#, in: meta).flatMap { Int($0) } }
    var speakers: [String] { var seen: [String] = []; for t in turns where !seen.contains(t.speaker) { seen.append(t.speaker) }; return seen }
    var hasNotes: Bool { summary != nil || !keyPoints.isEmpty || !todos.isEmpty }
    var todoJSON: [[String: Any]] { todos.map { ["text": $0.text, "done": $0.done] } }

    var brief: [String: Any] {
        ["id": id, "title": title, "date": date, "duration": duration ?? NSNull(),
         "speakers": speakerCount ?? speakers.count, "has_notes": hasNotes]
    }
    var notes: [String: Any] {
        var d = brief
        d["summary"] = summary ?? NSNull(); d["key_points"] = keyPoints; d["to_dos"] = todoJSON
        if !hasNotes { d["note"] = otherNotes ?? "No notes were written for this memo." }
        return d
    }
    var transcript: [String: Any] {
        var d = brief
        d["speaker_names"] = speakers
        d["turns"] = turns.map { $0.json }
        d["text"] = turns.map { "[\($0.time)] \($0.speaker): \($0.text)" }.joined(separator: "\n")
        return d
    }
    var full: [String: Any] {
        var d = notes; for (k, v) in transcript { d[k] = v }; return d
    }
}

func firstMatch(_ pattern: String, in s: String) -> String? {
    guard let rx = try? NSRegularExpression(pattern: pattern), let m = rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
          m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
    return String(s[r])
}

enum MemoStore {
    static var dir: URL {
        if let e = ProcessInfo.processInfo.environment["MEMOSCRIBE_DIR"], !e.isEmpty { return URL(fileURLWithPath: e) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/MemoScribe")
    }

    /// Memo ids (file names without .md), newest first.
    static func ids() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let all = files.filter { $0.hasSuffix(".md") && !$0.hasPrefix(".") }.map { String($0.dropLast(3)) }
        return all.sorted { a, b in
            let pa = String(a.prefix(15)), pb = String(b.prefix(15))
            if pa != pb { return pa > pb }
            return a.localizedStandardCompare(b) == .orderedDescending
        }
    }

    static func loadRaw(_ id: String) throws -> MemoDoc {
        let o = SpeakerNames.originalsDir.appendingPathComponent(id + ".md")
        let url = FileManager.default.fileExists(atPath: o.path) ? o : dir.appendingPathComponent(id + ".md")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw MemoError("Couldn't read the memo \"\(id)\".") }
        var d = MemoDoc(); d.id = id; d.title = id
        let turnRx = try! NSRegularExpression(pattern: #"^\*\*\[(\d{2}:\d{2}:\d{2})\] (.+?):\*\*\s*(.*)$"#)
        var section = "", sub = "", summaryLines: [String] = [], other: [String] = []
        func bullet(_ l: String) -> String { l.hasPrefix("- ") ? String(l.dropFirst(2)) : l }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("# ") && section == "" && d.title == id { d.title = String(line.dropFirst(2)); continue }
            if line == "## Notes" { section = "notes"; sub = ""; continue }
            if line == "## Transcript" { section = "transcript"; continue }
            if line.hasPrefix("## ") { section = "other"; continue }
            if section == "" { if line.hasPrefix("*") && line.hasSuffix("*") && line.count > 2 { d.meta = String(line.dropFirst().dropLast()) }; continue }
            if section == "notes" {
                if line.hasPrefix("### ") { sub = line.dropFirst(4).lowercased(); continue }
                if line.isEmpty { continue }
                if sub.contains("summary") { summaryLines.append(line) }
                else if sub.contains("key") { d.keyPoints.append(bullet(line)) }
                else if sub.contains("action") || sub.contains("to-do") || sub.contains("todo") {
                    var t = bullet(line); var done = false
                    if t.hasPrefix("[ ] ") { t = String(t.dropFirst(4)) } else if t.lowercased().hasPrefix("[x] ") { t = String(t.dropFirst(4)); done = true }
                    d.todos.append((t, done))
                } else { other.append(line) }
            } else if section == "transcript" {
                let ns = line as NSString
                if let m = turnRx.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) {
                    d.turns.append(MemoTurn(time: ns.substring(with: m.range(at: 1)), speaker: ns.substring(with: m.range(at: 2)), text: ns.substring(with: m.range(at: 3))))
                } else if !line.isEmpty, !d.turns.isEmpty { d.turns[d.turns.count - 1].text += " " + line }
            }
        }
        if !summaryLines.isEmpty { d.summary = summaryLines.joined(separator: "\n") }
        if !other.isEmpty { d.otherNotes = other.joined(separator: "\n") }
        return d
    }

    /// The memo with renamed speakers applied (e.g. "Speaker 1" shown as "Josh").
    static func load(_ id: String) throws -> MemoDoc {
        var d = try loadRaw(id)
        let map = SpeakerNames.names(for: id)
        if !map.isEmpty {
            for i in d.turns.indices { d.turns[i].speaker = SpeakerNames.display(d.turns[i].speaker, map) }
            d.summary = d.summary.map { SpeakerNames.apply($0, map) }
            d.keyPoints = d.keyPoints.map { SpeakerNames.apply($0, map) }
            d.todos = d.todos.map { (SpeakerNames.apply($0.text, map), $0.done) }
            d.otherNotes = d.otherNotes.map { SpeakerNames.apply($0, map) }
        }
        return d
    }

    /// "latest"/empty = newest; otherwise an exact id, or part of the title/id (newest match wins).
    static func resolve(_ ref: String?) throws -> String {
        let all = ids()
        guard !all.isEmpty else { throw MemoError("There are no memos yet. Make one in MemoScribe first.") }
        guard var r = ref?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty, r.lowercased() != "latest" else { return all[0] }
        if r.hasSuffix(".md") { r = String(r.dropLast(3)) }
        if all.contains(r) { return r }
        let lr = r.lowercased()
        if let m = all.first(where: { $0.lowercased() == lr }) { return m }
        if let m = all.first(where: { $0.lowercased().contains(lr) }) { return m }
        throw MemoError("No memo matches \"\(r)\". Use list_memos to see the ids.")
    }

    static func listMemos(limit: Int, query: String?) -> [String: Any] {
        var out: [[String: Any]] = []
        let q = (query ?? "").lowercased().trimmingCharacters(in: .whitespaces)
        var total = 0
        for id in ids() {
            if !q.isEmpty && !id.lowercased().contains(q) { continue }
            total += 1
            if out.count < limit, let d = try? load(id) { out.append(d.brief) }
        }
        return ["total": total, "returned": out.count, "memos": out]
    }

    /// Smart search: keyword matching (fuzzy, any order) plus meaning matching with the local embedding model.
    static func search(_ query: String, limit: Int) -> [String: Any] {
        let r = SmartSearch.shared.search(query, limit: limit)
        return ["query": query, "count": r.hits.count, "search_type": r.usedMeaning ? "smart (keywords + meaning)" : "keywords only",
                "results": r.hits.map { $0.json }]
    }

    static func speakerLines(_ d: MemoDoc, speaker: String) throws -> [String: Any] {
        var s = speaker.trimmingCharacters(in: .whitespaces)
        if let n = Int(s) { s = "Speaker \(n)" }
        s = SpeakerNames.display(s, SpeakerNames.names(for: d.id))   // "Speaker 1" finds the lines even after it was renamed
        let names = d.speakers
        guard let name = names.first(where: { $0.lowercased() == s.lowercased() }) ?? names.first(where: { $0.lowercased().contains(s.lowercased()) && !s.isEmpty }) else {
            throw MemoError("No speaker \"\(speaker)\" in this memo. Speakers here: \(names.joined(separator: ", ")).")
        }
        let mine = d.turns.filter { $0.speaker == name }
        var r = d.brief
        r["speaker"] = name
        r["lines"] = mine.map { ["time": $0.time, "text": $0.text] }
        r["text"] = mine.map { "[\($0.time)] \($0.text)" }.joined(separator: "\n")
        return r
    }

    // MARK: tools (used by the MCP server)
    static func int(_ v: Any?) -> Int? { if let i = v as? Int { return i }; if let d = v as? Double { return Int(d) }; if let s = v as? String { return Int(s) }; return nil }
    static func str(_ v: Any?) -> String? { if let s = v as? String { return s }; if let i = v as? Int { return String(i) }; return nil }

    static func call(_ name: String, _ a: [String: Any]) throws -> Any {
        switch name {
        case "list_memos": return listMemos(limit: min(max(int(a["limit"]) ?? 20, 1), 500), query: str(a["query"]))
        case "get_latest_memo": return try load(resolve(nil)).full
        case "get_memo": return try load(resolve(str(a["memo"]))).full
        case "get_transcript": return try load(resolve(str(a["memo"]))).transcript
        case "get_notes": return try load(resolve(str(a["memo"]))).notes
        case "get_summary": let d = try load(resolve(str(a["memo"]))); var b = d.brief; b["summary"] = d.summary ?? NSNull(); return b
        case "get_todos": let d = try load(resolve(str(a["memo"]))); var b = d.brief; b["to_dos"] = d.todoJSON; return b
        case "get_speaker_lines":
            guard let sp = str(a["speaker"]), !sp.isEmpty else { throw MemoError("Give a speaker, like \"Speaker 2\" or just 2.") }
            return try speakerLines(load(resolve(str(a["memo"]))), speaker: sp)
        case "search_memos":
            guard let q = str(a["query"]), !q.trimmingCharacters(in: .whitespaces).isEmpty else { throw MemoError("Give something to search for.") }
            return search(q, limit: min(max(int(a["limit"]) ?? 20, 1), 200))
        default: throw MemoError("Unknown tool \"\(name)\".")
        }
    }

    static let memoProp: [String: Any] = ["type": "string", "description": "Which memo: its id from list_memos, part of its title, or \"latest\" (the default)."]
    static let tools: [[String: Any]] = [
        ["name": "list_memos", "description": "List voice memos that MemoScribe has transcribed, newest first (id, title, date, length, number of speakers).",
         "inputSchema": ["type": "object", "properties": ["limit": ["type": "integer", "description": "How many to return (default 20)."], "query": ["type": "string", "description": "Only memos whose title contains this."]]]],
        ["name": "get_latest_memo", "description": "Get the newest memo with everything: notes (summary, key points, to-dos) and the full transcript with speaker labels and timestamps.",
         "inputSchema": ["type": "object", "properties": [String: Any]()]],
        ["name": "get_memo", "description": "Get one memo with everything: notes and the full transcript with speaker labels and timestamps.",
         "inputSchema": ["type": "object", "properties": ["memo": memoProp]]],
        ["name": "get_transcript", "description": "Get one memo's full transcript, with a speaker label and timestamp on every turn.",
         "inputSchema": ["type": "object", "properties": ["memo": memoProp]]],
        ["name": "get_notes", "description": "Get one memo's notes: summary, key points and to-dos.",
         "inputSchema": ["type": "object", "properties": ["memo": memoProp]]],
        ["name": "get_summary", "description": "Get just the short summary of one memo.",
         "inputSchema": ["type": "object", "properties": ["memo": memoProp]]],
        ["name": "get_todos", "description": "Get just the to-do (action item) list of one memo.",
         "inputSchema": ["type": "object", "properties": ["memo": memoProp]]],
        ["name": "get_speaker_lines", "description": "Get everything one speaker said in a memo, with timestamps.",
         "inputSchema": ["type": "object", "properties": ["memo": memoProp, "speaker": ["type": "string", "description": "Speaker name, like \"Speaker 2\" (or just 2)."]], "required": ["speaker"]]],
        ["name": "search_memos", "description": "Smart search across all memos: titles, transcripts, notes, summaries, to-dos and speaker names (including names the user gave speakers). Matches by keywords (fuzzy, any order) and by meaning, so meeting with josh finds a memo titled Recording 2 where someone talks with Josh. Returns memos ranked best first, each with a matching snippet.",
         "inputSchema": ["type": "object", "properties": ["query": ["type": "string", "description": "Words to look for."], "limit": ["type": "integer", "description": "Max results (default 20)."]], "required": ["query"]]],
    ]
}

func prettyJSON(_ v: Any) -> String {
    guard JSONSerialization.isValidJSONObject(v), let d = try? JSONSerialization.data(withJSONObject: v, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
    return String(decoding: d, as: UTF8.self)
}
