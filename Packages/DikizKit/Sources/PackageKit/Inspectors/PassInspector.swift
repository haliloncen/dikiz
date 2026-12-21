import AppKit
import ContainerCore
import CoreImage
import CoreText
import Core
import Foundation

/// Wallet passes (.pkpass, zip or directory): pass.json, images, signer, and a drawn card.
enum PassInspector {
    struct Field { var label: String; var value: String }

    struct Pass {
        var style = "generic"
        var background = CGColor(red: 0.2, green: 0.2, blue: 0.22, alpha: 1)
        var foreground = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        var label = CGColor(red: 0.85, green: 0.85, blue: 0.85, alpha: 1)
        var organisation = ""
        var description = ""
        var logoText = ""
        var passType = ""
        var serial = ""
        var team = ""
        var relevantDate: String?
        var expiration: String?
        var transit: String?
        var header: [Field] = [], primary: [Field] = [], secondary: [Field] = [], auxiliary: [Field] = [], back: [Field] = []
        var barcodeFormat: String?
        var barcodeMessage: String?
        var barcodeAlt: String?
        var images: [String: CGImage] = [:]
        var imageNames: [String] = []
    }

    /// Reads a member of the pass (zip entry or file in the bundle directory).
    struct Source {
        let names: [String]
        let read: (String) -> Data?

        static func open(_ url: URL) throws -> Source {
            if FileReading.isDirectory(url) {
                let fm = FileManager.default
                var names = (try? fm.contentsOfDirectory(atPath: url.path)) ?? []
                for dir in names.filter({ $0.hasSuffix(".lproj") }).sorted().prefix(100) {
                    names += ((try? fm.contentsOfDirectory(atPath: url.appendingPathComponent(dir).path)) ?? []).map { "\(dir)/\($0)" }
                }
                let known = Set(names)                  // only listed members: no "..", no deeper paths
                return Source(names: names) { n in
                    guard known.contains(n) else { return nil }
                    return try? FileWindow(url.appendingPathComponent(n)).head(8 * 1024 * 1024)
                }
            }
            let zip = try ZipArchive(url: url)
            return Source(names: zip.entries.map(\.name)) { n in
                zip.entry(named: n).flatMap { try? zip.data(for: $0, maxBytes: 8 * 1024 * 1024) }
            }
        }

        /// Language folders, best first: the user's languages, English, then whatever there is.
        var localisations: [String] {
            let dirs = Set(names.compactMap { n in n.range(of: ".lproj/").map { String(n[..<$0.lowerBound]) } }).filter { !$0.contains("/") }
            func match(_ tag: String) -> String? {
                let t = tag.replacingOccurrences(of: "_", with: "-").lowercased()
                return dirs.first { $0.replacingOccurrences(of: "_", with: "-").lowercased() == t }
            }
            let wanted = (Loc.forcedLanguage.map { [$0] } ?? Locale.preferredLanguages) + ["en"]
            var out: [String] = []
            for tag in wanted {          // "zh-Hans-CN" -> "zh-Hans" -> "zh"
                var parts = tag.split(separator: "-")
                while !parts.isEmpty { if let d = match(parts.joined(separator: "-")) { out.append(d) }; parts.removeLast() }
            }
            return (out + dirs.sorted()).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        }
    }

    /// `.strings` file (UTF-8 or UTF-16, old-style or XML plist).
    static func strings(_ d: Data) -> [String: String] {
        var data = d
        let b = [UInt8](d.prefix(2))
        if b == [0xFF, 0xFE] || b == [0xFE, 0xFF] || b.contains(0) {
            let encoding: String.Encoding = b.first == 0 ? .utf16BigEndian : b == [0xFF, 0xFE] || b == [0xFE, 0xFF] ? .utf16 : .utf16LittleEndian
            data = String(data: d, encoding: encoding).map { Data($0.utf8) } ?? d
        }
        return (Plist.dict(data) ?? [:]).compactMapValues { $0 as? String }
    }

