import Foundation
import AVFoundation
import SQLite3

let APP_NAME = "MemoScribe"

struct AppError: LocalizedError { let msg: String; init(_ m: String) { msg = m }; var errorDescription: String? { msg } }

// MARK: - Paths
enum Paths {
    static let fm = FileManager.default
    static func ensure(_ u: URL) -> URL { try? fm.createDirectory(at: u, withIntermediateDirectories: true); return u }
    static var support: URL { ensure(fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(APP_NAME)) }
    static var models: URL { ensure(support.appendingPathComponent("models")) }
    static var ollamaDir: URL { ensure(support.appendingPathComponent("ollama")) }
    static var output: URL { ensure(fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(APP_NAME)) }
    static var work: URL { ensure(fm.temporaryDirectory.appendingPathComponent(APP_NAME + "-work")) }
    static var resources: URL { Bundle.main.resourceURL ?? URL(fileURLWithPath: ".") }
    static var whisperBin: URL { resources.appendingPathComponent("bin/whisper-cli") }
    static var diarBin: URL { resources.appendingPathComponent("bin/sherpa-onnx-offline-speaker-diarization") }
    static var voiceMemos: URL { fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings") }
    static var segModel: URL { models.appendingPathComponent("sherpa-onnx-pyannote-segmentation-3-0/model.onnx") }
    static var embModel: URL { models.appendingPathComponent("speaker-embedding-campplus-en.onnx") }
    static var processedList: URL { support.appendingPathComponent("processed-voice-memos.json") }
}

// MARK: - Settings
struct WhisperModel: Identifiable, Hashable { let id: String; let label: String; let file: String; let sizeMB: Int; let dtw: String
    var url: URL { URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/" + file)! }
    var path: URL { Paths.models.appendingPathComponent(file) }
}
let whisperModels: [WhisperModel] = [
    .init(id: "base", label: "Fast (base)", file: "ggml-base.bin", sizeMB: 148, dtw: "base"),
    .init(id: "small", label: "Balanced (small)", file: "ggml-small.bin", sizeMB: 488, dtw: "small"),
    .init(id: "turbo", label: "Best (large-v3-turbo) - recommended", file: "ggml-large-v3-turbo-q5_0.bin", sizeMB: 574, dtw: "large.v3.turbo"),
    .init(id: "turbo-full", label: "Max (large-v3-turbo, full size)", file: "ggml-large-v3-turbo.bin", sizeMB: 1620, dtw: "large.v3.turbo"),
]
let notesModels = ["qwen2.5:3b", "llama3.2:3b"]
let segURL = URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2")!
let embURL = URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models/3dspeaker_speech_campplus_sv_en_voxceleb_16k.onnx")!
let ollamaURL = URL(string: "https://github.com/ollama/ollama/releases/latest/download/ollama-darwin.tgz")!

enum Prefs {
    static let d = UserDefaults.standard
    static var whisperModelID: String { get { d.string(forKey: "whisperModel") ?? "turbo" } set { d.set(newValue, forKey: "whisperModel") } }
    static var whisperModel: WhisperModel { whisperModels.first { $0.id == whisperModelID } ?? whisperModels[2] }
    static var numSpeakers: Int { get { d.integer(forKey: "numSpeakers") } set { d.set(newValue, forKey: "numSpeakers") } } // 0 = auto
    static var notesEnabled: Bool { get { d.object(forKey: "notesEnabled") as? Bool ?? true } set { d.set(newValue, forKey: "notesEnabled") } }
    static var notesModel: String { get { d.string(forKey: "notesModel") ?? "qwen2.5:3b" } set { d.set(newValue, forKey: "notesModel") } }
    static var language: String { get { d.string(forKey: "language") ?? "auto" } set { d.set(newValue, forKey: "language") } }
    /// How different two voices must sound to count as different people (higher = fewer speakers).
    static var clusterThreshold: Double { get { d.object(forKey: "clusterThreshold") as? Double ?? 0.7 } set { d.set(newValue, forKey: "clusterThreshold") } }
    static var apiEnabled: Bool { get { d.bool(forKey: "apiEnabled") } set { d.set(newValue, forKey: "apiEnabled") } }
    static var apiPort: Int { get { let p = d.integer(forKey: "apiPort"); return p == 0 ? 8765 : p } set { d.set(newValue, forKey: "apiPort") } }
    static func newAPIKey() -> String { "ms_" + (0..<24).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined() }
    static var apiKey: String {
        get { if let k = d.string(forKey: "apiKey"), !k.isEmpty { return k }; let k = newAPIKey(); d.set(k, forKey: "apiKey"); return k }
        set { d.set(newValue, forKey: "apiKey") }
    }
    static var embedTried: Bool { get { d.bool(forKey: "embedTried") } set { d.set(newValue, forKey: "embedTried") } }
    static var setupDone: Bool { get { d.bool(forKey: "setupDone") } set { d.set(newValue, forKey: "setupDone") } }
}

typealias Progress = (_ text: String, _ fraction: Double?) -> Void

// MARK: - Downloads
final class Downloader: NSObject, URLSessionDownloadDelegate {
    private var cont: CheckedContinuation<Void, Error>?
    private var onProgress: (Double, Int64, Int64) -> Void = { _, _, _ in }
    private var dest: URL!
    private var lastReport = Date.distantPast

