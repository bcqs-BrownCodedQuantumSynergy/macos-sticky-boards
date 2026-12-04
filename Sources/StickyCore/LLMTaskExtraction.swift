import Foundation

public struct LLMPrepStep: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var selected: Bool

    public init(id: String = UUID().uuidString.lowercased(), title: String, selected: Bool = true) {
        self.id = id
        self.title = title
        self.selected = selected
    }
}

public struct LLMExtractedItem: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var date: String
    public var timeHint: String
    public var board: WorkCalendarCategory
    public var suggestedTopic: String
    public var topicReason: String
    public var prepSteps: [LLMPrepStep]
    public var selected: Bool

    public init(
        id: String = UUID().uuidString.lowercased(),
        title: String,
        date: String,
        timeHint: String = "",
        board: WorkCalendarCategory,
        suggestedTopic: String = "",
        topicReason: String = "",
        prepSteps: [LLMPrepStep] = [],
        selected: Bool = true
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.timeHint = timeHint
        self.board = board
        self.suggestedTopic = suggestedTopic
        self.topicReason = topicReason
        self.prepSteps = prepSteps
        self.selected = selected
    }
}

public struct LLMExtractionResult: Equatable, Sendable {
    public var summary: String
    public var items: [LLMExtractedItem]

    public init(summary: String = "", items: [LLMExtractedItem]) {
        self.summary = summary
        self.items = items
    }
}

public struct LLMExtractionContext: Equatable, Sendable {
    public var rawText: String
    public var referenceDate: String
    public var referenceWeekday: String
    public var boards: BoardPreferences
    public var existingProjects: [String]
    public var existingCategories: [String]

    public init(
        rawText: String,
        referenceDate: String,
        referenceWeekday: String,
        boards: BoardPreferences,
        existingProjects: [String],
        existingCategories: [String]
    ) {
        self.rawText = rawText
        self.referenceDate = referenceDate
        self.referenceWeekday = referenceWeekday
        self.boards = boards
        self.existingProjects = existingProjects
        self.existingCategories = existingCategories
    }
}

public enum LLMTaskExtractor {
    public static let maxInputCharacters = 8000

