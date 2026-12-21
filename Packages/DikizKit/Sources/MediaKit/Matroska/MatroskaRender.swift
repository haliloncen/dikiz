import AppKit
import Core
import RenderKit
import WebKit

/// WebM/MKA player: WebKit plays VP8/VP9/AV1 video and Opus/Vorbis audio (research F02) while
/// AVFoundation cannot open Matroska. The page comes from `RenderKit.WebPage` (all loads blocked,
/// CSP); the file's bytes are handed to it as base64 chunks and played from a Blob URL, so nothing
/// is ever fetched. `WebPage`'s rule list blocks every other load as a second layer. WebKit (macOS 27.3) refuses Matroska files with an Attachments element (cover
/// art), so that element's header is overwritten with an equally long EBML Void element in the
/// bytes handed over; the file on disk is only read. WebKit's helper processes need `network.client` in a sandboxed
/// appex; if they do not start, the player reports that playback is unavailable and the info card stays.
@MainActor
final class WebMediaPlayer: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    static let maxBytes: Int64 = 256 * 1024 * 1024
    static let chunkBytes = 4 * 1024 * 1024
    static let startTimeout = 4.0

    let container = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 420))
    private let status = NSTextField(labelWithString: "")
    private(set) var web: WKWebView?
    private let url: URL
    private let mime: String
    private let isVideo: Bool
    private var fed = false
    private let voided: (offset: Int, length: Int)?
    /// Test hook: messages from the page ("meta" with size/duration, "error").
    var onEvent: (([String: Any]) -> Void)?

    init(url: URL, mime: String, isVideo: Bool, voiding element: (offset: Int, length: Int)? = nil) {
        self.url = url; self.mime = mime; self.isVideo = isVideo
        voided = element
        super.init()
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(status)
        NSLayoutConstraint.activate([
            status.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            status.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        status.stringValue = L10n.t("Loading player…")
    }

    /// Replaces the element header with Void (0xEC) and an 8-byte size covering the same bytes.
    nonisolated static func applyVoid(_ element: (offset: Int, length: Int), to chunk: inout Data, at position: Int) {
        guard element.length >= 9 else { return }
        var header: [UInt8] = [0xEC, 0x01]
        let body = UInt64(element.length - 9)
        for shift in stride(from: 48, through: 0, by: -8) { header.append(UInt8(truncatingIfNeeded: body >> UInt64(shift))) }
        for (i, byte) in header.enumerated() {
            let p = element.offset + i - position
            if p >= 0 && p < chunk.count { chunk[chunk.startIndex + p] = byte }
        }
    }

    static func html(isVideo: Bool) -> String {
        let csp = WebPage.csp + "; media-src blob:"
        let element = isVideo
            ? "<video id=\"m\" controls playsinline preload=\"metadata\"></video>"
            : "<audio id=\"m\" controls preload=\"metadata\"></audio>"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(csp)">
        <style>html,body{margin:0;height:100%;background:transparent;display:flex;align-items:center;justify-content:center}
        video{max-width:100%;max-height:100%;background:#000}audio{width:92%}</style></head>
        <body>\(element)<script>
        const parts=[];const m=document.getElementById('m');
        function post(o){try{window.webkit.messageHandlers.dikiz.postMessage(o)}catch(e){}}
        m.addEventListener('loadedmetadata',()=>post({e:'meta',w:m.videoWidth||0,h:m.videoHeight||0,d:isFinite(m.duration)?m.duration:0,ds:String(m.duration)}));
        m.addEventListener('canplay',()=>post({e:'canplay'}));
        m.addEventListener('error',()=>post({e:'error',code:(m.error&&m.error.code)||0}));
        function dikizAppend(b){parts.push(Uint8Array.fromBase64?Uint8Array.fromBase64(b):Uint8Array.from(atob(b),c=>c.charCodeAt(0)));return parts.length}
        function dikizFinish(t){const blob=new Blob(parts,{type:t});parts.length=0;m.src=URL.createObjectURL(blob);return true}
        </script></body></html>
        """
    }

    func start() async {
        if let size = FileReading.size(of: url), size > WebMediaPlayer.maxBytes {
            status.stringValue = L10n.t("Too large to play in the preview (limit 256 MB).")
            return
        }
        let web = await WebPage.makeWebView(frame: container.bounds, allowingBlobs: true)
        web.navigationDelegate = self
        web.configuration.userContentController.add(WeakMessageHandler(self), name: "dikiz")
        web.translatesAutoresizingMaskIntoConstraints = false
        web.isHidden = true
        container.addSubview(web)
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            web.topAnchor.constraint(equalTo: container.topAnchor),
            web.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        self.web = web
        web.loadHTMLString(WebMediaPlayer.html(isVideo: isVideo), baseURL: nil)
        // Without network.client WebKit's helper may never start and no delegate call arrives.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(WebMediaPlayer.startTimeout * 1e9))
            if let self, !self.fed { self.unavailable() }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated {
            guard !fed else { return }
            fed = true
            Task { @MainActor in await self.feed() }
        }
    }

    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        MainActor.assumeIsolated { unavailable() }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { unavailable() }
    }

    private func unavailable() {
        web?.isHidden = true
        status.stringValue = L10n.t("Playback is not available in this preview.")
    }

    private func feed() async {
        guard let web else { return }
        do {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var position = 0
            while var chunk = try handle.read(upToCount: WebMediaPlayer.chunkBytes), !chunk.isEmpty {
                if let voided { WebMediaPlayer.applyVoid(voided, to: &chunk, at: position) }
                position += chunk.count
                _ = try await web.callAsyncJavaScript("return dikizAppend(b)", arguments: ["b": chunk.base64EncodedString()], contentWorld: .page)
            }
            _ = try await web.callAsyncJavaScript("return dikizFinish(t)", arguments: ["t": mime], contentWorld: .page)
            web.isHidden = false
            status.stringValue = ""
        } catch {
            unavailable()
        }
    }

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let body = message.body as? [String: Any], let e = body["e"] as? String else { return }
            onEvent?(body)
            if e == "error" {
                web?.isHidden = true
                status.stringValue = L10n.t("WebKit cannot decode this codec.")
            }
        }
    }

    func stop() {
        web?.evaluateJavaScript("m.pause();m.removeAttribute('src');m.load()", completionHandler: nil)
        web?.configuration.userContentController.removeScriptMessageHandler(forName: "dikiz")
    }
}

/// WKUserContentController holds its handlers strongly; without this step a player whose view never
/// reached a window (so `stop` was never called) would keep itself and its web view alive.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebMediaPlayer?
    init(_ target: WebMediaPlayer) { self.target = target }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

enum MatroskaRender {
    static func codecName(_ id: String) -> String {
        let map = ["V_VP8": "VP8", "V_VP9": "VP9", "V_AV1": "AV1", "V_MPEG4/ISO/AVC": "H.264", "V_MPEGH/ISO/HEVC": "HEVC",
                   "A_OPUS": "Opus", "A_VORBIS": "Vorbis", "A_FLAC": "FLAC", "A_AAC": "AAC", "A_MPEG/L3": "MP3", "A_AC3": "AC-3",
                   "A_EAC3": "E-AC-3", "A_DTS": "DTS", "A_PCM/INT/LIT": "PCM", "S_TEXT/UTF8": "SRT", "S_TEXT/WEBVTT": "WebVTT",
                   "S_TEXT/ASS": "ASS", "S_TEXT/SSA": "SSA", "S_HDMV/PGS": "PGS", "V_FFV1": "FFV1", "V_PRORES": "ProRes"]
        return map[id] ?? id
    }

    /// Codecs WebKit plays on macOS 27 (research F02).
    static func webKitPlays(_ t: MatroskaInfo.Track) -> Bool {
        ["V_VP8", "V_VP9", "V_AV1", "A_OPUS", "A_VORBIS"].contains(t.codec)
    }

    @MainActor
    static func makeView(url: URL) async throws -> NSView {
        let (page, player) = try buildPage(url: url)
        await player?.start()
        return page.view
    }

    /// The facts page and, when WebKit can play the file, its player (not started yet).
    @MainActor
    static func buildPage(url: URL) throws -> (MediaPage, WebMediaPlayer?) {
        let info = try MatroskaInfo.read(url: url)
        let page = MediaPage()
        let kind = info.docType == "webm" ? "WebM" : "Matroska"
        page.header(info.title?.isEmpty == false ? info.title! : url.lastPathComponent,
                    subtitle: kind + (info.hasVideo ? "" : " · " + L10n.t("audio")))

        let playable = info.tracks.contains { webKitPlays($0) }
        var player: WebMediaPlayer?
        if playable {
            let mime = (info.docType == "webm" ? (info.hasVideo ? "video/webm" : "audio/webm") : (info.hasVideo ? "video/x-matroska" : "audio/webm"))
            let p = WebMediaPlayer(url: url, mime: mime, isVideo: info.hasVideo, voiding: info.attachmentsElement)
            player = p
            Retain.attach(p, to: page.view)
            page.add(p.container, height: info.hasVideo ? 400 : 64)
        }
        if let cover = info.cover, let data = cover.data, let img = ImageIOHelper.image(from: data, maxPixelSize: 600), !info.hasVideo {
            let canvas = ImageCanvasView(image: img)
            canvas.checkerboard = false
            page.add(canvas, height: 200)
        }
        var rows: [(String, String)] = []
        if let d = info.duration { rows.append((L10n.t("Duration"), Fmt.duration(d))) }
        if let size = FileReading.size(of: url) { rows.append((L10n.t("Size"), Fmt.bytes(size))) }
        for t in info.tracks.prefix(32) {
            var parts = [codecName(t.codec)]
            if t.type == 1 && t.width > 0 {
                parts.append("\(t.width) × \(t.height)")
                if t.defaultDuration > 0 { parts.append(Fmt.fps(frameNanoseconds: t.defaultDuration)) }
            }
            if t.type == 2 {
                if t.sampleRate > 0 { parts.append(Fmt.hz(t.sampleRate)) }
                if t.channels > 0 { parts.append(L10n.f("%@ ch", "\(t.channels)")) }
            }
            if let l = t.language, l != "und" { parts.append(l) }
            if let n = t.name, !n.isEmpty { parts.append("“\(n)”") }
            rows.append(("\(t.kindName) \(t.number)", parts.joined(separator: " · ")))
        }
        if info.chapters > 0 { rows.append((L10n.t("Chapters"), "\(info.chapters)")) }
        if !info.attachments.isEmpty {
            rows.append((L10n.t("Attachments"), info.attachments.prefix(8).map { "\($0.name) (\($0.mime))" }.joined(separator: ", ")))
        }
        if let app = info.writingApp ?? info.muxingApp { rows.append((L10n.t("Written by"), app)) }
        if let date = info.dateUTC { rows.append((L10n.t("Date"), ISO8601DateFormatter().string(from: date))) }
        page.rows(rows)
        var seenTags = Set<String>()
        let tags = info.tags.filter { $0.0.uppercased() != "DURATION" && seenTags.insert($0.0 + "\u{0}" + $0.1).inserted }
        if !tags.isEmpty {
            page.section(L10n.t("Tags"))
            page.rows(tags.prefix(40).map { ($0.0, String($0.1.prefix(300))) })
        }
        if !playable {
            page.note(L10n.t("WebKit cannot play the codecs in this file, so only the details are shown."))
        }
        if let player {
            let guardView = StopOnRemoveView()
            guardView.onRemove = { [weak player] in MainActor.assumeIsolated { player?.stop() } }
            page.add(guardView, height: 1)
        }
        return (page, player)
    }

    /// The cover attachment; without one a facts card (codec, size, frame rate, duration, audio) until
    /// first-frame thumbnails exist (M5b): Quick Look never falls back to the system after a decline.
    static func thumbnail(input: ThumbnailInput) throws -> ThumbnailDrawing? {
        let info = try MatroskaInfo.read(url: input.url)
        if let cover = info.cover, let data = cover.data,
           let drawing = MediaThumbnails.embeddedImage(data, maximumSize: input.maximumSize, scale: input.scale) { return drawing }
        let lines = thumbnailFacts(info)
        guard !lines.isEmpty else { return nil }
        let title = info.title.flatMap { $0.isEmpty ? nil : $0 } ?? input.url.deletingPathExtension().lastPathComponent
        return ThumbnailCanvas.factsCard(title: title, lines: lines, badge: input.url.pathExtension.uppercased(), maximumSize: input.maximumSize)
    }

    /// The facts card's lines: up to three video/audio tracks (video first), then the duration; empty
    /// when the file has neither (the thumbnail declines).
    static func thumbnailFacts(_ info: MatroskaInfo) -> [String] {
        let tracks = info.tracks.filter { $0.type == 1 || $0.type == 2 }
        guard !tracks.isEmpty else { return [] }
        var lines: [String] = []
        for t in tracks.sorted(by: { $0.type < $1.type }).prefix(3) {
            var parts = [codecName(t.codec)]
            if t.type == 1 && t.width > 0 {
                parts.append("\(t.width)×\(t.height)")
                if t.defaultDuration > 0 { parts.append(Fmt.fps(frameNanoseconds: t.defaultDuration)) }
            }
            if t.type == 2 && t.sampleRate > 0 { parts.append(Fmt.hz(t.sampleRate)) }
            lines.append(parts.joined(separator: " · "))
        }
        if let d = info.duration { lines.append(Fmt.duration(d)) }
        return lines
    }
}
