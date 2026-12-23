import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct Job: Identifiable { let id = UUID(); let url: URL; let title: String; let recorded: Date?; var status = "Waiting"; var fraction: Double? = nil; var done = false; var failed = false; var result: URL? = nil; var voiceMemoKey: String? = nil }

struct SetupStep: Identifiable { let id: String; let name: String; var status = "Waiting"; var fraction: Double? = nil; var done = false; var failed = false }

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    @Published var jobs: [Job] = []
    @Published var results: [URL] = []
    @Published var selected: URL? = nil
    @Published var showSetup = false
    @Published var setupSteps: [SetupStep] = []
    @Published var setupRunning = false
    @Published var showAccessHelp = false
    @Published var notice: String? = nil
    @Published var notesStatus = "Checking note writer..."
    @Published var notesBusy = false
    @Published var showMemoPicker = false
    @Published var memoChoices: [MemoChoice] = []
    private var working = false
    // search
    @Published var searchText = "" { didSet { scheduleSearch() } }
    @Published var searchHits: [SearchHit] = []
    @Published var searching = false
    @Published var searchUsedMeaning = false
    @Published var pendingSeek: String? = nil
    @Published var highlightForSelected: [String]? = nil
    @Published var namesVersion = 0
    let player = PlayerModel()
    private var searchTask: Task<Void, Never>? = nil
    private var indexTimer: Timer? = nil
    var selectedID: String? { selected?.deletingPathExtension().lastPathComponent }

    func scheduleSearch() {
        searchTask?.cancel()
        let q = searchText
        if q.trimmingCharacters(in: .whitespaces).isEmpty { searchHits = []; searching = false; return }
        searching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            if Task.isCancelled { return }
            let r = await Task.detached(priority: .userInitiated) { SmartSearch.shared.search(q, limit: 40) }.value
            if Task.isCancelled || q != self.searchText { return }
            self.searchHits = r.hits; self.searchUsedMeaning = r.usedMeaning; self.searching = false
        }
    }
    func open(hit: SearchHit) {
        highlightForSelected = hit.highlights
        pendingSeek = hit.snippetTime
        selected = url(for: hit.id)
    }
    func namesChanged() {
        namesVersion += 1
        refreshResults()
        Task.detached(priority: .utility) { SmartSearch.shared.updateIndex() }
        if !searchText.isEmpty { scheduleSearch() }
    }
    /// Keeps the search index up to date (new memos, deleted memos, renamed speakers) and gets the small search model if it's missing.
    func startIndexing() {
        Task.detached(priority: .utility) {
            SmartSearch.shared.updateIndex()
            if !EmbedClient.hasModel() && !Prefs.embedTried {
                Prefs.embedTried = true
                _ = EmbedClient.pullModel()
                SmartSearch.shared.embedFailedAt = nil
            }
            SmartSearch.shared.updateIndex()
        }
        indexTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in
            Task.detached(priority: .background) { SmartSearch.shared.updateIndex() }
        }
    }

    init() {
        refreshResults()
        startIndexing()
        if !diarModelsReady() || !FileManager.default.fileExists(atPath: Prefs.whisperModel.path.path) { showSetup = true }
        Task { await refreshNotesStatus() }
        if CommandLine.arguments.contains("--demo-scan") {
            showSetup = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.scanVoiceMemos() }
        }
    }

    func refreshResults() {
        let items = (try? FileManager.default.contentsOfDirectory(at: Paths.output, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        results = items.filter { $0.pathExtension == "md" }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b }
    }

    func refreshNotesStatus() async {
        if !Prefs.notesEnabled { notesStatus = "Notes are off (Settings)."; return }
        if await Ollama.shared.isRunning() {
            notesStatus = await Ollama.shared.hasModel(Prefs.notesModel) ? "Note writer ready." : "Note writer will download its model (about 2 GB) the first time."
        } else if Ollama.shared.isInstalled { notesStatus = "Note writer installed." }
        else { notesStatus = "Note writer (Ollama) not installed. Transcripts still work." }
    }

    // MARK: setup
    func runSetup(withNotes: Bool) {
        guard !setupRunning else { return }
        setupRunning = true
        let m = Prefs.whisperModel
        setupSteps = [SetupStep(id: "w", name: "Speech-to-text model (\(m.sizeMB) MB)"), SetupStep(id: "d", name: "Speaker models (37 MB)")]
        if withNotes { setupSteps.append(SetupStep(id: "n", name: Ollama.shared.isInstalled ? "Notes model (about 2 GB)" : "Note writer: Ollama + notes model (about 2.1 GB)")) }
        setupSteps.append(SetupStep(id: "s", name: "Smart search model (about 275 MB)"))
        Prefs.notesEnabled = withNotes
        Task {
            func upd(_ id: String) -> Progress { { t, f in Task { @MainActor in if let i = self.setupSteps.firstIndex(where: { $0.id == id }) { self.setupSteps[i].status = t; self.setupSteps[i].fraction = f } } } }
            @MainActor func finish(_ id: String, _ err: String?) { if let i = setupSteps.firstIndex(where: { $0.id == id }) { setupSteps[i].done = err == nil; setupSteps[i].failed = err != nil; setupSteps[i].status = err ?? "Ready"; setupSteps[i].fraction = 1 } }
            var ok = true
            do { try await ensureWhisperModel(m, progress: upd("w")); finish("w", nil) } catch { finish("w", error.localizedDescription); ok = false }
            do { try await ensureDiarModels(progress: upd("d")); finish("d", nil) } catch { finish("d", error.localizedDescription); ok = false }
            if withNotes {
                let why = await ensureNotesReady(install: true, progress: upd("n"))
                finish("n", why)
            }
            upd("s")("Downloading...", nil)
            let got = await Task.detached { EmbedClient.pullModel() }.value
            Prefs.embedTried = true
            finish("s", got ? nil : "Couldn't download. Search still works with keywords.")
            Task.detached { SmartSearch.shared.embedFailedAt = nil; SmartSearch.shared.updateIndex() }
            setupRunning = false
            if ok { Prefs.setupDone = true; try? await Task.sleep(nanoseconds: 800_000_000); showSetup = false }
            await refreshNotesStatus()
        }
    }

    func installNotes() {
        notesBusy = true; Prefs.notesEnabled = true
        Task {
            let why = await ensureNotesReady(install: true) { t, f in Task { @MainActor in self.notesStatus = t + (f.map { String(format: " (%.0f%%)", $0 * 100) } ?? "") } }
            notesBusy = false
            if let why { notesStatus = why } else { await refreshNotesStatus() }
        }
    }

    // MARK: queue
    func add(_ urls: [URL]) {
        for u in urls { jobs.append(Job(url: u, title: u.deletingPathExtension().lastPathComponent, recorded: nil)) }
        pump()
    }
    func clearFinished() { jobs.removeAll { $0.done || $0.failed } }

    func pump() {
        guard !working, let idx = jobs.firstIndex(where: { !$0.done && !$0.failed && $0.status == "Waiting" }) else { return }
        working = true
        let job = jobs[idx]; let id = job.id
        jobs[idx].status = "Starting..."
        Task {
            let started = Date()
            do {
                let r = try await processAudio(job.url, title: job.title, recorded: job.recorded) { t, f in
                    Task { @MainActor in if let i = self.jobs.firstIndex(where: { $0.id == id }) { self.jobs[i].status = t; self.jobs[i].fraction = f } } }
                if let i = jobs.firstIndex(where: { $0.id == id }) {
                    jobs[i].done = true; jobs[i].result = r.markdownURL; jobs[i].fraction = 1
                    jobs[i].status = "Done in \(Int(Date().timeIntervalSince(started)))s · \(r.speakers) speaker\(r.speakers == 1 ? "" : "s")" + (r.notesNote != nil ? " · no notes" : "")
                }
                if let k = job.voiceMemoKey { var p = VoiceMemos.processed; p.insert(k); VoiceMemos.processed = p }
                refreshResults()
                if jobs.filter({ !$0.done && !$0.failed }).isEmpty { selected = r.markdownURL }
            } catch {
                if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i].failed = true; jobs[i].status = error.localizedDescription }
            }
            working = false
            pump()
        }
    }
}

