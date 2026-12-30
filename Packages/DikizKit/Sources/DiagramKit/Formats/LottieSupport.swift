import AppKit
import ContainerCore
import Core
import Foundation
import Lottie
import QuartzCore
import RenderKit
import SecretSniff

/// Lottie (`.json` with the Lottie signature, `.lottie` dotLottie zip) through lottie-ios
/// (Apache-2.0). lottie-ios does not evaluate After Effects expressions, and our image
/// provider only serves images embedded in the file (data: URLs or zip entries): nothing
/// next to the file is read and nothing is fetched.
public enum LottieSupport {
    public enum LottieError: Error, CustomStringConvertible, Equatable {
        case notLottie, noAnimation, tooLarge, malformed, tooComplex
        public var description: String {
            switch self {
            case .notLottie: return L10n.t("Not a Lottie animation.")
            case .noAnimation: return L10n.t("This dotLottie file has no animation.")
            case .tooLarge: return L10n.t("The animation is too large.")
            case .malformed: return L10n.t("An animated value has no keyframes.")
            case .tooComplex: return L10n.t("Its layers are too many, too large or contain each other.")
            }
        }
    }

    public static let maxJSONBytes = 48 * 1024 * 1024
    public static let maxFileBytes: Int64 = 96 * 1024 * 1024

    public struct Loaded {
        public let animation: LottieAnimation
        public let images: [String: CGImage]
        public let animationCount: Int
    }

    /// How much of a file `looksLikeLottie` reads.
    public static let sniffBytes = 64 * 1024

    /// Routes `.json` files: is this a Lottie animation? A complete small file must have the
    /// top-level keys of one. When `prefix` is only the start of a longer file those
    /// keys may come later (large "assets" or "layers" first, sorted keys), so top-level keys that
    /// all belong to Lottie plus layer or image markers inside are enough. Loading decides for good.
    public static func looksLikeLottie(_ prefix: Data) -> Bool {
        let head = prefix.prefix(sniffBytes)
        guard let keys = topLevelKeys(head) else { return false }
        if keys.isSuperset(of: ["fr", "op", "layers"]), keys.contains("v") || keys.isSuperset(of: ["ip", "w", "h"]) { return true }
        guard prefix.count >= sniffBytes, !keys.isEmpty, keys.isSubset(of: lottieKeys) else { return false }
        if keys.intersection(["v", "fr", "ip", "op", "ddd", "layers"]).count >= 3 { return true }
        let s = String(decoding: head, as: UTF8.self)
        func has(_ key: String) -> Bool { s.contains("\"\(key)\":") || s.contains("\"\(key)\" :") }
        return (keys.contains("assets") || keys.contains("layers"))
            && (has("ks") && has("ty") || has("p") && has("u") && has("w") && has("h") && s.contains("data:image/"))
    }

    private static let lottieKeys: Set<String> = ["v", "fr", "ip", "op", "w", "h", "nm", "ddd", "assets", "layers", "markers", "fonts", "chars",
                                                  "meta", "metadata", "props", "slots", "tgs", "motion_blur", "comps", "ct", "mb"]

    /// Keys of the outermost object seen in `head`, which may end anywhere; nil when it is not an object.
    static func topLevelKeys(_ head: Data) -> Set<String>? {
        var bytes = [UInt8](head)
        if bytes.starts(with: [0xef, 0xbb, 0xbf]) { bytes.removeFirst(3) }
        guard let start = bytes.firstIndex(where: { $0 != 0x20 && !($0 >= 0x09 && $0 <= 0x0d) }), bytes[start] == 0x7b else { return nil }
        var keys = Set<String>()
        var depth = 0, i = start
        var last: String? // a string at depth 1 that a ":" turns into a key
        while i < bytes.count {
            switch bytes[i] {
            case 0x22:
                let from = i + 1
                i = from
                while i < bytes.count && bytes[i] != 0x22 { i += bytes[i] == 0x5c ? 2 : 1 }
                if depth == 1, i < bytes.count { last = String(decoding: bytes[from..<i], as: UTF8.self) }
            case 0x3a:
                if depth == 1, let key = last { keys.insert(key) }
                last = nil
            case 0x7b, 0x5b: depth += 1
            case 0x7d, 0x5d: depth -= 1
            case 0x2c: last = nil
            default: break
            }
            i += 1
        }
        return keys
    }

