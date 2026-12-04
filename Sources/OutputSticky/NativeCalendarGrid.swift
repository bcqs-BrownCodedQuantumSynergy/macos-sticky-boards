import AppKit
import SwiftUI
import StickyCore

enum CalendarGridPalette {
    static func defaultColorKey(for category: WorkCalendarCategory) -> BoardColorKey {
        switch category {
        case .research: return .purple
        case .policy: return .blue
        case .daily: return .green
        }
    }

    static func swatchColor(for key: BoardColorKey) -> NSColor {
        nsColor(hex: key.swatchHex())
    }

    static func color(for count: Int, category: WorkCalendarCategory, colorKey: BoardColorKey? = nil) -> NSColor {
        let resolved = colorKey ?? defaultColorKey(for: category)
        return nsColor(hex: resolved.heatmapHex(for: count, fourTier: category == .daily))
    }

    private static func nsColor(hex: UInt32) -> NSColor {
        NSColor(srgbRed: Double((hex >> 16) & 255) / 255,
                green: Double((hex >> 8) & 255) / 255,
                blue: Double(hex & 255) / 255, alpha: 1)
    }
}

/// One native drawing surface replaces hundreds of persistent SwiftUI button trees.
struct NativeCalendarGrid: NSViewRepresentable {
    let weeks: [[String]]
    let counts: [String: WorkDayCounts]
    let category: WorkCalendarCategory
    var colorKey: BoardColorKey? = nil
    let today: String
    @Binding var selectedDay: String?

    func makeNSView(context: Context) -> CalendarGridDrawingView {
        let view = CalendarGridDrawingView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: CalendarGridDrawingView, context: Context) {
        view.onSelect = { selectedDay = $0 }
        view.update(weeks: weeks, counts: counts, category: category, colorKey: colorKey, selected: selectedDay, today: today)
    }
}

final class CalendarGridDrawingView: NSView {
    static let step: CGFloat = 15
    private let cellSize: CGFloat = 12
    private let monthHeight: CGFloat = 14
    private let gridTop: CGFloat = 17
    private var today = WorkbenchDate.key()
    private(set) var weeks: [[String]] = []
    private var counts: [String: WorkDayCounts] = [:]
    private var category: WorkCalendarCategory = .daily
    private var colorKey: BoardColorKey? = nil
    private var selected: String?
    private var days: [String] = []
    private var dayIndices: [String: Int] = [:]
    private var accessibleDays: [String: CalendarGridDayElement] = [:]
    var onSelect: ((String) -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func update(weeks: [[String]], counts: [String: WorkDayCounts], category: WorkCalendarCategory,
                colorKey: BoardColorKey? = nil, selected: String?, today: String = WorkbenchDate.key()) {
        guard weeks != self.weeks || counts != self.counts || category != self.category || colorKey != self.colorKey || selected != self.selected || today != self.today else { return }
        self.today = today
        if weeks != self.weeks {
            self.weeks = weeks; days = weeks.flatMap { $0 }
            dayIndices = Dictionary(uniqueKeysWithValues: days.enumerated().map { ($0.element, $0.offset) })
            accessibleDays = accessibleDays.filter { dayIndices[$0.key] != nil }
            setFrameSize(NSSize(width: max(1, CGFloat(weeks.count) * Self.step - 1), height: 126))
            removeAllToolTips()
            addToolTip(bounds, owner: self, userData: nil)
        }
        self.counts = counts; self.category = category; self.colorKey = colorKey; self.selected = selected
        focusRingType = .none
        needsDisplay = true
        NSAccessibility.post(element: self, notification: .layoutChanged)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !weeks.isEmpty else { return }
        let lower = max(0, Int(floor(dirtyRect.minX / Self.step)) - 2)
        let upper = min(weeks.count - 1, Int(ceil(dirtyRect.maxX / Self.step)))
        guard lower <= upper else { return }
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.12)
        shadow.shadowBlurRadius = 0.6
        shadow.shadowOffset = NSSize(width: 0, height: -0.4)
        for column in lower...upper {
            let week = weeks[column]
            let labelDay = week.first(where: { $0.hasSuffix("-01") }) ?? (column == 0 ? week.first : nil)
            if let day = labelDay, let month = Int(day.dropFirst(5).prefix(2)) {
                let label = StickyFont.nsPlainAttributed("\(month)月", size: 8, color: NSColor(Ink.muted), shadow: shadow)
                label.draw(at: NSPoint(x: CGFloat(column) * Self.step + 1, y: (monthHeight - label.size().height) / 2))
            }
            for row in week.indices {
                let day = week[row], rect = cellRect(column: column, row: row)
                CalendarGridPalette.color(for: counts[day]?[category] ?? 0, category: category, colorKey: colorKey).setFill()
                NSBezierPath(rect: rect).fill()
                if selected == day {
                    NSColor(Ink.main).setStroke()
                    let outline = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
                    outline.lineWidth = 1; outline.stroke()
                }
            }
        }
    }