// MARK: - Views
struct ContentView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 380)
        } detail: {
            if let u = model.selected { MemoDetailView(url: u).id(u) } else { HomeView() }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { model.showSetup = false; openSettingsWindow() } label: { Image(systemName: "gearshape") }
                    .help("Settings")
            }
        }
        .sheet(isPresented: $model.showSetup) { SetupView().environmentObject(model).interactiveDismissDisabled() }
        .sheet(isPresented: $model.showMemoPicker) { MemoPickerView().environmentObject(model) }
        .sheet(isPresented: $model.showAccessHelp) { AccessHelpView().environmentObject(model) }
        .alert(model.notice ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) { Button("OK") {} }
    }
}

/// Our own Settings window (the same Settings view, including Connect to AI). Used by the toolbar gear and Cmd+, .
@MainActor final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    var window: NSWindow?
    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView().environmentObject(AppModel.shared))
            let w = NSWindow(contentViewController: host)
            w.title = "MemoScribe Settings"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

@MainActor func openSettingsWindow() { SettingsWindow.shared.show() }

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @State private var hovering = false
    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 18).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .foregroundStyle(hovering ? Color.red : Color.secondary.opacity(0.6))
                    .background(RoundedRectangle(cornerRadius: 18).fill(hovering ? Color.red.opacity(0.07) : Color.clear))
                VStack(spacing: 10) {
                    Image(systemName: "waveform").font(.system(size: 44)).foregroundStyle(.red)
                    Text("Drop audio files here").font(.title2.bold())
                    Text("m4a, mp3, wav, aiff, and video files work too").foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 200)
            .onDrop(of: [.fileURL], isTargeted: $hovering) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in model.add([url]) } } }
                }
                return true
            }
            HStack(spacing: 12) {
                Button { pickFiles() } label: { Label("Choose Files...", systemImage: "folder") }.controlSize(.large)
                Button { model.scanVoiceMemos() } label: { Label("Scan Voice Memos", systemImage: "mic.circle") }.controlSize(.large).buttonStyle(.borderedProminent).tint(.red)
            }
            HStack(spacing: 6) {
                Image(systemName: "text.bubble").foregroundStyle(.secondary)
                Text(model.notesStatus).foregroundStyle(.secondary).font(.callout)
                if !Ollama.shared.isInstalled && !model.notesBusy {
                    Button("Get note writer") { model.installNotes() }.controlSize(.small)
                }
                if model.notesBusy { ProgressView().controlSize(.small) }
            }
            if !model.jobs.isEmpty {
                HStack { Text("Queue").font(.headline); Spacer(); Button("Clear finished") { model.clearFinished() }.controlSize(.small) }
                List(model.jobs) { j in JobRow(job: j) }.frame(minHeight: 140)
            } else { Spacer() }
        }
        .padding(24)
        .navigationTitle(APP_NAME)
    }
    func pickFiles() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = false
        p.allowedContentTypes = [.audio, .movie, .mpeg4Movie, .quickTimeMovie]
        if p.runModal() == .OK { model.add(p.urls) }
    }
}

