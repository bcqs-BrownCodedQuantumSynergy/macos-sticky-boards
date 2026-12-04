import SwiftUI
import StickyCore

struct WorkCalendarView: View {
    let weeks: [[String]]
    let counts: [String: WorkDayCounts]
    let today: String
    let viewportWidth: CGFloat
    let boards: BoardPreferences
    @ObservedObject var calendarSync: CalendarSyncCoordinator
    let refreshCalendar: () -> Void
    @State private var selectedDay: String?
    @State private var category: WorkCalendarCategory = .daily
    private let cellSize: CGFloat = 12
    private let cellSpacing: CGFloat = 3

    private var activeCategory: WorkCalendarCategory {
        boards.isVisible(category) ? category : (boards.visibleSlots.last ?? .daily)
    }

    private var total: WorkDayCounts {
        Set(weeks.flatMap { $0 }).reduce(into: WorkDayCounts()) { sum, key in
            sum.research += counts[key]?.research ?? 0
            sum.daily += counts[key]?.daily ?? 0
            sum.policy += counts[key]?.policy ?? 0
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("工作日历").subtleDepth().font(StickyFont.bold(13))
                SharedCalendarButton(coordinator: calendarSync, refresh: refreshCalendar)
                Spacer()
                Text(StickyFont.plainAttributed("近一年 · \(boards.title(for: activeCategory)) \(total[activeCategory])", size: 9))
                    .subtleDepth()
                    .foregroundStyle(Ink.muted)
                    .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            }
            HStack(alignment: .top, spacing: 5) {
                VStack(spacing: cellSpacing) {
                    Color.clear.frame(width: 11, height: 14)
                    ForEach(Array(["日", "一", "二", "三", "四", "五", "六"].enumerated()), id: \.offset) { _, name in
                        Text(name).subtleDepth().font(StickyFont.regular(8)).foregroundStyle(Ink.muted)
                            .frame(width: 11, height: cellSize)
                    }
                }
                .fixedSize(horizontal: true, vertical: true)
                .accessibilityHidden(true)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: true) {
                        NativeCalendarGrid(weeks: weeks, counts: counts, category: activeCategory,
                                           colorKey: boards.color(for: activeCategory),
                                           today: today, selectedDay: $selectedDay)
                            .frame(width: max(1, CGFloat(weeks.count) * 15 - 1), height: 126)
                            // Match the former lazy stack's vertical alignment in the unchanged scroll view.
                            .offset(y: 6.5)
                            .overlay(alignment: .topLeading) {
                                // Lightweight week anchors preserve the existing scroll container and chrome.
                                HStack(spacing: 3) {
                                    ForEach(weeks, id: \.self) { week in
                                        Color.clear.frame(width: 12, height: 1).id(week)
                                    }
                                }
                                .padding(.horizontal, 1)
                                .allowsHitTesting(false).accessibilityHidden(true)
                            }
                    }
                    .frame(height: 130)
                    .onAppear {
                        DispatchQueue.main.async { proxy.scrollTo(week(containing: selectedDay ?? today), anchor: .trailing) }
                    }
                    .onChange(of: weeks) { _ in proxy.scrollTo(week(containing: today), anchor: .trailing) }
                    .onChange(of: viewportWidth) { _ in
                        DispatchQueue.main.async { proxy.scrollTo(week(containing: selectedDay ?? today), anchor: .trailing) }
                    }
                }
            }
            Text(StickyFont.plainAttributed(description(for: selectedDay ?? today), size: 9))
                .subtleDepth()
                .foregroundStyle(Ink.muted)
                .accessibilityLabel("选中日期：\(description(for: selectedDay ?? today))")
            HStack(spacing: 5) {
                Spacer(minLength: 0)
                ForEach(boards.visibleSlots) { value in legendKey(value) }
                HStack(spacing: 3) {
                    Text("少").subtleDepth()
                    LinearGradient(
                        colors: (activeCategory == .daily ? [0, 1, 2, 3, 6] : [0, 1, 2])
                            .map { color(for: $0, category: activeCategory) },
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(width: 48, height: 9)
                    .accessibilityHidden(true)
                    Text("多").subtleDepth()
                }
                // Keep category buttons and scale endpoints fixed across categories.
                .frame(width: 78, alignment: .leading)
            }
            .font(StickyFont.regular(9)).foregroundStyle(Ink.muted)
        }
        .onChange(of: boards) { updated in
            if !updated.isVisible(category) {
                category = updated.visibleSlots.last ?? .daily
            }
        }
    }

    private func week(containing day: String) -> [String] {
        weeks.first(where: { $0.contains(day) }) ?? weeks.last ?? []
    }

    private func legendKey(_ value: WorkCalendarCategory) -> some View {
        Button { category = value } label: {
            HStack(spacing: 2.5) {
                Rectangle().fill(color(for: 6, category: value))
                    .frame(width: 8, height: 8).accessibilityHidden(true)
                Text(boards.title(for: value)).subtleDepth()
            }
            .padding(.horizontal, 3).padding(.vertical, 3)
            .background(color(for: 6, category: value).opacity(activeCategory == value ? 0.12 : 0))
            .clipShape(RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain).fixedSize()
        .accessibilityLabel("显示\(boards.title(for: value))工作日历")
        .accessibilityAddTraits(activeCategory == value ? .isSelected : [])
    }

    private func color(for count: Int, category: WorkCalendarCategory) -> Color {
        Color(nsColor: CalendarGridPalette.color(for: count, category: category, colorKey: boards.color(for: category)))
    }

    private func description(for key: String) -> String {
        let value = counts[key] ?? WorkDayCounts()
        return "\(key) · \(boards.title(for: activeCategory)) \(value[activeCategory]) 项"
    }
}
