import Foundation

// Shared by the MemoScribe app and its MCP server: speaker names, saved audio, and smart search.

func memoSupportDir() -> URL {
    let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MemoScribe")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

// MARK: - Speaker names (rename "Speaker 1" to "Josh" for one memo)
enum SpeakerNames {
    static var file: URL { memoSupportDir().appendingPathComponent("speaker-names.json") }
    static func all() -> [String: [String: String]] {
        guard let d = try? Data(contentsOf: file), let o = try? JSONSerialization.jsonObject(with: d) as? [String: [String: String]] else { return [:] }
        return o
    }
    static func names(for id: String) -> [String: String] { all()[id] ?? [:] }
    static func save(_ all: [String: [String: String]]) {
        if let d = try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .sortedKeys]) { try? d.write(to: file, options: .atomic) }
    }
    /// newName empty = go back to the original label.
    static func rename(id: String, original: String, to newName: String) {
        var a = all(); var m = a[id] ?? [:]
        let n = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty || n == original { m[original] = nil } else { m[original] = n }
        a[id] = m.isEmpty ? nil : m
        save(a)
    }
    static func display(_ original: String, _ map: [String: String]) -> String { map[original] ?? original }
    /// Replaces whole "Speaker N" labels in text (notes, summaries) with the chosen names.
    static func apply(_ text: String, _ map: [String: String]) -> String {
        if map.isEmpty || text.isEmpty { return text }
        var out = text
        for (orig, name) in map.sorted(by: { $0.key.count > $1.key.count }) {
            let pat = "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: orig) + "(?![0-9])"
            if let rx = try? NSRegularExpression(pattern: pat) {
                out = rx.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: NSRegularExpression.escapedTemplate(for: name))
            }
        }
        return out
    }
    static var originalsDir: URL { let u = memoSupportDir().appendingPathComponent("originals"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    /// Rewrites the saved .md so it shows the chosen names. The untouched original is kept in Application Support.
    static func rewriteSavedFile(id: String, in dir: URL) {
        let live = dir.appendingPathComponent(id + ".md")
        let orig = originalsDir.appendingPathComponent(id + ".md")
        let fm = FileManager.default
        let map = names(for: id)
        if map.isEmpty {
            if fm.fileExists(atPath: orig.path) { try? fm.removeItem(at: live); try? fm.copyItem(at: orig, to: live) }
            return
        }
        if !fm.fileExists(atPath: orig.path) { try? fm.copyItem(at: live, to: orig) }
        guard let text = try? String(contentsOf: orig, encoding: .utf8) else { return }
        try? apply(text, map).write(to: live, atomically: true, encoding: .utf8)
    }
    /// "Josh" -> "Speaker 1" if Josh is a renamed speaker; otherwise the name as given.
    static func original(for shown: String, _ map: [String: String]) -> String {
        for (o, n) in map where n.lowercased() == shown.lowercased() { return o }
        return shown
    }
}

// MARK: - Saved audio (a copy of each recording, so it can be played back)
enum MemoAudio {
    static var dir: URL { let u = memoSupportDir().appendingPathComponent("audio"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    static func save(_ src: URL, id: String) {
        let ext = src.pathExtension.isEmpty ? "m4a" : src.pathExtension
        let dst = dir.appendingPathComponent(id + "." + ext)
        if FileManager.default.fileExists(atPath: dst.path) { return }
        if src.pathExtension.lowercased() == "wav" || src.pathExtension.lowercased() == "aiff" {
            // shrink big uncompressed files to AAC
            let m4a = dir.appendingPathComponent(id + ".m4a")
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
            p.arguments = ["-f", "m4af", "-d", "aac", "-b", "64000", src.path, m4a.path]
            if (try? p.run()) != nil { p.waitUntilExit(); if p.terminationStatus == 0 { return } }
        }
        try? FileManager.default.copyItem(at: src, to: dst)
    }
    static func url(for id: String) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        if let f = files.first(where: { ($0 as NSString).deletingPathExtension == id && !$0.hasPrefix(".") }) { return dir.appendingPathComponent(f) }
        return nil
    }
}

// MARK: - Smart search
struct SearchChunk { var kind: String; var time: String?; var speaker: String?; var text: String; var vec: [Float]? = nil }
struct IndexedMemo { var id: String; var title: String; var mtime: Double; var namesKey: String; var chunks: [SearchChunk] }

struct SearchHit {
    var id: String; var title: String; var date: String; var duration: String?
    var score: Double; var keyword: Double; var meaning: Double
    var snippet: String; var snippetKind: String; var snippetTime: String?; var snippetSpeaker: String?
    var highlights: [String]
    var json: [String: Any] {
        ["memo_id": id, "title": title, "date": date, "duration": duration ?? NSNull(), "score": (score * 1000).rounded() / 1000,
         "keyword_score": (keyword * 1000).rounded() / 1000, "meaning_score": (meaning * 1000).rounded() / 1000,
         "snippet": snippet, "snippet_from": snippetKind, "time": snippetTime ?? NSNull(), "speaker": snippetSpeaker ?? NSNull(), "matched_words": highlights]
    }
}

final class SmartSearch {
    static let shared = SmartSearch()
    static let embedModel = "nomic-embed-text"
    let lock = NSLock()
    var memos: [String: IndexedMemo] = [:]
    var loaded = false
    var embedFailedAt: Date? = nil
    var indexFile: URL { memoSupportDir().appendingPathComponent("search-index.json") }

    // ---- storage
    func loadIfNeeded() {
        if loaded { return }
        loaded = true
        guard let d = try? Data(contentsOf: indexFile), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let arr = o["memos"] as? [[String: Any]] else { return }
        for m in arr {
            guard let id = m["id"] as? String else { continue }
            var chunks: [SearchChunk] = []
            for c in m["chunks"] as? [[String: Any]] ?? [] {
                var ch = SearchChunk(kind: c["k"] as? String ?? "transcript", time: c["t"] as? String, speaker: c["s"] as? String, text: c["x"] as? String ?? "")
                if let b = c["v"] as? String, let data = Data(base64Encoded: b) { ch.vec = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } }
                chunks.append(ch)
            }
            memos[id] = IndexedMemo(id: id, title: m["title"] as? String ?? id, mtime: m["mtime"] as? Double ?? 0, namesKey: m["names"] as? String ?? "", chunks: chunks)
        }
    }
    func save() {
        var arr: [[String: Any]] = []
        for m in memos.values {
            let chunks: [[String: Any]] = m.chunks.map { c in
                var d: [String: Any] = ["k": c.kind, "x": c.text]
                if let t = c.time { d["t"] = t }; if let s = c.speaker { d["s"] = s }
                if let v = c.vec { d["v"] = v.withUnsafeBufferPointer { Data(buffer: $0) }.base64EncodedString() }
                return d
            }
            arr.append(["id": m.id, "title": m.title, "mtime": m.mtime, "names": m.namesKey, "chunks": chunks])
        }
        if let d = try? JSONSerialization.data(withJSONObject: ["version": 1, "memos": arr]) { try? d.write(to: indexFile, options: .atomic) }
    }

    static func namesKey(_ m: [String: String]) -> String { m.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value }.joined(separator: "|") }

    func chunks(for d: MemoDoc, names: [String: String]) -> [SearchChunk] {
        var out: [SearchChunk] = [SearchChunk(kind: "title", time: nil, speaker: nil, text: d.title)]
        let speakers = d.speakers.map { SpeakerNames.display($0, names) }
        if !speakers.isEmpty { out.append(SearchChunk(kind: "speakers", time: nil, speaker: nil, text: "Speakers: " + speakers.joined(separator: ", "))) }
        if let s = d.summary { out.append(SearchChunk(kind: "summary", time: nil, speaker: nil, text: SpeakerNames.apply(s, names))) }
        for k in d.keyPoints { out.append(SearchChunk(kind: "key point", time: nil, speaker: nil, text: SpeakerNames.apply(k, names))) }
        for t in d.todos { out.append(SearchChunk(kind: "to-do", time: nil, speaker: nil, text: SpeakerNames.apply(t.text, names))) }
        // group turns into passages of up to ~3 turns / 450 chars, so meaning matching has enough context
        var group: [MemoTurn] = []
        func flush() {
            guard let f = group.first else { return }
            let text = group.map { "\(SpeakerNames.display($0.speaker, names)): \($0.text)" }.joined(separator: " ")
            out.append(SearchChunk(kind: "transcript", time: f.time, speaker: SpeakerNames.display(f.speaker, names), text: text))
            group = []
        }
        for t in d.turns {
            if group.count >= 3 || group.map({ $0.text.count }).reduce(0, +) + t.text.count > 450 { flush() }
            group.append(t)
        }
        flush()
        return out
    }

    /// Adds new or changed memos (and memos whose speaker names changed) to the index, and drops deleted ones.
    /// Computes meaning vectors when the local embedding model is available. Returns true if anything changed.
    @discardableResult
    func updateIndex(allowEmbed: Bool = true, downloadModel: Bool = false) -> Bool {
        lock.lock(); defer { lock.unlock() }
        loadIfNeeded()
        let ids = MemoStore.ids()
        let namesAll = SpeakerNames.all()
        var changed = false
        for k in memos.keys where !ids.contains(k) { memos[k] = nil; changed = true }
        for id in ids {
            let url = MemoStore.dir.appendingPathComponent(id + ".md")
            let mt = ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let nk = SmartSearch.namesKey(namesAll[id] ?? [:])
            if let m = memos[id], m.mtime == mt, m.namesKey == nk { continue }
            guard let d = try? MemoStore.loadRaw(id) else { continue }
            memos[id] = IndexedMemo(id: id, title: d.title, mtime: mt, namesKey: nk, chunks: chunks(for: d, names: namesAll[id] ?? [:]))
            changed = true
        }
        if allowEmbed {
            let missing = memos.values.filter { $0.chunks.contains { $0.vec == nil } }.map { $0.id }
            if !missing.isEmpty && embed(missing) { changed = true }
            else if !missing.isEmpty && downloadModel { /* handled by ensureEmbedModel */ }
        }
        if changed { save() }
        return changed
    }

    /// true if any vectors were added
    func embed(_ ids: [String]) -> Bool {
        if let f = embedFailedAt, Date().timeIntervalSince(f) < 60 { return false }
        guard EmbedClient.available() else { embedFailedAt = Date(); return false }
        var any = false
        for id in ids {
            guard var m = memos[id] else { continue }
            let idx = m.chunks.indices.filter { m.chunks[$0].vec == nil }
            let inputs = idx.map { "search_document: " + m.chunks[$0].text }
            guard let vecs = EmbedClient.embed(inputs), vecs.count == idx.count else { embedFailedAt = Date(); break }
            for (j, i) in idx.enumerated() { m.chunks[i].vec = vecs[j] }
            memos[id] = m; any = true
        }
        return any
    }

    var hasMeaning: Bool { lock.lock(); defer { lock.unlock() }; loadIfNeeded(); return memos.values.contains { $0.chunks.contains { $0.vec != nil } } }

    // ---- matching
    static let stop: Set<String> = ["a","an","the","with","and","or","of","to","in","on","at","for","is","was","it","my","me","i","that","this","about","from","by","be","are","we","our","you","your","he","she","they","what","when","where","did","do","does"]
    static func words(_ s: String) -> [String] {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }
    static func lev(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }; if b.isEmpty { return a.count }
        var prev = Array(0...b.count), cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
    /// 1 = same word, less = close spelling / prefix
    static func sim(_ q: String, _ w: String) -> Double {
        if q == w { return 1 }
        if q.count >= 3 && w.hasPrefix(q) { return 0.85 }
        if w.count >= 4 && q.hasPrefix(w) { return 0.7 }
        let d = lev(Array(q), Array(w))
        if q.count >= 8 && d <= 2 { return 0.72 }
        if q.count >= 6 && d <= 1 { return 0.72 }
        return 0
    }
    static func cos(_ a: [Float], _ b: [Float]) -> Double {
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for i in 0..<min(a.count, b.count) { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        return na > 0 && nb > 0 ? Double(dot / (na.squareRoot() * nb.squareRoot())) : 0
    }

    struct Result { var hits: [SearchHit]; var usedMeaning: Bool }

    func search(_ query: String, limit: Int, meaning: Bool = true) -> Result {
        updateIndex(allowEmbed: meaning)
        lock.lock(); defer { lock.unlock() }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Result(hits: [], usedMeaning: false) }
        var qw = SmartSearch.words(q)
        let content = qw.filter { !SmartSearch.stop.contains($0) }
        if !content.isEmpty { qw = content }
        let phrase = qw.joined(separator: " ")
        var qvec: [Float]? = nil
        if meaning && memos.values.contains(where: { $0.chunks.contains { $0.vec != nil } }) {
            if embedFailedAt == nil || Date().timeIntervalSince(embedFailedAt!) > 60 { qvec = EmbedClient.embed(["search_query: " + q])?.first }
        }
        // rarer query words (like a name) count more than common ones (like "meeting")
        var weight: [String: Double] = [:]
        let total = Double(max(1, memos.count))
        for w in qw {
            var df = 0
            for m in memos.values where m.chunks.contains(where: { c in SmartSearch.words(c.text).contains { SmartSearch.sim(w, $0) >= 0.7 } }) { df += 1 }
            weight[w] = log(1 + total / Double(max(1, df)))
        }
        let wsum = qw.map { weight[$0] ?? 1 }.reduce(0, +)
        var hits: [SearchHit] = []
        for m in memos.values {
            var best: [(Double, Int)] = []   // keyword score per chunk
            var matched = Set<String>()
            var sims: [Double] = []
            for (ci, c) in m.chunks.enumerated() {
                let cw = SmartSearch.words(c.text)
                var sum = 0.0; var n = 0
                for w in qw {
                    var b = 0.0
                    for x in cw { let s = SmartSearch.sim(w, x); if s > b { b = s }; if b == 1 { break } }
                    sum += b * (weight[w] ?? 1); if b >= 0.7 { n += 1; matched.insert(w) }
                }
                var ks = wsum == 0 ? 0 : sum / wsum
                if n == qw.count && qw.count > 1 { ks += 0.25 }
                if !phrase.isEmpty && SmartSearch.words(c.text).joined(separator: " ").contains(phrase) { ks += 0.3 }
                if c.kind == "title" || c.kind == "speakers" { ks *= 1.15 }
                best.append((ks, ci))
                if let qv = qvec, let v = c.vec { sims.append(SmartSearch.cos(qv, v)) } else { sims.append(0) }
            }
            let cover = wsum == 0 ? 0 : matched.map { weight[$0] ?? 1 }.reduce(0, +) / wsum
            let topK = best.map { $0.0 }.max() ?? 0
            let keyword = min(1.5, 0.7 * min(topK, 1.3) + 0.5 * cover) / 1.2 * (cover == 0 ? 0.3 : 1)
            let topSem = sims.max() ?? 0
            let meaningScore = qvec == nil ? 0 : max(0, min(1, (topSem - 0.45) / 0.35))
            var score = qvec == nil ? keyword : 0.6 * keyword + 0.4 * meaningScore
            if cover == 1 { score += 0.15 }
            if cover == 0 && meaningScore < 0.35 { continue }
            if score < 0.12 { continue }
            // snippet: best chunk, preferring transcript lines
            var pick = 0; var pickScore = -1.0
            for (ks, ci) in best {
                let s = ks + (qvec == nil ? 0 : 0.5 * max(0, sims[ci] - 0.45) / 0.35) + (m.chunks[ci].kind == "transcript" ? 0.05 : 0)
                if s > pickScore { pickScore = s; pick = ci }
            }
            let c = m.chunks[pick]
            let d = try? MemoStore.loadRaw(m.id)
            hits.append(SearchHit(id: m.id, title: m.title, date: d?.date ?? "", duration: d?.duration, score: score, keyword: keyword, meaning: meaningScore,
                                  snippet: c.text, snippetKind: c.kind, snippetTime: c.time, snippetSpeaker: c.speaker, highlights: Array(matched).sorted()))
        }
        hits.sort { $0.score != $1.score ? $0.score > $1.score : $0.date > $1.date }
        return Result(hits: Array(hits.prefix(limit)), usedMeaning: qvec != nil)
    }
}

