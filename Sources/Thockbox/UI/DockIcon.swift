import AppKit
import Combine
import CoreImage

/// How ThockBox's icon looks in the Dock (shown while a ThockBox window is
/// open) and in its own windows. The icon file in Applications doesn't
/// change: rewriting the app bundle would break its signature and with it
/// the Accessibility grant.
enum DockIconStyle: String, CaseIterable, Identifiable {
    case color
    case graphite
    /// Color while keys make sound, graphite while they don't.
    case followsSounds

    var id: String { rawValue }

    var title: String {
        switch self {
        case .color: "Color"
        case .graphite: "Graphite"
        case .followsSounds: "Graphite while sounds are off or muted"
        }
    }

    /// `soundsPlaying` is only worked out for followsSounds.
    func isGraphite(soundsPlaying: @autoclosure () -> Bool) -> Bool {
        switch self {
        case .color: false
        case .graphite: true
        case .followsSounds: !soundsPlaying()
        }
    }
}

@MainActor
enum DockIcon {
    /// The app's own icon as macOS draws it: Liquid Glass on macOS 26 and
    /// later, AppIcon.icns before.
    private static var own: NSImage { NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath) }
    private static let graphite: NSImage? = desaturated(own)
    private static var shownGraphite = false
    private static var observer: AnyCancellable?

    /// Keeps the icon in step with the style and, for followsSounds, with
    /// whether sounds are playing.
    static func install(state: AppState) {
        apply(state)
        // objectWillChange fires before the change lands; read it a beat later.
        observer = state.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak state] _ in
                if let state { apply(state) }
            }
    }

    /// Whether the Dock shows the graphite icon for `state` as it is now.
    static func wantsGraphite(_ state: AppState) -> Bool {
        state.dockIconStyle.isGraphite(soundsPlaying: state.status.isPlaying)
    }

    private static func apply(_ state: AppState) {
        guard let graphiteNow = change(wanted: wantsGraphite(state), shown: shownGraphite) else { return }
        shownGraphite = graphiteNow
        NSApp.applicationIconImage = graphiteNow ? graphite : nil
    }

    /// What the icon has to be set to: graphite (true), back to the app's
    /// own (false), or nothing (nil).
    ///
    /// The color icon is never set: it is the app's own, and taking the
    /// graphite one away gives it back. Setting it, as every launch used
    /// to, put the flat picture made for macOS 13 to 15 in the Dock and in
    /// ThockBox's windows in place of the Liquid Glass icon macOS 26
    /// draws, and kept 8 MB in memory for it.
    static func change(wanted: Bool, shown: Bool) -> Bool? {
        wanted == shown ? nil : wanted
    }

    /// The icon in grays, a little lighter so it reads as "resting".
    ///
    /// 512 pixels a side is the largest the Dock draws it, magnified. The
    /// result is a plain bitmap: handed the filter's own image, AppKit ran
    /// the filter again for every drawing, and that and a picture four
    /// times the size kept 9 MB that 1 MB of pixels does without.
    static func desaturated(_ image: NSImage, pixels: Int = 512) -> NSImage? {
        // Drawn at one size first. The icon macOS hands out holds every
        // size from 16 points up, and the filter would take the first.
        guard let bitmap = Self.bitmap(pixels), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        guard let input = CIImage(bitmapImageRep: bitmap),
              let filter = CIFilter(name: "CIColorControls") else { return nil }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(0, forKey: kCIInputSaturationKey)
        filter.setValue(0.05, forKey: kCIInputBrightnessKey)
        guard let output = filter.outputImage,
              let gray = CIContext(options: [.cacheIntermediates: false])
                  .createCGImage(output, from: CGRect(x: 0, y: 0, width: pixels, height: pixels)) else { return nil }
        let result = NSImage(size: image.size)
        result.addRepresentation(NSBitmapImageRep(cgImage: gray))
        return result
    }

    private static func bitmap(_ pixels: Int) -> NSBitmapImageRep? {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                         bytesPerRow: 0, bitsPerPixel: 0)
    }
}