    public static func buildPrompts(context: LLMExtractionContext) -> (system: String, user: String) {
        let boardLines = WorkCalendarCategory.allCases.map { slot -> String in
            let key: String
            switch slot {
            case .research: key = "research"
            case .policy: key = "policy"
            case .daily: key = "daily"
            }
            let visibility = context.boards.isVisible(slot) ? "visible" : "hidden"
            return "- \"\(key)\": \(context.boards.title(for: slot)) (\(visibility))"
        }.joined(separator: "\n")

        let projectsLine = context.existingProjects.isEmpty ? "(none)" : context.existingProjects.prefix(40).joined(separator: ", ")
        let categoriesLine = context.existingCategories.isEmpty ? "(none)" : context.existingCategories.prefix(30).joined(separator: ", ")

        let system = """
        You extract structured todo items from pasted SMS messages, emails, chat notices, or invitations for a macOS multi-board planner.
        Respond with a single valid JSON object only, without markdown fences or prose outside JSON.

        Schema:
        {
          "summary": "one short sentence summarizing the source message in the message's language",
          "items": [
            {
              "title": "concise actionable task title (include start time or room if mentioned)",
              "date": "YYYY-MM-DD (resolve relative dates against reference_date; use reference_date if no date is stated)",
              "time_hint": "optional time/location string such as 09:30 Room 302, or empty string",
              "board": "one of research | policy | daily (prefer visible boards)",
              "suggested_topic": "best matching existing project/category name, or a short 2-12 char topic suggestion",
              "topic_reason": "brief phrase explaining why this board, topic fit",
              "prep_steps": ["concrete preparation action 1", "concrete preparation action 2"]
            }
          ]
        }

        Rules:
        1. Keep titles crisp, concrete, faithful to the pasted text; never fabricate dates, people, or locations not present in the message.
        2. Resolve relative dates accurately using reference_date, reference_weekday (e.g. tomorrow, next Tuesday, this Friday).
        3. For prep_steps, list 1 to 5 concrete preparatory items implied by the message (slides, printouts, documents, registration, replies, materials). Return [] if no preparation is needed.
        4. Match the language of the input message (Chinese input -> Chinese output; English input -> English output).
        """

        let clipped = String(context.rawText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxInputCharacters))
        let user = """
        reference_date: \(context.referenceDate) (\(context.referenceWeekday))
        boards:
        \(boardLines)
        existing_projects: \(projectsLine)
        existing_categories: \(categoriesLine)

        message:
        \"\"\"
        \(clipped)
        \"\"\"
        """
        return (system, user)
    }

    /// Extracts assistant text from either OpenAI-compatible or Anthropic JSON response payloads.
    public static func extractMessageText(from responseData: Data, anthropic: Bool) throws -> String {
        guard let root = try JSONSerialization.jsonObject(with: responseData) as? [String: Any] else {
            throw WorkbenchFailure.message("模型返回内容不是有效 JSON")
        }
        if let err = root["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
            throw WorkbenchFailure.message("模型接口报错：\(msg)")
        }
        if anthropic {
            if let blocks = root["content"] as? [[String: Any]] {
                let text = blocks.compactMap { ($0["type"] as? String) == "text" ? ($0["text"] as? String) : nil }.joined(separator: "\n")
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
            }
            throw WorkbenchFailure.message("Anthropic 响应中未找到文本内容")
        }
        if let choices = root["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any] {
            if let content = message["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return content
            }
            if let parts = message["content"] as? [[String: Any]] {
                let joined = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
                if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return joined }
            }
        }
        throw WorkbenchFailure.message("模型响应中未找到可解析文本")
    }

    public static func parseExtraction(from assistantText: String, context: LLMExtractionContext) throws -> LLMExtractionResult {
        let jsonString = isolateJSONObject(from: assistantText)
        guard let data = jsonString.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WorkbenchFailure.message("未能从模型输出中解析结构化 JSON")
        }
        let summary = (object["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawItems = object["items"] as? [[String: Any]] ?? []
        var parsed: [LLMExtractedItem] = []

        for raw in rawItems {
            let title = (raw["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { continue }
            let rawDate = (raw["date"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let date = WorkbenchDate.completeDate(rawDate).map { WorkbenchDate.key($0) } ?? context.referenceDate
            let timeHint = (raw["time_hint"] as? String ?? raw["timeHint"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawBoard = (raw["board"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let board = resolveBoard(rawBoard, boards: context.boards)
            let topic = (raw["suggested_topic"] as? String ?? raw["suggestedTopic"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let reason = (raw["topic_reason"] as? String ?? raw["topicReason"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawSteps = raw["prep_steps"] as? [String] ?? raw["prepSteps"] as? [String] ?? []
            var seen = Set<String>()
            var steps: [LLMPrepStep] = []
            for step in rawSteps {
                let cleaned = step.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty, seen.insert(cleaned.lowercased()).inserted else { continue }
                steps.append(LLMPrepStep(title: cleaned, selected: true))
                if steps.count >= 8 { break }
            }
            parsed.append(LLMExtractedItem(
                title: title,
                date: date,
                timeHint: timeHint,
                board: board,
                suggestedTopic: topic,
                topicReason: reason,
                prepSteps: steps,
                selected: true
            ))
        }

        guard !parsed.isEmpty else {
            throw WorkbenchFailure.message("未在粘贴内容中识别出可执行的待办事项")
        }
        return LLMExtractionResult(summary: summary, items: parsed)
    }

    private static func resolveBoard(_ raw: String, boards: BoardPreferences) -> WorkCalendarCategory {
        let lower = raw.lowercased()
        let mapped: WorkCalendarCategory
        if lower == "research" || lower == "board1" || lower == "primary" || lower == boards.title(for: .research).lowercased() {
            mapped = .research
        } else if lower == "policy" || lower == "board2" || lower == "secondary" || lower == boards.title(for: .policy).lowercased() {
            mapped = .policy
        } else if lower == "daily" || lower == "board3" || lower == "everyday" || lower == boards.title(for: .daily).lowercased() {
            mapped = .daily
        } else {
            mapped = .daily
        }
        if boards.isVisible(mapped) { return mapped }
        return boards.visibleSlots.last ?? .daily
    }

    static func isolateJSONObject(from text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") && trimmed.hasSuffix("}") {
            return trimmed
        }
        if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}"), start < end {
            return String(trimmed[start...end])
        }
        return trimmed
    }
}
