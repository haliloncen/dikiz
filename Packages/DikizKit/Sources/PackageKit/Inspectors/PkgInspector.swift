import Foundation
import SecretSniff

/// macOS installer packages: flat (xar) product/component packages and old bundle packages.
enum PkgInspector {
    static let maxComponents = 64
    static let maxScripts = 24

    static func inspect(url: URL) throws -> Inspection {
        let xar = try XarArchive(url: url)
        let name = url.lastPathComponent
        var rep = Report(kind: L("macOS installer package"), title: name)
        /// Contents of a member that is there; a failure is reported, never swallowed.
        func member<T>(_ e: XarArchive.Entry, maxBytes: Int, _ parse: (Data) throws -> T) -> T? {
            do { return try parse(try xar.data(e, maxBytes: maxBytes)) } catch {
                rep.partial(L("A part of the package could not be decoded."), detail: "\(e.path): \(error)")
                return nil
            }
        }
        // Distribution (product archive) or a lone component.
        var distribution: XMLNode?
        if let e = xar.entry("Distribution") { distribution = member(e, maxBytes: 4 * 1024 * 1024) { try XMLNode.parse($0) } }
        let infoEntries = xar.entries.filter { $0.path == "PackageInfo" || $0.path.hasSuffix("/PackageInfo") }
        if infoEntries.count > maxComponents { rep.partial(L("The list is cut off."), detail: "\(maxComponents) / \(infoEntries.count)") }
        let componentInfos: [(String, XMLNode)] = infoEntries.prefix(maxComponents)
            .compactMap { e in
                guard let x = member(e, maxBytes: 1024 * 1024, { try XMLNode.parse($0) }) else { return nil }
                let prefix = e.path == "PackageInfo" ? "" : String(e.path.dropLast("/PackageInfo".count))
                return (prefix, x)
            }

        var summary = Report.Section(L("Summary"))
        if let dist = distribution {
            if let title = dist.value("title"), !title.hasPrefix("SU_") { rep.title = Fmt.clean(title) }
            if let product = dist.child("product") {
                summary.rows.append(.init(L("Product"), [product.attr("id"), product.attr("version")].compactMap { $0 }.map { Fmt.clean($0) }.joined(separator: " · ")))
            }
            if let opts = dist.child("options") {
                if let arch = opts.attr("hostArchitectures") { summary.rows.append(.init(L("Host architectures"), Fmt.clean(arch))) }
                if let c = opts.attr("customize") { summary.rows.append(.init(L("Choices"), "customize=\(Fmt.clean(c))")) }
            }
            if let min = dist.first("os-version")?.attr("min") { summary.rows.append(.init(L("Minimum macOS"), Fmt.clean(min))) }
            if dist.child("script") != nil || dist.child("installation-check") != nil || dist.child("volume-check") != nil {
                summary.rows.append(.init(L("Installer JavaScript"), L("yes") + " · " + L("Scripts are shown, never run.")))
            }
            let resources = ["welcome": L("Welcome"), "readme": L("Readme"), "license": L("Licence"), "conclusion": L("Conclusion"), "background": L("Background")]
            let present = resources.keys.sorted().compactMap { k in dist.child(k).map { _ in resources[k]! } }
            if !present.isEmpty { summary.rows.append(.init(L("Installer"), present.joined(separator: ", "))) }
        }
        summary.rows.append(.init(L("File size"), Fmt.bytesExact(xar.window.size)))
        summary.rows.append(.init(L("Archive entries"), "\(xar.entries.count)"))
        rep.add(summary)

        // Signature.
        var sig = Report.Section(L("Signature"))
        let certs = xar.certificates.compactMap { Certs.summary(der: $0) }
        if let leaf = certs.first {
            sig.rows.append(.init(L("Signed by"), leaf.line))
            if let org = leaf.organisation { sig.rows.append(.init(L("Organisation"), org)) }
            if let na = leaf.notAfter { sig.rows.append(.init(L("Valid until"), Fmt.date(na))) }
            if let t = xar.signatureTime { sig.rows.append(.init(L("Signing time"), Fmt.date(t))) }
            sig.rows.append(.init(L("Format"), xar.signatureStyle ?? "RSA"))
            sig.rows.append(.init(L("Signature check"), L("signer as stated in the file, not verified")))
            if certs.count > 1 { sig.items = certs.map(\.line) }
        } else {
            sig.rows.append(.init(L("Signed by"), xar.hasCMSSignature ? "CMS" : L("Not signed")))
        }
        rep.add(sig)

        // Components.
        var totalFiles = 0
        var allScripts: [Report.Section] = []
        var payloadSections: [Report.Section] = []
        let deadline = Deadline(seconds: Caps.parseSeconds)
        for (prefix, info) in componentInfos {
            guard let root = info.localName == "pkg-info" ? info : info.first("pkg-info") else { continue }
            var comp = Report.Section(prefix.isEmpty ? L("Package") : "\(L("Package")): \(Fmt.clean(prefix))")
            if let id = root.attr("identifier") { comp.rows.append(.init(L("Identifier"), Fmt.clean(id))) }
            if let v = root.attr("version") { comp.rows.append(.init(L("Version"), Fmt.clean(v))) }
            if let loc = root.attr("install-location") { comp.rows.append(.init(L("Install location"), Fmt.clean(loc))) }
            if let auth = root.attr("auth") { comp.rows.append(.init(L("Requires admin"), Loc.yesNo(auth.lowercased() == "root"))) }
            if let payload = root.child("payload") {
                if let n = payload.attr("numberOfFiles") { comp.rows.append(.init(L("Files"), Fmt.clean(n))); totalFiles += min(max(0, Int(n) ?? 0), 1 << 40) }
                if let kb = payload.attr("installKBytes"), let k = UInt64(kb) { comp.rows.append(.init(L("Installed size"), Fmt.bytes(satMul(k, 1024)))) }
            }
            let bundles = root.children.filter { $0.localName == "bundle" }.compactMap { b -> String? in
                guard let id = b.attr("id") else { return nil }
                return "\(Fmt.clean(id))  \(Fmt.clean(b.attr("path") ?? ""))"
            }
            comp.items = bundles
            if let scripts = root.child("scripts") {
                let names = scripts.children.map { "\($0.localName): \(Fmt.clean($0.attr("file") ?? "?"))" }
                if !names.isEmpty { comp.rows.append(.init(L("Install scripts"), names.joined(separator: ", "))) }
            }
            rep.add(comp)
            if deadline.expired {          // many large components: keep the summaries, skip file lists
                rep.partial(L("The package is very large; some file lists were left out."))
                continue
            }
            let base = prefix.isEmpty ? "" : prefix + "/"
            if let e = xar.entry(base + "Scripts") {
                if let cpio = member(e, maxBytes: 16 * 1024 * 1024, { try CpioArchive(try Decompress.auto($0, maxOutput: 16 * 1024 * 1024), maxEntries: 2000) }) {
                    if cpio.truncated || cpio.entries.filter(\.isFile).count > maxScripts { rep.partial(L("The list is cut off."), detail: e.path) }
                    allScripts += scriptSections(cpio, label: prefix)
                }
            }
            let payload = xar.entry(base + "Payload")
            if let e = xar.entry(base + "Bom"), let bom = member(e, maxBytes: 64 * 1024 * 1024, { try BOMStore.parse($0) }) {
                if bom.truncated { rep.partial(L("The list is cut off."), detail: e.path) }
                let list = bom.cappedLines()
                var s = Report.Section(prefix.isEmpty ? L("Payload files") : "\(L("Payload files")): \(Fmt.clean(prefix))",
                                       items: list.items, moreItems: list.more)
                s.rows = [.init(L("Files"), (bom.truncated ? L("at least") + " " : "") + "\(bom.fileCount)"),
                          .init(L("Size"), (bom.truncated ? L("at least") + " " : "") + Fmt.bytes(bom.totalSize))]
                payloadSections.append(s)
            } else if let e = payload {
                let title = prefix.isEmpty ? L("Payload files") : "\(L("Payload files")): \(Fmt.clean(prefix))"
                if let cpio = member(e, maxBytes: 64 * 1024 * 1024, { raw in
                    try CpioArchive(PBZX.sniff(raw) ? try PBZX.decode(raw, maxOutput: 64 * 1024 * 1024) : try Decompress.auto(raw, maxOutput: 64 * 1024 * 1024))
                }) {
                    if cpio.truncated { rep.partial(L("The list is cut off."), detail: e.path) }
                    payloadSections.append(payloadSection(cpio, title: title))
                } else {
                    payloadSections.append(Report.Section(title, rows: [.init(L("Size"), Fmt.bytes(e.size ?? 0))]))
                }
            }
        }
        if let dist = distribution {
            let refs = dist.all("pkg-ref").compactMap { ref -> String? in
                guard let id = ref.attr("id"), !ref.trimmedText.isEmpty else { return nil }
                let kb = ref.attr("installKBytes").flatMap(UInt64.init).map { "  \(Fmt.bytes(satMul($0, 1024)))" } ?? ""
                return "\(Fmt.clean(id)) \(Fmt.clean(ref.attr("version") ?? ""))\(kb)  \(Fmt.clean(ref.trimmedText))"
            }
            rep.add(Report.Section(L("Components"), items: refs))
            let choices = dist.all("choice").compactMap { c -> String? in
                guard let id = c.attr("id") else { return nil }
                let title = c.attr("title").map { " “\(Fmt.clean($0))”" } ?? ""
                return "\(Fmt.clean(id))\(title)\(c.attr("visible") == "false" ? " (\(L("hidden")))" : "")"
            }
            rep.add(Report.Section(L("Choices"), items: choices))
            if let script = dist.child("script")?.trimmedText, !script.isEmpty {
                rep.add(Report.Section(L("Installer JavaScript"), text: secretChecked(String(script.prefix(Caps.textBytes)), name: "Distribution", language: "javascript")))
            }
        }
        for s in payloadSections { rep.add(s) }
        if !allScripts.isEmpty {
            rep.notes.append(L("Scripts are shown, never run."))
            for s in allScripts { rep.add(s) }
        }
        rep.subtitle = [componentInfos.count > 1 ? "\(Loc.n(componentInfos.count, "%d packages"))" : nil,
                        totalFiles > 0 ? "\(Loc.n(totalFiles, "%d files"))" : nil,
                        certs.isEmpty ? L("Not signed") : nil].compactMap { $0 }.joined(separator: " · ")
        if rep.subtitle?.isEmpty == true { rep.subtitle = nil }
        return Inspection(report: rep)
    }

