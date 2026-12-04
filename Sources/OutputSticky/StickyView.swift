import SwiftUI
import AppKit
import StickyCore

enum Ink {
    static let main = Color(red: 0.14, green: 0.18, blue: 0.16)
    static let muted = Color(red: 0.42, green: 0.46, blue: 0.44)
    static let accent = Color(red: 0.18, green: 0.40, blue: 0.29)
    static let paper = Color.white
    static let line = Color.black.opacity(0.075)
    static let completed = Color(red: 0.17, green: 0.53, blue: 0.36)
    static let unfinished = Color(red: 0.76, green: 0.31, blue: 0.28)
}

struct StickyView: View {
    @ObservedObject var model: AppModel
    let hide: () -> Void
    @State private var filter: TaskStatusFilter = .all
    @State private var deletingResearchTask: DeliveryTask?
    @State private var showingSyncDetail = false
    private let headerHeight: CGFloat = 48

    private var visibleTasks: [DeliveryTask] {
        model.tasks.filter { !model.taskBoards.policyResearchIDs.contains($0.id) && filter.includes(completed: $0.completed) }
    }

    var body: some View {
        GeometryReader { geometry in
            let visibleSlots = model.boardPreferences.visibleSlots
            let weights: [WorkCalendarCategory: CGFloat] = [.research: 0.31, .policy: 0.32, .daily: 0.37]
            let totalWeight = max(0.01, visibleSlots.reduce(CGFloat(0)) { $0 + (weights[$1] ?? 0.33) })
            let dividerCount = CGFloat(visibleSlots.count + 1)
            let listHeight = max(0, geometry.size.height - headerHeight - 214 - dividerCount)
            VStack(spacing: 0) {
                header.frame(height: headerHeight)
                ForEach(visibleSlots) { slot in
                    Rectangle().fill(Ink.line).frame(height: 1)
                    let paneHeight = listHeight * (weights[slot] ?? 0.33) / totalWeight
                    switch slot {
                    case .research:
                        researchPane.frame(height: paneHeight)
                    case .policy:
                        PolicyView(model: model).frame(height: paneHeight)
                    case .daily:
                        TodoView(model: model).frame(height: paneHeight)
                    }
                }
                Rectangle().fill(Ink.line).frame(height: 1)
                WorkCalendarView(weeks: model.calendarWeeks, counts: model.workCompletionCounts,
                                 today: WorkbenchDate.key(model.now), viewportWidth: geometry.size.width,
                                 boards: model.boardPreferences,
                                 calendarSync: model.calendarSync, refreshCalendar: model.requestCalendarSynchronization)
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    .frame(height: 214)
                    .background(FrostedSurface(cornerRadius: 0, raised: false))
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .frame(minWidth: 340, idealWidth: 380, maxWidth: 580, minHeight: 680, maxHeight: .infinity)
        .background(ArtworkBackdrop())
        .foregroundStyle(Ink.main)
        .font(StickyFont.regular(12))
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Ink.line, lineWidth: 1)
            .allowsHitTesting(false))
        .preferredColorScheme(.light)
        .tint(Ink.accent)
        .ignoresSafeArea()
        .quietFocusAppearance()
        .alert("删除这项研究待办？", isPresented: Binding(
            get: { deletingResearchTask != nil },
            set: { if !$0 { deletingResearchTask = nil } }
        ), presenting: deletingResearchTask) { task in
            Button("取消", role: .cancel) { deletingResearchTask = nil }
            Button("删除待办", role: .destructive) { model.deleteResearchTask(task) }
        } message: { task in
            Text(RichTaskText.plainText(task.title))
        }
        .sheet(isPresented: $model.editingTask) { DeliveryEditor(model: model) }
        .sheet(isPresented: $model.showingDesktopSync) { DesktopSyncView(model: model) }
        .sheet(isPresented: $model.showingBoardSettings) { BoardSettingsView(model: model) }
        .sheet(isPresented: $model.managingLocalProjects) { LocalProjectsManagerSheet(model: model) }
        .sheet(isPresented: $model.showingLLMInbox) { LLMInboxView(model: model) }
    }

