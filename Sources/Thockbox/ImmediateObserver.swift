import Foundation

/// One distributed notification, heard as it's posted. AppKit holds these
/// back from an app that isn't the active one, and hands it the last of
/// them when it is active again. ThockBox seldom is: it has no Dock icon,
/// and no window most of the time.
final class ImmediateObserver: NSObject {
    /// What it listens for.
    let name: String
    private let handler: () -> Void
    private let centre: DistributedCentre

    init(of name: String, in centre: DistributedCentre = DistributedNotificationCenter.default(),
         handler: @escaping () -> Void) {
        self.name = name
        self.handler = handler
        self.centre = centre
        super.init()
        centre.addObserver(self, selector: #selector(heard), name: NSNotification.Name(name), object: nil,
                           suspensionBehavior: .deliverImmediately)
    }

    deinit {
        centre.removeObserver(self)
    }

    /// What the notification calls. Tests call it too: they may not post
    /// one, which every app on the Mac would hear.
    @objc func heard() {
        if Thread.isMainThread { handler() } else { DispatchQueue.main.async(execute: handler) }
    }
}

/// Where such notifications are asked for: the system's, or a test's
/// own, which shows what was asked of it.
protocol DistributedCentre: AnyObject {
    func addObserver(_ observer: Any, selector: Selector, name: NSNotification.Name?, object: String?,
                     suspensionBehavior: DistributedNotificationCenter.SuspensionBehavior)
    func removeObserver(_ observer: Any)
}

extension DistributedNotificationCenter: DistributedCentre {}
