import Foundation

/// Errors an extension returns to Quick Look. Returning an error makes the system fall back
/// (generic preview / plain icon), which is the right answer for "not ours".
public enum DikizError: Error, CustomStringConvertible {
    case declined(String)
    case disabledInSettings(Appex)
    case unsupported(String)

    public var description: String {
        switch self {
        case .declined(let why): return "declined: \(why)"
        case .disabledInSettings(let appex): return "\(appex.rawValue) is disabled in settings"
        case .unsupported(let what): return "unsupported: \(what)"
        }
    }
}