    public static func isDotLottie(_ url: URL) -> Bool {
        guard let head = try? FileReading.prefix(of: url, maxBytes: 4) else { return false }
        return head.count == 4 && head.starts(with: [0x50, 0x4b, 0x03, 0x04])
    }

    public static func load(_ url: URL) throws -> Loaded {
        let size = FileReading.size(of: url) ?? 0
        if size > maxFileBytes { throw LottieError.tooLarge }
        if isDotLottie(url) { return try loadDotLottie(url) }
        let data = try FileReading.mapped(url, maxBytes: Int64(maxJSONBytes))
        return try loadJSON(data, images: [:], animationCount: 1)
    }

    static func loadJSON(_ data: Data, images: [String: CGImage], animationCount: Int) throws -> Loaded {
        let dictionary = try LottieChecker.checked(data)
        let animation: LottieAnimation
        do { animation = try LottieAnimation(dictionary: dictionary) } catch { throw LottieError.notLottie }
        guard animation.size.width > 0, animation.size.height > 0, animation.size.width < 100_000, animation.size.height < 100_000 else {
            throw LottieError.notLottie
        }
        return Loaded(animation: animation, images: images, animationCount: animationCount)
    }

    /// dotLottie: manifest.json + animations/<id>.json (v1) or a/<id>.json (v2), images in
    /// images/ or i/. Read with our zip reader; nothing is unpacked to disk.
    static func loadDotLottie(_ url: URL) throws -> Loaded {
        let zip = try ZipArchive(url: url)
        var animationEntries = zip.entries.filter { e in
            (e.name.hasPrefix("animations/") || e.name.hasPrefix("a/")) && e.name.lowercased().hasSuffix(".json") && !e.isDirectory
        }
        if let manifestEntry = zip.entry(named: "manifest.json"),
           let manifest = try? JSONSerialization.jsonObject(with: zip.data(for: manifestEntry, maxBytes: 1 << 20)) as? [String: Any],
           let list = manifest["animations"] as? [[String: Any]], let first = list.first?["id"] as? String {
            if let i = animationEntries.firstIndex(where: { $0.name == "animations/\(first).json" || $0.name == "a/\(first).json" }) {
                animationEntries.insert(animationEntries.remove(at: i), at: 0)
            }
        }
        guard let entry = animationEntries.first else { throw LottieError.noAnimation }
        let json = try zip.data(for: entry, maxBytes: maxJSONBytes)
        var images: [String: CGImage] = [:]
        var budget: UInt64 = 64 * 1024 * 1024
        let pictures = PictureBudget()
        for e in zip.entries where (e.name.hasPrefix("images/") || e.name.hasPrefix("i/")) && !e.isDirectory {
            guard e.uncompressedSize <= budget else { continue } // the size is whatever the file claims
            budget -= e.uncompressedSize
            guard let d = try? zip.data(for: e, maxBytes: 32 * 1024 * 1024),
                  let img = ImageDecoding.cgImage(from: d, maxPixel: 2048, budget: pictures) else { continue }
            images[(e.name as NSString).lastPathComponent] = img
        }
        return try loadJSON(json, images: images, animationCount: animationEntries.count)
    }

    /// Serves only embedded images: `data:` URLs in the JSON or files from the dotLottie zip.
    final class EmbeddedImageProvider: AnimationImageProvider {
        let images: [String: CGImage]
        private let pictures = PictureBudget()
        init(images: [String: CGImage]) { self.images = images }
        var cacheEligible: Bool { true }
        func imageForAsset(asset: ImageAsset) -> CGImage? {
            if asset.name.hasPrefix("data:"), let data = ImageDecoding.dataURL(asset.name) {
                return ImageDecoding.cgImage(from: data, maxPixel: 2048, budget: pictures)
            }
            return images[asset.name] ?? images[(asset.name as NSString).lastPathComponent]
        }
    }

