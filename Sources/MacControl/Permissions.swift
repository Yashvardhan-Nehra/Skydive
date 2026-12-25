import AppKit
@preconcurrency import ApplicationServices

/// Whether this app may read and control others. The person can allow all apps or only some, and can change that at any time.
public enum ControlPermission {
    /// Nil stands for all apps.
    public static func isAllowed(for bundleID: String?) -> Bool { check(bundleID, showsPrompt: false) }

    /// Shows the system's question, if it was not answered with yes before.
    public static func request(for bundleID: String?) { _ = check(bundleID, showsPrompt: true) }

    public static func openSettings() { openPrivacySettings("Privacy_Accessibility") }

    private static func check(_ bundleID: String?, showsPrompt: Bool) -> Bool {
        var options: [CFString: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): showsPrompt]
        if #available(macOS 27.3, *) {
            options[kAXTrustedCheckOptionTargetBundleIdentifier] = bundleID.map { $0 as CFString } ?? kAXTrustedCheckTargetAllApplications
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}

/// Whether this app may take a picture of a window, to read apps that do not describe what they show.
public enum PicturePermission {
    public static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system's question. After a no, macOS does not ask again and only System Settings helps.
    public static func request() { _ = CGRequestScreenCaptureAccess() }

    public static func openSettings() { openPrivacySettings("Privacy_ScreenCapture") }
}

private func openPrivacySettings(_ section: String) {
    guard let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(section)") else { return }
    NSWorkspace.shared.open(url)
}
