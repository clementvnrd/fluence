import Foundation

/// The kind of app a dictation is going into: in a chat app (personal or work) the final full
/// stop is dropped (`InsertionContext`). The per-app writing styles that also read it went
/// with level Élevé (FLU-158), and with them the reading of a browser's front tab.
public enum AppCategory: String, CaseIterable, Sendable, Codable {
    case personal
    case work
    case email
    case other

    /// Classifies the frontmost app by its bundle identifier.
    public static func classify(bundleID: String?) -> AppCategory {
        guard let bundleID = bundleID?.lowercased() else { return .other }
        return apps[bundleID] ?? .other
    }

    // MARK: - Tables

    /// Native apps. Lowercased bundle IDs.
    static let apps: [String: AppCategory] = [
        // Personal
        "com.apple.mobilesms": .personal,           // Messages
        "net.whatsapp.whatsapp": .personal,
        "desktop.whatsapp": .personal,
        "ru.keepcoder.telegram": .personal,         // Telegram (App Store)
        "org.telegram.desktop": .personal,
        "org.whispersystems.signal-desktop": .personal,
        "com.hnc.discord": .personal,
        "com.facebook.archon": .personal,           // Messenger
        "com.facebook.archon.developerid": .personal,
        // Work
        "com.tinyspeck.slackmacgap": .work,         // Slack
        "com.microsoft.teams": .work,
        "com.microsoft.teams2": .work,
        "com.webex.meetingmanager": .work,
        "us.zoom.xos": .work,                       // Zoom's team chat
        "com.google.chat": .work,
        "com.mattermost.desktop": .work,
        // Email
        "com.apple.mail": .email,
        "com.microsoft.outlook": .email,
        "com.readdle.smartemail-mac": .email,       // Spark (classic)
        "com.readdle.spark": .email,                // Spark (2024+)
        "com.superhuman.electron": .email,
        "com.airmailapp.airmail5": .email,
        "com.mimestream.mimestream": .email,
        "com.freron.mailmate": .email,
        "it.bloop.airmail2": .email,
        "com.canarymail.mac": .email,
        "org.mozilla.thunderbird": .email,
        "com.hey.app.desktop": .email,
    ]
}
