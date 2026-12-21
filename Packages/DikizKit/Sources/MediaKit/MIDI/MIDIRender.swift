import AppKit
import AVFoundation
import Core
import RenderKit

/// Piano roll drawing shared by the preview view and the thumbnail.
enum PianoRoll {
    static func color(channel: UInt8) -> CGColor {
        if channel == 9 { return CGColor(gray: 0.45, alpha: 1) } // GM drums
        let hues: [CGFloat] = [0.58, 0.02, 0.33, 0.12, 0.78, 0.48, 0.92, 0.65, 0.20, 0.40, 0.70, 0.08, 0.86, 0.28, 0.54]
        let h = hues[Int(channel) % hues.count]
        return NSColor(calibratedHue: h, saturation: 0.65, brightness: 0.85, alpha: 1).cgColor
    }

    /// Draws notes into `rect` (origin bottom-left). Pitch range fitted to the notes (min one octave).
    static func draw(_ notes: [MIDIFile.Note], duration: Double, in rect: CGRect, ctx: CGContext, background: CGColor?, grid: CGColor?) {
        if let background { ctx.setFillColor(background); ctx.fill(rect) }
        guard !notes.isEmpty, duration > 0 else { return }
        var lo = Int(notes.map(\.key).min()!), hi = Int(notes.map(\.key).max()!)
        if hi - lo < 12 { let mid = (lo + hi) / 2; lo = max(0, mid - 6); hi = min(127, lo + 12) }
        let rows = CGFloat(hi - lo + 1)
        let rowH = rect.height / rows
        if let grid {
            ctx.setFillColor(grid)
            for k in lo...hi where [1, 3, 6, 8, 10].contains(k % 12) {
                ctx.fill(CGRect(x: rect.minX, y: rect.minY + CGFloat(k - lo) * rowH, width: rect.width, height: rowH))
            }
        }
        let xs = rect.width / CGFloat(duration)
        // Thumbnails can have hundreds of thousands of notes: draw at most ~200k.
        let step = max(1, notes.count / 200_000)
        var i = 0
        while i < notes.count {
            let n = notes[i]
            let x = rect.minX + CGFloat(n.start) * xs
            let w = max(1, CGFloat(n.end - n.start) * xs)
            let y = rect.minY + CGFloat(Int(n.key) - lo) * rowH
            ctx.setFillColor(color(channel: n.channel))
            ctx.fill(CGRect(x: x, y: y, width: w, height: max(1, rowH * 0.9)))
            i += step
        }
    }
}

final class PianoRollView: NSView {
    let midi: MIDIFile
    var playhead: Double? { didSet { needsDisplay = true } }
    /// Notes stay above the room the round play button needs at the bottom of a roll this size.
    var keepsClearOfCluster = false { didSet { needsDisplay = true } }

    init(midi: MIDIFile) {
        self.midi = midi
        super.init(frame: NSRect(x: 0, y: 0, width: 760, height: 260))
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = bounds
        let bottom = keepsClearOfCluster ? FloatingCluster.canvasInset(for: r.size) : 0
        ctx.setFillColor(NSColor.textBackgroundColor.cgColor)
        ctx.fill(r)
        PianoRoll.draw(midi.notes, duration: midi.duration, in: CGRect(x: r.minX, y: r.minY + bottom, width: r.width, height: r.height - bottom), ctx: ctx,
                       background: nil, grid: NSColor.labelColor.withAlphaComponent(0.05).cgColor)
        ctx.setStrokeColor(NSColor.separatorColor.cgColor)
        ctx.stroke(r.insetBy(dx: 0.5, dy: 0.5))
        if let t = playhead, midi.duration > 0 {
            let x = r.minX + CGFloat(t / midi.duration) * r.width
            ctx.setFillColor(NSColor.controlAccentColor.cgColor)
            ctx.fill(CGRect(x: x, y: r.minY, width: 2, height: r.height))
        }
    }
}

/// Play/pause with AVMIDIPlayer and the system sound bank (no autoplay). The button is the round
/// floating one at the bottom left of the piano roll.
@MainActor
final class MIDIPlayback: NSObject {
    let url: URL
    weak var roll: PianoRollView?
    let button = ClusterButton(symbol: "play.fill", label: L10n.t("Play"))
    private var player: AVMIDIPlayer?
    private var timer: Timer?

    init(url: URL, roll: PianoRollView) {
        self.url = url
        self.roll = roll
        super.init()
        button.target = self
        button.action = #selector(toggle)
        updateTitle(playing: false)
    }

    private func updateTitle(playing: Bool) {
        button.symbol = playing ? "pause.fill" : "play.fill"
        button.label = playing ? L10n.t("Pause") : L10n.t("Play")
    }

    @objc func toggle() {
        if let p = player, p.isPlaying {
            p.stop()
            timer?.invalidate()
            updateTitle(playing: false)
            return
        }
        if player == nil {
            do { player = try AVMIDIPlayer(contentsOf: url, soundBankURL: nil); player?.prepareToPlay() } catch {
                button.label = L10n.t("Cannot play")
                button.isEnabled = false
                return
            }
        }
        guard let p = player else { return }
        if p.currentPosition >= p.duration - 0.05 { p.currentPosition = 0 }
        p.play { [weak self] in
            DispatchQueue.main.async { self?.finished() }
        }
        updateTitle(playing: true)
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.player else { return }
                self.roll?.playhead = p.currentPosition
            }
        }
    }

    private func finished() {
        timer?.invalidate()
        updateTitle(playing: false)
        roll?.playhead = nil
    }

    func stop() {
        player?.stop()
        timer?.invalidate()
    }
}

