import AppKit
import AVFoundation
import AVKit
import Core
import RenderKit

/// Peak waveform of an audio file decoded with AVAssetReader (AVFoundation plays FLAC, Ogg
/// Vorbis/Opus on macOS 27, research F01). Time-capped: a partial waveform beats a hang.
enum Waveform {
    /// `firstSeconds`: read only the start of the file (thumbnails) and spread the bins over it.
    static func peaks(url: URL, bins: Int, duration: Double?, maxSeconds: Double, firstSeconds: Double? = nil) -> [Float]? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first, let reader = try? AVAssetReader(asset: asset) else { return nil }
        if let firstSeconds { reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: firstSeconds, preferredTimescale: 1000)) }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 8000,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        // A damaged last page can claim any length; more than a week is read as a minute.
        let claimed = firstSeconds ?? duration ?? asset.duration.seconds
        let total = Int((claimed > 0 && claimed < 604_800 ? claimed : 60) * 8000) // false for NaN as well
        let perBin = max(1, total / max(1, bins))
        var peaks = [Float](repeating: 0, count: bins)
        var index = 0
        let started = Date()
        while let buffer = output.copyNextSampleBuffer() {
            if Date().timeIntervalSince(started) > maxSeconds || (firstSeconds != nil && index >= total) { reader.cancelReading(); break }
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            var length = 0
            var ptr: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == noErr,
                  let base = ptr else { continue }
            base.withMemoryRebound(to: Int16.self, capacity: length / 2) { s in
                for k in 0..<(length / 2) {
                    let bin = min(bins - 1, index / perBin)
                    let v = Float(abs(Int(s[k]))) / 32768
                    if v > peaks[bin] { peaks[bin] = v }
                    index += 1
                }
            }
        }
        return index > 0 ? peaks : nil
    }
}

final class WaveformView: NSView {
    var peaks: [Float] = [] { didSet { needsDisplay = true } }
    var placeholder = true

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let mid = bounds.midY
        ctx.setFillColor(NSColor.controlAccentColor.withAlphaComponent(peaks.isEmpty ? 0.15 : 0.8).cgColor)
        if peaks.isEmpty {
            ctx.fill(CGRect(x: 0, y: mid - 0.5, width: bounds.width, height: 1))
            return
        }
        let w = bounds.width / CGFloat(peaks.count)
        for (i, p) in peaks.enumerated() {
            let h = max(1, CGFloat(p) * bounds.height * 0.95)
            ctx.fill(CGRect(x: CGFloat(i) * w, y: mid - h / 2, width: max(1, w - 1), height: h))
        }
    }
}

enum AudioRender {
    @MainActor
    static func makeView(url: URL) throws -> NSView {
        let meta = try XiphMetadata.read(url: url)
        let page = MediaPage()
        let title = meta.tag("TITLE") ?? url.deletingPathExtension().lastPathComponent
        let artist = [meta.tag("ARTIST"), meta.tag("ALBUM")].compactMap { $0 }.joined(separator: " — ")
        page.header(title, subtitle: artist.isEmpty ? nil : artist)

        var left: [NSView] = []
        if let cover = meta.cover, let img = ImageIOHelper.image(from: cover.data, maxPixelSize: 1024) {
            let canvas = ImageCanvasView(image: img)
            canvas.checkerboard = false
            canvas.translatesAutoresizingMaskIntoConstraints = false
            canvas.widthAnchor.constraint(equalToConstant: 220).isActive = true
            canvas.heightAnchor.constraint(equalToConstant: 220).isActive = true
            left.append(canvas)
        }
        var tech = [meta.codec]
        if meta.container != meta.codec { tech.append(meta.container) }
        if meta.sampleRate > 0 { tech.append(Fmt.hz(Double(meta.sampleRate))) }
        if meta.bitsPerSample > 0 { tech.append("\(meta.bitsPerSample) bit") }
        if meta.channels > 0 { tech.append(meta.channels == 1 ? L10n.t("mono") : meta.channels == 2 ? L10n.t("stereo") : L10n.n(Int(meta.channels), "%d channels")) }
        var rows: [(String, String)] = [(L10n.t("Format"), tech.joined(separator: " · "))]
        if let d = meta.duration { rows.append((L10n.t("Duration"), Fmt.duration(d))) }
        if let size = FileReading.size(of: url) {
            var s = Fmt.bytes(size)
            if let d = meta.duration, d > 0 { s += String(format: " · %.0f kbit/s", Double(size) * 8 / d / 1000) }
            rows.append((L10n.t("Size"), s))
        }
        let shownKeys: [(String, String)] = [("ALBUMARTIST", L10n.t("Album artist")), ("DATE", L10n.t("Date")),
                                             ("TRACKNUMBER", L10n.t("Track")), ("DISCNUMBER", L10n.t("Disc")),
                                             ("GENRE", L10n.t("Genre")), ("COMPOSER", L10n.t("Composer"))]
        for (k, label) in shownKeys { if let v = meta.tag(k) { rows.append((label, v)) } }
        if let grid = page.grid(rows) { left.append(grid) }
        page.addSideBySide(left, spacing: 20)

        let wave = WaveformView(frame: NSRect(x: 0, y: 0, width: 700, height: 70))
        page.add(wave, height: 70)
        let playerView = AVPlayerView()
        playerView.controlsStyle = .inline
        playerView.player = AVPlayer(url: url)
        playerView.showsFullScreenToggleButton = false
        page.add(playerView, height: 46)
        Retain.attach(playerView, to: page.view)

        let other = meta.comments.filter { c in !["TITLE", "ARTIST", "ALBUM"].contains(c.0.uppercased()) && !shownKeys.contains { $0.0 == c.0.uppercased() } }
        if !other.isEmpty || !meta.vendor.isEmpty {
            page.section(L10n.t("All tags"))
            page.rows(other.prefix(60).map { ($0.0, String($0.1.prefix(300))) } + (meta.vendor.isEmpty || other.contains { $0.1 == meta.vendor } ? [] : [(L10n.t("Encoder"), meta.vendor)]))
        }
        if meta.pictures.count > 1 {
            page.note(L10n.n(Int(meta.pictures.count), "%d embedded pictures."))
        }
        let duration = meta.duration
        // Weak, so the closed preview's view is not kept alive or released by the background queue.
        DispatchQueue.global(qos: .userInitiated).async { [weak wave] in
            let peaks = Waveform.peaks(url: url, bins: 400, duration: duration, maxSeconds: 3)
            DispatchQueue.main.async { if let peaks { wave?.peaks = peaks } }
        }
        return page.view
    }

