import AppKit

struct FrontApp: Equatable {
    let id: String
    let name: String
    var isGame = false

    /// Whether an app that comes to the front is the one you're using. A
    /// system helper that comes forward only to show a prompt (Location,
    /// notifications) isn't; menu bar apps you type into, like Raycast or
    /// Alfred, are.
    static func counts(_ policy: NSApplication.ActivationPolicy, path: String?) -> Bool {
        policy == .regular || !(path?.hasPrefix("/System/") ?? false)
    }

    /// Games say so in their Info.plist (the App Store's Games category or
    /// one of its subcategories). Steam games often leave it out, so a game
    /// installed by Steam counts too.
    static func isGame(category: String?, path: String?) -> Bool {
        if let category, category.hasPrefix("public.app-category."),
           category == "public.app-category.games" || category.hasSuffix("-games") {
            return true
        }
        return path?.contains("/steamapps/common/") ?? false
    }
}

/// The reasons sounds can be muted without the user turning them off.
enum AutomaticMute: Equatable {
    case call
    case meeting
    case screenLocked
    /// The app's name when exactly one app is playing.
    case media(String?)
    case screenShared
    case speakers
    /// The keyboard's name, the first if more of the picked ones are there.
    case keyboard(String)
    case app(String)
    case game(String)
    case quietHours
    /// The place's name, or nil when away from every place where sounds play.
    case place(String?)
    case idle

    /// The same reason, for Play Anyway: a place stays the same place when
    /// it's renamed, and media stays media whichever apps are playing, so a
    /// second app chiming in doesn't undo the choice. Nor does a second
    /// keyboard.
    func isSame(as other: AutomaticMute) -> Bool {
        if case .place = self, case .place = other { return true }
        if case .media = self, case .media = other { return true }
        if case .keyboard = self, case .keyboard = other { return true }
        return self == other
    }

    /// Because of the app in front, rather than the Mac, the place or the time.
    var isAboutTheFrontApp: Bool {
        switch self {
        case .app, .game: true
        default: false
        }
    }

    var message: String {
        switch self {
        case .call: "Muted while another app uses the microphone."
        case .meeting: "Muted during a calendar event."
        case .screenLocked: "Muted while the screen is locked."
        case .media(let app?): "Muted while \(app) plays sound."
        case .media: "Muted while another app plays sound."
        case .screenShared: "Muted while your screen is shared or recorded."
        case .speakers: "Muted on speakers. Plays through headphones only."
        case .keyboard(let name): "Muted while \(name) is connected."
        case .app(let name): "Muted in \(name)."
        case .game(let name): "Muted while playing \(name)."
        case .quietHours: "Muted during quiet hours."
        case .place(let name?): "Muted at \(name)."
        case .place: "Muted away from your places."
        case .idle: "Muted after inactivity. Press any key to wake it."
        }
    }

    var symbol: String {
        switch self {
        case .call: "mic.fill"
        case .meeting: "calendar"
        case .screenLocked: "lock.fill"
        case .media: "music.note"
        case .screenShared: "rectangle.inset.filled.and.person.filled"
        case .speakers: "headphones"
        case .keyboard: "keyboard.fill"
        case .app: "speaker.slash.fill"
        case .game: "gamecontroller.fill"
        case .quietHours: "moon.fill"
        case .place: "location.fill"
        case .idle: "moon.zzz.fill"
        }
    }
}

/// The one status line shown in the menu bar panel and the settings
/// sidebar, so both always agree on what's happening and why.
enum PlaybackStatus: Equatable {
    case needsAccess
    /// `until` is when sounds come back by themselves, if they will.
    case off(shortcut: String, until: Date? = nil)
    case blocked(app: String)
    case muted(AutomaticMute)
    case playing(pack: String)

    static func from(trusted: Bool, enabled: Bool, offUntil: Date? = nil, shortcut: String,
                     secureInputApp: String?, mute: AutomaticMute?, pack: String) -> PlaybackStatus {
        if !trusted { return .needsAccess }
        if !enabled { return .off(shortcut: shortcut, until: offUntil) }
        if let app = secureInputApp { return .blocked(app: app) }
        if let mute { return .muted(mute) }
        return .playing(pack: pack)
    }

