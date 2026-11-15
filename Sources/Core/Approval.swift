import Foundation

/// A permission only you can give in System Settings, and the guided sheet that walks you through it: what to do,
/// step by step, a button that opens the exact pane, Tidemark's icon to drag into a list that needs the app added by
/// hand, and a check every `pollInterval` while the sheet is open that closes it by itself once the permission is
/// given.
enum Approval: String, CaseIterable, Sendable {
    /// Open at Login, when macOS holds the login item for approval.
    case loginItem
    /// Notifications, when they are turned off for Tidemark in System Settings.
    case notifications

    /// How often the sheet checks whether the permission was given. Only while the sheet is open.
    static let pollInterval: TimeInterval = 1

    var title: String {
        switch self {
        case .loginItem: "Allow Tidemark to Open at Login"
        case .notifications: "Turn On Notifications for Tidemark"
        }
    }

    /// What the button that opens System Settings says.
    var button: String {
        switch self {
        case .loginItem: "Open Login Items Settings"
        case .notifications: "Open Notification Settings"
        }
    }

    /// The System Settings pane it opens, at Tidemark's entry where the pane has one.
    func pane(identifier: String) -> URL {
        switch self {
        case .loginItem: URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
        case .notifications: URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(identifier)")!
        }
    }

    /// Whether the sheet shows Tidemark's icon to drag into a list in that pane.
    var dragsApp: Bool { self == .loginItem }

    /// The steps, in order.
    var steps: [String] {
        switch self {
        case .loginItem: [
            "Click Open Login Items Settings below. System Settings opens at General › Login Items & Extensions.",
            "Under Open at Login, look for Tidemark. If it isn’t listed, drag the Tidemark icon below into that list, or click + and choose Tidemark in Applications.",
            "If Tidemark is listed under Allow in the Background, turn it on. macOS may ask for your password.",
            "Come back here: this closes by itself as soon as Tidemark is allowed.",
        ]
        case .notifications: [
            "Click Open Notification Settings below. System Settings opens at Notifications, on Tidemark.",
            "Turn on Allow Notifications.",
            "Choose Banners or Alerts, so a limit running low shows on screen.",
            "Come back here: this closes by itself as soon as notifications are on.",
        ]
        }
    }

    /// What the sheet says while it waits.
    var waiting: String {
        switch self {
        case .loginItem: "Waiting for Tidemark to be allowed…"
        case .notifications: "Waiting for notifications to be turned on…"
        }
    }
}