    static var configuration: LottieConfiguration { LottieConfiguration(renderingEngine: .mainThread) }

    /// Gradients are drawn into a bitmap as large as the shape, however little of it is visible
    /// (a 16,000 point square takes 1 GB). This many pixels at once are allowed, 256 MB.
    static let maxGradientPixels: CGFloat = 64e6

    /// Pixels of the bitmaps lottie-ios needs for the current frame.
    static func gradientPixels(_ layer: CALayer) -> CGFloat {
        guard !layer.isHidden else { return 0 }
        var total: CGFloat = 0
        if layer.bounds.width > 0, layer.bounds.height > 0, ["GradientFillLayer", "ShapeRenderLayer"].contains(String(describing: type(of: layer))) {
            total = layer.bounds.width * layer.bounds.height * layer.contentsScale * layer.contentsScale
        }
        for sub in layer.sublayers ?? [] { total += gradientPixels(sub) }
        return total
    }

    // MARK: Thumbnail

    /// Renders one frame offscreen (main-thread engine, CALayer.render). Tries the first frame,
    /// then later frames when the first one is empty (many animations fade in).
    public static func renderFrame(_ loaded: Loaded, size: CGSize, progresses: [CGFloat] = [0, 0.3, 0.5]) -> CGImage? {
        let work = { () -> CGImage? in
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let layer = LottieAnimationLayer(animation: loaded.animation, imageProvider: EmbeddedImageProvider(images: loaded.images),
                                             configuration: configuration)
            layer.frame = CGRect(origin: .zero, size: loaded.animation.size)
            // Only LottieAnimationView lays the root layer out; do it here (its position starts at zero).
            for root in layer.sublayers ?? [] {
                root.position = CGPoint(x: root.position.x - root.frame.minX, y: root.position.y - root.frame.minY)
            }
            // Lottie coordinates grow downwards, so the context is flipped in `snapshot`. The host
            // tells Core Animation about it, as the flipped view does on screen; without it text
            // and images are drawn upside down.
            let host = CALayer()
            host.frame = layer.frame
            host.isGeometryFlipped = true
            host.addSublayer(layer)
            var fallback: CGImage?
            for p in progresses {
                layer.currentProgress = p
                layer.forceDisplayUpdate()
                guard gradientPixels(layer) <= maxGradientPixels else { continue }
                layer.layoutIfNeeded()
                guard let img = snapshot(host, contentSize: loaded.animation.size, target: size) else { continue }
                if fallback == nil { fallback = img }
                if !isBlank(img) { return img }
            }
            return fallback
        }
        if Thread.isMainThread { return work() }
        return DispatchQueue.main.sync(execute: work)
    }

    static func snapshot(_ layer: CALayer, contentSize: CGSize, target: CGSize) -> CGImage? {
        let w = Num.int(target.width, in: 1...8192), h = Num.int(target.height, in: 1...8192)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let scale = min(CGFloat(w) / contentSize.width, CGFloat(h) / contentSize.height)
        ctx.translateBy(x: (CGFloat(w) - contentSize.width * scale) / 2, y: (CGFloat(h) + contentSize.height * scale) / 2)
        ctx.scaleBy(x: scale, y: -scale)
        layer.render(in: ctx)
        return ctx.makeImage()
    }

    static func isBlank(_ image: CGImage) -> Bool {
        guard let data = image.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else { return true }
        let count = CFDataGetLength(data)
        var i = 3
        let step = max(4, (count / 4 / 4096) * 4)
        while i < count { if ptr[i] > 8 { return false }; i += step }
        return true
    }