// MARK: - Embeddings through the local Ollama (synchronous, short timeouts)
enum EmbedClient {
    static let base = URL(string: "http://127.0.0.1:11434")!
    static func request(_ path: String, body: [String: Any]? = nil, timeout: Double) -> [String: Any]? {
        var r = URLRequest(url: base.appendingPathComponent(path)); r.timeoutInterval = timeout
        if let b = body { r.httpMethod = "POST"; r.httpBody = try? JSONSerialization.data(withJSONObject: b) }
        let sem = DispatchSemaphore(value: 0); var out: [String: Any]? = nil
        URLSession.shared.dataTask(with: r) { d, resp, _ in
            if let d, (resp as? HTTPURLResponse)?.statusCode == 200 { out = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 2)
        return out
    }
    static func running() -> Bool { request("api/tags", timeout: 1.5) != nil }
    static func hasModel() -> Bool {
        guard let o = request("api/tags", timeout: 2), let ms = o["models"] as? [[String: Any]] else { return false }
        return ms.contains { ($0["name"] as? String)?.hasPrefix(SmartSearch.embedModel) ?? false }
    }
    static var serverProcess: Process? = nil
    /// Starts the bundled Ollama if nothing is listening.
    static func startServerIfNeeded() -> Bool {
        if running() { return true }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let own = home.appendingPathComponent("Library/Application Support/MemoScribe/ollama/ollama")
        let cands = [own.path, "/Applications/Ollama.app/Contents/Resources/ollama", "/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"]
        guard let bin = cands.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return false }
        let p = Process(); p.executableURL = URL(fileURLWithPath: bin); p.arguments = ["serve"]
        var env = ProcessInfo.processInfo.environment; env["OLLAMA_HOST"] = "127.0.0.1:11434"
        if bin == own.path { env["OLLAMA_MODELS"] = own.deletingLastPathComponent().appendingPathComponent("models").path }
        p.environment = env; p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        serverProcess = p
        for _ in 0..<30 { if running() { return true }; Thread.sleep(forTimeInterval: 0.5) }
        return false
    }
    static func available() -> Bool { startServerIfNeeded() && hasModel() }
    static func embed(_ texts: [String]) -> [[Float]]? {
        if texts.isEmpty { return [] }
        var all: [[Float]] = []
        var i = 0
        while i < texts.count {
            let batch = Array(texts[i..<min(i + 32, texts.count)])
            guard let o = request("api/embed", body: ["model": SmartSearch.embedModel, "input": batch, "truncate": true], timeout: 120),
                  let e = o["embeddings"] as? [[Double]] else { return nil }
            all += e.map { $0.map { Float($0) } }
            i += 32
        }
        return all
    }
    /// Downloads the small search model (about 275 MB) if it's missing. Blocking.
    static func pullModel() -> Bool {
        guard startServerIfNeeded() else { return false }
        if hasModel() { return true }
        var r = URLRequest(url: base.appendingPathComponent("api/pull")); r.httpMethod = "POST"; r.timeoutInterval = 3600
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["name": SmartSearch.embedModel, "stream": false])
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: r) { _, _, _ in sem.signal() }.resume()
        _ = sem.wait(timeout: .now() + 3600)
        return hasModel()
    }
}