    static func get(_ url: URL, to dest: URL, progress: @escaping (Double, Int64, Int64) -> Void) async throws {
        try await Downloader().run(url, to: dest, progress: progress)
    }
    func run(_ url: URL, to dest: URL, progress: @escaping (Double, Int64, Int64) -> Void) async throws {
        self.dest = dest; self.onProgress = progress
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 60 * 60 * 6
        let session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            self.cont = c
            session.downloadTask(with: url).resume()
        }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if Date().timeIntervalSince(lastReport) < 0.2 { return }
        lastReport = Date()
        let f = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        onProgress(f, totalBytesWritten, totalBytesExpectedToWrite)
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        guard code == 200 else { finish(AppError("Download failed (error \(code)) for \(dest.lastPathComponent).")); return }
        let fm = FileManager.default
        do {
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: location, to: dest)
            finish(nil)
        } catch { finish(error) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let e = error { finish(AppError("Download failed: \(e.localizedDescription). Check your internet and try again.")) }
    }
    private func finish(_ e: Error?) {
        guard let c = cont else { return }
        cont = nil
        if let e { c.resume(throwing: e) } else { c.resume() }
    }
}

func mb(_ b: Int64) -> String { String(format: "%.0f MB", Double(b) / 1_000_000) }

// MARK: - Processes
struct ProcResult { let code: Int32; let out: String; let err: String }
final class ChildProcesses { static var running: [Process] = [] ; static let lock = NSLock() }

func runProcess(_ exe: URL, _ args: [String], env: [String: String]? = nil) async throws -> ProcResult {
    try await withCheckedThrowingContinuation { c in
        DispatchQueue.global().async {
            let p = Process()
            p.executableURL = exe
            p.arguments = args
            if let env { p.environment = ProcessInfo.processInfo.environment.merging(env) { $1 } }
            let o = Pipe(), e = Pipe()
            p.standardOutput = o; p.standardError = e
            do { try p.run() } catch { c.resume(throwing: AppError("Could not start \(exe.lastPathComponent): \(error.localizedDescription)")); return }
            var od = Data(), ed = Data()
            let g = DispatchGroup()
            g.enter(); DispatchQueue.global().async { od = o.fileHandleForReading.readDataToEndOfFile(); g.leave() }
            g.enter(); DispatchQueue.global().async { ed = e.fileHandleForReading.readDataToEndOfFile(); g.leave() }
            p.waitUntilExit(); g.wait()
            c.resume(returning: ProcResult(code: p.terminationStatus, out: String(decoding: od, as: UTF8.self), err: String(decoding: ed, as: UTF8.self)))
        }
    }
}

// MARK: - Audio
/// Converts any audio/video file macOS can read into 16 kHz mono 16-bit WAV. Returns duration in seconds.
func convertToWav(_ src: URL, _ dst: URL) async throws -> Double {
    let asset = AVURLAsset(url: src)
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    guard !tracks.isEmpty else { throw AppError("No audio found in \(src.lastPathComponent).") }
    let reader = try AVAssetReader(asset: asset)
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                                   AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
    let out = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
    reader.add(out)
    guard reader.startReading() else { throw AppError("Can't read \(src.lastPathComponent): \(reader.error?.localizedDescription ?? "unknown error")") }
    var pcm = Data()
    while let sb = out.copyNextSampleBuffer() {
        if let bb = CMSampleBufferGetDataBuffer(sb) {
            let len = CMBlockBufferGetDataLength(bb)
            var chunk = Data(count: len)
            chunk.withUnsafeMutableBytes { p in _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: len, destination: p.baseAddress!) }
            pcm.append(chunk)
        }
    }
    if reader.status == .failed { throw AppError("Can't read \(src.lastPathComponent): \(reader.error?.localizedDescription ?? "unknown error")") }
    guard pcm.count > 3200 else { throw AppError("\(src.lastPathComponent) is too short or silent.") }
    var h = Data()
    func u32(_ v: UInt32) { var x = v.littleEndian; h.append(Data(bytes: &x, count: 4)) }
    func u16(_ v: UInt16) { var x = v.littleEndian; h.append(Data(bytes: &x, count: 2)) }
    h.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + pcm.count)); h.append("WAVE".data(using: .ascii)!)
    h.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16)
    h.append("data".data(using: .ascii)!); u32(UInt32(pcm.count))
    try (h + pcm).write(to: dst)
    return Double(pcm.count) / 32000.0
}