    var title: String {
        switch self {
        case .needsAccess: "Needs Accessibility access"
        case .off(_, let until?): "Sounds off until \(Self.resumeTime(until))"
        case .off: "Sounds off"
        case .blocked(let app): "Paused by \(app)"
        case .muted(.call): "Muted during a call"
        case .muted(.meeting): "Muted during a calendar event"
        case .muted(.screenLocked): "Muted while locked"
        case .muted(.media(let app?)): "Muted while \(app) plays"
        case .muted(.media): "Muted while media plays"
        case .muted(.screenShared): "Muted while sharing"
        case .muted(.speakers): "Muted on speakers"
        case .muted(.keyboard(let name)): "Muted while \(name) is connected"
        case .muted(.app(let name)): "Muted in \(name)"
        case .muted(.game(let name)): "Muted while playing \(name)"
        case .muted(.idle): "Muted after inactivity"
        case .muted(.quietHours): "Muted during quiet hours"
        case .muted(.place(let name?)): "Muted at \(name)"
        case .muted(.place): "Muted away from your places"
        case .playing(let pack): "Playing \(pack)"
        }
    }

    /// The title as VoiceOver is given it: the same words, with the day
    /// and the month of a timed off in full. "Wed" and "Jun" are for the
    /// eye, and a voice reads them as they stand.
    func spokenTitle(now: Date = Date(), calendar: Calendar = .current) -> String {
        guard case .off(_, let until?) = self else { return title }
        return "Sounds off until \(Self.resumeTime(until, now: now, calendar: calendar, spoken: true))"
    }

    /// When a timed off ends, in as few words as leave no doubt which day.
    /// A script can set it days ahead, and the Shortcuts action's 24 hours
    /// ends at the time it is now: "Sounds off until 14:30", read at 14:30.
    /// The time alone still says it for later today and for anything under
    /// half a day off (Until 8 AM, chosen in the evening). After that comes
    /// the day of the week, and past a week the date. Not "tomorrow": the
    /// line isn't written again at midnight, when that stops being true.
    /// `bareTimePrefix` goes before a time that stands alone ("at 14:30").
    /// `spoken` is for VoiceOver: the day and the month in full.
    static func resumeTime(_ until: Date, now: Date = Date(), calendar: Calendar = .current,
                           bareTimePrefix: String = "", spoken: Bool = false) -> String {
        let style = Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: until)).day ?? 0
        if days <= 0 || until.timeIntervalSince(now) < 12 * 3600 {
            return bareTimePrefix + until.formatted(style.hour().minute())
        }
        // Six days on at most: a week on is today's name again.
        if days < 7 { return until.formatted(style.weekday(spoken ? .wide : .abbreviated).hour().minute()) }
        let sameYear = calendar.component(.year, from: until) == calendar.component(.year, from: now)
        let month: Date.FormatStyle.Symbol.Month = spoken ? .wide : .abbreviated
        return until.formatted(sameYear ? style.month(month).day().hour().minute()
                                        : style.year().month(month).day().hour().minute())
    }

    /// One sentence of explanation, when the title alone isn't enough.
    var detail: String? {
        switch self {
        case .needsAccess:
            "Allow ThockBox in System Settings so it can hear key presses. Nothing you type leaves your Mac."
        case .off(let shortcut, _):
            "Turn it on here or with \(shortcut)."
        case .blocked(let app):
            "\(app) has secure input on, which hides key presses from other apps. That's normal in a password field. If it lasts, quit and reopen \(app)."
        case .muted(.idle):
            "Press any key to wake it."
        case .muted(.speakers):
            "It's set to mute on speakers (Settings › Muting). Connect headphones to hear keys."
        case .muted, .playing:
            nil
        }
    }

    var symbol: String {
        switch self {
        case .needsAccess: "exclamationmark.triangle.fill"
        case .off: "speaker.slash.fill"
        case .blocked: "lock.shield.fill"
        case .muted(let reason): reason.symbol
        case .playing: "speaker.wave.2.fill"
        }
    }

    /// Something the user has to act on, not a choice they made.
    /// Whether key presses make a sound right now; the menu bar icon shows
    /// "off" otherwise, including while access is missing or input is blocked.
    var isPlaying: Bool {
        if case .playing = self { return true }
        return false
    }

    var needsAttention: Bool {
        switch self {
        case .needsAccess, .blocked: true
        default: false
        }
    }
}
