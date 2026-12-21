import Core
import Foundation
import QuickLookThumbnailing
import RenderKit
import TypeCatalog

/// Base class for every thumbnail appex (principal class `$(PRODUCT_MODULE_NAME).ThumbnailProvider`).
/// The subclass overrides `appex` and `drawing(for:entry:)`. Returning nil declines the request
/// (the system keeps its icon). Always answers with `QLThumbnailReply(contextSize:drawing:)`.
open class DikizThumbnailProvider: QLThumbnailProvider {
    open var appex: Appex { fatalError("override appex") }

    open func drawing(for input: ThumbnailInput, entry: CatalogEntry?) throws -> ThumbnailDrawing? {
        nil
    }

    public lazy var log = DikizLog(appex: appex)

    open override func provideThumbnail(for request: QLFileThumbnailRequest,
                                        _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let url = request.fileURL
        let uti = DikizLog.contentTypeIdentifier(of: url)
        log.handled(appex, url: url, uti: uti)
        let settings = SharedSettings.load()
        let entry = Catalog.entry(for: url, contentType: uti)
        guard settings.isEnabled(appex, catalogFamily: entry?.family) else {
            log.logger.notice("DIKIZ-RESULT declined appex=\(self.appex.rawValue, privacy: .public) reason=disabled")
            handler(nil, DikizError.disabledInSettings(appex))
            return
        }
        let input = ThumbnailInput(url: url, maximumSize: request.maximumSize, scale: request.scale, contentType: uti)
        let started = Date()
        do {
            guard let d = try drawing(for: input, entry: entry) else {
                log.logger.notice("DIKIZ-RESULT declined appex=\(self.appex.rawValue, privacy: .public)")
                handler(nil, DikizError.declined("not handled"))
                return
            }
            // Measured on macOS 27.3: the context Quick Look passes is in PIXELS (contextSize x scale) with an
            // identity CTM. Hooks draw in points, so scale here once for every appex.
            let draw = d.draw, size = d.contextSize
            let reply = QLThumbnailReply(contextSize: size) { ctx in
                let sx = CGFloat(ctx.width) / max(size.width, 1)
                if sx > 1.01 && abs(ctx.ctm.a - 1) < 0.01 { ctx.scaleBy(x: sx, y: sx) }
                ctx.textMatrix = .identity
                return draw(ctx)
            }
            if let badge = d.badge { reply.extensionBadge = badge }
            log.logger.notice("DIKIZ-RESULT ok appex=\(self.appex.rawValue, privacy: .public) ms=\(Int(Date().timeIntervalSince(started) * 1000), privacy: .public)")
            handler(reply, nil)
        } catch DikizError.declined(let reason) {
            // A hook that must stop the fallback (secret content) declines by throwing.
            log.logger.notice("DIKIZ-RESULT declined appex=\(self.appex.rawValue, privacy: .public) reason=\(reason, privacy: .public)")
            handler(nil, DikizError.declined(reason))
        } catch {
            log.logger.notice("DIKIZ-RESULT error appex=\(self.appex.rawValue, privacy: .public) error=\(String(describing: error), privacy: .public)")
            handler(nil, error)
        }
    }
}
