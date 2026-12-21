import Foundation

/// A tiny synthetic sample for thumbnail tests.
struct Sample {
    let name: String
    func greet() -> String { "Merhaba, \(name)!" }
}

let s = Sample(name: "Dikiz")
print(s.greet())
