import Foundation

/// URL of a file in this test target's Fixtures folder.
func fixture(_ name: String) -> URL {
    Bundle.module.url(forResource: "Fixtures", withExtension: nil)!.appendingPathComponent(name)
}