// MARK: - Speakers (sherpa-onnx)
struct SpeakerSeg { let start: Double; let end: Double; let speaker: Int }

func diarize(_ wav: URL, numSpeakers: Int) async throws -> [SpeakerSeg] {
    var args = ["--segmentation.pyannote-model=" + Paths.segModel.path, "--embedding.model=" + Paths.embModel.path,
                "--segmentation.num-threads=4", "--embedding.num-threads=4"]
    if numSpeakers > 0 { args.append("--clustering.num-clusters=\(numSpeakers)") } else { args.append("--clustering.cluster-threshold=\(Prefs.clusterThreshold)") }
    args.append(wav.path)
    let r = try await runProcess(Paths.diarBin, args)
    let text = r.out + "\n" + r.err
    var seen = Set<String>(); var segs: [SpeakerSeg] = []
    let re = try NSRegularExpression(pattern: #"^\s*([0-9.]+)\s+--\s+([0-9.]+)\s+speaker_(\d+)\s*$"#, options: .anchorsMatchLines)
    let ns = text as NSString
    for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        let key = ns.substring(with: m.range)
        if seen.contains(key) { continue }; seen.insert(key)
        if let s = Double(ns.substring(with: m.range(at: 1))), let e = Double(ns.substring(with: m.range(at: 2))), let k = Int(ns.substring(with: m.range(at: 3))) {
            segs.append(SpeakerSeg(start: s, end: e, speaker: k))
        }
    }
    if segs.isEmpty && r.code != 0 { throw AppError("Speaker detection failed: " + String(r.err.suffix(300))) }
    return segs.sorted { $0.start < $1.start }
}

// MARK: - Words (whisper.cpp)
struct Word { let start: Double; let end: Double; let text: String; var cue: Double = -1 }   // cue = whisper timestamp start, used for karaoke highlighting

