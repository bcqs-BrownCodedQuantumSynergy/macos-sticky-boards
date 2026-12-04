import Foundation
import StickyCore

/// Keeps the displayed day current even while network synchronization is busy.
@MainActor final class DayChangeClock {
    private let currentDate: () -> Date
    private let onChange: (Date) -> Void
    private var timer: DispatchSourceTimer?

    init(now: @escaping () -> Date = Date.init, onChange: @escaping (Date) -> Void) {
        currentDate = now
        self.onChange = onChange
    }

    func start() { update() }

    func update() {
        timer?.cancel()
        let current = currentDate()
        onChange(current)
        let calendar = WorkbenchDate.calendar
        guard let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: current)) else { return }
        let next = DispatchSource.makeTimerSource(queue: .main)
        next.schedule(deadline: .now() + max(0.001, midnight.timeIntervalSince(current)), leeway: .milliseconds(30))
        next.setEventHandler { [weak self] in
            Task { @MainActor in self?.update() }
        }
        timer = next
        next.resume()
    }

    deinit { timer?.cancel() }
}
