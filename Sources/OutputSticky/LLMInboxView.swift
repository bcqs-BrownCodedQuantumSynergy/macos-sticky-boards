import SwiftUI
import AppKit
import StickyCore

struct LLMInboxView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var rawText = ""
    @State private var analyzing = false
    @State private var summary = ""
    @State private var extracted: [LLMExtractedItem] = []
    @State private var createPrepTodosForResearch = true
    @State private var error = ""
    @State private var notice = ""

    // BYOK API configuration state
    @State private var showingConfig = false
    @State private var configDraft: LLMSettings
    @State private var apiKeyDraft = ""
    @State private var testingConnection = false
    @State private var configStatus = ""
    @State private var configError = ""

    private let llmClient = LLMClient()

    init(model: AppModel) {
        self.model = model
        _configDraft = State(initialValue: model.llmSettings)
    }

    private var hasReadyKey: Bool {
        !configDraft.provider.requiresAPIKey || !apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var selectedCount: Int {
        extracted.filter { $0.selected && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    private var hasResearchWithPreps: Bool {
        extracted.contains { item in
            item.selected && item.board == .research && item.prepSteps.contains { $0.selected && !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar
            if showingConfig {
                apiConfigPanel
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    inputSection
                    if !error.isEmpty {
                        Text(error)
                            .font(StickyFont.regular(11)).foregroundStyle(Ink.unfinished)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    if !notice.isEmpty {
                        Text(notice)
                            .font(StickyFont.regular(11)).foregroundStyle(Ink.completed)
                    }
                    if !extracted.isEmpty {
                        resultsSection
                    }
                }
                .padding(.vertical, 2)
            }
            Divider().overlay(Ink.line)
            footerBar
        }
        .font(StickyFont.regular(12))
        .padding(18)
        .frame(width: 540, height: 620)
        .tint(Ink.accent)
        .quietFocusAppearance()
        .onAppear {
            configDraft = model.llmSettings
            apiKeyDraft = LLMKeychain.readKey(for: configDraft.provider)
            if !hasReadyKey {
                showingConfig = true
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 14))
                .foregroundStyle(Ink.accent)
            Text("智能提取").font(StickyFont.bold(18))
            Text("短信 · 邮件 · 通知")
                .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { showingConfig.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(hasReadyKey ? Ink.completed : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(showingConfig ? "收起 API 配置" : "API 配置")
                }
                .font(StickyFont.regular(11))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var apiConfigPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("服务商").font(StickyFont.regular(11)).foregroundStyle(Ink.muted).frame(width: 52, alignment: .leading)
                Picker("服务商", selection: Binding(
                    get: { configDraft.provider },
                    set: { next in
                        configDraft.provider = next
                        if !next.defaultEndpoint.isEmpty { configDraft.endpointURL = next.defaultEndpoint }
                        if !next.defaultModel.isEmpty { configDraft.model = next.defaultModel }
                        apiKeyDraft = LLMKeychain.readKey(for: next)
                        configStatus = ""
                        configError = ""
                    }
                )) {
                    ForEach(LLMProviderPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)
            }
            HStack(spacing: 8) {
                Text("接口").font(StickyFont.regular(11)).foregroundStyle(Ink.muted).frame(width: 52, alignment: .leading)
                TextField("https://api.deepseek.com/v1/chat/completions", text: $configDraft.endpointURL)
                    .textFieldStyle(.roundedBorder)
                    .font(StickyFont.regular(11))
            }
            HStack(spacing: 8) {
                Text("模型").font(StickyFont.regular(11)).foregroundStyle(Ink.muted).frame(width: 52, alignment: .leading)
                TextField("deepseek-chat", text: $configDraft.model)
                    .textFieldStyle(.roundedBorder)
                    .font(StickyFont.regular(11))
            }
            if configDraft.provider.requiresAPIKey {
                HStack(spacing: 8) {
                    Text("API Key").font(StickyFont.regular(11)).foregroundStyle(Ink.muted).frame(width: 52, alignment: .leading)
                    SecureField("sk-...", text: $apiKeyDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(StickyFont.regular(11))
                }
            }
            HStack(spacing: 8) {
                Text(configDraft.provider.requiresAPIKey ? "密钥仅存于 macOS 钥匙串，不写入明文配置。" : "Ollama 本机直连，无需 API Key。")
                    .font(StickyFont.regular(9.5)).foregroundStyle(Ink.muted)
                Spacer()
                Button {
                    Task { await testConnection() }
                } label: {
                    if testingConnection {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text("测试连接")
                    }
                }
                .controlSize(.small)
                .disabled(testingConnection)
                Button("保存配置", action: saveConfig)
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
            }
            if !configStatus.isEmpty {
                Text(configStatus).font(StickyFont.regular(10)).foregroundStyle(Ink.completed)
            }
            if !configError.isEmpty {
                Text(configError).font(StickyFont.regular(10)).foregroundStyle(Ink.unfinished)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(Ink.paper.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Ink.line, lineWidth: 1))
    }

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("原始消息").font(StickyFont.bold(11)).foregroundStyle(Ink.muted)
                Spacer()
                Button("从剪贴板粘贴") {
                    if let text = NSPasteboard.general.string(forType: .string) {
                        rawText = text
                        error = ""
                    }
                }
                .font(StickyFont.regular(10))
                .buttonStyle(.link)
                if !rawText.isEmpty {
                    Button("清空") {
                        rawText = ""
                        extracted = []
                        summary = ""
                        error = ""
                        notice = ""
                    }
                    .font(StickyFont.regular(10))
                    .buttonStyle(.link)
                }
            }
            ZStack(alignment: .topLeading) {
                TextEditor(text: $rawText)
                    .font(StickyFont.regular(12))
                    .frame(minHeight: 92, maxHeight: 135)
                    .padding(4)
                    .scrollContentBackground(.hidden)
                    .background(Ink.paper, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.line, lineWidth: 1))
                if rawText.isEmpty {
                    Text("粘贴收到的短信、邮件、会议邀请或通知正文，模型将自动识别事项、日期、主题建议、需准备事项…")
                        .font(StickyFont.regular(11))
                        .foregroundStyle(Ink.muted.opacity(0.8))
                        .padding(.horizontal, 10).padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            HStack {
                Text("当前模型：\(configDraft.provider.displayName) · \(configDraft.model.isEmpty ? "未设置" : configDraft.model)")
                    .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button {
                    Task { await runExtraction() }
                } label: {
                    HStack(spacing: 5) {
                        if analyzing { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "sparkles") }
                        Text(analyzing ? "正在分析…" : "识别提取")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(analyzing || rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var resultsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("识别结果（确认再导入）").font(StickyFont.bold(12))
                Spacer()
                if !summary.isEmpty {
                    Text(summary)
                        .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            ForEach($extracted) { $item in
                extractedCard(item: $item)
            }
            if hasResearchWithPreps {
                Toggle("板块一事项同步在日常板块生成带子待办的准备清单", isOn: $createPrepTodosForResearch)
                    .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
            }
        }
    }

    private func extractedCard(item: Binding<LLMExtractedItem>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Toggle("", isOn: item.selected)
                    .labelsHidden()
                    .toggleStyle(.checkbox)
                TextField("待办事项标题", text: item.title)
                    .textFieldStyle(.roundedBorder)
                    .font(StickyFont.bold(12))
            }
            HStack(spacing: 8) {
                Picker("归属板块", selection: item.board) {
                    ForEach(model.boardPreferences.visibleSlots) { slot in
                        Text(model.boardPreferences.title(for: slot)).tag(slot)
                    }
                }
                .labelsHidden()
                .frame(width: 132)
                TextField("YYYY-MM-DD", text: item.date)
                    .textFieldStyle(.roundedBorder)
                    .font(StickyFont.regular(11))
                    .frame(width: 104)
                TextField("所属主题建议", text: item.suggestedTopic)
                    .textFieldStyle(.roundedBorder)
                    .font(StickyFont.regular(11))
            }
            if !item.wrappedValue.timeHint.isEmpty || !item.wrappedValue.topicReason.isEmpty {
                HStack(spacing: 8) {
                    if !item.wrappedValue.timeHint.isEmpty {
                        Text(item.wrappedValue.timeHint)
                            .font(StickyFont.regular(10)).foregroundStyle(Ink.accent)
                    }
                    if !item.wrappedValue.topicReason.isEmpty {
                        Text(item.wrappedValue.topicReason)
                            .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                            .lineLimit(2)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("需准备事项").font(StickyFont.bold(10)).foregroundStyle(Ink.muted)
                    Spacer()
                    Button("+ 添加准备项") {
                        item.wrappedValue.prepSteps.append(LLMPrepStep(title: "", selected: true))
                    }
                    .font(StickyFont.regular(10))
                    .buttonStyle(.link)
                }
                if item.wrappedValue.prepSteps.isEmpty {
                    Text("无额外准备步骤").font(StickyFont.regular(10)).foregroundStyle(Ink.muted.opacity(0.75))
                } else {
                    ForEach(item.prepSteps) { $step in
                        HStack(spacing: 6) {
                            Toggle("", isOn: $step.selected)
                                .labelsHidden()
                                .toggleStyle(.checkbox)
                            TextField("准备事项", text: $step.title)
                                .textFieldStyle(.roundedBorder)
                                .font(StickyFont.regular(11))
                            Button {
                                item.wrappedValue.prepSteps.removeAll { $0.id == step.id }
                            } label: {
                                Image(systemName: "xmark.circle").font(.system(size: 11))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Ink.muted)
                        }
                    }
                }
            }
            .padding(.top, 2)
        }
        .padding(10)
        .background(Ink.paper.opacity(0.75), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(item.wrappedValue.selected ? Ink.accent.opacity(0.4) : Ink.line, lineWidth: 1))
    }

    private var footerBar: some View {
        HStack {
            Text("所有结果须由你核对，点击「加入便签」才会写入本机待办。")
                .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
            Spacer()
            Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("加入便签（\(selectedCount) 项）", action: commitSelection)
                .buttonStyle(.borderedProminent)
                .disabled(selectedCount == 0 || analyzing)
        }
    }

    private func saveConfig() {
        configStatus = ""
        configError = ""
        if let message = model.saveLLMSettings(configDraft, apiKey: apiKeyDraft) {
            configError = message
        } else {
            configStatus = "API 配置已保存（密钥已存入系统钥匙串）。"
            showingConfig = false
        }
    }

    private func testConnection() async {
        testingConnection = true
        configStatus = ""
        configError = ""
        defer { testingConnection = false }
        do {
            let reply = try await llmClient.testConnection(settings: configDraft, apiKey: apiKeyDraft)
            configStatus = "连接成功：\(reply.prefix(40))"
        } catch {
            configError = error.localizedDescription
        }
    }

    private func runExtraction() async {
        analyzing = true
        error = ""
        notice = ""
        defer { analyzing = false }
        if let saveErr = model.saveLLMSettings(configDraft, apiKey: apiKeyDraft) {
            error = saveErr
            showingConfig = true
            return
        }
        let context = model.buildLLMExtractionContext(for: rawText)
        do {
            let result = try await llmClient.extractTasks(context: context, settings: configDraft, apiKey: apiKeyDraft)
            summary = result.summary
            extracted = result.items
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func commitSelection() {
        error = ""
        do {
            let count = try model.commitExtractedItems(extracted, createPrepTodosForResearch: createPrepTodosForResearch)
            if count > 0 { dismiss() }
        } catch {
            self.error = "写入便签失败：\(error.localizedDescription)"
        }
    }
}
