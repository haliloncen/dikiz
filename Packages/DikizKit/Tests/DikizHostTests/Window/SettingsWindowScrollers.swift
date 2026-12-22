// Ported from Zembil 1.0.0 (https://github.com/haliloncen/zembil, tag v1.0.0),
// preview/Tests/SettingsKitTests/SettingsWindowScrollers.swift. Copyright 2026 Halil Öncen.
// Licensed under the Apache License, Version 2.0 (LICENSES/Apache-2.0.txt). See NOTICE.
// Changed for Dikiz: the module, and pinScrollers repeats until the style stays.
import AppKit
import Testing
@testable import DikizHost

/// The scrollers a Mac shows (`NSScroller.preferredScrollerStyle`): overlay ones with a trackpad, legacy ones with a mouse
/// or with "Show scroll bars: Always" (a hosted CI runner has no trackpad). A legacy scroller takes its width from the
/// scroll view's clip while the page scrolls. The window's layout tests pin the style on the window they make, so that
/// what they measure is never the machine's.
extension SettingsWindowView {
    /// Every scroll view in the window: the pane's (SwiftUI's), then any a page holds.
    var scrollViewsForTesting: [NSScrollView] { Self.scrollViews(in: host) }

    /// The pane's scroll view: the outermost one.
    var paneScrollViewForTesting: NSScrollView? { scrollViewsForTesting.first }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        view.subviews.flatMap { ($0 as? NSScrollView).map { [$0] + scrollViews(in: $0) } ?? scrollViews(in: $0) }
    }

    /// Gives every scroll view in the window `style`, and has the page laid out again in the clip that leaves: SwiftUI
    /// asks its page again when the window's width changes, not when the scroller's style does. In the new layout it can
    /// give a scroll view the Mac's style again, hence more than one round.
    func pinScrollers(_ style: NSScroller.Style) {
        layoutSubtreeIfNeeded()
        for _ in 0..<5 {
            let others = scrollViewsForTesting.filter { $0.scrollerStyle != style }
            guard !others.isEmpty else { return }
            for scroll in others { scroll.scrollerStyle = style }
            let size = frame.size
            setFrameSize(CGSize(width: size.width + 1, height: size.height))
            layoutSubtreeIfNeeded()
            setFrameSize(size)
            layoutSubtreeIfNeeded()
        }
    }

    /// The pane's scroller where it takes room from the page (a legacy one while the page scrolls), from the window's
    /// top left; nil while it takes none (an overlay one, or a page that fits).
    var legacyScrollerFrameForTesting: CGRect? {
        guard let scroll = paneScrollViewForTesting, scroll.scrollerStyle == .legacy, let scroller = scroll.verticalScroller,
              !scroller.isHidden, scroll.contentView.frame.width < scroll.frame.width else { return nil }
        return scroller.convert(scroller.bounds, to: host)
    }
}

extension NSScroller.Style: @retroactive CustomTestStringConvertible {
    public var testDescription: String { self == .legacy ? "legacy" : "overlay" }
}
