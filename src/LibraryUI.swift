import SwiftUI
import AppKit

// MARK: - Look
enum SpeakerPalette {
    static let colors: [Color] = [.red, .blue, .green, .orange, .purple, .teal, .pink, .indigo, .brown, .mint]
    static func color(_ index: Int) -> Color { colors[max(0, index) % colors.count] }
}

func parseClock(_ s: String) -> Double {
    let p = s.split(separator: ":").compactMap { Double($0) }
    return p.count == 3 ? p[0] * 3600 + p[1] * 60 + p[2] : 0
}

func friendlyDate(_ iso: String) -> String {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd'T'HH:mm"
    guard let d = f.date(from: iso) else { return iso }
    let cal = Calendar.current
    let t = DateFormatter(); t.timeStyle = .short; t.dateStyle = .none
    if cal.isDateInToday(d) { return "Today, " + t.string(from: d) }
    if cal.isDateInYesterday(d) { return "Yesterday, " + t.string(from: d) }
    let o = DateFormatter(); o.dateFormat = cal.component(.year, from: d) == cal.component(.year, from: Date()) ? "MMM d" : "MMM d, yyyy"
    return o.string(from: d)
}

func shortDuration(_ s: String?) -> String {
    guard let s else { return "" }
    let t = Int(parseClock(s))
    if t >= 3600 { return String(format: "%d:%02d:%02d", t / 3600, (t / 60) % 60, t % 60) }
    return String(format: "%d:%02d", t / 60, t % 60)
}

extension AppModel {
    func url(for id: String) -> URL { Paths.output.appendingPathComponent(id + ".md") }
}

// MARK: - Sidebar
struct SidebarView: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        VStack(spacing: 0) {
            SearchField(text: $model.searchText)
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 6)
            if model.searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                List(selection: $model.selected) {
                    ForEach(model.results, id: \.self) { u in
                        MemoRow(id: u.deletingPathExtension().lastPathComponent).tag(URL?.some(u))
                    }
                }
                .listStyle(.sidebar)
                .overlay {
                    if model.results.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "waveform").font(.system(size: 30)).foregroundStyle(.tertiary)
                            Text("No recordings yet").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                SearchResultsList()
            }
            Divider()
            HStack(spacing: 8) {
                Button { model.selected = nil; model.searchText = "" } label: {
                    Label("New Transcript", systemImage: "plus.circle.fill").labelStyle(.titleAndIcon).lineLimit(1).fixedSize()
                }
                .buttonStyle(.plain).foregroundStyle(.red).help("Transcribe a new recording")
                Spacer(minLength: 6)
                Text("\(model.results.count) recording\(model.results.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }.padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
    }
}

struct SearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search recordings", text: $text).textFieldStyle(.plain).focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
        .background(Button("") { focused = true }.keyboardShortcut("f", modifiers: .command).opacity(0))
    }
}

struct MemoRow: View {
    let id: String
    @EnvironmentObject var model: AppModel
    var doc: MemoDoc? { try? MemoStore.loadRaw(id) }
    var body: some View {
        let d = doc
        VStack(alignment: .leading, spacing: 3) {
            Text(d?.title ?? id).font(.body.weight(.semibold)).lineLimit(1).foregroundStyle(Color.primary)
            HStack {
                Text(friendlyDate(d?.date ?? "")).lineLimit(1)
                Spacer()
                if model.selectedID == id && model.player.playing { Image(systemName: "waveform").foregroundStyle(.red) }
                Text(shortDuration(d?.duration)).monospacedDigit()
            }.font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
    }
}

struct SearchResultsList: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if model.searchHits.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(.tertiary)
                        Text(model.searching ? "Searching..." : "No results").font(.callout).foregroundStyle(.secondary)
                        if !model.searching { Text("Try different words. Search looks at what was said, the notes, and speaker names.").font(.caption).foregroundStyle(.tertiary).multilineTextAlignment(.center) }
                    }.frame(maxWidth: .infinity).padding(.top, 40).padding(.horizontal, 16)
                }
                ForEach(model.searchHits, id: \.id) { h in
                    Button { model.open(hit: h) } label: { SearchHitRow(hit: h, selected: model.selectedID == h.id) }.buttonStyle(.plain)
                }
            }.padding(8)
            if !model.searchHits.isEmpty {
                Text(model.searchUsedMeaning ? "Smart search: words + meaning" : "Keyword search (meaning search isn't ready yet)")
                    .font(.caption2).foregroundStyle(.tertiary).padding(.bottom, 6)
            }
        }
    }
}

