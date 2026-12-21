import AppKit
import Core
import SwiftUI

/// Host app entry point. The UI and its logic live in Packages/DikizKit/Sources/DikizHost, compiled into this target
/// directly (App/target.yml) and into the `DikizHost` SwiftPM target for tests. The extensions never need the app to
/// run.
///
/// A SwiftUI `App`, so that the system builds and localises the main menu (App, Edit, Window, Help), with no SwiftUI
/// window of its own: the one window is `SettingsWindowController`'s, opened through `SettingsWindowLink`.
/// A release build checks for updates with Sparkle (docs/updates.md): "Check for
/// Updates…" under About in the app menu, and the About section's Updates group.
@main
struct DikizApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appInfo) {
                    Button(L10n.format(.aboutMenu, Brand.displayName)) { AppDelegate.link.open(.aboutMenu) }
                    CheckForUpdatesCommand(updates: AppDelegate.updates)
                }
                CommandGroup(replacing: .appSettings) {
                    Button(L10n.text(.settingsMenu)) { AppDelegate.link.open(.settingsMenu) }.keyboardShortcut(",")
                }
                CommandGroup(replacing: .newItem) {}
            }
    }
}

/// System callbacks only; each goes on to the link.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Sparkle in a release build; an updater that never runs in a debug build, a test run or with `--no-updates`.
    @MainActor static let updates = AppUpdates.make()
    @MainActor static let link = SettingsWindowLink.app(updates: updates)

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Refreshes Quick Look once per installed version and applies the 3D takeover setting (QuickLookMaintenance; the
    /// tools run off the main thread), starts the updater's schedule, and opens the window.
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            Task { @MainActor in await QuickLookMaintenance.shared.launch() }
            Self.updates.start()
            Self.link.open(.launch)
        }
    }

    /// Files from Finder ("Open With > Dikiz", a drop on the Dock icon; CFBundleDocumentTypes, Viewer). Before launch
    /// has finished they wait in `OpenedFiles` for the launch door.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            if Self.link.controller == nil {
                Self.link.opened.open(urls)
            } else {
                Self.link.open(.files(urls))
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { Self.link.open(.reopen) }
        return false
    }
}
