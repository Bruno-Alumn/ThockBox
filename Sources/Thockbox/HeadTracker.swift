import CoreMotion
import Foundation

/// What AppState needs of a head tracker, so tests can give one of their own.
protocol HeadFollowing: AnyObject {
    func start()
    func stop()
    /// Called on the main queue when following the head fails, as without
    /// Motion access.
    var onFailure: (() -> Void)? { get set }
    /// Called on the main queue with the first reading after each start:
    /// the headphones really do report the head's movement.
    var onReading: (() -> Void)? { get set }
}

/// Which way a head points, as a reading has it. Core Motion's can't be
/// made up, and a test's can.
protocol HeadAttitude {
    /// How far it has turned from `start`, in radians.
    func turn(from start: HeadAttitude) -> (yaw: Double, pitch: Double)
}

extension CMAttitude: HeadAttitude {
    func turn(from start: HeadAttitude) -> (yaw: Double, pitch: Double) {
        guard let start = start as? CMAttitude, let now = copy() as? CMAttitude else { return (0, 0) }
        now.multiply(byInverseOf: start)
        return (now.yaw, now.pitch)
    }
}

/// What HeadTracker needs of Core Motion's manager, so tests can stand in
/// for the headphones: a real one asks for Motion access.
@available(macOS 14, *)
protocol HeadphoneMotion: AnyObject {
    var delegate: CMHeadphoneMotionManagerDelegate? { get set }
    var isDeviceMotionAvailable: Bool { get }
    var isDeviceMotionActive: Bool { get }
    func startReadings(_ handler: @escaping (HeadAttitude?, Error?) -> Void)
    func stopDeviceMotionUpdates()
    func startConnectionStatusUpdates()
    func stopConnectionStatusUpdates()
}

@available(macOS 14, *)
extension CMHeadphoneMotionManager: HeadphoneMotion {
    func startReadings(_ handler: @escaping (HeadAttitude?, Error?) -> Void) {
        startDeviceMotionUpdates(to: .main) { motion, error in handler(motion?.attitude, error) }
    }
}

/// Follows head movement from AirPods (and other headphones that report
/// it), so spatial keys stay where they are in the room when you turn your
/// head, like the system's own spatial audio. Where the head points when
/// tracking starts counts as straight ahead.
@available(macOS 14, *)
final class HeadTracker: NSObject, HeadFollowing, CMHeadphoneMotionManagerDelegate {
    private let manager: HeadphoneMotion
    private var reference: HeadAttitude?
    private var wanted = false
    /// Counts the starts and stops, so what was still on its way from
    /// before the last of them is passed over.
    private var session = 0
    private let onTurn: (_ yaw: Float, _ pitch: Float) -> Void
    var onFailure: (() -> Void)?
    var onReading: (() -> Void)?

    /// Whether ThockBox was refused Motion access. Asking doesn't prompt.
    static var isRefused: Bool {
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .denied, .restricted: true
        default: false
        }
    }

    /// Called on the main queue with the listener's orientation in degrees.
    init(manager: HeadphoneMotion = CMHeadphoneMotionManager(),
         onTurn: @escaping (_ yaw: Float, _ pitch: Float) -> Void) {
        self.manager = manager
        self.onTurn = onTurn
        super.init()
        // Headphones that connect later start tracking then; ones that
        // disconnect put the listener back to facing ahead.
        manager.delegate = self
    }

    deinit {
        manager.stopDeviceMotionUpdates()
        manager.stopConnectionStatusUpdates()
    }

    /// Starts following the head; the first reading becomes "ahead". With
    /// no headphones reporting motion yet, it starts when they connect.
    func start() {
        wanted = true
        manager.startConnectionStatusUpdates()
        begin()
    }

    private func begin() {
        guard wanted, manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        reference = nil
        session += 1
        let session = session
        manager.startReadings { [weak self] attitude, error in
            guard let self, wanted, session == self.session else { return }
            if error != nil { onFailure?() }
            guard let attitude else { return }
            guard let reference else {
                self.reference = attitude
                onReading?()
                return
            }
            let turned = attitude.turn(from: reference)
            let turn = Self.listenerOrientation(yaw: turned.yaw, pitch: turned.pitch)
            onTurn(turn.yaw, turn.pitch)
        }
    }

    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { [weak self] in self?.begin() }
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        DispatchQueue.main.async { [weak self] in self?.disconnected() }
    }

    /// Internal so tests can say it happened.
    func disconnected() {
        session += 1
        manager.stopDeviceMotionUpdates()
        reference = nil
        onTurn(0, 0)
    }

    func stop() {
        wanted = false
        session += 1
        manager.stopDeviceMotionUpdates()
        manager.stopConnectionStatusUpdates()
        reference = nil
    }

    /// Head attitude (radians; Core Motion's yaw grows turning left) to the
    /// audio listener's orientation (degrees; AVAudio's yaw grows turning
    /// right), so the listener turns with the head and the keys stay put.
    static func listenerOrientation(yaw: Double, pitch: Double) -> (yaw: Float, pitch: Float) {
        (Float(-yaw * 180 / .pi), Float(pitch * 180 / .pi))
    }
}
