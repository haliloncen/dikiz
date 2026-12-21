import AppKit
import Core
import os
import WebKit

/// The ONLY way extensions create a WKWebView (Markdown, Diagram, MHTML, WebM, ...).
/// - non-persistent data store, no external loads: a content rule list blocks every
///   http(s)/ws(s)/ftp/file request; pages must inline everything (data: URLs) and use
///   `loadHTMLString(_:baseURL: nil)`; documents also carry CSP `default-src 'none'`.
/// - The appex needs `com.apple.security.network.client` only so WebKit can launch its
///   WebContent/GPU helper processes (measured on macOS 27.3); nothing is ever fetched.
@MainActor
public enum WebPage {
    /// One rule per scheme: WebKit rejects a list whose regular expression has an alternation
    /// ("Disjunctions are not supported yet"), and then nothing at all is blocked.
    nonisolated public static func blockRules(allowingBlobs: Bool = false) -> String {
        let schemes = ["https?", "wss?", "ftp", "file"] + (allowingBlobs ? [] : ["blob"])
        return "[" + schemes.map { #"{"trigger":{"url-filter":"^\#($0):"},"action":{"type":"block"}}"# }.joined(separator: ",") + "]"
    }

    private static var compiled: [Bool: WKContentRuleList] = [:]
    private static let logger = Logger(subsystem: Brand.logSubsystem, category: "web")

    /// The compiled block list; nil (and an error in the log) when WebKit refuses it. A page that
    /// must not be shown without the list checks this first.
    public static func ruleList(allowingBlobs: Bool = false) async -> WKContentRuleList? {
        if let list = compiled[allowingBlobs] { return list }
        do {
            // Compiled into the temporary folder, not WebKit's data folder.
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dikiz-web-rules", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            compiled[allowingBlobs] = try await WKContentRuleListStore(url: folder)?.compileContentRuleList(
                forIdentifier: allowingBlobs ? "dikiz-block-network" : "dikiz-block-all",
                encodedContentRuleList: blockRules(allowingBlobs: allowingBlobs))
        } catch {
            logger.error("content rules failed to compile: \(String(describing: error), privacy: .public)")
        }
        return compiled[allowingBlobs]
    }

    /// Configuration with the block list installed.
    public static func configuration(allowingBlobs: Bool = false) async -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.suppressesIncrementalRendering = true
        if let list = await ruleList(allowingBlobs: allowingBlobs) { config.userContentController.add(list) }
        return config
    }

    /// A WKWebView ready for `loadHTMLString(html, baseURL: nil)`. `allowingBlobs`: the page plays
    /// media from a Blob URL it made itself.
    public static func makeWebView(frame: NSRect = NSRect(x: 0, y: 0, width: 800, height: 600), allowingBlobs: Bool = false) async -> WKWebView {
        let web = WKWebView(frame: frame, configuration: await configuration(allowingBlobs: allowingBlobs))
        web.setValue(false, forKey: "drawsBackground")
        return web
    }

    /// Content-Security-Policy every generated document must carry.
    nonisolated public static let csp = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; script-src 'unsafe-inline'"
}