struct JobRow: View {
    @EnvironmentObject var model: AppModel
    let job: Job
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: job.failed ? "exclamationmark.triangle.fill" : job.done ? "checkmark.circle.fill" : "waveform")
                .foregroundStyle(job.failed ? Color.orange : job.done ? Color.green : Color.red)
            VStack(alignment: .leading, spacing: 3) {
                Text(job.title).lineLimit(1)
                Text(job.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if !job.done && !job.failed && job.status != "Waiting" {
                    if let f = job.fraction { ProgressView(value: f) } else { ProgressView().progressViewStyle(.linear) }
                }
            }
            Spacer()
            if let r = job.result { Button("Open") { model.selected = r }.controlSize(.small) }
        }.padding(.vertical, 2)
    }
}

struct ResultView: View {
    let url: URL
    @State private var text = ""
    @State private var copied = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(url.deletingPathExtension().lastPathComponent).font(.headline).lineLimit(1)
                Spacer()
                Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false } } label: { Label(copied ? "Copied!" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Label("Show in Finder", systemImage: "folder") }
            }.padding(12)
            Divider()
            ScrollView {
                MarkdownView(text: text).frame(maxWidth: .infinity, alignment: .leading).padding(20).textSelection(.enabled)
            }
        }
        .onAppear { text = (try? String(contentsOf: url, encoding: .utf8)) ?? "Couldn't open this file." }
    }
}

struct MarkdownView: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, raw in
                line(raw)
            }
        }
    }
    func inline(_ s: String) -> Text {
        if let a = try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) { return Text(a) }
        return Text(s)
    }
    @ViewBuilder func line(_ raw: String) -> some View {
        let l = raw.trimmingCharacters(in: .whitespaces)
        if l.isEmpty { EmptyView() }
        else if l.hasPrefix("### ") { inline(String(l.dropFirst(4))).font(.title3.bold()).padding(.top, 6) }
        else if l.hasPrefix("## ") { inline(String(l.dropFirst(3))).font(.title2.bold()).padding(.top, 10) }
        else if l.hasPrefix("# ") { inline(String(l.dropFirst(2))).font(.largeTitle.bold()) }
        else if l.hasPrefix("- [ ] ") || l.hasPrefix("- [x] ") { HStack(alignment: .firstTextBaseline) { Image(systemName: l.hasPrefix("- [x]") ? "checkmark.square" : "square"); inline(String(l.dropFirst(6))) } }
        else if l.hasPrefix("- ") || l.hasPrefix("* ") { HStack(alignment: .firstTextBaseline) { Text("•"); inline(String(l.dropFirst(2))) } }
        else { inline(l) }
    }
}

