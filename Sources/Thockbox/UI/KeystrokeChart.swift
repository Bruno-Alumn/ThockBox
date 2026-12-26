import Charts
import SwiftUI

/// Keystrokes per day for the last week, in the settings window.
struct KeystrokeChart: View {
    @ObservedObject var counts: ActivityCounts
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let bars = Paint.bars(moreContrast: contrast == .increased, dark: scheme == .dark).color
        Chart(counts.shown.lastWeek()) { day in
            BarMark(x: .value("Day", day.date, unit: .day),
                    y: .value("Keystrokes", day.count))
                .foregroundStyle(bars)
                .cornerRadius(3)
                // VoiceOver reads each bar as "Monday, 1,234 keystrokes".
                .accessibilityLabel(Self.dayName(day.date))
                .accessibilityValue(Self.spoken(day.count))
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) {
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let count = value.as(Int.self) { Text(count, format: .number.notation(.compactName)) }
                }
            }
        }
        .frame(height: 110)
    }

    static func spoken(_ count: Int) -> String {
        count == 1 ? "\(count.formatted()) keystroke" : "\(count.formatted()) keystrokes"
    }

    /// "Monday": the day a bar is for, as VoiceOver reads it. The calendar
    /// and the language are parameters so tests can pick them.
    static func dayName(_ day: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.wide)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        style.locale = locale
        return day.formatted(style)
    }
}

/// Today's keystrokes by hour, to see when you type most.
struct HourlyChart: View {
    @ObservedObject var counts: ActivityCounts
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let bars = Paint.bars(moreContrast: contrast == .increased, dark: scheme == .dark).color
        Chart(Array(counts.shown.todayByHour.enumerated()), id: \.offset) { hour, count in
            BarMark(x: .value("Hour", hour), y: .value("Keystrokes", count))
                .foregroundStyle(bars)
                .cornerRadius(2)
                .accessibilityLabel(Self.spokenHour(hour))
                .accessibilityValue(KeystrokeChart.spoken(count))
        }
        .chartXScale(domain: -0.5...23.5)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18]) { value in
                // Centered under the hour's bar; by default a label starts at
                // its tick, so "6" looked like it belonged to the bar after.
                AxisValueLabel(anchor: .top) {
                    if let hour = value.as(Int.self) { Text(Self.hourName(hour)) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let count = value.as(Int.self) { Text(count, format: .number.notation(.compactName)) }
                }
            }
        }
        .frame(height: 90)
    }

    /// "6 AM" or "18", whichever the user's clock uses. The name of that
    /// hour on any day, so not worked out from today's date: the day the
    /// clocks go forward has no 2 AM, and the bar for it was read as
    /// "3 AM", like the bar after it.
    /// `locale` is a parameter so tests can pick the region.
    static func hourName(_ hour: Int, locale: Locale = .current) -> String {
        // A day in a time zone whose clocks never change.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let date = calendar.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour)) ?? Date()
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = .gmt
        style.locale = locale
        return date.formatted(style)
    }

    /// The hour as VoiceOver reads a bar: "6:00 AM" or "18:00". On a
    /// 24-hour clock the name under the chart is a bare number, and a bar
    /// read "18, 240 keystrokes".
    static func spokenHour(_ hour: Int) -> String {
        var time = Date.FormatStyle.dateTime.hour().minute()
        time.timeZone = .gmt
        return Date(timeIntervalSinceReferenceDate: TimeInterval(hour) * 3600).formatted(time)
    }
}