func transcribe(_ wav: URL, model: WhisperModel) async throws -> [Word] {
    let base = wav.deletingPathExtension().path + "-whisper"
    let threads = max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2))
    // -dtw gives much more accurate word timing, which is what lines words up with speakers.
    let args = ["-m", model.path.path, "-f", wav.path, "-ojf", "-of", base, "-np", "-nfa", "-dtw", model.dtw, "-t", "\(threads)", "-l", Prefs.language]
    let r = try await runProcess(Paths.whisperBin, args)
    let jsonURL = URL(fileURLWithPath: base + ".json")
    defer { try? FileManager.default.removeItem(at: jsonURL) }
    guard r.code == 0, let raw = try? Data(contentsOf: jsonURL) else { throw AppError("Transcription failed: " + String(r.err.suffix(300))) }
    let clean = Data(String(decoding: raw, as: UTF8.self).utf8)
    guard let obj = try JSONSerialization.jsonObject(with: clean) as? [String: Any], let segs = obj["transcription"] as? [[String: Any]] else { throw AppError("Couldn't read transcription output.") }
    func num(_ v: Any?) -> Double { (v as? Double) ?? Double(v as? Int ?? -1) }
    var words: [Word] = []
    var curText = ""; var curStart = 0.0; var curEnd = 0.0; var curCue = -1.0
    func flush() {
        let t = curText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty && !(t.hasPrefix("[") && t.hasSuffix("]")) && !(t.hasPrefix("(") && t.hasSuffix(")")) { words.append(Word(start: curStart, end: max(curEnd, curStart), text: t, cue: curCue >= 0 ? curCue : curStart)) }
        curText = ""
    }
    for s in segs {
        for tok in (s["tokens"] as? [[String: Any]]) ?? [] {
            guard let text = tok["text"] as? String, !text.hasPrefix("[_") else { continue }
            let off = tok["offsets"] as? [String: Any]
            let dtw = num(tok["t_dtw"])
            let t = dtw >= 0 ? dtw / 100.0 : num(off?["from"]) / 1000.0
            if text.hasPrefix(" ") || curText.isEmpty { flush(); curStart = t; curCue = num(off?["from"]) / 1000.0 }
            curText += text; curEnd = t
        }
        flush()
    }
    return words
}

// MARK: - Merge
struct Turn { let start: Double; let speaker: Int; var text: String; var words: [(start: Double, end: Double, text: String)] = [] }