struct SetupView: View {
    @EnvironmentObject var model: AppModel
    @State private var withNotes = true
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading) {
                    Text("Welcome to \(APP_NAME)").font(.title.bold())
                    Text("It needs to download a few free AI models one time. After that it works with no internet, and your recordings never leave this Mac.").foregroundStyle(.secondary)
                }
            }
            if model.setupSteps.isEmpty {
                Toggle(isOn: $withNotes) {
                    VStack(alignment: .leading) {
                        Text("Also write notes (summary, key points, to-dos)")
                        Text(Ollama.shared.isInstalled ? "Uses Ollama, already on this Mac. Adds about 2 GB." : "Downloads the free Ollama note writer. Adds about 2.1 GB.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Download size: about \(withNotes ? (Ollama.shared.isInstalled ? "2.5 GB" : "2.7 GB") : "610 MB"). This can take a few minutes.").font(.callout)
                HStack { Spacer(); Button("Set Up") { model.runSetup(withNotes: withNotes) }.keyboardShortcut(.defaultAction).controlSize(.large) }
            } else {
                ForEach(model.setupSteps) { s in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Image(systemName: s.failed ? "exclamationmark.triangle.fill" : s.done ? "checkmark.circle.fill" : "arrow.down.circle")
                                .foregroundStyle(s.failed ? Color.orange : s.done ? Color.green : Color.accentColor)
                            Text(s.name).bold() }
                        Text(s.status).font(.caption).foregroundStyle(.secondary)
                        if !s.done && !s.failed { if let f = s.fraction { ProgressView(value: f) } else if s.status != "Waiting" { ProgressView().progressViewStyle(.linear) } }
                    }
                }
                if !model.setupRunning {
                    HStack { Spacer()
                        Button("Try Again") { model.setupSteps = []; }
                        Button("Close") { model.showSetup = false }.keyboardShortcut(.defaultAction) }
                }
            }
        }
        .padding(28).frame(width: 520)
    }
}

struct AccessHelpView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("\(APP_NAME) needs permission to see Voice Memos", systemImage: "lock.shield").font(.title2.bold())
            Text("macOS keeps Voice Memos recordings private, so you have to allow it once:")
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Click **Open System Settings** below.")
                Text("2. You'll land in **Privacy & Security > Full Disk Access**.")
                Text("3. Turn on the switch next to **\(APP_NAME)**. If it isn't in the list, click **+**, open **Applications**, and pick \(APP_NAME).")
                Text("4. Enter your Mac password if it asks, then click **Quit & Reopen**.")
            }
            Text("Or skip this: in Voice Memos, drag a recording straight onto \(APP_NAME).").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Not Now") { model.showAccessHelp = false }
                Button("Open System Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(28).frame(width: 520)
    }
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("whisperModel") var whisperModel = "turbo"
    @AppStorage("numSpeakers") var numSpeakers = 0
    @AppStorage("notesEnabled") var notesEnabled = true
    @AppStorage("notesModel") var notesModel = "qwen2.5:3b"
    @AppStorage("language") var language = "auto"
    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            ConnectAIView().tabItem { Label("Connect to AI", systemImage: "link") }
        }.frame(width: 600)
    }
    var general: some View {
        Form {
            Picker("Speech model", selection: $whisperModel) {
                ForEach(whisperModels) { m in Text("\(m.label) - \(m.sizeMB) MB" + (FileManager.default.fileExists(atPath: m.path.path) ? "" : " (downloads when used)")).tag(m.id) }
            }
            Picker("Language", selection: $language) { Text("Detect automatically").tag("auto"); Text("English").tag("en"); Text("Spanish").tag("es"); Text("French").tag("fr") }
            Picker("Number of speakers", selection: $numSpeakers) {
                Text("Figure it out").tag(0)
                ForEach(1...8, id: \.self) { n in Text("\(n)").tag(n) }
            }
            Toggle("Write notes (summary, key points, to-dos)", isOn: $notesEnabled)
            Picker("Notes model", selection: $notesModel) { ForEach(notesModels, id: \.self) { Text($0).tag($0) } }.disabled(!notesEnabled)
            HStack { Text(model.notesStatus).font(.caption).foregroundStyle(.secondary); Spacer()
                if !Ollama.shared.isInstalled { Button("Get note writer") { model.installNotes() }.disabled(model.notesBusy) } }
            HStack {
                Button("Open Transcripts Folder") { NSWorkspace.shared.open(Paths.output) }
                Button("Open Models Folder") { NSWorkspace.shared.open(Paths.support) }
            }
        }
        .padding(20).frame(width: 560)
        .onChange(of: notesEnabled) { _ in Task { await model.refreshNotesStatus() } }
        .onChange(of: notesModel) { _ in Task { await model.refreshNotesStatus() } }
    }
}
