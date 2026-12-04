import SwiftUI
import AppKit
import UniformTypeIdentifiers
import StickyCore

struct BoardSettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var calendarSync: CalendarSyncCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var draft: BoardPreferences
    @State private var selectedTemplateID: String? = nil
    @State private var importedStarterProjects: [String] = []
    @State private var applyStarterProjects = false
    @State private var notice = ""
    @State private var error = ""

    private var prefersChinese: Bool {
        Locale.preferredLanguages.first?.hasPrefix("zh") == true
    }

    init(model: AppModel) {
        self.model = model
        self.calendarSync = model.calendarSync
        _draft = State(initialValue: model.boardPreferences)
    }

    private var visibleCount: Int {
        WorkCalendarCategory.allCases.filter { draft[$0].visible }.count
    }

    private var activeStarterProjects: [String] {
        if let id = selectedTemplateID, let tpl = BoardTemplateCatalog.template(id: id) {
            return tpl.starterProjects(chinese: prefersChinese)
        }
        return importedStarterProjects
    }

    private let templateColumns = [
        GridItem(.adaptive(minimum: 112), spacing: 6)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("板块设置").font(StickyFont.bold(19))
                    Spacer()
                    Button("导入 JSON…", action: importTemplate)
                        .font(StickyFont.regular(11))
                    Button("导出 JSON…", action: exportTemplate)
                        .font(StickyFont.regular(11))
                    Button("恢复默认") {
                        draft = AppProfile.current.defaultBoards
                        selectedTemplateID = nil
                        importedStarterProjects = []
                        applyStarterProjects = false
                        error = ""
                        notice = ""
                    }
                    .font(StickyFont.regular(11))
                }
                Text("可一键套用职业模板，也可手动调整各板块名称、热力图配色、显示状态；已有待办数据不受影响。")
                    .font(StickyFont.regular(11)).foregroundStyle(Ink.muted)

                // Occupational presets
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("职业模板").font(StickyFont.bold(12))
                        Spacer()
                        if let id = selectedTemplateID, let tpl = BoardTemplateCatalog.template(id: id) {
                            Text(tpl.summary(chinese: prefersChinese))
                                .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                                .lineLimit(1).truncationMode(.tail)
                        }
                    }
                    LazyVGrid(columns: templateColumns, alignment: .leading, spacing: 6) {
                        ForEach(BoardTemplateCatalog.all) { template in
                            templateChip(template)
                        }
                    }
                    if model.syncMode == .localOnly && !activeStarterProjects.isEmpty {
                        Toggle("保存时补充该职业推荐项目（\(activeStarterProjects.joined(separator: "、"))）", isOn: $applyStarterProjects)
                            .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                    }
                }
                .padding(12)
                .background(Ink.paper.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.line, lineWidth: 1))

                // Per-board customization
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

                // Optional sync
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

                if !notice.isEmpty {
                    Text(notice).font(StickyFont.regular(11)).foregroundStyle(Ink.completed)
                }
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
                            if model.syncMode == .localOnly && applyStarterProjects && !activeStarterProjects.isEmpty {
                                model.appendLocalProjectsIfMissing(activeStarterProjects)
                            }
                            dismiss()
                        }
                    }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
        }
        .font(StickyFont.regular(12))
        .frame(width: 460, height: 590)
        .tint(Ink.accent)
        .quietFocusAppearance()
        .onAppear {
            if calendarSync.settings.enabled {
                Task { await calendarSync.loadAvailableCalendars() }
            }
        }
    }

    private func templateChip(_ template: BoardTemplate) -> some View {
        let boards = template.boards(chinese: prefersChinese)
        let active = selectedTemplateID == template.id || draft == boards
        return Button {
            draft = boards
            selectedTemplateID = template.id
            importedStarterProjects = []
            applyStarterProjects = model.localProjects.count <= 1
            error = ""
            notice = "已预览「\(template.name(chinese: prefersChinese))」模板，点击保存即可生效。"
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(template.name(chinese: prefersChinese))
                        .font(StickyFont.bold(11))
                        .foregroundStyle(Ink.main)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    HStack(spacing: 2.5) {
                        ForEach(WorkCalendarCategory.allCases) { slot in
                            Circle()
                                .fill(Color(nsColor: CalendarGridPalette.swatchColor(for: boards.color(for: slot))))
                                .frame(width: 6, height: 6)
                        }
                    }
                }
                Text("\(boards.title(for: .research)) · \(boards.title(for: .policy)) · \(boards.title(for: .daily))")
                    .font(StickyFont.regular(9))
                    .foregroundStyle(Ink.muted)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(active ? Ink.accent.opacity(0.11) : Ink.paper.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? Ink.accent : Ink.line, lineWidth: active ? 1.2 : 0.8))
        }
        .buttonStyle(.plain)
        .help(template.summary(chinese: prefersChinese))
        .accessibilityLabel("套用\(template.name(chinese: prefersChinese))职业模板")
    }

    private func importTemplate() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = "选择 Sticky Boards 职业模板或 boards-config.json 文件"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let loaded = try ShareableBoardTemplate.decode(from: data, fallback: AppProfile.current.defaultBoards)
            draft = loaded.boards
            selectedTemplateID = nil
            importedStarterProjects = loaded.starterProjects ?? []
            applyStarterProjects = !importedStarterProjects.isEmpty && model.localProjects.count <= 1
            error = ""
            notice = "已载入模板「\(loaded.name)」，点击保存生效。"
        } catch {
            self.error = "模板导入失败：\(error.localizedDescription)"
            self.notice = ""
        }
    }

    private func exportTemplate() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "custom-board-template.json"
        panel.message = "导出当前板块配置为可分享的 JSON 模板"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let normalized = draft.normalized(fallback: AppProfile.current.defaultBoards)
        let template = ShareableBoardTemplate(
            id: selectedTemplateID ?? "custom",
            name: "\(normalized.title(for: .research)) / \(normalized.title(for: .policy)) / \(normalized.title(for: .daily))",
            summary: "Exported from Sticky Boards",
            boards: normalized,
            starterProjects: model.syncMode == .localOnly ? model.localProjects.map(\.name) : nil
        )
        do {
            let data = try template.encodePretty()
            try data.write(to: url, options: .atomic)
            error = ""
            notice = "模板已导出至 \(url.lastPathComponent)。"
        } catch {
            self.error = "模板导出失败：\(error.localizedDescription)"
            self.notice = ""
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
                        selectedTemplateID = nil
                    }
                ))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
                .disabled(isOnlyVisible)
                .accessibilityLabel("显示\(draft.title(for: slot))")
                TextField("板块名称", text: Binding(
                    get: { draft[slot].title },
                    set: {
                        draft[slot].title = $0
                        selectedTemplateID = nil
                    }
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
                        selectedTemplateID = nil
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