/// Stops playback when the preview goes away.
final class StopOnRemoveView: NSView {
    var onRemove: (() -> Void)?
    private var hadWindow = false
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { hadWindow = true } else if hadWindow { onRemove?() }
    }
}

enum MIDIRender {
    static let maxBytes: Int64 = 32 * 1024 * 1024
    /// 260 for the notes and the room of the play button under them.
    static let rollHeight: CGFloat = 260 + DikizStyle.Size.clusterHeight + 20

    static func load(_ url: URL) throws -> MIDIFile {
        try MIDIFile.parse(try FileReading.mapped(url, maxBytes: maxBytes))
    }

    @MainActor
    static func makeView(url: URL) throws -> NSView {
        let midi = try load(url)
        let page = MediaPage()
        let title = midi.tracks.first(where: { $0.name != nil })?.name ?? url.deletingPathExtension().lastPathComponent
        page.header(title, subtitle: "MIDI · " + L10n.f("format %@", "\(midi.format)"))
        // The roll with the round play button floating at its bottom left, under the notes.
        let roll = PianoRollView(midi: midi)
        let playback = MIDIPlayback(url: url, roll: roll)
        let stage = StopOnRemoveView(frame: NSRect(x: 0, y: 0, width: 760, height: rollHeight))
        stage.onRemove = { [weak playback] in MainActor.assumeIsolated { playback?.stop() } }
        Retain.attach(playback, to: page.view)
        roll.frame = stage.bounds
        roll.autoresizingMask = [.width, .height]
        roll.keepsClearOfCluster = true
        stage.addSubview(roll)
        FloatingCluster(round: playback.button).install(in: stage)
        page.add(stage, height: rollHeight)

        var rows: [(String, String)] = [
            (L10n.t("Duration"), Fmt.duration(midi.duration)),
            (L10n.t("Notes"), "\(midi.notes.count)" + (midi.truncated ? " " + L10n.t("(file damaged or cut)") : "")),
            (L10n.t("Tracks"), "\(midi.tracks.count)"),
        ]
        if let b = midi.bpm { rows.append((L10n.t("Tempo"), String(format: "%.0f bpm", b) + (midi.tempos.count > 1 ? L10n.n(Int(midi.tempos.count), " (%d changes)") : ""))) }
        if let t = midi.timeSignature { rows.append((L10n.t("Metre"), t)) }
        if let k = midi.keySignature { rows.append((L10n.t("Key"), k)) }
        rows.append((L10n.t("Resolution"), midi.smpte ? "SMPTE \(midi.division) ticks/s" : "\(midi.division) PPQN"))
        let instruments = midi.programs.keys.sorted().map { ch -> String in
            ch == 9 ? L10n.t("ch 10: drums") : "\(L10n.t("ch")) \(ch + 1): \(MIDIFile.gmPrograms[Int(midi.programs[ch]!)])"
        }
        if !instruments.isEmpty { rows.append((L10n.t("Instruments"), instruments.joined(separator: ", "))) }
        if midi.lyricsCount > 0 { rows.append((L10n.t("Lyrics"), L10n.n(Int(midi.lyricsCount), "%d events"))) }
        let titles = midi.karaokeTags.filter { $0.tag == "T" }.map(\.text)
        if !titles.isEmpty { rows.insert((L10n.t("Song"), titles.prefix(3).joined(separator: " · ")), at: 0) }
        if let language = midi.karaokeTags.first(where: { $0.tag == "L" })?.text {
            rows.append((L10n.t("Lyrics language"), language))
        }
        let info = midi.karaokeTags.filter { $0.tag == "I" }.map(\.text)
        if !info.isEmpty { rows.append((L10n.t("Info"), info.prefix(3).joined(separator: " · "))) }
        page.rows(rows)
        let named = midi.tracks.enumerated().filter { $0.element.noteCount > 0 || $0.element.name != nil }
        if !named.isEmpty {
            page.section(L10n.t("Tracks [section]"))
            page.rows(named.prefix(64).map { (i, t) in
                ("\(i + 1)", [t.name, t.instrument].compactMap { $0 }.joined(separator: " · ") + " — " + L10n.n(Int(t.noteCount), "%d notes"))
            })
        }
        let lyrics = midi.lyrics.trimmingCharacters(in: .whitespacesAndNewlines)
        if !lyrics.isEmpty {
            page.section(L10n.t("Lyrics [section]"))
            let lines = lyrics.split(separator: "\n", omittingEmptySubsequences: false)
            page.note(lines.prefix(60).joined(separator: "\n") + (lines.count > 60 ? "\n…" : ""))
        }
        if !midi.texts.isEmpty { page.note(midi.texts.prefix(4).joined(separator: "\n")) }
        return page.view
    }

    static func thumbnail(input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let midi = try load(input.url)
        guard !midi.notes.isEmpty else { return nil }
        let limit = input.maximumSize
        let size = CGSize(width: limit.width, height: min(floor(limit.width * 0.75), limit.height))
        return ThumbnailDrawing(contextSize: size, badge: "MIDI") { ctx in
            let theme = Theme.thumbnail
            ctx.setFillColor(theme.background.cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            let inset = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.04, dy: size.height * 0.06)
            PianoRoll.draw(midi.notes, duration: midi.duration, in: inset, ctx: ctx, background: nil, grid: CGColor(gray: 0, alpha: 0.04))
            ctx.setStrokeColor(theme.border.cgColor)
            ctx.setLineWidth(max(1, size.width / 256))
            ctx.stroke(CGRect(origin: .zero, size: size).insetBy(dx: 0.5, dy: 0.5))
            return true
        }
    }
}