func ts(_ t: Double) -> String { let s = Int(t); return String(format: "%02d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) }

func mergeTurns(words: [Word], segs: [SpeakerSeg]) -> [Turn] {
    guard !words.isEmpty else { return [] }
    func speakerFor(_ w: Word) -> Int {
        if segs.isEmpty { return 0 }
        let t = w.start
        if let s = segs.first(where: { t >= $0.start && t <= $0.end }) { return s.speaker }
        return segs.min { max($0.start - t, t - $0.end) < max($1.start - t, t - $1.end) }!.speaker
    }
    var labels = words.map(speakerFor)
    // smooth out 1-2 word blips between the same speaker
    if labels.count > 2 {
        var i = 1
        while i < labels.count - 1 {
            var j = i; while j < labels.count && labels[j] == labels[i] { j += 1 }
            if j < labels.count && labels[i - 1] == labels[j] && labels[i] != labels[j] && j - i <= 2 && words[j - 1].end - words[i].start < 0.8 {
                for k in i..<j { labels[k] = labels[j] }
            }
            i = j
        }
    }
    // A speaker switch should land on a sentence break: if the previous word doesn't end a sentence
    // and the next word or two do, shift those words back to the previous speaker.
    let enders: Set<Character> = [".", "?", "!"]
    for i in 1..<labels.count where labels[i] != labels[i - 1] {
        if let c = words[i - 1].text.last, enders.contains(c) { continue }
        for k in i..<min(i + 2, labels.count) {
            if let c = words[k].text.last, enders.contains(c) { for m in i...k { labels[m] = labels[i - 1] }; break }
        }
    }
    // renumber by first appearance
    var order: [Int: Int] = [:]
    for l in labels where order[l] == nil { order[l] = order.count + 1 }
    var turns: [Turn] = []
    for (w, l) in zip(words, labels) {
        let sp = order[l]!
        // same speaker keeps going, but long stretches get split into ~40 s paragraphs at a sentence end
        let longTurn = (turns.last.map { w.start - $0.start > 40 } ?? false) && (turns.last?.text.last.map { enders.contains($0) } ?? false)
        if var last = turns.last, last.speaker == sp, !longTurn {
            last.text += " " + w.text; last.words.append((w.cue >= 0 ? w.cue : w.start, w.end, w.text)); turns[turns.count - 1] = last
        } else { turns.append(Turn(start: w.start, speaker: sp, text: w.text, words: [(w.cue >= 0 ? w.cue : w.start, w.end, w.text)])) }
    }
    return turns
}

// MARK: - Notes (Ollama)
final class Ollama {
    static let shared = Ollama()
    let base = URL(string: "http://127.0.0.1:11434")!
    private var child: Process?
    var ownBinary: URL { Paths.ollamaDir.appendingPathComponent("ollama") }

    func isRunning() async -> Bool {
        var req = URLRequest(url: base.appendingPathComponent("api/tags")); req.timeoutInterval = 2
        guard let (_, resp) = try? await URLSession.shared.data(for: req) else { return false }
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }
    func findBinary() -> URL? {
        let c = [ownBinary.path, "/Applications/Ollama.app/Contents/Resources/ollama", "/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"]
        return c.map { URL(fileURLWithPath: $0) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
    var isInstalled: Bool { findBinary() != nil }

    func install(progress: @escaping Progress) async throws {
        let tgz = Paths.ollamaDir.appendingPathComponent("ollama-darwin.tgz")
        try await Downloader.get(ollamaURL, to: tgz) { f, d, t in progress("Downloading the note writer (Ollama) \(mb(d)) of \(mb(t))", f) }
        progress("Unpacking the note writer...", nil)
        let r = try await runProcess(URL(fileURLWithPath: "/usr/bin/tar"), ["xzf", tgz.path, "-C", Paths.ollamaDir.path])
        try? FileManager.default.removeItem(at: tgz)
        guard r.code == 0, FileManager.default.isExecutableFile(atPath: ownBinary.path) else { throw AppError("Couldn't unpack Ollama: \(r.err.suffix(200))") }
    }

    func ensureRunning() async throws {
        if await isRunning() { return }
        guard let bin = findBinary() else { throw AppError("Ollama isn't installed.") }
        let p = Process()
        p.executableURL = bin; p.arguments = ["serve"]
        var env = ProcessInfo.processInfo.environment
        env["OLLAMA_HOST"] = "127.0.0.1:11434"
        if bin == ownBinary { env["OLLAMA_MODELS"] = Paths.ollamaDir.appendingPathComponent("models").path }
        p.environment = env
        let log = Paths.ollamaDir.appendingPathComponent("server.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        if let h = try? FileHandle(forWritingTo: log) { p.standardOutput = h; p.standardError = h }
        try p.run(); child = p
        for _ in 0..<60 { if await isRunning() { return }; try await Task.sleep(nanoseconds: 500_000_000) }
        throw AppError("The note writer (Ollama) didn't start.")
    }
    func stop() { if let c = child, c.isRunning { c.terminate() }; child = nil }

    func hasModel(_ name: String) async -> Bool {
        guard let (d, _) = try? await URLSession.shared.data(from: base.appendingPathComponent("api/tags")),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let ms = o["models"] as? [[String: Any]] else { return false }
        let names = ms.compactMap { $0["name"] as? String }
        return names.contains(name) || names.contains(name + ":latest")
    }
    func pull(_ name: String, progress: @escaping Progress) async throws {
        var req = URLRequest(url: base.appendingPathComponent("api/pull")); req.httpMethod = "POST"
        req.httpBody = try JSONSerialization.data(withJSONObject: ["name": name, "stream": true]); req.timeoutInterval = 3600
        let (bytes, _) = try await URLSession.shared.bytes(for: req)
        var last = Date.distantPast
        for try await line in bytes.lines {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let e = o["error"] as? String { throw AppError("Couldn't download the notes model: \(e)") }
            let total = (o["total"] as? Double) ?? Double(o["total"] as? Int ?? 0)
            let done = (o["completed"] as? Double) ?? Double(o["completed"] as? Int ?? 0)
            if Date().timeIntervalSince(last) > 0.2 {
                last = Date()
                if total > 1_000_000 { progress("Downloading notes model \(name): \(mb(Int64(done))) of \(mb(Int64(total)))", done / total) }
                else { progress("Notes model: \(o["status"] as? String ?? "")", nil) }
            }
        }
        guard await hasModel(name) else { throw AppError("The notes model didn't finish downloading.") }
    }
    func generate(_ prompt: String, model: String) async throws -> String {
        var req = URLRequest(url: base.appendingPathComponent("api/generate")); req.httpMethod = "POST"; req.timeoutInterval = 1200
        req.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "prompt": prompt, "stream": false,
                                                                   "options": ["temperature": 0.2, "num_ctx": 8192]] as [String: Any])
        let (d, _) = try await URLSession.shared.data(for: req)
        guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any], let r = o["response"] as? String else { throw AppError("The note writer gave no answer.") }
        return r.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

func writeNotes(transcript: String, model: String, progress: @escaping Progress) async throws -> String {
    let rules = """
    Write notes in Markdown with exactly these three sections and nothing else:
    ### Summary
    (2 to 4 sentences)
    ### Key Points
    - (short bullet points)
    ### Action Items
    - [ ] (tasks someone said they or others will do, with who will do it if known). If there are none, write "- None".
    Only use facts from the transcript. Refer to people as they are labeled (for example Speaker 1) unless names are said.
    """
    var source = transcript
    if transcript.count > 14000 {
        var chunks: [String] = []; var cur = ""
        for line in transcript.split(separator: "\n") { if cur.count + line.count > 12000 { chunks.append(cur); cur = "" }; cur += line + "\n" }
        if !cur.isEmpty { chunks.append(cur) }
        var partial: [String] = []
        for (i, c) in chunks.enumerated() {
            progress("Writing notes (part \(i + 1) of \(chunks.count))...", Double(i) / Double(chunks.count + 1))
            partial.append(try await Ollama.shared.generate("Write short bullet-point notes of everything important in this part of a recorded conversation, including any tasks people agreed to do. Keep speaker labels.\n\nTranscript part:\n" + c, model: model))
        }
        source = partial.joined(separator: "\n")
        progress("Writing notes (final)...", nil)
        return try await Ollama.shared.generate("These are notes from parts of one recording, in order.\n" + rules + "\n\nNotes:\n" + source, model: model)
    }
    progress("Writing notes...", nil)
    return try await Ollama.shared.generate("You are a careful note-taker. Below is a transcript of a voice recording with speaker labels.\n" + rules + "\n\nTranscript:\n" + source, model: model)
}

// MARK: - Setup
func diarModelsReady() -> Bool { FileManager.default.fileExists(atPath: Paths.segModel.path) && FileManager.default.fileExists(atPath: Paths.embModel.path) }

func ensureWhisperModel(_ m: WhisperModel, progress: @escaping Progress) async throws {
    if FileManager.default.fileExists(atPath: m.path.path) { return }
    let tmp = m.path.appendingPathExtension("download")
    try await Downloader.get(m.url, to: tmp) { f, d, t in progress("Downloading speech model (\(m.id)) \(mb(d)) of \(mb(t))", f) }
    try FileManager.default.moveItem(at: tmp, to: m.path)
}
func ensureDiarModels(progress: @escaping Progress) async throws {
    let fm = FileManager.default
    if !fm.fileExists(atPath: Paths.segModel.path) {
        let tar = Paths.models.appendingPathComponent("seg.tar.bz2")
        try await Downloader.get(segURL, to: tar) { f, d, t in progress("Downloading speaker finder \(mb(d)) of \(mb(t))", f) }
        let r = try await runProcess(URL(fileURLWithPath: "/usr/bin/tar"), ["xjf", tar.path, "-C", Paths.models.path])
        try? fm.removeItem(at: tar)
        guard r.code == 0, fm.fileExists(atPath: Paths.segModel.path) else { throw AppError("Couldn't unpack the speaker finder model.") }
    }
    if !fm.fileExists(atPath: Paths.embModel.path) {
        let tmp = Paths.embModel.appendingPathExtension("download")
        try await Downloader.get(embURL, to: tmp) { f, d, t in progress("Downloading voice matcher \(mb(d)) of \(mb(t))", f) }
        try fm.moveItem(at: tmp, to: Paths.embModel)
    }
}
/// Gets notes ready if possible. Returns nil if ready, otherwise a reason notes are skipped.
func ensureNotesReady(install: Bool, progress: @escaping Progress) async -> String? {
    do {
        if !(await Ollama.shared.isRunning()) && !Ollama.shared.isInstalled {
            if !install { return "Notes are off because the note writer (Ollama) isn't installed. You can add it in Settings." }
            try await Ollama.shared.install(progress: progress)
        }
        progress("Starting the note writer...", nil)
        try await Ollama.shared.ensureRunning()
        if !(await Ollama.shared.hasModel(Prefs.notesModel)) { try await Ollama.shared.pull(Prefs.notesModel, progress: progress) }
        return nil
    } catch { return "Notes skipped: \(error.localizedDescription)" }
}

// MARK: - Voice Memos
enum VoiceMemos {
    static func list() throws -> [URL] {
        let fm = FileManager.default
        let items: [URL]
        do { items = try fm.contentsOfDirectory(at: Paths.voiceMemos, includingPropertiesForKeys: [.contentModificationDateKey]) }
        catch {
            let ns = error as NSError
            if ns.code == NSFileReadNoSuchFileError || (ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.code == 2 {
                if fm.fileExists(atPath: Paths.voiceMemos.deletingLastPathComponent().path) == false { return [] }
            }
            throw AppError("NO_ACCESS")
        }
        return items.filter { ["m4a", "qta", "mp4", "caf", "wav"].contains($0.pathExtension.lowercased()) }
            .sorted { ($0.lastPathComponent) < ($1.lastPathComponent) }
    }
    static var hasAccess: Bool { (try? list()) != nil }
    static func titles() -> [String: String] {
        var out: [String: String] = [:]
        var db: OpaquePointer?
        let path = Paths.voiceMemos.appendingPathComponent("CloudRecordings.db").path
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return out }
        defer { sqlite3_close(db) }
        for q in ["SELECT ZPATH, ZENCRYPTEDTITLE FROM ZCLOUDRECORDING", "SELECT ZPATH, ZCUSTOMLABEL FROM ZCLOUDRECORDING"] {
            var st: OpaquePointer?
            guard sqlite3_prepare_v2(db, q, -1, &st, nil) == SQLITE_OK else { continue }
            while sqlite3_step(st) == SQLITE_ROW {
                guard let p = sqlite3_column_text(st, 0), let t = sqlite3_column_text(st, 1) else { continue }
                let file = (String(cString: p) as NSString).lastPathComponent
                let title = String(cString: t)
                if !title.isEmpty && out[file] == nil { out[file] = title }
            }
            sqlite3_finalize(st)
        }
        return out
    }
    static var processed: Set<String> {
        get { Set((try? JSONDecoder().decode([String].self, from: Data(contentsOf: Paths.processedList))) ?? []) }
        set { try? JSONEncoder().encode(Array(newValue).sorted()).write(to: Paths.processedList) }
    }
}

// MARK: - Pipeline
struct ProcessResult { let markdownURL: URL; let speakers: Int; let notesNote: String? }

func safeName(_ s: String) -> String {
    let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>")
    return s.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
}

func processAudio(_ src: URL, title: String? = nil, recorded: Date? = nil, progress: @escaping Progress) async throws -> ProcessResult {
    let name = title ?? src.deletingPathExtension().lastPathComponent
    let wav = Paths.work.appendingPathComponent(UUID().uuidString + ".wav")
    defer { try? FileManager.default.removeItem(at: wav) }
    let model = Prefs.whisperModel
    try await ensureWhisperModel(model, progress: progress)
    try await ensureDiarModels(progress: progress)
    progress("Reading audio...", nil)
    let dur = try await convertToWav(src, wav)
    progress("Finding who is talking...", 0.1)
    var segs: [SpeakerSeg] = []
    var diarNote: String? = nil
    do { segs = try await diarize(wav, numSpeakers: Prefs.numSpeakers) } catch { diarNote = error.localizedDescription }
    progress("Writing the transcript...", 0.35)
    let words = try await transcribe(wav, model: model)
    let turns = mergeTurns(words: words, segs: segs)
    let speakers = Set(turns.map { $0.speaker }).count
    let transcript = turns.map { "**[\(ts($0.start))] Speaker \($0.speaker):** \($0.text)" }.joined(separator: "\n\n")
    let plainTranscript = turns.map { "[\(ts($0.start))] Speaker \($0.speaker): \($0.text)" }.joined(separator: "\n")

    var notes = ""; var notesNote: String? = nil
    if turns.isEmpty { notesNote = "No speech was found in this recording." }
    else if Prefs.notesEnabled {
        if let why = await ensureNotesReady(install: false, progress: progress) { notesNote = why }
        else {
            do { notes = try await writeNotes(transcript: plainTranscript, model: Prefs.notesModel, progress: { t, _ in progress(t, 0.85) }) }
            catch { notesNote = "Notes skipped: \(error.localizedDescription)" }
        }
    } else { notesNote = "Notes are turned off in Settings." }

    let df = DateFormatter(); df.dateFormat = "MMM d, yyyy 'at' h:mm a"
    let when = recorded ?? ((try? src.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date())
    var md = "# \(name)\n\n"
    md += "*\(df.string(from: when)) · \(ts(dur)) long · \(speakers) speaker\(speakers == 1 ? "" : "s") · made with \(APP_NAME)*\n\n"
    md += "## Notes\n\n" + (notes.isEmpty ? "_\(notesNote ?? "No notes.")_" : notes) + "\n\n"
    if let d = diarNote { md += "_Speaker labels may be missing: \(d)_\n\n" }
    md += "## Transcript\n\n" + (transcript.isEmpty ? "_No speech found._" : transcript) + "\n"
    let fdf = DateFormatter(); fdf.dateFormat = "yyyy-MM-dd HHmm"
    var out = Paths.output.appendingPathComponent("\(fdf.string(from: when)) \(safeName(name)).md")
    var n = 2
    while FileManager.default.fileExists(atPath: out.path) { out = Paths.output.appendingPathComponent("\(fdf.string(from: when)) \(safeName(name)) \(n).md"); n += 1 }
    try md.write(to: out, atomically: true, encoding: .utf8)
    MemoAudio.save(src, id: out.deletingPathExtension().lastPathComponent)   // keep a copy so it can be played back
    WordTimings.save(turns.map { (start: $0.start, words: $0.words) }, id: out.deletingPathExtension().lastPathComponent)   // word times, for highlighting words during playback
    DispatchQueue.global(qos: .utility).async { SmartSearch.shared.updateIndex() }   // add it to the search index
    progress("Done", 1)
    return ProcessResult(markdownURL: out, speakers: speakers, notesNote: notesNote)
}

// MARK: - Word timings for older memos (re-runs speech-to-text on the saved audio)
extension WordTimings {
    static func generate(id: String) async -> Bool {
        guard let audio = MemoAudio.url(for: id), let doc = try? MemoStore.loadRaw(id) else { return false }
        let wav = Paths.work.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        do {
            _ = try await convertToWav(audio, wav)
            let words = try await transcribe(wav, model: Prefs.whisperModel)
            var segs: [SpeakerSeg] = []
            // speaker spans from the saved transcript turns
            let starts = doc.turns.map { t -> Double in let p = t.time.split(separator: ":").compactMap { Double($0) }; return p.count == 3 ? p[0]*3600 + p[1]*60 + p[2] : 0 }
            for (i, t) in doc.turns.enumerated() {
                let end = i + 1 < starts.count ? starts[i + 1] : 1e9
                let sp = Int(t.speaker.replacingOccurrences(of: "Speaker ", with: "")) ?? (i + 1)
                segs.append(SpeakerSeg(start: starts[i], end: end, speaker: sp))
            }
            // assign each word to the saved turn it falls in, so the words line up with the transcript
            var grouped: [[(start: Double, end: Double, text: String)]] = Array(repeating: [], count: doc.turns.count)
            for w in words {
                var idx = 0
                for (i, s) in starts.enumerated() where w.start + 0.05 >= s { idx = i }
                grouped[idx].append((w.cue >= 0 ? w.cue : w.start, w.end, w.text))
            }
            let ok = zip(grouped, doc.turns).filter { g, t in g.map { $0.text }.joined(separator: " ") == t.text }.count
            save(doc.turns.indices.map { (start: starts[$0], words: grouped[$0]) }, id: id)
            print("word timings for \(id): \(ok) of \(doc.turns.count) turns match exactly")
            _ = segs
            return true
        } catch { return false }
    }
}