// MARK: - Word timings (for karaoke highlighting)
struct TimedWord { var start: Double; var end: Double; var text: String }
enum WordTimings {
    static var dir: URL { let u = memoSupportDir().appendingPathComponent("words"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }
    static func file(_ id: String) -> URL { dir.appendingPathComponent(id + ".json") }
    /// turns: list of (turn start seconds, words)
    static func write(_ turns: [[String: Any]], id: String) {
        if let d = try? JSONSerialization.data(withJSONObject: ["version": 2, "turns": turns]) { try? d.write(to: file(id), options: .atomic) }
    }
    /// Per turn (in transcript order): the words with start/end seconds.
    static func load(_ id: String) -> [[TimedWord]]? {
        guard let d = try? Data(contentsOf: file(id)), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let ts = o["turns"] as? [[String: Any]] else { return nil }
        // version 1 files used whisper's alignment times, which run about a word late; treat them as missing so they get redone
        if ((o["version"] as? Int) ?? 1) < 2 { return nil }
        return ts.map { t in
            (t["words"] as? [[Any]] ?? []).compactMap { w in
                guard w.count >= 3, let s = (w[0] as? NSNumber)?.doubleValue, let e = (w[1] as? NSNumber)?.doubleValue, let x = w[2] as? String else { return nil }
                return TimedWord(start: s, end: e, text: x)
            }
        }
    }
    static func save(_ turns: [(start: Double, words: [(start: Double, end: Double, text: String)])], id: String) {
        var out: [[String: Any]] = []
        for t0 in turns {
            var ws: [[Any]] = []
            let t = (start: t0.start, words: WordTimings.spreadTies(t0.words))
            for (i, w) in t.words.enumerated() {
                let next = i + 1 < t.words.count ? t.words[i + 1].start : w.end
                let end = max(w.start, min(next, w.start + 3))
                ws.append([(w.start * 100).rounded() / 100, (end * 100).rounded() / 100, w.text])
            }
            out.append(["start": (t.start * 100).rounded() / 100, "words": ws])
        }
        write(out, id: id)
    }
    /// Whisper sometimes gives the first few words after a pause the same start time (the pause's start).
    /// Spread those words evenly from where speech really begins up to the next word that has its own time.
    static func spreadTies(_ words: [(start: Double, end: Double, text: String)]) -> [(start: Double, end: Double, text: String)] {
        var w = words
        var i = 0
        while i < w.count {
            var j = i
            while j + 1 < w.count && w[j + 1].start - w[i].start < 0.015 { j += 1 }
            if j > i {
                let next = j + 1 < w.count ? w[j + 1].start : w[j].end
                let span = max(0, next - w[i].start)
                // speech usually starts a little after the shared timestamp; give the run the later part of the span
                let begin = w[i].start + min(0.45, span * 0.5)
                let n = j - i + 1
                for k in 0..<n { w[i + k].start = ((begin + (next - begin) * Double(k) / Double(n)) * 100).rounded() / 100 }
            }
            i = j + 1
        }
        return w
    }
    static func exists(_ id: String) -> Bool { FileManager.default.fileExists(atPath: file(id).path) }
    static var tried = Set<String>()
}
