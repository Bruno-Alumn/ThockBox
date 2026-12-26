import Foundation

/// One distributed notification, heard as it's posted. AppKit holds these
/// back from an app that isn't the active one, and hands it the last of
/// them when it is active again. ThockBox seldom is: it has no Dock icon,
/// and no window most of the time.
final class ImmediateObserver: NSObject {
    private let handler: () -> Void

    init(of name: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(heard), name: NSNotification.Name(name), object: nil,
            suspensionBehavior: .deliverImmediately)
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    /// What the notification calls. Tests call it too: they may not post
    /// one, which every app on the Mac would hear.
    @objc func heard() {
        if Thread.isMainThread { handler() } else { DispatchQueue.main.async(execute: handler) }
    }
}
