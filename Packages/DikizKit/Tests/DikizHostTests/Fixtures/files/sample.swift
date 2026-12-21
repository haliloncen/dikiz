import Foundation

/// Synthetic fixture for the host app tests.
struct Greeter {
    let name: String
    func greet() -> String { "Merhaba, \(name)!" }
}
