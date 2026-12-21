import Foundation

/// Product identity. The display name lives here and in Config/Base.xcconfig
/// (`DIKIZ_DISPLAY_NAME`). Renaming the product = change these two places.
public enum Brand {
    /// The product name.
    public static let displayName = "Dikiz"
    /// Bundle identifier of the host app; extensions are `<bundlePrefix>.<family>.<kind>`.
    public static let bundlePrefix = "works.halil.dikiz"
    public static let teamID = "3XSUL2TZW6"
    /// TEAMID-prefixed App Group: needs no provisioning profile on macOS.
    public static let appGroup = "3XSUL2TZW6.works.halil.dikiz"
    /// os.Logger subsystem for every process (app and extensions).
    public static let logSubsystem = "works.halil.dikiz"
}
