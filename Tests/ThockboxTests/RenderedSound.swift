import Foundation
@testable import Thockbox

extension SoundEngine {
    /// The next `frames` of an engine that renders in memory, with the
    /// sounds just asked of it in them.
    ///
    /// A player takes up its sound on a queue of its own, and rendering in
    /// memory goes faster than sound does: on a busy Mac all of it can be
    /// over before the sound begins, which then comes on top of the next
    /// one. So while there's only silence and a voice that has yet to
    /// play its sound, it's rendered again. Silence from an engine with
    /// nothing to play, or one that renders nothing, is returned as it is.
    func renderSound(frames: Int) throws -> (left: [Float], right: [Float]) {
        let latest = Date(timeIntervalSinceNow: 5)
        while true {
            let out = try render(frames: frames)
            // A sound's end is reported on the main queue.
            for _ in 0..<3 { CFRunLoopRunInMode(.defaultMode, 0, false) }
            let silent = !out.left.contains { $0 != 0 } && !out.right.contains { $0 != 0 }
            guard silent, !out.left.isEmpty, busyVoiceCount > 0, Date() < latest else { return out }
            Thread.sleep(forTimeInterval: 0.005)
        }
    }
}
