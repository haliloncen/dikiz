import AppKit
import SwiftUI
import Testing
@testable import DikizHost

/// The pop-up's tests run over a made-up list of 21 names in the window's pane (`WindowState.testPage`): no Dikiz pane
/// uses `GlassPopUp`, so the list stands where a section's first control would.
@MainActor
enum PopUpPage {
    static let names = ["Apple", "Apricot", "Banana", "Blackberry", "Cherry", "Coconut", "Damson", "Date", "Elderberry", "Fig", "Grape",
                        "Guava", "Kiwi", "Lemon", "Lime", "Mango", "Nectarine", "Orange", "Papaya", "Quince", "Raspberry"]
    static let title = "Fruit"

    final class Choice: ObservableObject {
        @Published var chosen = 0
        var choices = 0
    }

    struct Page: View {
        @ObservedObject var choice: Choice
        var width: CGFloat

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                GlassPopUp(title: PopUpPage.title, items: PopUpPage.names.map { PopUpItem(title: $0, voice: $0, keys: [$0]) }, selected: choice.chosen) {
                    choice.chosen = $0
                    choice.choices += 1
                }
                GlassToggle(title: "Below", isOn: false) { _ in }
            }
            .frame(width: width, alignment: .topLeading)
        }
    }

    /// The window with the list's page, never shown.
    static func window(size: CGSize = SettingsWindowMetrics.defaultSize, chosen: Int = 0) -> (SettingsWindowView, NSWindow, Choice) {
        let choice = Choice()
        choice.chosen = chosen
        let view = SettingsWindowView(models: .inMemory())
        view.reduceMotionOverride = true
        view.nav.testPage = { width in AnyView(Page(choice: choice, width: width)) }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        view.frame = CGRect(origin: .zero, size: size)
        window.contentView?.addSubview(view)
        WindowTest.settle(view)
        return (view, window, choice)
    }

    static func button(_ view: SettingsWindowView) throws -> PointerSurfaceView {
        try #require(view.focusOrder().first { $0.accessibilityLabel() == title })
    }

    /// Opens the list as VoiceOver's press does.
    @discardableResult
    static func open(_ view: SettingsWindowView) throws -> PointerSurfaceView {
        if view.openListForTesting() == nil {
            #expect(try button(view).accessibilityPerformPress())
            WindowTest.settle(view)
        }
        return try #require(view.openListForTesting())
    }
}
