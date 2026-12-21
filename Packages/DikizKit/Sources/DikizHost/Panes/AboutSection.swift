import AppKit
import Core
import RenderKit
import SwiftUI

/// About, from the kit's controls only: the app's icon, name and version, what it is and
/// what it never does, the Updates group under that in a copy with an updater (as Zembil's About has its update rows
/// under the version; General stands whole at the first size without it), then the third-party software it ships, one row per notice straight on the wash, split by
/// hairlines. A row's Licence capsule opens its text in a well under it: the page grows, nothing scrolls inside it.
/// Zembil, whose settings window Dikiz's is ported from, is one of the rows (Apache-2.0).
struct AboutSection: View {
    var notices: NoticesFile?
    @ObservedObject var updates: UpdatesModel
    var width: CGFloat
    @Environment(\.look) private var look
    /// The notices whose licence text is open, by id.
    @State private var opened: Set<String> = []

    static let iconSize: CGFloat = 96
    /// The clear margin on each side of the icon's tile at `iconSize`: (1024 − 824) / 2 of 1024.
    static let iconMargin: CGFloat = (iconSize * 100 / 1024).rounded()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hero
            if updates.state.isEnabled { UpdatesGroup(updates: updates).padding(.top, 22) }
            Rectangle().fill(look.hairline).frame(height: 0.5).padding(.top, 22).padding(.bottom, 18)
            caption
            list.padding(.top, 6)
        }
        .frame(width: width, alignment: .topLeading)
    }

    // MARK: the hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 18) {
                Image(nsImage: Self.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    // The icon's art sits inside the macOS icon grid's clear margin (824 of 1024 points): its tile, not
                    // its square, lines up with the column.
                    .padding(.leading, -Self.iconMargin)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Brand.displayName)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(look.label)
                        .accessibilityAddTraits(.isHeader)
                        .tellsWhere(Brand.displayName)
                    Text(Self.versionLine)
                        .font(.system(size: 13))
                        .foregroundStyle(look.label2)
                        .textSelection(.enabled)
                }
            }
            Text(L10n.text(.aboutTagline))
                .font(.system(size: 13))
                .foregroundStyle(look.label)
                .fixedSize(horizontal: false, vertical: true)
            Text(Self.privacyLine)
                .font(.system(size: 12.5))
                .foregroundStyle(look.label2)
                .fixedSize(horizontal: false, vertical: true)
                .tellsWhere(L10n.text(.aboutPrivacy))
        }
    }

    // MARK: the notices

    /// "Third-party software", and Copy Notices at its end while there are notices to copy.
    private var caption: some View {
        HStack(alignment: .center, spacing: 12) {
            Caption(text: L10n.text(.thirdPartyHeader))
                .tellsWhere(L10n.text(.thirdPartyHeader))
            if let notices, !notices.entries.isEmpty {
                GlassButton(title: L10n.text(.copyNotices), symbol: "doc.on.doc", height: 24, showsTitle: true) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Notices.plainText(notices), forType: .string)
                }
            }
        }
    }

    @ViewBuilder private var list: some View {
        if let notices, !notices.entries.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(notices.entries.enumerated()), id: \.element.id) { i, entry in
                    if i > 0 { Rectangle().fill(look.hairline).frame(height: 0.5) }
                    row(entry)
                }
            }
        } else {
            Text(L10n.text(.noNotices))
                .font(.system(size: 12.5))
                .foregroundStyle(look.label2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
                .tellsWhere(L10n.text(.noNotices))
        }
    }

    private func row(_ entry: NoticeEntry) -> some View {
        let isOpen = opened.contains(entry.id)
        let line = L10n.format(.licenceLine, entry.licence) + " · " + entry.source
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(look.label)
                        .fixedSize(horizontal: false, vertical: true)
                        .tellsWhere(entry.title)
                    Text(line)
                        .font(.system(size: 11))
                        .foregroundStyle(look.label2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(line)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // VoiceOver hears whose licence it opens ("Licence, Zembil"), and whether it is open.
                DisclosureCapsule(title: L10n.text(.showLicence), voiceLabel: L10n.format(.licenceOf, entry.title), isOpen: isOpen) {
                    withAnimation(look.surface) {
                        if isOpen { opened.remove(entry.id) } else { opened.insert(entry.id) }
                    }
                }
            }
            .padding(.vertical, 9)
            if isOpen {
                // The licence as the notice has it: a slot of its own, selectable, as long as it is.
                Text(entry.text)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(look.label2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Well(shape: RoundedRectangle(cornerRadius: 10, style: .continuous)))
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }
        }
    }

    // MARK: the app

    /// The app's own icon in the app; drawn from the icon's art elsewhere (tests, `dikiz-host-tool shot`). Made once.
    @MainActor static let icon: NSImage = {
        if Bundle.main.bundleIdentifier == Brand.bundlePrefix, let app = NSApp?.applicationIconImage { return app }
        if let cg = AppIconArt.cgImage(pixels: 256) { return NSImage(cgImage: cg, size: NSSize(width: 128, height: 128)) }
        return NSImage()
    }()

    /// The privacy sentence as shown: the update feed's address (`dikiz.halil.works/appcast.xml`) stays on one line, with
    /// a word joiner after each "/", where a line could otherwise break.
    static var privacyLine: String {
        let feed = UpdateConfiguration.feed
        let address = (feed.host ?? "") + feed.path
        return L10n.text(.aboutPrivacy).replacingOccurrences(of: address, with: address.replacingOccurrences(of: "/", with: "/\u{2060}"))
    }

    /// "Version 1.0 (7)" from the running bundle; `AboutVersion.fallback`, or "-", where it has none (a tool, a test).
    static var versionLine: String {
        let info = Bundle.main.infoDictionary
        let short = (info?["CFBundleShortVersionString"] as? String) ?? AboutVersion.fallback?.short ?? "-"
        let build = (info?["CFBundleVersion"] as? String) ?? AboutVersion.fallback?.build ?? "-"
        return L10n.format(.versionLine, short, build)
    }
}

/// The version About shows when the running bundle has none: `dikiz-host-tool shot` sets the repository's
/// MARKETING_VERSION (Config/Base.xcconfig) and, as the build, its `--build` (the scripts that draw the site's and the
/// README's pictures pass a release's number, `scripts/release/build-number.sh`) or else CURRENT_PROJECT_VERSION, so a
/// picture of the window names the version it shows instead of "-".
@MainActor public enum AboutVersion {
    public static var fallback: (short: String, build: String)?
}
