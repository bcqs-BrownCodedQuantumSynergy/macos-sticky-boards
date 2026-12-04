import SwiftUI
import StickyCore

/// Cards are 28 points high with a 4 point gap in both lists.
struct ReorderableTaskRows<Item: Identifiable, Content: View>: View where Item.ID == String {
    let items: [Item]
    var startingAt = 1
    let enabled: Bool
    let move: (String, String) -> Void
    var rowHeight: (Item) -> CGFloat = { _ in 28 }
    var detail: ((Item) -> AnyView?)? = nil
    @ViewBuilder let content: (Item, TaskNumber) -> Content
    @GestureState private var drag: RowDrag?

    private var ids: [String] { items.map(\.id) }

    private func target(for source: String, translation: CGFloat) -> String? {
        guard let index = ids.firstIndex(of: source), !ids.isEmpty else { return nil }
        var position: CGFloat = 14
        let anchors = items.map { item -> CGFloat in
            defer { position += rowHeight(item) + 4 }
            return position
        }
        let dragged = anchors[index] + translation
        let destination = anchors.indices.min { abs(anchors[$0] - dragged) < abs(anchors[$1] - dragged) } ?? index
        return ids[destination]
    }

    private var targetID: String? {
        guard let drag else { return nil }
        return target(for: drag.id, translation: drag.translation)
    }

    private func reorderGesture(for id: String) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .updating($drag) { value, state, _ in
                guard enabled else { return }
                state = RowDrag(id: id, translation: value.translation.height)
            }
            .onEnded { value in
                guard enabled, let destination = target(for: id, translation: value.translation.height) else { return }
                move(id, destination)
            }
    }

    var body: some View {
        VStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                VStack(spacing: 4) {
                    content(item, TaskNumber(number: startingAt + index, index: index, ids: ids,
                                             enabled: enabled, move: move))
                        .contentShape(Rectangle())
                        .highPriorityGesture(reorderGesture(for: item.id))
                    if let extra = detail?(item) { extra }
                }
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .stroke(Ink.accent.opacity(targetID == item.id && drag?.id != item.id ? 0.8 : 0), lineWidth: 1.5)
                        .allowsHitTesting(false))
                    .shadow(color: .black.opacity(drag?.id == item.id ? 0.12 : 0), radius: 4, y: 3)
                    .offset(y: drag?.id == item.id ? drag?.translation ?? 0 : 0)
                    .zIndex(drag?.id == item.id ? 1 : 0)
            }
        }
    }
}

private struct RowDrag {
    let id: String
    let translation: CGFloat
}

struct TaskNumber: View {
    let number: Int
    let index: Int
    let ids: [String]
    let enabled: Bool
    let move: (String, String) -> Void
    var categoryTint: Color? = nil
    var lightText = false
    var categoryCompleted = false

    func categoryBadge(_ color: Color, completed: Bool = false) -> TaskNumber {
        var copy = self; copy.categoryTint = color; copy.categoryCompleted = completed; return copy
    }

    func whiteText(_ enabled: Bool) -> TaskNumber {
        var copy = self; copy.lightText = enabled; return copy
    }

    var body: some View {
        Text("\(number)")
            .font(StickyFont.latin(11)).monospacedDigit()
            .foregroundStyle(lightText ? Color.white : categoryTint == nil ? Ink.muted : Color(red: 0.055, green: 0.25, blue: 0.18))
            .shadow(color: .white.opacity(categoryTint != nil && !lightText ? 0.85 : 0), radius: 1, x: 0, y: 0.5)
            .shadow(color: Color(red: 0.04, green: 0.19, blue: 0.13).opacity(categoryTint != nil ? 0.20 : 0), radius: 0.7, x: 0, y: 0.7)
            .frame(width: categoryTint == nil ? 16 : 26, height: categoryTint == nil ? 28 : 22)
            .background {
                if let categoryTint {
                    HStack(spacing: 0) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(TodoCategoryPalette.gradient(for: categoryTint, completed: categoryCompleted))
                            .frame(width: 3)
                            .background {
                                if lightText {
                                    RoundedRectangle(cornerRadius: 2.25, style: .continuous)
                                        .fill(Color(white: 0.96))
                                        .padding(-0.75)
                                }
                            }
                        Spacer(minLength: 0)
                    }
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .frame(height: 28)
            .contentShape(Rectangle())
            .accessibilityLabel("第\(number)项，拖动排序")
            .help("按住事项上下拖动，松开保存顺序")
            .accessibilityAction(named: "上移") {
                if enabled && index > 0 { move(ids[index], ids[index - 1]) }
            }
            .accessibilityAction(named: "下移") {
                if enabled && index + 1 < ids.count { move(ids[index], ids[index + 1]) }
            }
    }
}


struct TaskRowDate: View {
    let date: String
    let now: Date
    var overdue = false
    var emphasized = false
    var accent: Color = Ink.accent

    var body: some View {
        Text(StickyFont.plainAttributed(WorkbenchDate.taskDateLabel(date, relativeTo: now), size: 9, bold: emphasized))
            .subtleDepth().monospacedDigit().fixedSize()
            .foregroundStyle(emphasized ? Color.white : overdue ? Ink.unfinished : Ink.muted)
            .help(date)
    }
}

/// Quiet unfinished state; completion remains visibly affirmative.
struct TaskCompletionMark: View {
    let completed: Bool
    var onDarkSurface = false
    var body: some View {
        Image(systemName: completed ? "checkmark.square.fill" : "xmark.square")
            .font(.system(size: 14))
            .foregroundStyle(onDarkSurface ? Color.white : completed ? Ink.completed : Ink.muted.opacity(0.65))
            .frame(width: 18, height: 28)
    }
}
