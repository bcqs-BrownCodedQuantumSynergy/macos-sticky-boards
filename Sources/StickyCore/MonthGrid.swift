import Foundation

public enum MonthGrid {
    public static func start(of date: Date) -> Date {
        WorkbenchDate.calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    public static func days(containing date: Date) -> [Date] {
        let calendar = WorkbenchDate.calendar
        let first = start(of: date)
        let leading = calendar.component(.weekday, from: first) - 1
        guard let start = calendar.date(byAdding: .day, value: -leading, to: first) else { return [] }
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }
}
