import Foundation
import IOKit.hid

/// The keyboards connected to the Mac besides its own, so ThockBox can stay
/// quiet while one that clicks by itself is there. They come from the I/O
/// Registry, macOS's list of what's connected: that needs no permission,
/// and nothing typed on them is heard.
///
/// It goes by what's connected, not by which keyboard a key came from: a
/// key press doesn't say, and with a remapper (Karabiner) they all come
/// from a keyboard of its own.
final class ConnectedKeyboards {
    private let port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    /// For tests, which say so themselves.
    let onChange: () -> Void

    /// Calls back on the main queue when a keyboard comes or goes, until
    /// it's released. Tests watch for other devices: a keyboard can't be
    /// plugged in on cue.
    init(_ devices: CFDictionary = keyboards, onChange: @escaping () -> Void) {
        self.onChange = onChange
        port = IONotificationPortCreate(kIOMainPortDefault)
        guard let port else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let added = IOServiceAddMatchingNotification(port, event, devices, { context, iterator in
                ConnectedKeyboards.readAll(iterator)
                guard let context else { return }
                Unmanaged<ConnectedKeyboards>.fromOpaque(context).takeUnretainedValue().onChange()
            }, Unmanaged.passUnretained(self).toOpaque(), &iterator)
            guard added == KERN_SUCCESS else { continue }
            // macOS tells of the next one only once these have been read.
            Self.readAll(iterator)
            iterators.append(iterator)
        }
    }

    deinit {
        iterators.forEach { IOObjectRelease($0) }
        if let port { IONotificationPortDestroy(port) }
    }

    private static func readAll(_ iterator: io_iterator_t, _ body: (io_object_t) -> Void = { _ in }) {
        while case let device = IOIteratorNext(iterator), device != 0 {
            body(device)
            IOObjectRelease(device)
        }
    }

    /// Devices that are first of all a keyboard. Plenty of mice can send a
    /// key or two as well.
    static var keyboards: CFDictionary {
        let matching = IOServiceMatching(kIOHIDDeviceKey) as NSMutableDictionary
        matching[kIOHIDPrimaryUsagePageKey] = kHIDPage_GenericDesktop
        matching[kIOHIDPrimaryUsageKey] = kHIDUsage_GD_Keyboard
        return matching
    }

    /// The names of the ones connected now.
    static func names() -> Set<String> {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, keyboards, &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var names: Set<String> = []
        readAll(iterator) { device in
            let name = name { IORegistryEntryCreateCFProperty(device, $0 as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            if let name { names.insert(name) }
        }
        return names
    }

    /// What to call a keyboard with these properties. Nil for the Mac's own
    /// and for one made by software, which isn't connected to anything.
    static func name(_ property: (String) -> Any?) -> String? {
        guard property(kIOHIDBuiltInKey) as? Bool != true,
              let rawTransport = property(kIOHIDTransportKey) as? String else { return nil }
        let transport = clean(rawTransport)
        // "Virtual" is kIOHIDTransportVirtualValue, missing in the macOS 15 SDK.
        guard !transport.isEmpty, transport != "Virtual" else { return nil }
        let product = clean(property(kIOHIDProductKey) as? String ?? "")
        return product.isEmpty ? "\(transport) Keyboard" : product
    }

    private static func clean(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
