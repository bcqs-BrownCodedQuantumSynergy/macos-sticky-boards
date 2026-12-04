import SwiftUI
import StickyCore

struct TodoView: View {
    @ObservedObject var model: AppModel
    @State private var selectedDay: Date?
    @State private var showingDateFilter = false
    @State private var showingCategoryFilter = false
    @State private var filter: TaskStatusFilter = .all
    @State private var categoryIDs: Set<String> = []
    @State private var deleting: TodoItem?
    @State private var expandedIDs: Set<String> = []

    private var dayKey: String? { selectedDay.map { WorkbenchDate.key($0) } }
    private var today: String { WorkbenchDate.key(model.now) }
    private var categoryNames: Set<String> {
        Set(model.todoCategoryCatalog.filter { categoryIDs.contains($0.id) }.map(\.name))
    }
    private var categoryCandidates: [TodoItem] {
        TodoList.items(model.todos.filter { !model.taskBoards.policyDailyIDs.contains($0.id) }, on: dayKey, status: filter)
    }
    private var visible: [TodoItem] {
        model.orderedTodos(categoryCandidates.filter { categoryIDs.isEmpty || categoryNames.contains($0.category) })
    }
    private var emptyMessage: String {
        let range = selectedDay == nil ? "" : "所选日期"
        return filter == .all ? "\(range)暂无待办，点击“新增待办”添加。" : "\(range)暂无\(filter.rawValue)待办。"
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    if !model.todoError.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(model.todoError).font(StickyFont.regular(11)).foregroundStyle(Ink.unfinished)
                                .textSelection(.enabled)
                            Button("重新读取待办", action: model.reloadTodos).font(StickyFont.regular(11))
                        }
                    }
                    if !model.todoToast.isEmpty {
                        HStack {
                            Text(model.todoToast).font(StickyFont.regular(11)).foregroundStyle(Ink.completed)
                            Spacer()
                            if model.lastDeletedTodo != nil {
                                Button("撤销删除", action: model.undoTodoDeletion).font(StickyFont.regular(11))
                            }
                        }
                    }
                    if visible.isEmpty {
                        Text(emptyMessage).subtleDepth()
                            .font(StickyFont.regular(12)).foregroundStyle(Ink.muted)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    } else {
                        rows(visible)
                    }
                }
                .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 6)
            }
            HStack(spacing: 6) {
                Image(systemName: "internaldrive").accessibilityHidden(true)
                Text("待办保存在本机 · 自动保存").subtleDepth()
                Spacer()
            }
            .font(StickyFont.regular(9)).foregroundStyle(Ink.muted)
            .padding(.horizontal, 14).padding(.vertical, 5)
            .background(FrostedSurface(cornerRadius: 0, raised: false))
        }
        .sheet(isPresented: $model.editingTodo) { TodoEditor(model: model) }
        .sheet(isPresented: $model.managingTodoCategories) { CategoryManagerView(model: model) }
        .alert("删除这项待办？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { item in
            Button("取消", role: .cancel) { deleting = nil }
            Button("删除", role: .destructive) {
                model.deleteTodo(item)
                deleting = nil
            }
        } message: { item in Text(RichTaskText.plainText(item.title)) }
        .onChange(of: model.editingTodo) { editing in
            guard !editing, model.editingNewTodo,
                  model.todos.contains(where: { $0.id == model.todoDraft.id }) else { return }
            if selectedDay != nil {
                selectedDay = WorkbenchDate.completeDate(model.todoDraft.scheduledDate) ?? selectedDay
            }
            filter = .all; categoryIDs = []
        }
        .onChange(of: model.todos) { items in
            expandedIDs.formIntersection(Set(items.filter { !$0.subtasks.isEmpty }.map(\.id)))
        }
        .onChange(of: model.todoCategoryCatalog) { entries in
            categoryIDs.formIntersection(Set(entries.map(\.id)))
        }
    }

    private var dailyTitle: String { model.boardPreferences.title(for: .daily) }
    private var policyTitle: String { model.boardPreferences.title(for: .policy) }

    private var toolbar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(dailyTitle).subtleDepth().font(StickyFont.bold(12)).fixedSize()
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Button { showingDateFilter = true } label: {
                    FilterChipLabel(title: "日期", active: selectedDay != nil)
                }
                    .buttonStyle(.plain)
                    .accessibilityLabel("日期")
                    .accessibilityValue(dayKey ?? "全部日期")
                    .help(dayKey.map { "筛选日期：\($0)" } ?? "当前显示全部日期")
                    .popover(isPresented: $showingDateFilter) { dateFilterPopover }
                Button { showingCategoryFilter = true } label: {
                    FilterChipLabel(title: "分类", active: !categoryIDs.isEmpty)
                }
                .buttonStyle(.plain)
                .help(categoryIDs.isEmpty ? "全部分类" : "分类：\(categoryNames.sorted().joined(separator: "、"))")
                .accessibilityLabel("分类")
                .popover(isPresented: $showingCategoryFilter) { categoryFilterPopover }
                Spacer(minLength: 0)
                Button { model.beginAddingTodo(on: dayKey ?? today) } label: {
                    Label { Text("新增待办").subtleDepth() } icon: { Image(systemName: "plus") }
                }
                .buttonStyle(PrimaryButton()).disabled(model.todoReadFailed).fixedSize()
                .accessibilityLabel("新增\(dailyTitle)")
            }
            .overlay {
                CompactFilter(title: "\(dailyTitle)状态", options: TaskStatusFilter.allCases, selection: $filter)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    private var categoryFilterPopover: some View {
        VStack(alignment: .leading, spacing: 2) {
            categoryOption(nil, title: "全部分类", count: categoryCandidates.count)
            Divider().overlay(Ink.line)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.todoCategoryCatalog) { entry in
                        categoryOption(entry.id, title: entry.name, count: categoryCandidates.filter { $0.category == entry.name }.count)
                    }
                }
            }
            .frame(height: min(208, max(24, CGFloat(model.todoCategoryCatalog.count) * 26 - 2)))
            Divider().overlay(Ink.line)
            Button {
                showingCategoryFilter = false
                DispatchQueue.main.async { model.beginManagingTodoCategories() }
            } label: {
                Text("管理分类").frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(model.todoReadFailed).foregroundStyle(Ink.accent)
        }
        .font(StickyFont.regular(11)).padding(6).frame(width: 190)
        .background(Ink.paper).foregroundStyle(Ink.main)
        .quietFocusAppearance()
    }

    private func categoryOption(_ id: String?, title: String, count: Int) -> some View {
        let selected = id.map { categoryIDs.contains($0) } ?? categoryIDs.isEmpty
        return Button {
            if let id {
                if categoryIDs.contains(id) { categoryIDs.remove(id) }
                else { categoryIDs.insert(id) }
            } else { categoryIDs.removeAll() }
        } label: {
            HStack {
                if let id, let entry = model.todoCategoryCatalog.first(where: { $0.id == id }) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(TodoCategoryPalette.gradient(for: TodoCategoryPalette.accent(for: entry.colorKey, catalog: model.todoCategoryCatalog)))
                        .frame(width: 10, height: 10).accessibilityHidden(true)
                }
                Text(title).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Text("\(count)").monospacedDigit().foregroundStyle(Ink.muted)
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .foregroundStyle(selected ? Ink.accent : Ink.muted.opacity(0.45))
            }
            .padding(.horizontal, 8).frame(height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("\(title)，\(count) 项").help(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var dateFilterPopover: some View {
        let calendarWidth: CGFloat = 238
        return VStack(alignment: .leading, spacing: 10) {
            Text("日期筛选").font(StickyFont.bold(14))
            HStack(spacing: 8) {
                Button("回到今天") {
                    selectedDay = model.now
                    showingDateFilter = false
                }
                Button("取消日期筛选") {
                    selectedDay = nil
                    showingDateFilter = false
                }
                Spacer(minLength: 0)
                Button("完成") { showingDateFilter = false }
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.small)
            DateFilterCalendar(selection: $selectedDay, today: model.now)
            Text(StickyFont.plainAttributed(dayKey.map { "正在筛选：\($0)" } ?? "当前显示全部日期", size: 11))
                .foregroundStyle(.secondary)
        }
        .font(StickyFont.regular(11))
        .frame(width: calendarWidth).padding(16).background(Ink.paper)
        .quietFocusAppearance()
    }

    private func rows(_ items: [TodoItem], startingAt number: Int = 1) -> some View {
        ReorderableTaskRows(items: items, startingAt: number, enabled: !model.todoReadFailed,
                            move: { model.moveTodo($0, to: $1) },
                            rowHeight: { item in 28 + (isExpanded(item) ? childListHeight(item) + 14 : 0) },
                            detail: { item in isExpanded(item) ? AnyView(inlineSubtasks(item)) : nil }) { item, handle in
            row(item, number: handle)
        }
    }

    private func isExpanded(_ item: TodoItem) -> Bool {
        !item.subtasks.isEmpty && expandedIDs.contains(item.id)
    }

    private func childListHeight(_ item: TodoItem) -> CGFloat {
        min(CGFloat(item.subtasks.count) * 32 - 4, 170)
    }

    private func inlineSubtasks(_ item: TodoItem) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(item.subtasks.filter { !$0.completed } + item.subtasks.filter { $0.completed }) { child in
                    Button { model.toggleTodoSubtask(parentID: item.id, subtaskID: child.id) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: child.completed ? "checkmark.square.fill" : "square")
                                .font(.system(size: 13))
                                .foregroundStyle(child.completed ? Ink.completed : Ink.muted)
                            Text(StickyFont.attributed(child.title, size: 11)).strikethrough(child.completed)
                                .foregroundStyle(child.completed ? Ink.muted : Ink.main)
                                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            Text(child.completed ? "已完成" : "未完成")
                                .font(StickyFont.regular(10))
                                .foregroundStyle(child.completed ? Ink.completed : Ink.muted)
                        }
                        .frame(height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(model.todoReadFailed)
                    .accessibilityLabel("\(child.completed ? "已完成" : "未完成")子待办：\(RichTaskText.plainText(child.title))")
                    .help(child.completed ? "点击标为未完成" : "点击标为已完成")
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(height: childListHeight(item))
        .padding(.leading, 46).padding(.trailing, 10).padding(.vertical, 5)
        .background(Color.white.opacity(0.76), in: RoundedRectangle(cornerRadius: 6))
    }

    private func row(_ item: TodoItem, number: TaskNumber) -> some View {
        let highlighted = WorkbenchDate.highlightsTask(due: item.scheduledDate, completed: item.completed,
                                                      within: 1, relativeTo: model.now)
        return HStack(alignment: .center, spacing: 6) {
            number.categoryBadge(TodoCategoryPalette.accent(for: model.categoryColorKey(item.category), catalog: model.todoCategoryCatalog), completed: item.completed).whiteText(highlighted)
            Button { model.toggleTodo(item) } label: {
                TaskCompletionMark(completed: item.completed, onDarkSurface: highlighted)
            }
            .buttonStyle(.plain).disabled(model.todoReadFailed)
            .accessibilityLabel("\(item.completed ? "待办已完成，标为未完成" : "待办未完成，标为已完成")：\(RichTaskText.plainText(item.title))")
            if !item.subtasks.isEmpty {
                Button {
                    if expandedIDs.contains(item.id) { expandedIDs.remove(item.id) }
                    else { expandedIDs.insert(item.id) }
                } label: {
                    Image(systemName: isExpanded(item) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold)).frame(width: 16, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(highlighted ? Color.white : Ink.accent)
                .accessibilityLabel("\(isExpanded(item) ? "折叠" : "展开")子待办：\(RichTaskText.plainText(item.title))")
                .help("已完成 \(item.subtasks.filter(\.completed).count) / \(item.subtasks.count)")
            }
            HStack(spacing: 6) {
                    Text(StickyFont.attributed(item.title, size: 11)).strikethrough(item.completed).subtleDepth()
                        .foregroundStyle(highlighted ? Color.white : item.completed ? Ink.muted : Ink.main)
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 2)
                    if !item.subtasks.isEmpty {
                        Text(StickyFont.plainAttributed("已完成 \(item.subtasks.filter(\.completed).count)/\(item.subtasks.count)", size: 10))
                            .foregroundStyle(highlighted ? Color.white.opacity(0.9) : Ink.muted)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    TaskRowDate(date: item.scheduledDate, now: model.now,
                                overdue: !item.completed && item.scheduledDate < today,
                                emphasized: highlighted, accent: DeadlineAccent.daily)
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .onTapGesture(count: 2) { if !model.todoReadFailed { model.beginEditingTodo(item) } }
            .multilineTextAlignment(.leading).disabled(model.todoReadFailed)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.beginEditingTodo(item) }
            .accessibilityLabel("编辑待办：\(RichTaskText.plainText(item.title))，分类 \(item.category)，日期 \(WorkbenchDate.taskDateLabel(item.scheduledDate, relativeTo: model.now))" + (item.subtasks.isEmpty ? "" : "，子待办已完成 \(item.subtasks.filter(\.completed).count)/\(item.subtasks.count)"))
            .help("\(RichTaskText.plainText(item.title))\n分类：\(item.category) · \(item.scheduledDate)\n双击打开，拖动排序")

        }
        .padding(.leading, 4).padding(.trailing, 8).frame(height: 28).frame(maxWidth: .infinity, alignment: .leading)
        .background(TaskRowSurface(highlighted: highlighted, accent: DeadlineAccent.daily))
        .contextMenu {
            Button("编辑") { model.beginEditingTodo(item) }.disabled(model.todoReadFailed)
            if model.boardPreferences.isVisible(.policy) {
                Button("移至\(policyTitle)") { model.placePolicy(dailyID: item.id) }
            }
            Button(item.completed ? "标为未完成" : "标为已完成") { model.toggleTodo(item) }
                .disabled(model.todoReadFailed)
            Divider()
            Button("删除", role: .destructive) { deleting = item }.disabled(model.todoReadFailed)
        }
    }
}

private struct TodoEditor: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    private var date: Binding<Date> {
        Binding(get: { WorkbenchDate.completeDate(model.todoDraft.scheduledDate) ?? model.now },
                set: { model.todoDraft.scheduledDate = WorkbenchDate.key($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(model.todoDraft.policy ? "编辑\(model.boardPreferences.title(for: .policy))" : model.editingNewTodo ? "新增待办" : "编辑待办").font(StickyFont.bold(21))
            RichTaskTextEditor(
                label: "待办事项",
                placeholder: "例如：提交本月报销材料",
                text: $model.todoDraft.title,
                minHeight: 62,
                autoFocus: true,
                accessibilityLabel: "待办事项",
                onSubmit: model.saveTodo
            )
            if model.todoDraft.policy {
                PolicyProjectField(model: model, selection: $model.todoDraft.policyProjectKey)
            }
            if !model.todoDraft.policy {
            VStack(alignment: .leading, spacing: 6) {
                Text("分类").font(StickyFont.regular(11)).foregroundStyle(.secondary)
                HStack {
                    TextField("English category", text: $model.todoDraft.category).textFieldStyle(.roundedBorder)
                        .accessibilityLabel("待办分类")
                    Menu("选择") {
                        ForEach(model.todoCategories, id: \.self) { name in
                            Button(name) { model.todoDraft.category = name }
                        }
                    }
                    .fixedSize().accessibilityLabel("选择待办分类")
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("计划日期").font(StickyFont.regular(11)).foregroundStyle(.secondary)
                TaskDatePicker(selection: date, today: model.now, label: "待办计划日期")
            }
            }
            if !model.todoDraft.policy {
                TodoSubtasksEditor(model: model)
            }
            if !model.todoError.isEmpty {
                Text(model.todoError).font(StickyFont.regular(12)).foregroundStyle(Ink.unfinished).textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存待办", action: model.saveTodo).keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(RichTaskText.plainText(model.todoDraft.title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .font(StickyFont.regular(12))
        .padding(24).frame(width: 380).fixedSize(horizontal: false, vertical: true)
        .tint(Ink.accent)
        .quietFocusAppearance()
    }
}
