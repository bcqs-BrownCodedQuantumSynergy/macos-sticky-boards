import SwiftUI
import AppKit
import StickyCore

struct DateFilterCalendar: View {
    @Binding var selection: Date?
    let today: Date
    var onConfirm: (() -> Void)? = nil
    @State private var month = Date()
    @State private var lastClickedDay: String?
    @State private var lastClickTime = Date.distantPast
    @FocusState private var focusedDay: String?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
    private var selectedKey: String? { selection.map { WorkbenchDate.key($0) } }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(StickyFont.plainAttributed(WorkbenchDate.display(month, format: "yyyy年M月"), size: 13, bold: true))
                Spacer(minLength: 0)
                monthButton("上个月", symbol: "chevron.left", offset: -1)
                monthButton("下个月", symbol: "chevron.right", offset: 1)
            }
            .frame(height: 24)
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(["日", "一", "二", "三", "四", "五", "六"].enumerated()), id: \.offset) { _, name in
                    Text(name).font(StickyFont.regular(10))
                        .foregroundStyle(Ink.muted).frame(maxWidth: .infinity).frame(height: 18)
                        .accessibilityHidden(true)
                }
                ForEach(MonthGrid.days(containing: month), id: \.self) { day in dayButton(day) }
            }
        }
        .foregroundStyle(Ink.main)
        .quietFocusAppearance()
        .onMoveCommand { direction in
            let offset: Int
            switch direction {
            case .left: offset = -1
            case .right: offset = 1
            case .up: offset = -7
            case .down: offset = 7
            default: return
            }
            let base = focusedDay.flatMap { WorkbenchDate.completeDate($0) } ?? selection ?? today
            if let date = WorkbenchDate.calendar.date(byAdding: .day, value: offset, to: base) {
                selection = date
            }
        }
        .onAppear { month = MonthGrid.start(of: selection ?? today) }
        .onChange(of: selectedKey) { _ in
            if let selection {
                month = MonthGrid.start(of: selection)
                focusedDay = WorkbenchDate.key(selection)
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("日期日历")
    }

    private func monthButton(_ label: String, symbol: String, offset: Int) -> some View {
        Button {
            if let date = WorkbenchDate.calendar.date(byAdding: .month, value: offset, to: month) {
                month = MonthGrid.start(of: date)
            }
        } label: {
            Image(systemName: symbol).font(.system(size: 10, weight: .medium))
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private func dayButton(_ day: Date) -> some View {
        let key = WorkbenchDate.key(day)
        let selected = key == selectedKey
        let currentMonth = WorkbenchDate.calendar.isDate(day, equalTo: month, toGranularity: .month)
        let isToday = key == WorkbenchDate.key(today)
        return Button {
            let clickTime = Date()
            let confirms = NSApp.currentEvent?.clickCount == 2 ||
                (lastClickedDay == key && clickTime.timeIntervalSince(lastClickTime) <= NSEvent.doubleClickInterval)
            selection = day
            focusedDay = key
            lastClickedDay = key
            lastClickTime = clickTime
            if confirms { onConfirm?() }
        } label: {
            Text("\(WorkbenchDate.calendar.component(.day, from: day))")
                .font(selected ? StickyFont.bold(11) : StickyFont.regular(11)).monospacedDigit()
                .foregroundStyle(selected ? .white : currentMonth ? Ink.main : Ink.muted.opacity(0.55))
                .frame(maxWidth: .infinity).frame(height: 24)
                .background(selected ? Ink.accent : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(isToday && !selected ? Ink.accent.opacity(0.55) : .clear, lineWidth: 0.7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(key).accessibilityLabel("筛选日期 \(key)")
        .focusable().focused($focusedDay, equals: key)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}


/// Shared editor calendar: a single click previews; double click confirms and closes.
struct TaskDatePicker: View {
    @Binding var selection: Date
    let today: Date
    let label: String
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 7) {
                Image(systemName: "calendar")
                Text(WorkbenchDate.key(selection)).monospacedDigit()
                Image(systemName: "chevron.down").font(.system(size: 9))
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(FrostedSurface(cornerRadius: 5))
        }
        .buttonStyle(.plain).accessibilityLabel(label)
        .accessibilityValue(WorkbenchDate.key(selection))
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button("回到今天") { selection = today; showing = false }
                    Spacer()
                    Button("完成") { showing = false }
                }.controlSize(.small)
                DateFilterCalendar(selection: Binding(get: { selection }, set: {
                    if let date = $0 { selection = date }
                }), today: today, onConfirm: { showing = false })
                Text("单击选择，双击确认日期").font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
            }
            .font(StickyFont.regular(11)).padding(14).frame(width: 266)
            .background(Ink.paper).quietFocusAppearance()
        }
    }
}