    static func load(_ url: URL) throws -> (Pass, Source) {
        let src = try Source.open(url)
        guard let d = src.read("pass.json"), let json = try JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            throw ParseError.invalid("pkpass without pass.json")
        }
        var p = Pass()
        // One language only, like Wallet: mixing two would be worse than a raw key.
        let languages = src.localisations
        let table = languages.lazy.compactMap { src.read("\($0).lproj/pass.strings") }.first.map(strings) ?? [:]
        func localised(_ s: String) -> String { table[s] ?? s }
        func str(_ k: String) -> String? { (json[k] as? String).map { Fmt.clean($0) } }
        p.organisation = str("organizationName").map(localised) ?? ""
        p.description = Fmt.clean(localised(json["description"] as? String ?? ""))
        p.logoText = Fmt.clean(localised(json["logoText"] as? String ?? ""))
        p.passType = str("passTypeIdentifier") ?? ""
        p.serial = str("serialNumber") ?? ""
        p.team = str("teamIdentifier") ?? ""
        p.relevantDate = str("relevantDate")
        p.expiration = str("expirationDate")
        if let c = str("backgroundColor").flatMap(color) { p.background = c }
        if let c = str("foregroundColor").flatMap(color) { p.foreground = c }
        if let c = str("labelColor").flatMap(color) { p.label = c }
        for style in ["boardingPass", "coupon", "eventTicket", "storeCard", "generic"] {
            guard let s = json[style] as? [String: Any] else { continue }
            p.style = style
            p.transit = s["transitType"] as? String
            func fields(_ k: String) -> [Field] {
                (s[k] as? [[String: Any]] ?? []).prefix(16).map { f in
                    let v = formatted(f) ?? f["value"].map { ($0 as? String).map(localised) ?? Plist.summary($0) } ?? ""
                    return Field(label: Fmt.clean(localised((f["label"] as? String) ?? "")), value: Fmt.clean(v))
                }
            }
            p.header = fields("headerFields"); p.primary = fields("primaryFields"); p.secondary = fields("secondaryFields")
            p.auxiliary = fields("auxiliaryFields"); p.back = fields("backFields")
            break
        }
        let codes = (json["barcodes"] as? [[String: Any]]) ?? (json["barcode"] as? [String: Any]).map { [$0] } ?? []
        if let b = codes.first {
            p.barcodeFormat = (b["format"] as? String)?.replacingOccurrences(of: "PKBarcodeFormat", with: "")
            p.barcodeMessage = b["message"] as? String
            p.barcodeAlt = (b["altText"] as? String).map { Fmt.clean(localised($0)) }
        }
        p.imageNames = src.names.filter { $0.lowercased().hasSuffix(".png") }.sorted()
        let available = Set(src.names)
        for base in ["logo", "strip", "thumbnail", "icon", "background", "footer"] {
            let candidates = (languages.prefix(1).map { "\($0).lproj/" } + [""] + languages.dropFirst().map { "\($0).lproj/" })
                .flatMap { dir in ["@3x.png", "@2x.png", ".png"].map { dir + base + $0 } }.filter(available.contains)
            for name in candidates {
                if let d = src.read(name), let img = Images.decode(d, maxPixel: 800) { p.images[base] = img; break }
            }
        }
        return (p, src)
    }

    // MARK: Field values

    static var locale: Locale { Loc.forcedLanguage.map { Locale(identifier: $0 == "en" ? "en_US" : $0) } ?? .current }

    /// Dates, amounts and numbers as Wallet shows them; nil when the field asks for no format.
    static func formatted(_ f: [String: Any]) -> String? {
        if let raw = f["value"] as? String, f["dateStyle"] != nil || f["timeStyle"] != nil, let (date, zone) = date(raw) {
            func style(_ k: String) -> DateFormatter.Style {
                let names: [String: DateFormatter.Style] = ["PKDateStyleShort": .short, "PKDateStyleMedium": .medium, "PKDateStyleLong": .long, "PKDateStyleFull": .full]
                return (f[k] as? String).flatMap { names[$0] } ?? .none
            }
            let out = DateFormatter()
            out.locale = locale
            out.dateStyle = style("dateStyle")
            out.timeStyle = style("timeStyle")
            if out.dateStyle == .none, out.timeStyle == .none { return nil }
            // A boarding time is meant in the airport's time zone.
            if (f["ignoresTimeZone"] as? Bool) == true, let zone { out.timeZone = zone }
            return out.string(from: date)
        }
        guard let n = (f["value"] as? NSNumber) ?? (f["value"] as? String).flatMap(Double.init).map(NSNumber.init(value:)), n.doubleValue.isFinite else { return nil }
        let out = NumberFormatter()
        out.locale = locale
        if let code = f["currencyCode"] as? String, code.count == 3 {
            out.numberStyle = .currency
            out.currencyCode = code
        } else if let style = (f["numberStyle"] as? String).flatMap({ ["PKNumberStyleDecimal": .decimal, "PKNumberStylePercent": .percent,
                                                                       "PKNumberStyleScientific": .scientific, "PKNumberStyleSpellOut": NumberFormatter.Style.spellOut][$0] }) {
            out.numberStyle = style
        } else { return nil }
        return out.string(from: n)
    }

    /// W3C date ("2026-12-24T10:00-08:00", seconds optional) and the zone written in it.
    static func date(_ s: String) -> (Date, TimeZone?)? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mmXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", "yyyy-MM-dd"] {
            f.dateFormat = format
            guard let d = f.date(from: s) else { continue }
            var zone: TimeZone?
            if s.hasSuffix("Z") { zone = TimeZone(secondsFromGMT: 0) } else if let sign = s.lastIndex(where: { $0 == "+" || $0 == "-" }), s.contains("T") {
                let p = s[sign...].dropFirst().split(separator: ":").compactMap { Int($0) }
                if p.count == 2, p[0] < 24, p[1] < 60 { zone = TimeZone(secondsFromGMT: (p[0] * 60 + p[1]) * 60 * (s[sign] == "-" ? -1 : 1)) }
            }
            return (d, zone)
        }
        return nil
    }

    static func color(_ s: String) -> CGColor? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        if t.hasPrefix("rgb("), t.hasSuffix(")") {
            let parts = t.dropFirst(4).dropLast().split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 3 else { return nil }
            return CGColor(red: parts[0] / 255, green: parts[1] / 255, blue: parts[2] / 255, alpha: 1)
        }
        if t.hasPrefix("#"), t.count == 7, let v = UInt32(t.dropFirst(), radix: 16) {
            return CGColor(red: CGFloat(v >> 16) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
        return nil
    }

    static let styleNames = ["boardingPass": "Boarding pass", "coupon": "Coupon", "eventTicket": "Event ticket",
                             "storeCard": "Store card", "generic": "Generic"]

    static func inspect(url: URL) throws -> Inspection {
        let (p, src) = try load(url)
        var rep = Report(kind: L("Wallet pass"), title: p.description.isEmpty ? (p.logoText.isEmpty ? url.lastPathComponent : p.logoText) : p.description,
                         subtitle: [p.organisation, L(styleNames[p.style] ?? p.style)].filter { !$0.isEmpty }.joined(separator: " · "))
        var s = Report.Section(L("Summary"))
        s.rows = [.init(L("Style"), L(styleNames[p.style] ?? p.style)), .init(L("Organisation"), p.organisation),
                  .init(L("Pass type"), p.passType), .init(L("Serial number"), p.serial), .init(L("Team"), p.team)]
        if let d = p.relevantDate { s.rows.append(.init(L("Relevant date"), d)) }
        if let d = p.expiration { s.rows.append(.init(L("Expires"), d)) }
        if let f = p.barcodeFormat { s.rows.append(.init(L("Barcode"), [f, p.barcodeAlt].compactMap { $0 }.joined(separator: " · "))) }
        rep.add(s)
        func rows(_ f: [Field]) -> [Report.Row] { f.map { .init($0.label.isEmpty ? "-" : $0.label, $0.value) } }
        rep.add(Report.Section(L("Fields"), rows: rows(p.header + p.primary + p.secondary + p.auxiliary)))
        rep.add(Report.Section(L("Back of pass"), rows: rows(p.back)))
        rep.add(Report.Section(L("Images"), items: p.imageNames))
        // Signer: PKCS#7 detached signature over manifest.json.
        if let sig = src.read("signature") {
            let signer = CMSInfo.decode(sig, detached: src.read("manifest.json"))?.signer
            rep.add(Report.Section(L("Signature"), rows: [.init(L("Signed by"), signer?.line ?? "CMS"),
                                                               .init(L("Signature check"), L("signer as stated in the file, not verified"))]))
        } else {
            rep.add(Report.Section(L("Signature"), rows: [.init(L("Signed by"), L("Not signed"))]))
        }
        return Inspection(report: rep, icon: p.images["icon"], hero: render(p, scale: 2))
    }

    // MARK: - Card drawing (shared by preview and thumbnail)

    static let cardSize = CGSize(width: 320, height: 420)

    static func render(_ p: Pass, scale: CGFloat) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int(cardSize.width * scale), height: Int(cardSize.height * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        draw(p, in: ctx, size: cardSize)
        return ctx.makeImage()
    }

    /// Draws the pass (origin bottom-left) into `size`.
    static func draw(_ p: Pass, in ctx: CGContext, size: CGSize) {
        let k = size.width / cardSize.width
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.scaleBy(x: k, y: k)
        let h = size.height / k, w = cardSize.width
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 12, cornerHeight: 12, transform: nil))
        ctx.clip()
        ctx.setFillColor(p.background)
        ctx.fill(rect)
        if let bg = p.images["background"] {
            ctx.saveGState(); ctx.setAlpha(0.5); ctx.draw(bg, in: rect); ctx.restoreGState()
        }
        var y = h - 14
        // Header: logo + logo text, header fields on the right.
        if let logo = p.images["logo"] {
            let lh: CGFloat = 32, lw = min(150, lh * CGFloat(logo.width) / CGFloat(max(1, logo.height)))
            ctx.draw(logo, in: CGRect(x: 14, y: y - lh, width: lw, height: lh))
            text(p.logoText, at: CGPoint(x: 14 + lw + 8, y: y - 21), size: 15, color: p.foreground, in: ctx, maxWidth: 110)
        } else {
            text(p.logoText.isEmpty ? p.organisation : p.logoText, at: CGPoint(x: 14, y: y - 21), size: 16, weight: .semibold, color: p.foreground, in: ctx, maxWidth: 180)
        }
        if let f = p.header.first {
            let lw = textWidth(f.label, size: 10), vw = textWidth(f.value, size: 17)
            text(f.label, at: CGPoint(x: w - 14 - lw, y: y - 10), size: 10, color: p.label, in: ctx, maxWidth: 90)
            text(f.value, at: CGPoint(x: w - 14 - vw, y: y - 29), size: 17, color: p.foreground, in: ctx, maxWidth: 100)
        }
        y -= 46
        // Strip image or primary fields.
        if p.style != "boardingPass", let strip = p.images["strip"] {     // Wallet ignores strip images on boarding passes
            let sh: CGFloat = 90
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: y - sh, width: w, height: sh))
            let ih = w * CGFloat(strip.height) / CGFloat(max(1, strip.width))
            ctx.draw(strip, in: CGRect(x: 0, y: y - sh / 2 - ih / 2, width: w, height: ih))
            ctx.restoreGState()
            if let f = p.primary.first { text(f.value, at: CGPoint(x: 14, y: y - 52), size: 30, weight: .light, color: p.foreground, in: ctx, maxWidth: w - 28) }
            y -= sh + 8
        } else if p.style == "boardingPass", p.primary.count >= 2 {
            let a = p.primary[0], b = p.primary[1]
            text(a.label, at: CGPoint(x: 14, y: y - 12), size: 10, color: p.label, in: ctx, maxWidth: 130)
            text(a.value, at: CGPoint(x: 14, y: y - 48), size: 36, weight: .light, color: p.foreground, in: ctx, maxWidth: 130)
            text(b.label, at: CGPoint(x: w - 14 - textWidth(b.label, size: 10), y: y - 12), size: 10, color: p.label, in: ctx, maxWidth: 130)
            text(b.value, at: CGPoint(x: w - 14 - textWidth(b.value, size: 36, weight: .light), y: y - 48), size: 36, weight: .light, color: p.foreground, in: ctx, maxWidth: 130)
            text("✈", at: CGPoint(x: w / 2 - 10, y: y - 42), size: 22, color: p.label, in: ctx, maxWidth: 40)
            y -= 62
        } else if let f = p.primary.first {
            text(f.label, at: CGPoint(x: 14, y: y - 12), size: 10, color: p.label, in: ctx, maxWidth: w - 28)
            text(f.value, at: CGPoint(x: 14, y: y - 40), size: 28, weight: .light, color: p.foreground, in: ctx, maxWidth: p.images["thumbnail"] == nil ? w - 28 : w - 110)
            if let thumb = p.images["thumbnail"] { ctx.draw(thumb, in: CGRect(x: w - 14 - 70, y: y - 72, width: 70, height: 70)) }
            y -= 56
        }
        for fields in [p.secondary, p.auxiliary] where !fields.isEmpty {
            let n = CGFloat(min(fields.count, 4))
            let colW = (w - 28) / n
            for (i, f) in fields.prefix(4).enumerated() {
                let x = 14 + CGFloat(i) * colW
                text(f.label, at: CGPoint(x: x, y: y - 12), size: 10, color: p.label, in: ctx, maxWidth: colW - 8)
                text(f.value, at: CGPoint(x: x, y: y - 30), size: 16, color: p.foreground, in: ctx, maxWidth: colW - 8)
            }
            y -= 42
        }
        // Barcode.
        if let msg = p.barcodeMessage, let image = barcode(p.barcodeFormat, message: msg) {
            let square = p.barcodeFormat == "QR" || p.barcodeFormat == "Aztec"
            let bw: CGFloat = square ? 120 : 240, bh: CGFloat = square ? 120 : 60
            let box = CGRect(x: (w - bw - 16) / 2, y: 14, width: bw + 16, height: bh + (p.barcodeAlt == nil ? 16 : 30))
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.addPath(CGPath(roundedRect: box, cornerWidth: 6, cornerHeight: 6, transform: nil))
            ctx.fillPath()
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: box.minX + 8, y: box.maxY - bh - 8, width: bw, height: bh))
            ctx.restoreGState()
            if let alt = p.barcodeAlt {
                let tw = textWidth(alt, size: 11)
                text(alt, at: CGPoint(x: box.midX - tw / 2, y: box.minY + 7), size: 11, color: CGColor(gray: 0, alpha: 1), in: ctx, maxWidth: box.width - 8)
            }
        }
    }

    static let barcodeContext = CIContext(options: [.useSoftwareRenderer: true])

    static func barcode(_ format: String?, message: String) -> CGImage? {
        let name = ["QR": "CIQRCodeGenerator", "Aztec": "CIAztecCodeGenerator", "PDF417": "CIPDF417BarcodeGenerator", "Code128": "CICode128BarcodeGenerator"][format ?? ""]
        guard let name, message.utf8.count < 4096, let filter = CIFilter(name: name) else { return nil }
        filter.setValue(message.data(using: .isoLatin1) ?? Data(message.utf8), forKey: "inputMessage")
        guard let out = filter.outputImage, out.extent.width < 2000, out.extent.height < 2000 else { return nil }
        return barcodeContext.createCGImage(out, from: out.extent)
    }

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: size, weight: weight) }

    static func textWidth(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: font(size, weight)]).width
    }

    static func text(_ s: String, at p: CGPoint, size: CGFloat, weight: NSFont.Weight = .regular, color: CGColor, in ctx: CGContext, maxWidth: CGFloat) {
        guard !s.isEmpty else { return }
        let attr = NSAttributedString(string: s, attributes: [.font: font(size, weight), .foregroundColor: NSColor(cgColor: color) ?? .white])
        let line = CTLineCreateWithAttributedString(attr)
        let token = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [.font: font(size, weight), .foregroundColor: NSColor(cgColor: color) ?? .white]))
        let fitted = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, token) ?? line
        ctx.textMatrix = .identity
        ctx.textPosition = p
        CTLineDraw(fitted, ctx)
    }
}
