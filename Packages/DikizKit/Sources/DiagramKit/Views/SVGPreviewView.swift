import AppKit
import RenderKit
import WebKit

/// Native image (or a "Rendering…" note) first, WebKit on top once it has really drawn the SVG.
/// When WebKit fails the native image stays; without one, `onFailure` supplies a replacement.
final class SVGPreviewView: NSView, WKNavigationDelegate {
    private let imageView = NSImageView()
    private var placeholder: NSTextField?
    private(set) var web: WKWebView?
    private(set) var webFinished = false
    /// Set when WebKit gave up or was stopped.
    private(set) var webFailed = false
    private(set) var fallback: NSView?
    var onFailure: (@MainActor (Error) -> NSView)?
    /// Late native drawing and the start of WebKit; ends with the view.
    var work: Task<Void, Never>?

    override init(frame: NSRect) {
        super.init(frame: frame)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.frame = bounds.insetBy(dx: 16, dy: 16)
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    deinit { work?.cancel() }

    /// Same checkerboard as the page in `SVGSupport.html`, so the hand-over to WebKit is not visible.
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()
        NSColor(white: 0xf0 / 255, alpha: 1).setFill()
        var cells: [NSRect] = []
        for row in 0...Int(bounds.height / 8) {
            for col in stride(from: row % 2, through: Int(bounds.width / 8), by: 2) {
                cells.append(NSRect(x: CGFloat(col) * 8, y: bounds.maxY - CGFloat(row + 1) * 8, width: 8, height: 8))
            }
        }
        cells.fill()
    }

    static let slowPaint: TimeInterval = 3

    var hasNative: Bool { imageView.image != nil }

    func show(_ native: SVGTrial.Outcome) {
        switch native {
        case .fast(let image, _): imageView.image = image
        case .slow(let picture, let size): imageView.image = NSImage(cgImage: picture, size: size)
        case .noPicture: return
        }
        placeholder?.removeFromSuperview()
    }

    func showPlaceholder(_ text: String) {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 13)
        label.textColor = NSColor(white: 0.35, alpha: 1) // the checkerboard is light in dark mode too
        label.alignment = .center
        label.frame = NSRect(x: 0, y: bounds.midY - 10, width: bounds.width, height: 20)
        label.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        addSubview(label)
        placeholder = label
    }

    @MainActor
    func startWebKit(html: String, timeout: TimeInterval = SVGSupport.renderTimeout) async {
        // Without the block list a file from outside is not handed to WebKit at all.
        guard await WebPage.ruleList() != nil else { fail(.notRendered); return }
        let web = await WebPage.makeWebView(frame: bounds)
        web.autoresizingMask = [.width, .height]
        web.alphaValue = 0
        web.navigationDelegate = self
        web.allowsMagnification = true
        addSubview(web)
        self.web = web
        web.loadHTMLString(html, baseURL: nil)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            if let self, !self.webFinished { self.fail(.tooComplex) }
        }
    }

    func fail(_ error: SVGSupport.SVGError) {
        guard !webFinished, !webFailed else { return }
        webFailed = true
        dropWeb()
        placeholder?.removeFromSuperview()
        DiagramPreview.log.logger.notice("svg webkit layer failed native=\(self.hasNative, privacy: .public)")
        guard !hasNative, let view = onFailure?(error) else { return }
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        fallback = view
    }

    private func dropWeb() {
        web?.navigationDelegate = nil
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
    }

    /// No page JavaScript at all, and no navigation away from our own document.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        preferences.allowsContentJavaScript = false
        let ours = navigationAction.navigationType == .other && navigationAction.request.url?.scheme == "about"
        decisionHandler(ours ? .allow : .cancel, preferences)
    }

    /// The page is loaded even when its image is broken, so ask WebKit for the decoded picture
    /// (our own script in an isolated world; page scripts stay off). Then have it painted once
    /// out of sight: a slow picture would leave the preview blank, so the native one stays.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor [weak self] in
            let script = "try { await document.images[0].decode(); return true } catch (e) { return false }"
            let drawn = try? await webView.callAsyncJavaScript(script, contentWorld: .defaultClient) as? Bool
            guard let self, self.web === webView, !self.webFailed else { return }
            guard drawn != false else { self.fail(.notRendered); return }
            let start = Date()
            _ = try? await webView.takeSnapshot(configuration: nil)
            guard self.web === webView, !self.webFailed else { return }
            if self.hasNative, Date().timeIntervalSince(start) > Self.slowPaint { self.fail(.tooComplex); return }
            self.webFinished = true
            self.placeholder?.removeFromSuperview()
            webView.alphaValue = 1
            self.imageView.isHidden = true
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(.notRendered) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(.notRendered) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webFinished = false
        imageView.isHidden = false
        fail(.notRendered)
    }
}