    static func scriptSections(_ cpio: CpioArchive, label: String) -> [Report.Section] {
        var out: [Report.Section] = []
        for e in cpio.entries where e.isFile {
            var path = e.name
            if path.hasPrefix("./") { path.removeFirst(2) }
            guard let bytes = cpio.contents(e, maxBytes: Caps.textBytes) else { continue }
            let title = label.isEmpty ? "Script: \(path)" : "Script: \(Fmt.clean(label))/\(path)"
            if bytes.contains(0) {
                out.append(Report.Section(title, rows: [.init(L("Size"), Fmt.bytes(e.size)), .init(L("Type"), "binary")]))
                continue
            }
            var text = String(decoding: bytes, as: UTF8.self)
            if e.size > Caps.textBytes { text += "\n…" }
            out.append(Report.Section(title, text: secretChecked(text, name: path, language: "shell")))
            if out.count >= maxScripts { break }
        }
        return out
    }

    static func payloadSection(_ cpio: CpioArchive, title: String) -> Report.Section {
        let lines = cpio.entries.compactMap { e -> String? in
            var p = e.name
            if p.hasPrefix("./") { p.removeFirst(2) }
            if p == "." || p.isEmpty { return nil }
            let isDir = e.mode & 0o170000 == 0o040000
            return "\(BOMStore.modeString(UInt16(truncatingIfNeeded: e.mode), dir: isDir, link: e.mode & 0o170000 == 0o120000))  \(p)\(isDir ? "/" : "  \(Fmt.bytes(e.size))")"
        }
        let list = cappedList(lines)
        return Report.Section(title, items: list.items, moreItems: list.more)
    }

