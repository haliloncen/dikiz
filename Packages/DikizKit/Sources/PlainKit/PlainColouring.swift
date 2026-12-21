import AppKit
import Core
import Highlight
import RenderKit

/// Colour for the catch-all's text. The ONLY place PlainKit calls the Highlight module's public API
/// (`Highlight.CodeHighlighter`): if that API changes, adapt this file.
enum PlainColouring {
    /// Language id for the text, or nil for plain text (no grammar).
    static func languageID(fileName: String, text: String) -> String? {
        let path = NameRouting.grammarPath(for: fileName)
        let id = CodeHighlighter.languageID(forPath: path, content: String(text.prefix(512)))
        return (id == nil || id == "plaintext") ? nil : id
    }

    /// True when the text gets the code colours: a grammar exists, at most
    /// `Limits.textFullColourBytes`, no line above `Limits.longLineNoColour`.
    static func shouldColour(_ text: String, fileName: String) -> Bool {
        text.utf8.count <= Limits.textFullColourBytes
            && TextSniffer.longestLine(text) <= Limits.longLineNoColour
            && languageID(fileName: fileName, text: text) != nil
    }

    /// Colours with the Highlight grammar (callers decide with `shouldColour` first).
    static func codeColoured(_ text: String, fileName: String, fontSize: CGFloat, dark: Bool) -> NSAttributedString? {
        guard languageID(fileName: fileName, text: text) != nil else { return nil }
        return CodeHighlighter.attributed(text, path: NameRouting.grammarPath(for: fileName), fontSize: fontSize, dark: dark)
    }

    static func plain(_ text: String, fontSize: CGFloat) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: Theme.monospacedFont(size: fontSize), .foregroundColor: NSColor.textColor])
    }
}

/// Colour for ignore-pattern files, `.gitattributes` and `CODEOWNERS` (no grammar exists):
/// comments grey, negations (`!`) green, directory patterns (`/` at the end) blue, the
/// attributes/owners after the pattern purple. Dynamic system colours follow dark mode.
enum IgnoreColouring {
    static func attributed(_ text: String, fontSize: CGFloat) -> NSAttributedString {
        let font = Theme.monospacedFont(size: fontSize)
        let out = NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.textColor])
        let ns = text as NSString
        var location = 0
        while location < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            var content = lineRange
            while content.length > 0 {
                let c = ns.character(at: content.location + content.length - 1)
                if c == 10 || c == 13 { content.length -= 1 } else { break }
            }
            var start = content.location
            while start < NSMaxRange(content), ns.character(at: start) == 32 || ns.character(at: start) == 9 { start += 1 }
            if start < NSMaxRange(content) {
                let first = ns.character(at: start)
                if first == 35 { // #
                    out.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: content)
                } else {
                    // Pattern = first field; the rest = attributes (gitattributes) or owners (CODEOWNERS).
                    var end = start
                    while end < NSMaxRange(content), ns.character(at: end) != 32, ns.character(at: end) != 9 { end += 1 }
                    let pattern = NSRange(location: start, length: end - start)
                    if first == 33 { // !
                        out.addAttribute(.foregroundColor, value: NSColor.systemGreen, range: pattern)
                    } else if end > start, ns.character(at: end - 1) == 47 { // trailing /
                        out.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: pattern)
                    }
                    if end < NSMaxRange(content) {
                        out.addAttribute(.foregroundColor, value: NSColor.systemPurple,
                                         range: NSRange(location: end, length: NSMaxRange(content) - end))
                    }
                }
            }
            if lineRange.length == 0 { break }
            location = NSMaxRange(lineRange)
        }
        return out
    }
}
