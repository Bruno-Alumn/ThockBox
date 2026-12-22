import Charts
import SwiftUI

/// Keystrokes per day for the last week, in the settings window.
struct KeystrokeChart: View {
    @ObservedObject var store: StatsStore

    var body: some View {
        Chart(store.shown.lastWeek()) { day in
            BarMark(x: .value("Day", day.date, unit: .day),
                    y: .value("Keystrokes", day.count))
                .foregroundStyle(Color.thockCoral)
                .cornerRadius(3)
                // VoiceOver reads each bar as "Monday, 1,234 keystrokes".
                .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide)))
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
}

/// Today's keystrokes by hour, to see when you type most.
struct HourlyChart: View {
    @ObservedObject var store: StatsStore

    var body: some View {
        Chart(Array(store.shown.todayByHour.enumerated()), id: \.offset) { hour, count in
            BarMark(x: .value("Hour", hour), y: .value("Keystrokes", count))
                .foregroundStyle(Color.thockCoral)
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

    /// "6 AM" or "18", whichever the user's clock uses.
    static func hourName(_ hour: Int) -> String {
        // That hour on a day that has all 24, read where the clocks never
        // change. Taken from today's date, the hour the clocks skip in
        // spring got the next hour's name ("1 AM, 3 AM, 3 AM"), and where
        // they change at midnight the first label under the chart read
        // "1 AM".
        var name = Date.FormatStyle.dateTime.hour()
        name.timeZone = .gmt
        return Date(timeIntervalSinceReferenceDate: TimeInterval(hour) * 3600).formatted(name)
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
