import SwiftUI
import AppKit
import Sparkle

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) { if Prefs.apiEnabled { APIServer.shared.start() } }
    func applicationWillTerminate(_ n: Notification) { APIServer.shared.stop(); Ollama.shared.stop() }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

struct MemoScribeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject var model = AppModel.shared
    /// Sparkle: checks for new versions by itself (once a day) and when you choose "Check for Updates...".
    let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    var body: some Scene {
        WindowGroup(APP_NAME) { ContentView().environmentObject(model).frame(minWidth: 780, minHeight: 520) }
        .commands {
            CommandGroup(after: .appInfo) { Button("Check for Updates…") { updater.checkForUpdates(nil) } }
            CommandGroup(replacing: .appSettings) { Button("Settings…") { openSettingsWindow() }.keyboardShortcut(",", modifiers: .command) }
        }
    }
}

func cliMain(_ args: [String]) -> Int32 {
    let sema = DispatchSemaphore(value: 0)
    var code: Int32 = 0
    Task.detached {
        let say: Progress = { t, f in print(f.map { String(format: "[%3.0f%%] ", $0 * 100) } ?? "[ .. ] ", t); fflush(stdout) }
        if args.contains("--check-voice-memos") {
            do { let l = try VoiceMemos.list(); print("ACCESS OK: \(l.count) recordings") } catch { print("NO ACCESS: Full Disk Access is needed for \(Paths.voiceMemos.path)") ; code = 3 }
        } else if args.contains("--setup") {
            do { try await ensureWhisperModel(Prefs.whisperModel, progress: say); try await ensureDiarModels(progress: say) } catch { print("ERROR:", error.localizedDescription); code = 1 }
            if args.contains("--notes") { if let why = await ensureNotesReady(install: true, progress: say) { print(why); code = 2 } else { print("Notes ready") }; Ollama.shared.stop() }
        } else if let i = args.firstIndex(of: "--cli"), i + 1 < args.count {
            if let j = args.firstIndex(of: "--speakers"), j + 1 < args.count, let n = Int(args[j + 1]) { Prefs.numSpeakers = n }
            let t0 = Date()
            do {
                let r = try await processAudio(URL(fileURLWithPath: args[i + 1]), progress: say)
                print("OUTPUT:", r.markdownURL.path); print("SPEAKERS:", r.speakers); if let n = r.notesNote { print("NOTE:", n) }
                print(String(format: "TOTAL SECONDS: %.1f", Date().timeIntervalSince(t0)))
            } catch { print("ERROR:", error.localizedDescription); code = 1 }
            Ollama.shared.stop()
        }
        sema.signal()
    }
    sema.wait()
    return code
}

@main
struct Main {
    static func main() {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--snapshot"), i + 1 < a.count { MainActor.assumeIsolated { snapshots(to: a[i + 1]) }; exit(0) }
        if let i = a.firstIndex(of: "--search"), i + 1 < a.count {
            let t0 = Date()
            SmartSearch.shared.updateIndex()
            let r = SmartSearch.shared.search(a[i + 1], limit: 8, meaning: !a.contains("--keywords"))
            print("meaning used:", r.usedMeaning, String(format: "seconds: %.2f", Date().timeIntervalSince(t0)))
            for h in r.hits { print(String(format: "%.3f kw=%.2f mean=%.2f  ", h.score, h.keyword, h.meaning), h.id, "|", h.snippetKind, "|", h.snippet.prefix(90)) }
            Ollama.shared.stop(); exit(0)
        }
        if let i = a.firstIndex(of: "--wordtimes"), i + 1 < a.count {
            let id = a[i + 1]
            let sem = DispatchSemaphore(value: 0)
            Task.detached { let ok = await WordTimings.generate(id: id); print(ok ? "saved" : "failed", WordTimings.file(id).path); sem.signal() }
            sem.wait(); exit(0)
        }
        if a.contains("--cli") || a.contains("--setup") || a.contains("--check-voice-memos") { exit(cliMain(a)) }
        MemoScribeApp.main()
    }
}

/// Test helper: renders the main screens to PNG files so they can be checked without clicking around.
@MainActor func snapshots(to dir: String) {
    _ = NSApplication.shared
    let model = AppModel()
    func save<V: View>(_ v: V, _ name: String, _ size: CGSize) {
        let host = NSHostingView(rootView: v.environmentObject(model).frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
        host.frame = CGRect(origin: .zero, size: size)
        let win = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        win.contentView = host; host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }
    model.jobs = [Job(url: URL(fileURLWithPath: "/tmp/a.m4a"), title: "Science Fair Chat", recorded: nil, status: "Done in 13s · 2 speakers", fraction: 1, done: true),
                  Job(url: URL(fileURLWithPath: "/tmp/b.m4a"), title: "Bake Sale Plan", recorded: nil, status: "Writing the transcript...", fraction: 0.4)]
    let dark = CommandLine.arguments.contains("--dark")
    NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    if let i = CommandLine.arguments.firstIndex(of: "--select"), i + 1 < CommandLine.arguments.count { model.selected = model.url(for: CommandLine.arguments[i + 1]) }
    if let i = CommandLine.arguments.firstIndex(of: "--query"), i + 1 < CommandLine.arguments.count {
        model.searchText = CommandLine.arguments[i + 1]
        let r = SmartSearch.shared.search(model.searchText, limit: 40); model.searchHits = r.hits; model.searchUsedMeaning = r.usedMeaning
    }
    save(ContentView(), "main", CGSize(width: 1040, height: 680))
    save(HomeView(), "home", CGSize(width: 760, height: 560))
    save(SetupView(), "setup", CGSize(width: 520, height: 330))
    save(AccessHelpView(), "access", CGSize(width: 520, height: 380))
    if let u = model.results.first { save(ResultView(url: u), "result", CGSize(width: 760, height: 900)) }
    save(ConnectAIView(), "connect", CGSize(width: 600, height: 520))
    save(SettingsView(), "settings", CGSize(width: 560, height: 330))
}