    private func cellRect(column: Int, row: Int) -> NSRect {
        NSRect(x: CGFloat(column) * Self.step + 1, y: gridTop + CGFloat(row) * Self.step,
               width: cellSize, height: cellSize)
    }
    func rect(for day: String) -> NSRect? {
        guard let index = dayIndices[day] else { return nil }
        return cellRect(column: index / 7, row: index % 7)
    }
    func day(at point: NSPoint) -> String? {
        guard point.x >= 1, point.y >= gridTop else { return nil }
        let column = Int((point.x - 1) / Self.step), row = Int((point.y - gridTop) / Self.step)
        guard weeks.indices.contains(column), weeks[column].indices.contains(row),
              cellRect(column: column, row: row).contains(point) else { return nil }
        return weeks[column][row]
    }
    func label(for day: String) -> String {
        "\(day) · \(category.rawValue) \(counts[day]?[category] ?? 0) 项"
    }
    @discardableResult func select(_ day: String) -> Bool {
        guard dayIndices[day] != nil else { return false }
        let old = selected
        selected = day; needsDisplay = true; onSelect?(day)
        if let old, let child = accessibleDays[old] { NSAccessibility.post(element: child, notification: .valueChanged) }
        if let child = accessibleDays[day] { NSAccessibility.post(element: child, notification: .valueChanged) }
        return true
    }
    override func mouseDown(with event: NSEvent) {
        guard let day = day(at: convert(event.locationInWindow, from: nil)) else { return }
        window?.makeFirstResponder(self)
        select(day)
    }
    override func keyDown(with event: NSEvent) {
        let delta: Int
        switch event.keyCode {
        case 123: delta = -7
        case 124: delta = 7
        case 125: delta = 1
        case 126: delta = -1
        default: super.keyDown(with: event); return
        }
        let start = dayIndices[selected ?? today] ?? 0
        let index = min(max(0, start + delta), max(0, days.count - 1))
        guard days.indices.contains(index) else { return }
        select(days[index])
        if let rect = rect(for: days[index]) { scrollToVisible(rect) }
    }
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag,
                    point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        day(at: point).map { label(for: $0) } ?? ""
    }

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
        // Expose actual buttons to assistive tools without building visual control trees.
        days.compactMap { day -> CalendarGridDayElement? in
            guard let rect = rect(for: day), visibleRect.intersects(rect) else { return nil }
            if let existing = accessibleDays[day] { return existing }
            let child = CalendarGridDayElement(owner: self, day: day)
            accessibleDays[day] = child
            return child
        }
    }
    func isSelected(_ day: String) -> Bool { selected == day }
}

private final class CalendarGridDayElement: NSAccessibilityElement {
    weak var owner: CalendarGridDrawingView?
    let day: String
    init(owner: CalendarGridDrawingView, day: String) {
        self.owner = owner; self.day = day
        super.init()
        setAccessibilityParent(owner)
        setAccessibilityRole(.button)
    }
    override func isAccessibilityEnabled() -> Bool { owner?.rect(for: day) != nil }
    override func accessibilityLabel() -> String? { owner?.label(for: day) }
    override func accessibilityHelp() -> String? { owner?.label(for: day) }
    override func accessibilityValue() -> Any? { owner?.isSelected(day) ?? false }
    override func isAccessibilitySelected() -> Bool { owner?.isSelected(day) ?? false }
    override func accessibilityFrame() -> NSRect {
        guard let owner, let rect = owner.rect(for: day), let window = owner.window else { return .zero }
        return window.convertToScreen(owner.convert(rect, to: nil))
    }
    override func accessibilityPerformPress() -> Bool { owner?.select(day) ?? false }
}
