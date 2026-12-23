import SwiftUI
import AppKit
import AVFoundation

/// One voice memo shown in the "choose what to transcribe" list.
struct MemoChoice: Identifiable, Equatable {
    let id: String            // file name, same key used in processed-voice-memos.json
    let url: URL
    let title: String
    let date: Date?
    var duration: Double?
    let transcribed: Bool
    let inQueue: Bool
    var checked: Bool
}

extension AppModel {
    /// Finds every voice memo and opens the picker instead of transcribing right away.
    func scanVoiceMemos() {
        let files: [URL]
        do { files = try VoiceMemos.list() } catch { showAccessHelp = true; return }
        if files.isEmpty { notice = "No Voice Memos recordings found on this Mac."; return }
        let done = VoiceMemos.processed
        let queued = Set(jobs.filter { !$0.done && !$0.failed }.compactMap { $0.voiceMemoKey })
        let titles = VoiceMemos.titles()
        var list: [MemoChoice] = files.map { f in
            let key = f.lastPathComponent
            let rv = try? f.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            let transcribed = done.contains(key)
            let inQueue = queued.contains(key)
            return MemoChoice(id: key, url: f,
                              title: titles[key] ?? "Voice Memo \(f.deletingPathExtension().lastPathComponent)",
                              date: rv?.creationDate ?? rv?.contentModificationDate,
                              duration: nil, transcribed: transcribed, inQueue: inQueue,
                              checked: !transcribed && !inQueue)
        }
        // Newest first to start with.
        list.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        memoChoices = list
        showMemoPicker = true
        let urls = list.map { ($0.id, $0.url) }
        Task.detached(priority: .userInitiated) {
            var found: [String: Double] = [:]
            for (id, u) in urls {
                let d = (try? AVAudioPlayer(contentsOf: u).duration) ?? 0
                if d > 0 { found[id] = d }
            }
            let result = found
            await MainActor.run {
                for i in self.memoChoices.indices { if let d = result[self.memoChoices[i].id] { self.memoChoices[i].duration = d } }
            }
        }
    }

    /// Adds the chosen memos to the queue, in the order given.
    func transcribeChosen(_ chosen: [MemoChoice]) {
        showMemoPicker = false
        guard !chosen.isEmpty else { return }
        let queued = Set(jobs.filter { !$0.done && !$0.failed }.compactMap { $0.voiceMemoKey })
        var n = 0
        for c in chosen where !queued.contains(c.id) {
            var j = Job(url: c.url, title: c.title, recorded: c.date)
            j.voiceMemoKey = c.id
            jobs.append(j); n += 1
        }
        notice = nil
        if n > 0 { selected = nil }
        pump()
    }
}

struct MemoPickerView: View {
    @EnvironmentObject var model: AppModel
    @State private var items: [MemoChoice] = []
    private var chosen: [MemoChoice] { items.filter { $0.checked } }
    private static let df: DateFormatter = { let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "mic.circle.fill").font(.system(size: 30)).foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Choose Voice Memos").font(.title2.bold())
                    Text("Check the ones you want. Drag rows to change the order. They are transcribed from top to bottom.").font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                Text("\(items.count) voice memo\(items.count == 1 ? "" : "s") found").foregroundStyle(.secondary)
                Spacer()
                Button("Select All") { for i in items.indices where !items[i].inQueue { items[i].checked = true } }.controlSize(.small)
                Button("None") { for i in items.indices { items[i].checked = false } }.controlSize(.small)
                Button("Only New") { for i in items.indices { items[i].checked = !items[i].transcribed && !items[i].inQueue } }.controlSize(.small)
            }
            HStack(spacing: 8) {
                Text("#").frame(width: 26, alignment: .center)
                Text("").frame(width: 18)
                Text("Title")
                Spacer()
                Text("Date").frame(width: 160, alignment: .leading)
                Text("Length").frame(width: 60, alignment: .trailing)
                Text("").frame(width: 18)
            }.font(.caption.bold()).foregroundStyle(.secondary).padding(.horizontal, 10)

            List {
                ForEach(items) { item in
                    row(item)
                        .listRowBackground(item.checked ? Color.red.opacity(0.06) : Color.clear)
                }
                .onMove { from, to in items.move(fromOffsets: from, toOffset: to) }
            }
            .listStyle(.inset)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1)))

            HStack {
                Text(chosen.isEmpty ? "Nothing selected" : "\(chosen.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { model.showMemoPicker = false }.keyboardShortcut(.cancelAction).controlSize(.large)
                Button { model.transcribeChosen(chosen) } label: { Text("Transcribe \(chosen.count)").frame(minWidth: 90) }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(.red).controlSize(.large)
                    .disabled(chosen.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 680, height: 600)
        .onAppear { items = model.memoChoices }
        .onChange(of: model.memoChoices) { new in
            // Durations arrive a moment after the list opens. Keep the user's checks and order.
            for i in items.indices { if let m = new.first(where: { $0.id == items[i].id }) { items[i].duration = m.duration } }
        }
    }

    func orderNumber(_ item: MemoChoice) -> String {
        guard item.checked, let i = chosen.firstIndex(where: { $0.id == item.id }) else { return "" }
        return "\(i + 1)"
    }

    func row(_ item: MemoChoice) -> some View {
        HStack(spacing: 8) {
            Text(orderNumber(item)).font(.callout.monospacedDigit().bold()).foregroundStyle(.red).frame(width: 26, alignment: .center)
            Toggle("", isOn: Binding(get: { item.checked }, set: { v in if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].checked = v } }))
                .toggleStyle(.checkbox).labelsHidden().disabled(item.inQueue).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).lineLimit(1).foregroundStyle(item.transcribed ? .secondary : .primary)
                if item.transcribed || item.inQueue {
                    HStack(spacing: 4) {
                        Image(systemName: item.inQueue ? "clock" : "checkmark.circle.fill").foregroundStyle(item.inQueue ? Color.orange : Color.green)
                        Text(item.inQueue ? "Already in the queue" : "Already transcribed")
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(item.date.map { Self.df.string(from: $0) } ?? "").font(.callout).foregroundStyle(.secondary).frame(width: 160, alignment: .leading)
            Text(item.duration.map { clockString($0) } ?? "…").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).frame(width: 18).help("Drag to change the order")
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}
