import Foundation

enum Timestamp {
    static func render(_ date: Date, calendar: Calendar) -> String {
        date.formatted(
            Date.ISO8601FormatStyle(timeZone: calendar.timeZone).timeZoneSeparator(.colon))
    }
}