struct SearchHitRow: View {
    let hit: SearchHit
    let selected: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(hit.title).font(.body.weight(.semibold)).lineLimit(1)
            HStack { Text(friendlyDate(hit.date)); Spacer(); Text(shortDuration(hit.duration)).monospacedDigit() }.font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 4) {
                if let t = hit.snippetTime { Text(t.dropFirst(3)).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary) }
                Text(highlighted(hit.snippet, hit.highlights)).font(.caption).lineLimit(2).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Color.red.opacity(0.16) : Color.clear))
        .contentShape(Rectangle())
    }
}

func highlighted(_ text: String, _ words: [String]) -> AttributedString {
    var a = AttributedString(text)
    let lower = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
    let chars = Array(lower)
    // walk words in the text and highlight those close to a matched query word
    var i = 0
    let orig = Array(text)
    while i < chars.count {
        if chars[i].isLetter || chars[i].isNumber {
            var j = i
            while j < chars.count && (chars[j].isLetter || chars[j].isNumber) { j += 1 }
            let w = String(chars[i..<j])
            if words.contains(where: { SmartSearch.sim($0, w) >= 0.7 }) {
                let s = String.Index(utf16Offset: String(orig[0..<i]).utf16.count, in: text)
                let e = String.Index(utf16Offset: String(orig[0..<j]).utf16.count, in: text)
                if let r = Range(s..<e, in: a) { a[r].backgroundColor = Color.yellow.opacity(0.55); a[r].foregroundColor = Color.primary }
            }
            i = j
        } else { i += 1 }
    }
    return a
}

// MARK: - Detail
struct MemoDetailView: View {
    let url: URL
    @EnvironmentObject var model: AppModel
    @ObservedObject var player = AppModel.shared.player
    @State private var doc: MemoDoc? = nil
    @State private var rawText = ""
    @State private var tab = 0
    @State private var copied = false
    @State private var renaming: String? = nil
    @State private var renameText = ""
    @State private var timings: [[TimedWord]]? = nil
    @State private var turnFrames: [String: CGRect] = [:]
    @State private var viewHeight: CGFloat = 400
    @State private var lastFollow = Date.distantPast
    @State private var lastFollowKey = ""
    var id: String { url.deletingPathExtension().lastPathComponent }

