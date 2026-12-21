import AppKit
import Core
import Testing
@testable import DikizHost
@testable import RenderKit

/// The previews' header strip (`PreviewHeader`: title, facts, chips, the controls at its right) in every language (the
/// twenty and the pseudo one), at 820 × 600 and 660 × 460, for previews of four modules that draw one (code, data, plain
/// text, folder): nothing outside the strip, nothing on top of another part, the facts, chips and controls whole (a
/// file name may shorten; these fixtures' short names do not). A language not translated yet fails first, with its count.
@MainActor @Suite(.english) struct PreviewHeaderLanguageTests {
    static let files = ["sample.swift", "sample.json", "notes", "folder"]
    static let sizes = [SettingsWindowMetrics.defaultSize, SettingsWindowMetrics.minimumSize]

    @Test(arguments: Languages.all) func everyHeaderFits(language code: String) async throws {
        _ = NSApplication.shared
        if code != AppLanguages.pseudo {
            let (count, note) = StringFiles.untranslatedNote(code)
            #expect(count == 0, "not measured: \(note)")
            if count > 0 { return }
        }
        var measured: [String] = []
        try await UILanguage.$scoped.withValue(code) {
            for name in Self.files {
                let plan = RenderPlan.make(for: fixture("files/\(name)"), settings: SharedSettings())
                let view = try await RenderRouter.previewView(appex: plan.preview, input: plan.previewInput(settings: SharedSettings()))
                for size in Self.sizes {
                    let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
                    window.isReleasedWhenClosed = false
                    defer { window.close() }
                    view.frame = CGRect(origin: .zero, size: size)
                    window.contentView?.addSubview(view)
                    for _ in 0 ..< 3 {
                        view.layoutSubtreeIfNeeded()
                        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                    }
                    let headers = Self.headers(in: view)
                    let note = "\(code) \(name) (\(plan.preview.rawValue)) at \(Int(size.width))×\(Int(size.height))"
                    #expect(!headers.isEmpty, "\(note): no header")
                    for header in headers { Self.expectFits(header, note) }
                    measured.append("\(name) \(Int(size.width)) \(headers.count)")
                    view.removeFromSuperview()
                }
            }
        }
        #expect(measured.count == Self.files.count * Self.sizes.count, "\(measured)")
    }

    static func headers(in view: NSView) -> [PreviewHeader] {
        var found: [PreviewHeader] = []
        func walk(_ v: NSView) {
            if let h = v as? PreviewHeader, !h.isHiddenOrHasHiddenAncestor, h.bounds.width > 0 { found.append(h) }
            v.subviews.forEach(walk)
        }
        walk(view)
        return found
    }

    static func expectFits(_ header: PreviewHeader, _ note: String) {
        let bounds = header.bounds
        var parts: [(String, CGRect)] = []
        if !header.titleField.isHidden { parts.append(("title \"\(header.title)\"", header.titleField.frame)) }
        if !header.factsField.isHidden {
            parts.append(("facts \"\(header.facts)\"", header.factsField.frame))
            let natural = ceil(header.factsField.attributedStringValue.size().width)
            #expect(header.factsField.frame.width >= natural - 1, "\(note): the facts \"\(header.facts)\" need \(natural) pt, have \(header.factsField.frame.width)")
        }
        for chip in header.chipViews where !chip.isHidden {
            parts.append(("chip \"\(chip.chip.text)\"", chip.frame))
            #expect(chip.frame.width >= chip.intrinsicContentSize.width - 0.5, "\(note): chip \"\(chip.chip.text)\" cut to \(chip.frame.width) of \(chip.intrinsicContentSize.width)")
        }
        #expect(header.chipViews.filter(\.isHidden).isEmpty, "\(note): chips dropped: \(header.chipViews.filter(\.isHidden).map(\.chip.text))")
        for accessory in header.accessories where !accessory.isHidden {
            let name = accessory.accessibilityLabel() ?? String(describing: type(of: accessory))
            parts.append(("control \(name)", accessory.frame))
            let own = accessory.intrinsicContentSize.width > 0 ? accessory.intrinsicContentSize : accessory.fittingSize
            #expect(accessory.frame.width >= own.width - 1, "\(note): \(name) squeezed to \(accessory.frame.width) of \(own.width)")
        }
        for (name, frame) in parts {
            #expect(frame.minX >= bounds.minX - 0.5 && frame.maxX <= bounds.maxX + 0.5, "\(note): \(name) \(frame) outside the strip \(bounds)")
        }
        for (i, a) in parts.enumerated() {
            for b in parts[(i + 1)...] {
                let common = a.1.intersection(b.1)
                #expect(common.isNull || common.width < 0.5, "\(note): \(a.0) \(a.1) on \(b.0) \(b.1)")
            }
        }
    }
}
