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
    ///
    /// The sound can also begin just as these frames end. What was heard
    /// of it then was its first instant, some 40 dB short of the rest, and
    /// a test that measures it failed now and then on a slow Mac. So the
    /// frames returned are counted from where the sound begins.
    func renderSound(frames: Int) throws -> (left: [Float], right: [Float]) {
        let latest = Date(timeIntervalSinceNow: 5)
        while true {
            let out = try render(frames: frames)
            // A sound's end is reported on the main queue.
            for _ in 0..<3 { CFRunLoopRunInMode(.defaultMode, 0, false) }
            let silent = !out.left.contains { $0 != 0 } && !out.right.contains { $0 != 0 }
            guard silent, !out.left.isEmpty, busyVoiceCount > 0, Date() < latest else {
                let sound = try Self.fromTheSound(out) { try render(frames: $0) }
                for _ in 0..<3 { CFRunLoopRunInMode(.defaultMode, 0, false) }
                return sound
            }
            Thread.sleep(forTimeInterval: 0.005)
        }
    }

    /// `out` without the silence it begins with, and as many frames more at
    /// its end. Nothing but silence is returned as it is.
    static func fromTheSound(_ out: (left: [Float], right: [Float]),
                             more: (Int) throws -> (left: [Float], right: [Float])) rethrows
        -> (left: [Float], right: [Float]) {
        guard let start = zip(out.left, out.right).enumerated()
            .first(where: { $0.element.0 != 0 || $0.element.1 != 0 })?.offset, start > 0 else { return out }
        let rest = try more(start)
        return (Array(out.left[start...]) + rest.left, Array(out.right[start...]) + rest.right)
    }
}
