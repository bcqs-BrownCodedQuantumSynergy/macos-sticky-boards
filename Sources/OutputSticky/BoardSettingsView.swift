import SwiftUI
import AppKit
import StickyCore

struct BoardSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var calendarSync: CalendarSyncCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var draft: BoardPreferences
    @State private var error = ""

    init(model: AppModel) {
        self.model = model
        self.calendarSync = model.calendarSync
        _draft = State(initialValue: model.boardPreferences)
    }

    private var visibleCount: Int {
        WorkCalendarCategory.allCases.filter { draft[$0].visible }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("板块设置").font(StickyFont.bold(19))
                Spacer()
                Button("恢复默认") {
                    draft = AppProfile.current.defaultBoards
                    error = ""
                }
                .font(StickyFont.regular(11))
            }
            Text("自定义各板块名称、热力图配色、显示状态；至少保留一个可见板块。")
                .font(StickyFont.regular(11)).foregroundStyle(Ink.muted)

            VStack(alignment: .leading, spacing: 10) {
                boardRow(slot: .research, roleHint: "板块一 · 项目期限")
                Divider().overlay(Ink.line)
                boardRow(slot: .policy, roleHint: "板块二 · 跨类汇总")
                Divider().overlay(Ink.line)
                boardRow(slot: .daily, roleHint: "板块三 · 分类子待办")
            }
            .padding(12)
            .background(Ink.paper.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.line, lineWidth: 1))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("可选同步").font(StickyFont.bold(12))
                    Spacer()
                    Text(model.syncMode == .localOnly ? "纯本地模式" : "远端工作台已启用")
                        .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                }
                Toggle("同步 macOS 系统日历", isOn: Binding(
                    get: { calendarSync.settings.enabled },
                    set: { enabled in
                        Task { await calendarSync.setEnabled(enabled) }
                    }
                ))
                .font(StickyFont.regular(11))
                if calendarSync.settings.enabled {
                    HStack(spacing: 8) {
                        if calendarSync.availableCalendars.isEmpty {
                            Button("读取本机日历列表") {
                                Task { await calendarSync.connect() }
                            }
                            .font(StickyFont.regular(11))
                        } else {
                            Picker("目标日历", selection: Binding(
                                get: { calendarSync.settings.calendarID },
                                set: { id in
                                    if let chosen = calendarSync.availableCalendars.first(where: { $0.id == id }) {
                                        calendarSync.selectCalendar(chosen)
                                    }
                                }
                            )) {
                                Text("请选择日历").tag("")
                                ForEach(calendarSync.availableCalendars) { option in
                                    Text(option.displayLabel).tag(option.id)
                                }
                            }
                            .labelsHidden().frame(maxWidth: .infinity)
                        }
                    }
                    if !calendarSync.error.isEmpty {
                        Text(calendarSync.error).font(StickyFont.regular(10)).foregroundStyle(Ink.unfinished)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("关闭时不读写系统日历，所有待办保存在本机。")
                        .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                }
            }
            .padding(12)
            .background(Ink.paper.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.line, lineWidth: 1))

            if !error.isEmpty {
                Text(error).font(StickyFont.regular(11)).foregroundStyle(Ink.unfinished)
            }

            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    if let message = model.saveBoardPreferences(draft) {
                        error = message
                    } else {
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .font(StickyFont.regular(12))
        .padding(20).frame(width: 420)
        .tint(Ink.accent)
        .quietFocusAppearance()
        .onAppear {
            if calendarSync.settings.enabled {
                Task { await calendarSync.loadAvailableCalendars() }
            }
        }
    }

    private func boardRow(slot: WorkCalendarCategory, roleHint: String) -> some View {
        let isOnlyVisible = draft[slot].visible && visibleCount <= 1
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { draft[slot].visible },
                    set: { next in
                        if !next && visibleCount <= 1 { return }
                        draft[slot].visible = next
                    }
                ))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .disabled(isOnlyVisible)
                .accessibilityLabel("显示\(draft.title(for: slot))")
                TextField("板块名称", text: Binding(
                    get: { draft[slot].title },
                    set: { draft[slot].title = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .font(StickyFont.regular(12))
                .accessibilityLabel("\(roleHint)名称")
                Text(roleHint).font(StickyFont.regular(10)).foregroundStyle(Ink.muted).fixedSize()
            }
            HStack(spacing: 6) {
                Text("配色").font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                ForEach(BoardColorKey.allCases) { key in
                    let selected = draft[slot].color == key
                    Button {
                        draft[slot].color = key
                    } label: {
                        Circle()
                            .fill(Color(nsColor: CalendarGridPalette.swatchColor(for: key)))
                            .frame(width: 15, height: 15)
                            .overlay(
                                Circle()
                                    .strokeBorder(selected ? Ink.main : Color.clear, lineWidth: 1.8)
                                    .padding(-2)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(key.displayName)
                    .accessibilityLabel("\(draft.title(for: slot))配色：\(key.displayName)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer()
            }
            .padding(.leading, 38)
        }
    }
}

struct LocalProjectsManagerSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("管理本机项目").font(StickyFont.bold(18))
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("纯本地模式下，板块一任务按此项目目录分组。")
                .font(StickyFont.regular(11)).foregroundStyle(Ink.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.localProjects) { item in
                        HStack(spacing: 8) {
                            Text(item.name).font(StickyFont.regular(12))
                            Spacer()
                            Button {
                                if let message = model.deleteLocalProject(id: item.id) {
                                    error = message
                                } else { error = "" }
                            } label: {
                                Image(systemName: "trash").font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Ink.muted)
                            .disabled(model.localProjects.count <= 1)
                            .accessibilityLabel("删除项目：\(item.name)")
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Ink.paper.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
            .frame(maxHeight: 180)
            HStack(spacing: 8) {
                TextField("新项目名称", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addProject)
                Button("添加", action: addProject)
                    .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !error.isEmpty {
                Text(error).font(StickyFont.regular(11)).foregroundStyle(Ink.unfinished)
            }
        }
        .font(StickyFont.regular(12))
        .padding(20).frame(width: 360)
        .tint(Ink.accent)
        .quietFocusAppearance()
    }

    private func addProject() {
        if let message = model.addLocalProject(named: newName) {
            error = message
        } else {
            newName = ""
            error = ""
        }
    }
}
