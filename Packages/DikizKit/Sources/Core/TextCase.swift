import Foundation

public extension String {
    /// Upper case for a header in the interface language. Turkish has its own case pairs (i/İ, ı/I):
    /// `uppercased()` uses the root rules and turns "Özelleştirici" into "ÖZELLEŞTIRICI". The rules
    /// follow the language the text is written in, never the region (`Locale.current`), so a Mac with
    /// a Turkish region and an English interface still writes "CUSTOMIZER", not "CUSTOMİZER".
    func uppercasedHeader(turkish: Bool) -> String {
        turkish ? uppercased(with: Locale(identifier: "tr")) : uppercased()
    }

    /// `uppercasedHeader` with names that are no words of the interface language (brands such as
    /// "PostScript") upper-cased by the root rules: a Turkish header reads "POSTSCRIPT (İLK SATIRLAR)",
    /// not "POSTSCRİPT (İLK SATIRLAR)". Names are matched as written.
    func uppercasedHeader(turkish: Bool, keeping names: [String]) -> String {
        guard turkish, !names.isEmpty else { return uppercasedHeader(turkish: turkish) }
        var out = "", rest = self[...]
        while let hit = names.compactMap({ $0.isEmpty ? nil : rest.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
            out += String(rest[..<hit.lowerBound]).uppercasedHeader(turkish: true) + rest[hit].uppercased()
            rest = rest[hit.upperBound...]
        }
        return out + String(rest).uppercasedHeader(turkish: true)
    }

    /// The first letter in upper case (`uppercasedHeader` rules), the rest unchanged.
    func capitalisedFirst(turkish: Bool) -> String {
        guard let first else { return self }
        return String(first).uppercasedHeader(turkish: turkish) + dropFirst()
    }
}