    func reload() {
        doc = try? MemoStore.load(id)
        rawText = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        timings = WordTimings.load(id)
        if timings == nil, MemoAudio.url(for: id) != nil, !WordTimings.tried.contains(id) {
            WordTimings.tried.insert(id)
            let mid = id
            Task.detached(priority: .utility) {
                let ok = await WordTimings.generate(id: mid)
                if ok { await MainActor.run { if mid == id { timings = WordTimings.load(mid) } } }
            }
        }
    }
    var searchWords: [String] { if let h = model.highlightForSelected, !model.searchText.isEmpty { return h }; return [] }
    func turnIndex(_ t: MemoTurn, _ d: MemoDoc) -> Int? { d.turns.firstIndex { $0.time == t.time && $0.text == t.text } }
    /// Word timings for a turn, only if they line up with the words shown.
    func wordsFor(_ t: MemoTurn, _ d: MemoDoc) -> [TimedWord]? {
        guard let all = timings, let i = turnIndex(t, d), i < all.count else { return nil }
        let ws = all[i]
        let shown = t.text.split(separator: " ").map(String.init)
        guard ws.count == shown.count, zip(ws, shown).allSatisfy({ $0.text == $1 }) else { return nil }
        return ws
    }
    func turnEnd(_ t: MemoTurn, _ d: MemoDoc) -> Double {
        guard let i = turnIndex(t, d) else { return parseClock(t.time) + 5 }
        if i + 1 < d.turns.count { return parseClock(d.turns[i + 1].time) }
        return model.player.duration > 0 ? model.player.duration : parseClock(t.time) + 30
    }
    /// Keeps the line being spoken in view while playing.
    func followPlayback(_ proxy: ScrollViewProxy) {
        guard model.player.playing, tab == 0, let d = doc else { return }
        let now = model.player.time
        guard let idx = d.turns.lastIndex(where: { parseClock($0.time) <= now + 0.05 }) else { return }
        let key = "t" + d.turns[idx].time
        if key == lastFollowKey { return }
        lastFollowKey = key
        withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(key, anchor: .center) }
    }
    var originals: [String] { (try? MemoStore.loadRaw(id))?.speakers ?? [] }
    var names: [String: String] { SpeakerNames.names(for: id) }

    var body: some View {
        VStack(spacing: 0) {
            header
            PlayerBar(player: model.player)
            Divider()
            if let d = doc {
                speakersBar(d)
                Picker("", selection: $tab) {
                    Text("Transcript").tag(0)
                    Text("Notes").tag(1)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 220).padding(.vertical, 8)
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        if tab == 0 { transcript(d) } else { notes(d) }
                    }
                    .coordinateSpace(name: "memoScroll")
                    .background(GeometryReader { g in Color.clear.onAppear { viewHeight = g.size.height }.onChange(of: g.size.height) { viewHeight = $0 } })
                    .onPreferenceChange(TurnFramesKey.self) { turnFrames = $0 }
                    .onChange(of: player.time) { _ in followPlayback(proxy) }
                    .onAppear { scrollToHit(proxy) }
                    .onChange(of: model.pendingSeek) { _ in scrollToHit(proxy) }
                }
            } else {
                ScrollView { Text(rawText).padding(20).frame(maxWidth: .infinity, alignment: .leading) }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear { reload(); model.player.load(id: id); if model.pendingSeek != nil { tab = 0 } }
        .onChange(of: model.namesVersion) { _ in reload() }
    }

    func scrollToHit(_ proxy: ScrollViewProxy) {
        guard let t = model.pendingSeek else { return }
        tab = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            withAnimation { proxy.scrollTo("t" + t, anchor: .center) }
            model.player.seek(parseClock(t))
            model.pendingSeek = nil
        }
    }

    var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(doc?.title ?? id).font(.title2.weight(.bold)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(friendlyDate(doc?.date ?? ""))
                    if let d = doc?.duration { Text("·"); Text(shortDuration(d)) }
                    if let n = doc?.speakers.count, n > 0 { Text("·"); Text("\(n) speaker\(n == 1 ? "" : "s")") }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                NSPasteboard.general.clearContents()
                let map = names
                NSPasteboard.general.setString(SpeakerNames.apply(rawText, map), forType: .string)
                copied = true; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") }
            Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: { Label("Show in Finder", systemImage: "folder") }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)
    }

    func speakersBar(_ d: MemoDoc) -> some View {
        let orig = originals
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if !orig.isEmpty { Text("Speakers").font(.caption).foregroundStyle(.secondary) }
                ForEach(Array(orig.enumerated()), id: \.offset) { i, o in
                    let shown = SpeakerNames.display(o, names)
                    Button { renaming = o; renameText = names[o] ?? "" } label: {
                        HStack(spacing: 5) {
                            Circle().fill(SpeakerPalette.color(i)).frame(width: 8, height: 8)
                            Text(shown).font(.caption.weight(.semibold))
                            Image(systemName: "pencil").font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(SpeakerPalette.color(i).opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help("Rename \(shown)")
                    .popover(isPresented: Binding(get: { renaming == o }, set: { if !$0 { renaming = nil } })) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Rename \(o)").font(.headline)
                            TextField("Name, like Josh", text: $renameText).textFieldStyle(.roundedBorder).frame(width: 200)
                                .onSubmit { saveName(o) }
                            HStack {
                                Button("Use \(o)") { renameText = ""; saveName(o) }.disabled(names[o] == nil)
                                Spacer()
                                Button("Save") { saveName(o) }.keyboardShortcut(.defaultAction)
                            }
                        }.padding(14)
                    }
                }
            }.padding(.horizontal, 18).padding(.top, 8)
        }
    }

    func saveName(_ o: String) {
        SpeakerNames.rename(id: id, original: o, to: renameText)
        SpeakerNames.rewriteSavedFile(id: id, in: MemoStore.dir)
        renaming = nil
        model.namesChanged()
    }

    func colorFor(_ speaker: String, _ d: MemoDoc) -> Color {
        SpeakerPalette.color(d.speakers.firstIndex(of: speaker) ?? 0)
    }

    func transcript(_ d: MemoDoc) -> some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            if d.turns.isEmpty { Text("No speech found.").foregroundStyle(.secondary) }
            ForEach(Array(d.turns.enumerated()), id: \.offset) { _, t in
                let c = colorFor(t.speaker, d)
                let active = model.player.available && model.player.time >= parseClock(t.time) && isCurrent(t, d)
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 3)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(t.speaker).font(.caption.weight(.bold)).foregroundStyle(c)
                            Button { model.player.seek(parseClock(t.time)) } label: { Text(t.time.dropFirst(3)).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary) }
                                .buttonStyle(.plain).help("Jump here")
                        }
                        KaraokeText(turn: t, words: wordsFor(t, d), turnEnd: turnEnd(t, d), player: model.player, searchWords: searchWords)
                    }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(active ? c.opacity(0.08) : Color.clear))
                .id("t" + t.time)
                .background(TurnTimeReader(time: t.time))
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: 760, alignment: .leading)
        .frame(maxWidth: .infinity)
    }

    func isCurrent(_ t: MemoTurn, _ d: MemoDoc) -> Bool {
        guard let i = d.turns.firstIndex(where: { $0.time == t.time && $0.text == t.text }) else { return false }
        if i + 1 < d.turns.count { return model.player.time < parseClock(d.turns[i + 1].time) }
        return true
    }

    func highlightHit(_ t: MemoTurn) -> AttributedString {
        if let h = model.highlightForSelected, !model.searchText.isEmpty { return highlighted(t.text, h) }
        return AttributedString(t.text)
    }

    func notes(_ d: MemoDoc) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if !d.hasNotes {
                VStack(spacing: 8) {
                    Image(systemName: "note.text").font(.system(size: 30)).foregroundStyle(.tertiary)
                    Text(d.otherNotes ?? "No notes were written for this memo.").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.top, 40)
            }
            if let s = d.summary { NoteCard(title: "Summary", icon: "text.alignleft") { Text(s).lineSpacing(2).textSelection(.enabled) } }
            if !d.keyPoints.isEmpty {
                NoteCard(title: "Key Points", icon: "list.bullet") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(d.keyPoints.enumerated()), id: \.offset) { _, k in
                            HStack(alignment: .firstTextBaseline, spacing: 8) { Circle().fill(Color.red).frame(width: 5, height: 5); Text(k).textSelection(.enabled) }
                        }
                    }
                }
            }
            if !d.todos.isEmpty {
                NoteCard(title: "To-Dos", icon: "checklist") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(d.todos.enumerated()), id: \.offset) { _, t in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: t.done ? "checkmark.circle.fill" : "circle").foregroundStyle(t.done ? Color.green : Color.secondary)
                                Text(t.text).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
        .padding(18).frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
    }
}

