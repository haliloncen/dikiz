import AppKit
import Foundation
import RenderKit

/// The app's asset catalog of the icon. The drawing itself is RenderKit's `AppIconArt` (the previews draw it in their
/// bar); `dikiz-host-tool icon` writes App/Assets.xcassets/AppIcon.appiconset from both.
extension AppIconArt {
    /// (file name, pixel size) of every slot in a macOS AppIcon.appiconset.
    public static let slots: [(name: String, size: String, scale: String, pixels: Int)] = [
        ("icon_16x16.png", "16x16", "1x", 16), ("icon_16x16@2x.png", "16x16", "2x", 32),
        ("icon_32x32.png", "32x32", "1x", 32), ("icon_32x32@2x.png", "32x32", "2x", 64),
        ("icon_128x128.png", "128x128", "1x", 128), ("icon_128x128@2x.png", "128x128", "2x", 256),
        ("icon_256x256.png", "256x256", "1x", 256), ("icon_256x256@2x.png", "256x256", "2x", 512),
        ("icon_512x512.png", "512x512", "1x", 512), ("icon_512x512@2x.png", "512x512", "2x", 1024),
    ]

    public static func contentsJSON() -> String {
        var images: [String] = []
        for s in slots {
            images.append("""
                {
                  "filename" : "\(s.name)",
                  "idiom" : "mac",
                  "scale" : "\(s.scale)",
                  "size" : "\(s.size)"
                }
            """)
        }
        return "{\n  \"images\" : [\n" + images.joined(separator: ",\n") + "\n  ],\n  \"info\" : {\n    \"author\" : \"xcode\",\n    \"version\" : 1\n  }\n}\n"
    }

    /// Mean per-channel difference of two PNGs (nil when the sizes differ).
    public static func difference(_ a: Data, _ b: Data) -> Double? { Golden.imageDifference(a, b) }
}
