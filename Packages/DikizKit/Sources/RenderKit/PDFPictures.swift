import Core
import CoreGraphics
import Foundation

/// Pictures inside a PDF page. Core Graphics unpacks Flate and JPEG 2000 pictures as a whole, 4 bytes per pixel, so a
/// page with a very large one is not drawn. JPEG, fax and 1-bit pictures are read in strips.
public enum PDFPictures {
    /// Objects looked at (pictures and forms, those inside forms too), and how deep forms are followed.
    static let maxObjects = 20_000, maxNesting = 8

    /// True when no picture of the page has more than `maxPixels` pixels to unpack.
    public static func fit(_ page: CGPDFPage, maxPixels: Int = Limits.pdfPictureMaxPixels) -> Bool {
        guard let start = page.dictionary else { return true }
        // Resources may be inherited from the page tree.
        var node: CGPDFDictionaryRef? = start
        for _ in 0..<32 {
            guard let current = node else { return true }
            if let resources = dictionary(current, "Resources") {
                var left = maxObjects
                return fit(resources, maxPixels: maxPixels, depth: 0, left: &left)
            }
            node = dictionary(current, "Parent")
        }
        return true
    }

    private static func fit(_ resources: CGPDFDictionaryRef, maxPixels: Int, depth: Int, left: inout Int) -> Bool {
        guard let objects = dictionary(resources, "XObject") else { return true }
        var streams: [CGPDFStreamRef] = []
        let room = left
        CGPDFDictionaryApplyBlock(objects, { _, object, _ in
            var stream: CGPDFStreamRef?
            if CGPDFObjectGetValue(object, .stream, &stream), let stream { streams.append(stream) }
            return streams.count < room
        }, nil)
        left -= streams.count
        for stream in streams {
            guard let info = CGPDFStreamGetDictionary(stream) else { continue }
            if name(info, "Subtype") == "Form" {
                guard depth < maxNesting, left > 0, let inner = dictionary(info, "Resources") else { continue }
                if !fit(inner, maxPixels: maxPixels, depth: depth + 1, left: &left) { return false }
                continue
            }
            var mask: CGPDFStreamRef?
            if CGPDFDictionaryGetStream(info, "SMask", &mask), let mask, let maskInfo = CGPDFStreamGetDictionary(mask),
               unpackedPixels(maskInfo) > maxPixels { return false }
            if unpackedPixels(info) > maxPixels { return false }
        }
        return true
    }

    private static func unpackedPixels(_ picture: CGPDFDictionaryRef) -> Int {
        var width = 0, height = 0, bits = 8
        guard CGPDFDictionaryGetInteger(picture, "Width", &width), CGPDFDictionaryGetInteger(picture, "Height", &height),
              width > 0, height > 0 else { return 0 }
        if CGPDFDictionaryGetInteger(picture, "BitsPerComponent", &bits), bits == 1 { return 0 }
        if ["DCTDecode", "CCITTFaxDecode", "JBIG2Decode"].contains(lastFilter(picture)) { return 0 }
        return SourcePicture.size(width, height)
    }

    private static func lastFilter(_ picture: CGPDFDictionaryRef) -> String {
        if let one = name(picture, "Filter") { return one }
        var list: CGPDFArrayRef?, last: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetArray(picture, "Filter", &list), let list, CGPDFArrayGetCount(list) > 0,
              CGPDFArrayGetName(list, CGPDFArrayGetCount(list) - 1, &last), let last else { return "" }
        return String(cString: last)
    }

    private static func dictionary(_ from: CGPDFDictionaryRef, _ key: String) -> CGPDFDictionaryRef? {
        var value: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(from, key, &value) ? value : nil
    }

    private static func name(_ from: CGPDFDictionaryRef, _ key: String) -> String? {
        var value: UnsafePointer<CChar>?
        return CGPDFDictionaryGetName(from, key, &value) ? value.map { String(cString: $0) } : nil
    }
}
