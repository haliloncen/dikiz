import AppKit
import Foundation
import Highlight

/// Coloured code for fenced blocks and notebook cells, through the Highlight module's public API
/// (`Highlight.CodeHighlighter`). If that API changes, only this file needs to follow.
///
/// HTML output carries both theme colours per token (`--l` light, `--d` dark) so one page
/// works in either appearance; the page CSS picks the variable.
public enum CodeColoring {
    /// Blocks larger than this are shown uncoloured.
    /// Per document: code beyond these is shown uncoloured.
    static let maxBlocksPerDocument = 300
    static let maxBytesPerDocument = 384 * 1024
    public static let maxBlockBytes = 128 * 1024
    /// Lines longer than this disable colouring for the block (minified code).
    public static let maxLineLength = 4_000

    /// Fence label -> file extension SwiftHighlight knows.
    static let aliases: [String: String] = [
        "python": "py", "py3": "py", "python3": "py", "ipython": "py", "ipython3": "py",
        "javascript": "js", "node": "js", "jsx": "jsx", "typescript": "ts", "tsx": "tsx",
        "shell": "sh", "bash": "sh", "zsh": "sh", "console": "sh", "shellsession": "sh", "fish": "sh",
        "ruby": "rb", "rust": "rs", "golang": "go", "kotlin": "kt", "csharp": "cs", "c#": "cs",
        "cpp": "cpp", "c++": "cpp", "objective-c": "m", "objc": "m", "objectivec": "m",
        "yml": "yaml", "markdown": "md", "html": "html", "xml": "xml", "svg": "xml",
        "dockerfile": "dockerfile", "docker": "dockerfile", "makefile": "mk", "make": "mk",
        "perl": "pl", "haskell": "hs", "elixir": "ex", "erlang": "erl", "clojure": "clj",
        "scala": "scala", "dart": "dart", "lua": "lua", "php": "php", "r": "r", "julia": "jl",
        "powershell": "ps1", "ps": "ps1", "sql": "sql", "postgresql": "sql", "mysql": "sql",
        "gdscript": "gd", "glsl": "glsl", "hlsl": "hlsl", "toml": "toml", "ini": "ini",
        "json": "json", "jsonc": "json", "json5": "json", "diff": "diff", "patch": "diff",
        "swift": "swift", "java": "java", "c": "c", "h": "h", "css": "css", "scss": "scss",
        "less": "less", "graphql": "graphql", "proto": "proto", "protobuf": "proto",
        "vue": "vue", "svelte": "svelte", "astro": "astro", "zig": "zig", "nim": "nim",
        "ocaml": "ml", "fsharp": "fs", "terraform": "tf", "hcl": "hcl", "nix": "nix",
    ]

    /// Normalises a fence info string ("{r label, echo=FALSE}", "python title=x") to a label.
    public static func label(fromInfo info: String) -> String {
        let trimmed = info.trimmingCharacters(in: .whitespaces)
        let first = trimmed.split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" }).first.map(String.init) ?? ""
        return first.trimmingCharacters(in: CharacterSet(charactersIn: "{}.")).lowercased()
    }

    /// Pseudo path for the highlighter's language detection.
    public static func path(forLabel label: String) -> String? {
        guard !label.isEmpty, label.count <= 32 else { return nil }
        if label == "dockerfile" || label == "docker" { return "Dockerfile" }
        if label == "makefile" || label == "make" { return "Makefile" }
        let ext = aliases[label] ?? label
        guard ext.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == "_" }) else { return nil }
        return "code.\(ext)"
    }

    static func colourable(_ code: String) -> Bool {
        guard code.utf8.count <= maxBlockBytes else { return false }
        var run = 0
        for u in code.utf8 {
            if u == 10 { run = 0 } else { run += 1; if run > maxLineLength { return false } }
        }
        return true
    }

    /// Coloured HTML (escaped text with spans), or plain escaped text when the language is
    /// unknown or the block is too large.
    public static func html(code: String, label: String) -> String {
        guard let path = path(forLabel: label), colourable(code) else { return HTMLText.escape(code) }
        guard isKnown(path) else { return HTMLText.escape(code) }
        let light = CodeHighlighter.attributed(code, path: path, fontSize: 12, dark: false)
        let dark = CodeHighlighter.attributed(code, path: path, fontSize: 12, dark: true)
        guard light.length == (code as NSString).length else { return HTMLText.escape(code) }
        let ns = light.string as NSString
        var out = ""
        out.reserveCapacity(code.utf8.count * 2)
        let darkLength = dark.length
        light.enumerateAttributes(in: NSRange(location: 0, length: light.length)) { attrs, range, _ in
            let text = HTMLText.escape(ns.substring(with: range))
            let lc = (attrs[.foregroundColor] as? NSColor).flatMap(hex)
            var dc: String?
            if range.location < darkLength {
                dc = (dark.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor).flatMap(hex)
            }
            var style = ""
            if let lc { style += "--l:\(lc);" }
            if let dc { style += "--d:\(dc);" }
            if let font = attrs[.font] as? NSFont {
                let traits = font.fontDescriptor.symbolicTraits
                if traits.contains(.bold) { style += "font-weight:600;" }
                if traits.contains(.italic) { style += "font-style:italic;" }
            }
            if style.isEmpty || (lc == nil && dc == nil && !style.contains("font")) {
                out += text
            } else {
                out += "<span style=\"\(style)\">\(text)</span>"
            }
        }
        return out
    }

    /// Light-theme attributed code for thumbnails (CoreText attributes), or nil when the
    /// language is unknown.
    public static func attributed(code: String, label: String, fontSize: CGFloat) -> NSAttributedString? {
        guard let path = path(forLabel: label), colourable(code), isKnown(path) else { return nil }
        return CodeHighlighter.attributed(code, path: path, fontSize: fontSize, dark: false)
    }

    /// True when the highlighter has a grammar for the pseudo path (not plain text).
    static func isKnown(_ path: String) -> Bool {
        guard let id = CodeHighlighter.languageID(forPath: path) else { return false }
        return id != "plaintext" && id != "text"
    }

    static func hex(_ color: NSColor) -> String? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        let r = Int((c.redComponent * 255).rounded()), g = Int((c.greenComponent * 255).rounded()), b = Int((c.blueComponent * 255).rounded())
        return String(format: "#%02x%02x%02x", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
    }
}
