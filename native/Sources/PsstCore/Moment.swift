import Foundation

/// Names a moment the way a person would, seen from now.
public enum Moment {
    /// "14:05", "tomorrow 14:05", "Jan 3, 14:05". The time is written as the Mac writes it, the words are English like all others.
    public static func name(_ time: Date, seen now: Date, calendar: Calendar = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) -> String {
        let clock = time.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone))
        if calendar.isDate(time, inSameDayAs: now) { return clock }
        if let next = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(time, inSameDayAs: next) { return "tomorrow \(clock)" }
        let day = Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).day()
        return "\(time.formatted(day)), \(clock)"
    }
    /// "45s", "12m", "3h", "2d". Nil: it is over.
    public static func left(until time: Date, seen now: Date) -> String? {
        let left = time.timeIntervalSince(now)
        guard left > 0 else { return nil }
        return left < 60 ? "\(Int(left.rounded(.up)))s" : left < 3600 ? "\(Int(left / 60))m" : left < 86400 ? "\(Int(left / 3600))h" : "\(Int(left / 86400))d"
    }
}