    private var researchPane: some View {
        VStack(spacing: 0) {
            taskToolbar
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 7) {
                        if !model.actionError.isEmpty {
                            Text(model.actionError).font(StickyFont.regular(12)).foregroundStyle(Ink.unfinished)
                                .textSelection(.enabled)
                        }
                        if !model.toast.isEmpty {
                            Label(model.toast, systemImage: "checkmark.circle")
                                .font(StickyFont.regular(11)).foregroundStyle(Ink.completed)
                        }
                        taskList
                    }
                    .padding(.horizontal, 14).padding(.top, 2).padding(.bottom, 6)
                }
                .onChange(of: model.editingTask) { presented in
                    let savedID = model.draft.id
                    guard !presented, model.editingNewTask,
                          model.tasks.contains(where: { $0.id == savedID }) else { return }
                    filter = .all
                    DispatchQueue.main.async {
                        withAnimation { proxy.scrollTo(savedID, anchor: .top) }
                    }
                }
            }
            footer
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Button {
                model.alwaysOnTop.toggle()
                model.changeWindowSettings()
            } label: {
                Image(systemName: model.alwaysOnTop ? "pin.fill" : "pin")
                    .font(.system(size: 13)).rotationEffect(.degrees(-25))
                    .foregroundStyle(model.alwaysOnTop ? Ink.accent : Color.gray)
                    .frame(width: 14, height: 20).contentShape(Rectangle())
                    .accessibilityHidden(true)
            }
            .buttonStyle(.plain)
            .help(model.alwaysOnTop ? "取消置顶" : "置顶\(AppProfile.current.appName)")
            .accessibilityLabel("窗口置顶")
            .accessibilityValue(model.alwaysOnTop ? "已置顶" : "未置顶")
            .accessibilityAddTraits(model.alwaysOnTop ? .isSelected : [])
            .accessibilityIdentifier("window-pin-toggle")
            Text(AppProfile.current.appName).subtleDepth().font(StickyFont.bold(12)).fixedSize()
            Spacer()
            Button { model.showingLLMInbox = true } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 12))
                    .foregroundStyle(Ink.accent)
            }
            .buttonStyle(.plain)
            .help("智能提取短信、邮件为待办")
            .accessibilityLabel("智能提取短信、邮件")
            if model.syncMode == .remoteHTTP {
                InternetSyncIndicator(model: model, calendar: model.calendarSync)
            }
            if model.refreshing || model.saving {
                ProgressView().controlSize(.small).scaleEffect(0.75).frame(width: 20)
                    .accessibilityLabel(model.saving ? "正在保存到本机" : "正在刷新")
            } else if model.syncMode == .remoteHTTP || model.calendarSync.settings.enabled {
                Button { Task { await model.refresh() } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.plain)
                .help(model.syncMode == .remoteHTTP ? "刷新科研工作台" : "刷新系统日历")
                .accessibilityLabel(model.syncMode == .remoteHTTP ? "刷新科研工作台" : "刷新系统日历")
            }
            Menu {
                Button("智能提取（短信/邮件）…") { model.showingLLMInbox = true }
                Button("职业模板 · 板块设置…") { model.showingBoardSettings = true }
                if model.syncMode == .localOnly {
                    Button("管理本机项目…") { model.managingLocalProjects = true }
                }
                if model.syncMode == .remoteHTTP {
                    Divider()
                    Button("刷新工作台") { Task { await model.refresh() } }
                    Button("多机同步") { model.showingDesktopSync = true }
                }
                Divider()
                Toggle("始终置顶", isOn: $model.alwaysOnTop)
                    .onChange(of: model.alwaysOnTop) { _ in model.changeWindowSettings() }
                Toggle("所有桌面显示", isOn: $model.onAllSpaces)
                    .onChange(of: model.onAllSpaces) { _ in model.changeWindowSettings() }
                Toggle("登录时启动", isOn: Binding(get: { model.launchAtLogin }, set: model.setLogin))
                if AppProfile.current.supportsWorkbenchMenu && model.syncMode == .remoteHTTP {
                    Divider()
                    Button("打开科研工作台", action: model.openWorkbench)
                }
                Divider()
                Button("隐藏便签", action: hide)
                Button("退出\(AppProfile.current.appName)") { NSApp.terminate(nil) }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).fixedSize().frame(width: 19)
            .help("便签设置").accessibilityLabel("便签设置")
            Button(action: hide) { Image(systemName: "minus").font(.system(size: 12)) }
                .buttonStyle(.plain).help("收起到菜单栏").accessibilityLabel("收起便签")
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .overlay {
            Text(StickyFont.plainAttributed(WorkbenchDate.display(model.now, format: "M月d日 EEEE"), size: 12))
                .subtleDepth().foregroundStyle(Ink.main)
                .fixedSize().allowsHitTesting(false)
        }
        .background(FrostedSurface(cornerRadius: 0, raised: false))
        .background(WindowDragArea())
    }

    private var researchTitle: String { model.boardPreferences.title(for: .research) }
    private var policyTitle: String { model.boardPreferences.title(for: .policy) }

    private var taskToolbar: some View {
        HStack(spacing: 6) {
            Text(researchTitle).subtleDepth().font(StickyFont.bold(12)).fixedSize()
            Spacer(minLength: 0)
            Button {
                filter = .all
                Task { await model.beginAddingWithLatestChoices() }
            } label: {
                Label { Text(model.loadingProjectChoices ? "读取目录…" : "新增任务").subtleDepth() } icon: { Image(systemName: "plus") }
            }
            .buttonStyle(PrimaryButton()).disabled(model.saving || model.researchReadFailed || model.loadingProjectChoices).fixedSize()
            .accessibilityLabel("新增\(researchTitle)")
        }
        .overlay {
            CompactFilter(title: "\(researchTitle)状态", options: [TaskStatusFilter.all, .unfinished, .completed], selection: $filter)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    @ViewBuilder private var taskList: some View {
        if visibleTasks.isEmpty {
            Text(model.tasks.isEmpty
                 ? (model.projectChoices.isEmpty ? "首次使用请先配置项目目录，日常待办可正常使用。" : "点击“新增任务”，安排下一项任务。")
                 : "暂无\(filter.rawValue)任务。")
                .subtleDepth()
                .font(StickyFont.regular(12)).foregroundStyle(Ink.muted)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        } else {
            ReorderableTaskRows(items: visibleTasks, enabled: !model.saving && !model.researchReadFailed,
                                move: { model.moveResearchTask($0, to: $1) }) { task, number in
                    let highlighted = WorkbenchDate.highlightsTask(due: task.dueDate, completed: task.completed,
                                                                  within: 14, relativeTo: model.now)
                    HStack(alignment: .center, spacing: 6) {
                        number.whiteText(highlighted)
                        Button { Task { await model.toggleCompletion(task) } } label: {
                            TaskCompletionMark(completed: task.completed, onDarkSurface: highlighted)
                        }
                        .buttonStyle(.plain).disabled(model.saving || model.researchReadFailed)
                        .help(task.completed ? "标为未完成" : "标为已完成")
                        .accessibilityLabel("\(task.completed ? "已完成，标为未完成" : "未完成，标为已完成")：\(RichTaskText.plainText(task.title))")
                        Button { model.beginEditing(task) } label: {
                            HStack(spacing: 6) {
                                Text(StickyFont.attributed(task.title, size: 11)).subtleDepth().lineLimit(1)
                                    .foregroundStyle(highlighted ? Color.white : Ink.main)
                                    .truncationMode(.tail)
                                Spacer(minLength: 2)
                                TaskRowDate(date: task.dueDate, now: model.now, emphasized: highlighted, accent: DeadlineAccent.research)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).multilineTextAlignment(.leading)
                        .disabled(model.saving || model.researchReadFailed)
                        .help("\(RichTaskText.plainText(task.title))\n\(model.projectName(for: task)) · \(task.dueDate)\n点击编辑，拖动排序")
                    }
                    .padding(.horizontal, 8).frame(height: 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TaskRowSurface(highlighted: highlighted, accent: DeadlineAccent.research, frosted: true))
                    .contextMenu {
                        Button("编辑") { model.beginEditing(task) }
                        if model.boardPreferences.isVisible(.policy) {
                            Button("移至\(policyTitle)") { model.placePolicy(researchID: task.id) }
                        }
                        Divider()
                        Button("删除待办", role: .destructive) { deletingResearchTask = task }
                            .disabled(model.saving || model.researchReadFailed)
                    }
                    .id(task.id)
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button { showingSyncDetail = true } label: {
                Text(StickyFont.plainAttributed(model.syncSummary, size: 9)).subtleDepth().lineLimit(1).truncationMode(.tail)
            }
            .buttonStyle(.plain).font(StickyFont.regular(9)).foregroundStyle(Ink.muted)
            .help(model.syncDetail).accessibilityLabel("同步状态：\(model.syncSummary)")
            .popover(isPresented: $showingSyncDetail, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("同步状态").font(StickyFont.bold(13))
                    Text(model.syncDetail).font(StickyFont.regular(11))
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                .padding(14).frame(width: 300, alignment: .leading)
                .quietFocusAppearance()
            }
            Spacer(minLength: 3)
            if AppProfile.current.supportsWorkbenchMenu && model.syncMode == .remoteHTTP {
                Button(action: model.openWorkbench) { Text("工作台 ↗").subtleDepth() }
                    .buttonStyle(.link).font(StickyFont.regular(10))
            } else {
                Button { model.showingBoardSettings = true } label: { Text("板块设置").subtleDepth() }
                    .buttonStyle(.link).font(StickyFont.regular(10))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
        .background(FrostedSurface(cornerRadius: 0, raised: false))
    }

}

private struct InternetSyncIndicator: View {
    @ObservedObject var model: AppModel
    @ObservedObject var calendar: CalendarSyncCoordinator

    var body: some View {
        Image(systemName: "icloud.fill")
            .font(.system(size: 12))
            .foregroundStyle(model.internetSyncSucceeded ? Ink.completed : Color.gray)
            .frame(width: 20, height: 20)
            .help(model.internetSyncDetail)
            .accessibilityLabel(model.internetSyncDescription)
            .accessibilityValue(model.internetSyncSucceeded ? "绿色" : "灰色")
            .accessibilityIdentifier("internet-sync-status")
    }
}

struct DeliveryEditor: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var projects: [ProjectChoice] { model.projectChoices.filter { $0.type == "projects" } }
    private var papers: [ProjectChoice] { model.projectChoices.filter { $0.type == "papers" } }
    private var events: [ProjectChoice] { model.projectChoices.filter { $0.type == "events" } }
    private var reviews: [ProjectChoice] { model.projectChoices.filter { $0.type == "reviews" } }
    private var dueDate: Binding<Date> {
        Binding(get: { DeliveryCalendarDate.date(model.draft.dueDate) ?? model.now },
                set: { model.draft.dueDate = DeliveryCalendarDate.key($0) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            let researchName = model.boardPreferences.title(for: .research)
            let policyName = model.boardPreferences.title(for: .policy)
            Text(model.editingPolicy ? (model.editingNewTask ? "新增\(policyName)" : "编辑\(policyName)") : (model.editingNewTask ? "新增\(researchName)" : "编辑\(researchName)"))
                .font(StickyFont.bold(21))
            RichTaskTextEditor(
                label: "任务",
                placeholder: "例如：完成研究评述初稿",
                text: $model.draft.title,
                minHeight: 62,
                autoFocus: true,
                accessibilityLabel: "待办事项",
                onSubmit: { Task { await model.saveDraft() } }
            )
            if model.editingPolicy {
                PolicyProjectField(model: model, selection: $model.draft.projectKey)
            } else if model.syncMode == .localOnly {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("所属项目").font(StickyFont.regular(11)).foregroundStyle(.secondary)
                        Spacer()
                        Button("管理项目") { model.managingLocalProjects = true }
                            .buttonStyle(.link).font(StickyFont.regular(11))
                    }
                    Picker("所属项目", selection: $model.draft.projectKey) {
                        ForEach(model.projectChoices) { choice in
                            Text(choice.name).tag(choice.id)
                        }
                    }
                    .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("所属项目").font(StickyFont.regular(11)).foregroundStyle(.secondary)
                Picker("所属项目", selection: $model.draft.projectKey) {
                    Text("请选择项目、研究、会议征稿或审稿").tag("")
                    if !model.draft.projectKey.isEmpty && !model.projectChoices.contains(where: { $0.id == model.draft.projectKey }) {
                        Text("当前关联（目录未找到）").tag(model.draft.projectKey)
                    }
                    if !projects.isEmpty {
                        Section("项目") {
                            ForEach(projects) { choice in Text(choice.name).tag(choice.id) }
                        }
                    }
                    if !papers.isEmpty {
                        Section("研究") {
                            ForEach(papers) { choice in Text(choice.name).tag(choice.id) }
                        }
                    }
                    if !events.isEmpty {
                        Section("会议与期刊征稿") {
                            ForEach(events) { choice in Text(choice.name).tag(choice.id) }
                        }
                    }
                    Section("审稿") {
                        if reviews.isEmpty {
                            Text("暂无审稿（可在科研工作台添加）").disabled(true)
                        } else {
                            ForEach(reviews) { choice in Text(choice.name).tag(choice.id) }
                        }
                    }
                }
                .labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                if model.loadingProjectChoices {
                    Text("正在更新目录，可先填写任务。")
                        .font(StickyFont.regular(11)).foregroundStyle(Ink.muted)
                }
            }
            }
            if !model.editingPolicy {
            VStack(alignment: .leading, spacing: 6) {
                Text("计划完成日期").font(StickyFont.regular(11)).foregroundStyle(.secondary)
                TaskDatePicker(selection: dueDate, today: model.now, label: "计划完成日期")
            }
            }
            if !model.actionError.isEmpty {
                Text(model.actionError).font(StickyFont.regular(12)).foregroundStyle(Ink.unfinished)
                    .textSelection(.enabled)
            }
            HStack(spacing: 8) {
                if model.saving { ProgressView().controlSize(.small) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).disabled(model.saving)
                Button("保存") { Task { await model.saveDraft() } }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(model.saving || model.researchReadFailed || (!model.editingPolicy && model.loadingProjectChoices) || RichTaskText.plainText(model.draft.title).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (!model.editingPolicy && model.draft.projectKey.isEmpty))
            }
            .padding(.top, 3)
        }
        .font(StickyFont.regular(12))
        .padding(24).frame(width: 380).fixedSize(horizontal: false, vertical: true)
        .tint(Ink.accent).interactiveDismissDisabled(model.saving)
        .quietFocusAppearance()
    }
}

private enum DeliveryCalendarDate {
    static func key(_ date: Date) -> String { WorkbenchDate.key(date) }
    static func date(_ key: String) -> Date? { WorkbenchDate.completeDate(key) }
}

struct PrimaryButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(StickyFont.bold(10))
            .padding(.horizontal, 7).padding(.vertical, 4).frame(minHeight: 24)
            .foregroundStyle(.white.opacity(isEnabled ? 1 : 0.65))
            .background(Ink.accent.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4),
                        in: RoundedRectangle(cornerRadius: 6))
    }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}
