import SwiftUI
import AVFoundation
import AppKit

/// Plays one memo's saved recording and draws its waveform.
final class PlayerModel: ObservableObject {
    @Published var available = false
    @Published var playing = false
    @Published var time: Double = 0
    @Published var duration: Double = 0
    @Published var peaks: [Float] = []
    @Published var rate: Float = 1
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private(set) var loadedID: String? = nil

    func load(id: String) {
        guard id != loadedID else { return }
        stop(); loadedID = id; time = 0; peaks = []; duration = 0
        guard let url = MemoAudio.url(for: id), let p = try? AVAudioPlayer(contentsOf: url) else { available = false; player = nil; return }
        player = p; p.enableRate = true; p.prepareToPlay()
        duration = p.duration; available = true
        DispatchQueue.global(qos: .userInitiated).async {
            let pk = PlayerModel.waveform(url, bars: 140)
            DispatchQueue.main.async { if self.loadedID == id { self.peaks = pk } }
        }
    }
    func toggle() {
        guard let p = player else { return }
        if p.isPlaying { p.pause(); playing = false; timer?.invalidate() }
        else {
            if p.currentTime >= p.duration - 0.05 { p.currentTime = 0 }
            p.rate = rate; p.play(); playing = true
            timer?.invalidate()
            let tm = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                guard let self, let p = self.player else { return }
                self.time = p.currentTime
                if !p.isPlaying { self.playing = false; self.timer?.invalidate() }
            }
            RunLoop.main.add(tm, forMode: .common)   // keeps ticking while the user scrolls or drags
            timer = tm
        }
    }
    func seek(_ t: Double) { guard let p = player else { return }; p.currentTime = max(0, min(duration, t)); time = p.currentTime }
    func skip(_ d: Double) { seek(time + d) }
    func cycleRate() {
        let opts: [Float] = [1, 1.25, 1.5, 2, 0.75]
        rate = opts[((opts.firstIndex(of: rate) ?? 0) + 1) % opts.count]
        player?.rate = rate
    }
    func stop() { player?.stop(); timer?.invalidate(); playing = false }

    static func waveform(_ url: URL, bars: Int) -> [Float] {
        guard let f = try? AVAudioFile(forReading: url) else { return [] }
        let total = Int(f.length)
        guard total > 0, let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 8192) else { return [] }
        var out = [Float](repeating: 0, count: bars)
        var pos = 0
        while pos < total {
            do { try f.read(into: buf) } catch { break }
            let n = Int(buf.frameLength)
            if n == 0 { break }
            guard let ch = buf.floatChannelData else { break }
            for i in 0..<n {
                let b = min(bars - 1, (pos + i) * bars / total)
                let v = abs(ch[0][i])
                if v > out[b] { out[b] = v }
            }
            pos += n
        }
        let m = out.max() ?? 1
        return m > 0 ? out.map { max(0.04, $0 / m) } : out
    }
}

func clockString(_ t: Double) -> String {
    let s = Int(t.rounded(.down)); return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

struct WaveformView: View {
    let peaks: [Float]
    let progress: Double   // 0...1
    var onSeek: (Double) -> Void
    var body: some View {
        GeometryReader { g in
            let bars = peaks.isEmpty ? [Float](repeating: 0.08, count: 140) : peaks
            let n = bars.count
            let gap: CGFloat = 2
            let w = max(1.5, (g.size.width - gap * CGFloat(n - 1)) / CGFloat(n))
            HStack(alignment: .center, spacing: gap) {
                ForEach(0..<n, id: \.self) { i in
                    Capsule().fill(Double(i) / Double(n) <= progress ? Color.red : Color.secondary.opacity(0.35))
                        .frame(width: w, height: max(3, CGFloat(bars[i]) * g.size.height))
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .center)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in onSeek(Double(max(0, min(1, v.location.x / g.size.width)))) })
        }
    }
}

struct PlayerBar: View {
    @ObservedObject var player: PlayerModel
    var body: some View {
        VStack(spacing: 8) {
            if player.available {
                WaveformView(peaks: player.peaks, progress: player.duration > 0 ? player.time / player.duration : 0) { f in player.seek(f * player.duration) }
                    .frame(height: 56)
                HStack {
                    Text(clockString(player.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                    Spacer()
                    HStack(spacing: 22) {
                        Button { player.skip(-15) } label: { Image(systemName: "gobackward.15").font(.title3) }.buttonStyle(.plain).help("Back 15 seconds")
                        Button { player.toggle() } label: {
                            Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 40, height: 40).background(Circle().fill(Color.red))
                        }.buttonStyle(.plain).keyboardShortcut(.space, modifiers: []).help(player.playing ? "Pause" : "Play")
                        Button { player.skip(15) } label: { Image(systemName: "goforward.15").font(.title3) }.buttonStyle(.plain).help("Forward 15 seconds")
                    }
                    Spacer()
                    Button { player.cycleRate() } label: { Text(player.rate == 1 ? "1×" : String(format: "%g×", player.rate)).font(.caption.bold()).frame(width: 34) }
                        .buttonStyle(.bordered).controlSize(.small).help("Playback speed")
                    Text("-" + clockString(max(0, player.duration - player.time))).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "waveform").foregroundStyle(.secondary)
                    Text("No saved audio for this memo. Recordings transcribed from now on are kept for playback.").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.vertical, 10)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(.regularMaterial)
    }
}