    /// Text runs through SecretSniff before it is shown: all of it, not only
    /// the first bytes. A key hides the whole section; otherwise the text gets the text viewers'
    /// masking (`TextMasking`: tokens, URL passwords, sensitive assignments), read as `language`
    /// (the Highlight language id: "shell" for scripts, "javascript" for the Distribution script,
    /// "plaintext" for notes and licences). The one way text from a file gets into a report.
    static func secretChecked(_ text: String, name: String, language: String, max: Int = Caps.textBytes) -> String {
        if Secrets.containsKey(Data(text.utf8), name: name) { return L("Content hidden: looks like a secret key.") }
        return Fmt.clean(TextMasking.mask(text, fileName: name, languageID: language)?.text ?? text, max: max)
    }

    /// Bundle-style (directory) installer packages: Contents/Info.plist and Archive.bom.
    static func inspectBundlePackage(url: URL) throws -> Inspection {
        var rep = Report(kind: L("Bundle-style installer package"), title: url.lastPathComponent)
        let contents = url.appendingPathComponent("Contents")
        var s = Report.Section(L("Summary"))
        if let info = Plist.dict(at: contents.appendingPathComponent("Info.plist")) {
            for k in ["CFBundleIdentifier", "CFBundleShortVersionString", "IFPkgFlagDefaultLocation", "IFPkgFlagAuthorizationAction", "IFMajorVersion"] {
                if let v = info[k] { s.rows.append(Secrets.row(k, Plist.summary(v))) }
            }
        }
        rep.add(s)
        let bomURL = contents.appendingPathComponent("Archive.bom")
        if FileManager.default.fileExists(atPath: bomURL.path) {
          do {
            let bom = try BOMStore.parse(try FileWindow(bomURL).head(64 * 1024 * 1024))
            if bom.truncated { rep.partial(L("The list is cut off."), detail: "Archive.bom") }
            let list = bom.cappedLines()
            rep.add(Report.Section(L("Payload files"), rows: [.init(L("Files"), "\(bom.fileCount)")], items: list.items, moreItems: list.more))
          // l10n-scan: off (a file name in a technical detail)
          } catch { rep.partial(L("A part of the package could not be decoded."), detail: "Archive.bom: \(error)") }
          // l10n-scan: on
        }
        let sub = (try? FileManager.default.contentsOfDirectory(atPath: contents.appendingPathComponent("Packages").path)) ?? []
        rep.add(Report.Section(L("Packages"), items: sub.sorted().prefix(200).map { Fmt.clean($0) }))
        return Inspection(report: rep)
    }
}
