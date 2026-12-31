import CoreMotion
import Foundation

/// What AppState needs of a head tracker, so tests can give one of their own.
protocol HeadFollowing: AnyObject {
    func start()
    func stop()
    /// Called on the main queue when following the head fails, as without
    /// Motion access.
    var onFailure: (() -> Void)? { get set }
}

/// Follows head movement from AirPods (and other headphones that report
/// it), so spatial keys stay where they are in the room when you turn your
/// head, like the system's own spatial audio. Where the head points when
/// tracking starts counts as straight ahead.
@available(macOS 14, *)
final class HeadTracker: NSObject, HeadFollowing, CMHeadphoneMotionManagerDelegate {
    private let manager = CMHeadphoneMotionManager()
    private var reference: CMAttitude?
    private var wanted = false
    /// Counts the starts, so what one stopped since still sends is passed over.
    private var session = 0
    private let onTurn: (_ yaw: Float, _ pitch: Float) -> Void
    var onFailure: (() -> Void)?

    /// Whether ThockBox was refused Motion access. Asking doesn't prompt.
    static var isRefused: Bool {
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .denied, .restricted: true
        default: false
        }
    }

    /// Called on the main queue with the listener's orientation in degrees.
    init(onTurn: @escaping (_ yaw: Float, _ pitch: Float) -> Void) {
        self.onTurn = onTurn
        super.init()
        // Headphones that connect later start tracking then; ones that
        // disconnect put the listener back to facing ahead.
        manager.delegate = self
    }

    deinit {
        manager.stopDeviceMotionUpdates()
    }

    /// Starts following the head; the first reading becomes "ahead". With
    /// no headphones reporting motion yet, it starts when they connect.
    func start() {
        wanted = true
        begin()
    }

    private func begin() {
        guard wanted, manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        reference = nil
        session += 1
        let session = session
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, error in
            guard let self, wanted, session == self.session else { return }
            if error != nil { onFailure?() }
            guard let attitude = motion?.attitude else { return }
            guard let reference else {
                self.reference = attitude.copy() as? CMAttitude
                return
            }
            attitude.multiply(byInverseOf: reference)
            let turn = Self.listenerOrientation(yaw: attitude.yaw, pitch: attitude.pitch)
            onTurn(turn.yaw, turn.pitch)
        }
    }

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { [weak self] in self?.begin() }
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.manager.stopDeviceMotionUpdates()
            reference = nil
            onTurn(0, 0)
        }
    }

    func stop() {
        wanted = false
        manager.stopDeviceMotionUpdates()
        reference = nil
    }

    /// Head attitude (radians; Core Motion's yaw grows turning left) to the
    /// audio listener's orientation (degrees; AVAudio's yaw grows turning
    /// right), so the listener turns with the head and the keys stay put.
    static func listenerOrientation(yaw: Double, pitch: Double) -> (yaw: Float, pitch: Float) {
        (Float(-yaw * 180 / .pi), Float(pitch * 180 / .pi))
    }
}
