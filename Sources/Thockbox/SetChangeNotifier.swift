import Foundation
import UserNotifications

/// Posts a quiet notification when the switch set changes from outside
/// ThockBox's own menus (Shortcuts, AppleScript), so the change isn't a
/// surprise. Off unless the user turns it on.
enum SetChangeNotifier {
    /// Notifications belong to an app bundle; asking for the center
    /// without one (a bare build run from the terminal) stops the process.
    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    /// Asks once; macOS remembers the answer. `done` then hears whether
    /// notifications are refused, on the main thread.
    static func requestPermission(_ done: @escaping (_ refused: Bool) -> Void) {
        center?.requestAuthorization(options: [.alert]) { _, _ in checkRefused(done) }
    }

    /// Whether notifications are turned off for ThockBox in System
    /// Settings, where the answer can change at any time.
    static func checkRefused(_ done: @escaping (_ refused: Bool) -> Void) {
        center?.getNotificationSettings { settings in
            let refused = isRefused(settings.authorizationStatus)
            DispatchQueue.main.async { done(refused) }
        }
    }

    /// Not asked yet isn't a refusal: the prompt may still be on screen.
    static func isRefused(_ status: UNAuthorizationStatus) -> Bool {
        status == .denied
    }

    static func post(setName: String) {
        let content = UNMutableNotificationContent()
        content.title = "Switch Set Changed"
        content.body = "ThockBox now plays \(setName)."
        // One notification at a time: a newer change replaces the last.
        let request = UNNotificationRequest(identifier: "setChanged", content: content, trigger: nil)
        center?.add(request)
    }
}