struct NoteCard<C: View>: View {
    let title: String; let icon: String
    @ViewBuilder var content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(.primary)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06)))
    }
}

struct TurnFramesKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}
struct TurnTimeReader: View {
    let time: String
    var body: some View {
        GeometryReader { g in Color.clear.preference(key: TurnFramesKey.self, value: ["t" + time: g.frame(in: .named("memoScroll"))]) }
    }
}

/// The words of one turn. During playback the word being spoken is highlighted; clicking a word jumps there.
struct KaraokeText: View {
    let turn: MemoTurn
    let words: [TimedWord]?
    let turnEnd: Double
    @ObservedObject var player: PlayerModel
    let searchWords: [String]

    var body: some View {
        let shown = turn.text.split(separator: " ").map(String.init)
        let t0 = parseClock(turn.time)
        let now = player.time + (player.playing ? 0.05 : 0)   // tiny lead for screen delay; word times themselves are no longer late
        let playingThis = player.available && (player.playing || now > 0)
        FlowLayout(spacing: 4, lineSpacing: 4) {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, w in
                let start: Double = words != nil ? words![i].start : t0 + (turnEnd - t0) * Double(i) / Double(max(1, shown.count))
                let nextStart: Double? = (words != nil && i + 1 < words!.count) ? words![i + 1].start : nil
                let end: Double = words != nil ? (nextStart ?? max(words![i].end, start + 0.2)) : t0 + (turnEnd - t0) * Double(i + 1) / Double(max(1, shown.count))
                let inTurn = now < turnEnd + 0.3 && now >= t0 - 0.3
                let current = playingThis && inTurn && now >= start && now < end
                let said = playingThis && inTurn && now >= end
                Text(searchWords.isEmpty ? AttributedString(w) : highlighted(w, searchWords))
                    .font(.body)
                    .foregroundStyle(said ? Color.primary.opacity(0.55) : Color.primary)
                    .padding(.horizontal, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(current ? Color.red.opacity(0.32) : Color.clear))
                    .contentShape(Rectangle())
                    .onTapGesture { if player.available { player.seek(start) } }
            }
        }
    }
}

/// Lays words out left to right and wraps to the next line.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 4
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += lineH + lineSpacing; lineH = 0 }
            x += sz.width + spacing; lineH = max(lineH, sz.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(maxW, max(widest, 0)), height: y + lineH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += lineH + lineSpacing; lineH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; lineH = max(lineH, sz.height)
        }
    }
}
