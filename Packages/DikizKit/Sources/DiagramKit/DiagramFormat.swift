import Core
import Foundation

/// Which diagram family a file belongs to: by extension first, then by content for `.json`
/// and unknown names (Lottie/Excalidraw JSON, DOT text, gzip-ed SVG).
public enum DiagramFormat: String, CaseIterable, Sendable {
    case svg, svgz, drawio, excalidraw, graphviz, lottie, rive

    public static func detect(url: URL) -> DiagramFormat? {
        switch url.pathExtension.lowercased() {
        case "svg": return .svg
        case "svgz": return .svgz
        case "drawio", "dio": return .drawio
        case "excalidraw": return .excalidraw
        case "gv", "dot": return .graphviz
        case "lottie": return .lottie
        case "riv": return .rive
        default: break
        }
        guard let head = try? FileReading.prefix(of: url, maxBytes: 64 * 1024) else { return nil }
        return sniff(head)
    }

    public static func sniff(_ head: Data) -> DiagramFormat? {
        if head.starts(with: Array("RIVE".utf8)) { return .rive }
        if Inflate.isGzip(head) { return .svgz }
        if head.starts(with: [0x50, 0x4b, 0x03, 0x04]) { return nil }
        if LottieSupport.looksLikeLottie(head) { return .lottie }
        if Excalidraw.looksLikeExcalidraw(head) { return .excalidraw }
        let text = String(decoding: head.prefix(8192), as: UTF8.self)
        if text.contains("<mxfile") || text.contains("<mxGraphModel") { return .drawio }
        if SVGSupport.rootTag(in: head) != nil { return .svg }
        if DOTParser.looksLikeDOT(text) { return .graphviz }
        return nil
    }

    /// Badge for thumbnails (nil for images, like the system's image thumbnails).
    var badge: String? {
        switch self {
        case .svg, .svgz: return nil
        case .drawio: return "DRAWIO"
        case .excalidraw: return "EXCALIDRAW"
        case .graphviz: return "GV"
        case .lottie: return "LOTTIE"
        case .rive: return "RIV"
        }
    }

    var displayName: String {
        switch self {
        case .svg: return "SVG"
        case .svgz: return "SVGZ"
        case .drawio: return "draw.io"
        case .excalidraw: return "Excalidraw"
        case .graphviz: return "Graphviz"
        case .lottie: return "Lottie"
        case .rive: return "Rive"
        }
    }
}