    /// Seconds of audio the thumbnail waveform shows (decoded at 8 kHz mono, well inside the budget).
    static let thumbnailSeconds = 30.0

    /// Embedded cover; without one, the waveform of the first 30 s under the title, like the MIDI piano
    /// roll. (Before Dikiz took these types over, Quick Look drew only a generic music note; after a
    /// decline it draws nothing.) Audio that does not decode declines: no made-up picture.
    static func thumbnail(input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let meta = try XiphMetadata.read(url: input.url)
        let maxPx = Int(max(input.maximumSize.width, input.maximumSize.height) * max(1, input.scale))
        if let cover = meta.cover, let img = ImageIOHelper.image(from: cover.data, maxPixelSize: max(32, maxPx)) {
            return ThumbDraw.cover(img, maximumSize: input.maximumSize, badge: nil)
        }
        let window = min(meta.duration.flatMap { $0 > 0 ? $0 : nil } ?? thumbnailSeconds, thumbnailSeconds)
        guard let peaks = Waveform.peaks(url: input.url, bins: 72, duration: window, maxSeconds: 1, firstSeconds: window) else { return nil }
        let (title, detail) = thumbnailText(meta, url: input.url)
        let loudest = thumbnailScale(peaks)
        let limit = input.maximumSize
        let size = CGSize(width: limit.width, height: min(floor(limit.width * 0.75), limit.height))
        return ThumbnailDrawing(contextSize: size, badge: input.url.pathExtension.uppercased()) { ctx in
            let theme = Theme.thumbnail
            let rect = CGRect(origin: .zero, size: size)
            ctx.setFillColor(theme.background.cgColor)
            ctx.fill(rect)
            let margin = size.width * 0.07, titleSize = max(6, size.width * 0.075), detailSize = max(5, size.width * 0.055)
            var y = size.height - margin - titleSize
            ThumbnailCanvas.drawLine(title, at: CGPoint(x: margin, y: y), size: titleSize, weight: .semibold, color: theme.foreground.cgColor,
                                     in: ctx, maxWidth: size.width - 2 * margin)
            y -= detailSize * 1.6
            ThumbnailCanvas.drawLine(detail, at: CGPoint(x: margin, y: y), size: detailSize, color: theme.secondary.cgColor,
                                     in: ctx, maxWidth: size.width - 2 * margin)
            let area = CGRect(x: margin, y: margin, width: size.width - 2 * margin, height: max(4, y - detailSize - 2 * margin * 0.6))
            let w = area.width / CGFloat(peaks.count)
            ctx.setFillColor(theme.accent.cgColor)
            for (i, p) in peaks.enumerated() {
                let h = max(max(1, size.width / 256), CGFloat(p / loudest) * area.height)
                ctx.fill(CGRect(x: area.minX + CGFloat(i) * w, y: area.midY - h / 2, width: max(1, w * 0.7), height: h))
            }
            ctx.setStrokeColor(theme.border.cgColor)
            ctx.setLineWidth(max(1, size.width / 256))
            ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
            return true
        }
    }

    /// The card's title (TITLE tag, else the file name) and detail line (codec · duration).
    static func thumbnailText(_ meta: XiphMetadata, url: URL) -> (title: String, detail: String) {
        let title = meta.tag("TITLE") ?? url.deletingPathExtension().lastPathComponent
        let detail = [meta.codec.isEmpty ? nil : meta.codec, meta.duration.map { Fmt.duration($0) }].compactMap { $0 }.joined(separator: " · ")
        return (title, detail)
    }

    /// The peak drawn at full height: the loudest bin, but never below a quarter of full scale (-12 dBFS),
    /// so a quiet room or a fade-in looks quiet instead of being blown up to a loud-looking block.
    static func thumbnailScale(_ peaks: [Float]) -> Float { max(peaks.max() ?? 0, 0.25) }
}