    public static func thumbnail(url: URL, maximumSize: CGSize) throws -> ThumbnailDrawingBox? {
        let loaded = try load(url)
        let natural = loaded.animation.size
        let scale = min(maximumSize.width / natural.width, maximumSize.height / natural.height)
        let size = CGSize(width: max(1, floor(natural.width * scale)), height: max(1, floor(natural.height * scale)))
        guard let image = renderFrame(loaded, size: CGSize(width: size.width * 2, height: size.height * 2)) else { return nil }
        return ThumbnailDrawingBox(size: size, image: image)
    }

    /// Result of a thumbnail render (kept out of RenderKit's types for testability).
    public struct ThumbnailDrawingBox {
        public let size: CGSize
        public let image: CGImage
    }

    // MARK: Preview

    /// For CodePreview: the player when a `.json` file is a Lottie animation that can be shown,
    /// else nil (then the file is shown as JSON). Reads the first 64 KB of other files.
    @MainActor
    public static func previewIfAnimation(_ url: URL) -> NSView? {
        guard url.pathExtension.lowercased() == "json",
              let head = try? FileReading.prefix(of: url, maxBytes: sniffBytes), looksLikeLottie(head),
              !SecretSniff.check(url: url).isSecret else { return nil }
        return try? makeView(url: url)
    }

    @MainActor
    public static func makeView(url: URL) throws -> NSView {
        let loaded = try load(url)
        let a = loaded.animation
        let frames = Num.display((a.endFrame - a.startFrame).rounded())
        var info = L10n.f("%d frames · %.0f fps · %.1f s", frames, a.framerate, a.duration)
        info = "\(Num.display(a.size.width)) × \(Num.display(a.size.height)) · " + info
        if loaded.animationCount > 1 { info += " · " + L10n.n(loaded.animationCount, "%d animations") }
        let player = LottiePlayerView(loaded: loaded)
        guard player.fitsInMemory() else { throw LottieError.tooComplex }
        return DiagramDocumentView(title: L10n.t("Lottie animation"), info: info,
                                   tabs: [DiagramDocumentView.Tab(title: L10n.t("Lottie animation")) { player }])
    }
}

/// Plays the animation in a loop; the round button floating at the bottom left toggles play/pause.
/// Shows the first non-empty frame immediately so offscreen snapshots have content too.
final class LottiePlayerView: NSView {
    let animationView: LottieAnimationView
    let playButton: ClusterButton
    private var playing = true

    init(loaded: LottieSupport.Loaded) {
        animationView = LottieAnimationView(animation: loaded.animation,
                                            imageProvider: LottieSupport.EmbeddedImageProvider(images: loaded.images),
                                            configuration: LottieSupport.configuration)
        playButton = ClusterButton(symbol: "pause.fill", label: L10n.t("Pause"))
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        animationView.contentMode = .scaleAspectFit
        animationView.loopMode = .loop
        animationView.frame = bounds.insetBy(dx: 16, dy: 16)
        addSubview(animationView)
        playButton.target = self
        playButton.action = #selector(toggle)
        FloatingCluster(round: playButton).install(in: self)
        animationView.currentProgress = 0
        animationView.forceDisplayUpdate()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// The animation is fitted above the play button.
    override func layout() {
        super.layout()
        let bottom = max(16, FloatingCluster.canvasInset(for: bounds.size))
        animationView.frame = NSRect(x: 16, y: bottom, width: max(0, bounds.width - 32), height: max(0, bounds.height - 16 - bottom))
    }

    /// Looks at a few frames without drawing them.
    func fitsInMemory() -> Bool {
        guard let layer = animationView.layer else { return true }
        defer { animationView.currentProgress = 0; animationView.forceDisplayUpdate() }
        return [1, 0.75, 0.5, 0.25, 0].allSatisfy { progress in
            animationView.currentProgress = progress
            animationView.forceDisplayUpdate()
            return LottieSupport.gradientPixels(layer) <= LottieSupport.maxGradientPixels
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil && playing { animationView.play() }
    }

    @objc func toggle() {
        playing.toggle()
        if playing { animationView.play() } else { animationView.pause() }
        playButton.symbol = playing ? "pause.fill" : "play.fill"
        playButton.label = playing ? L10n.t("Pause") : L10n.t("Play")
    }
}
