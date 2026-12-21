# (template) Homebrew cask of Dikiz (docs/ci.md, "Homebrew tap"). scripts/release/write-cask.sh fills it in from the
# (template) built app and the DMG: the version, the DMG's sha256, the GitHub repository, the bundle id and App Group the
# (template) app was signed with, and Homebrew's symbol of its LSMinimumSystemVersion; it drops these lines and writes
# (template) dist/<version>/dikiz.rb for the tap's Casks/dikiz.rb (haliloncen/homebrew-tap, `brew install --cask
# (template) haliloncen/tap/dikiz`). Not Ruby until filled in: @MACOS@ becomes a bare symbol such as :tahoe (Homebrew's
# (template) form, "that macOS or later"; the string form ">= :tahoe" is deprecated). Adapted from Zembil
# (template) (preview/packaging/homebrew/zembil.rb). verify-release.sh checks the filled-in lines.
cask "dikiz" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/@REPO@/releases/download/v#{version}/Dikiz-#{version}.dmg"
  name "Dikiz"
  desc "Quick Look previews and thumbnails for files the system does not show"
  homepage "https://dikiz.halil.works/"

  livecheck do
    url "https://dikiz.halil.works/appcast.xml"
    strategy :sparkle, &:short_version
  end

  # Dikiz updates itself (Sparkle); brew upgrade leaves it alone unless --greedy.
  auto_updates true
  # Built for Apple silicon only, macOS 26 and later.
  depends_on arch: :arm64
  depends_on macos: @MACOS@

  app "Dikiz.app"

  # The extensions are sandboxed: each has its own container and Application Scripts folder, named after its id under
  # the app's. The settings live in the App Group's container; macOS gives the group (team prefix) an Application
  # Scripts folder of its own too.
  # The 3D switch (Settings → General, on by default) hands STL, OBJ and PLY to Dikiz by turning Apple's own 3D
  # preview off for the user (`pluginkit -e ignore`), and macOS keeps that after the app is gone: the zap gives it
  # back. Not in `uninstall`: Homebrew runs those directives on `brew upgrade` and `brew reinstall` as well, and
  # Dikiz turns its switch off for good when it finds Apple's preview on again.
  zap script: {
        executable:   "/usr/bin/pluginkit",
        args:         ["-e", "default", "-i", "com.apple.HydraQLPreviewExtension"],
        must_succeed: false,
      },
      trash:  [
        "~/Library/Application Scripts/@APP_GROUP@",
        "~/Library/Application Scripts/@BUNDLE_ID@.*",
        "~/Library/Caches/@BUNDLE_ID@",
        "~/Library/Containers/@BUNDLE_ID@.*",
        "~/Library/Group Containers/@APP_GROUP@",
        "~/Library/HTTPStorages/@BUNDLE_ID@",
        "~/Library/Preferences/@BUNDLE_ID@.plist",
        "~/Library/Saved Application State/@BUNDLE_ID@.savedState",
      ]
end
