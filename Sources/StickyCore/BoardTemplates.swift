import Foundation

public struct BoardTemplate: Identifiable, Codable, Equatable {
    public let id: String
    public let nameZH: String
    public let nameEN: String
    public let summaryZH: String
    public let summaryEN: String
    public let boardsZH: BoardPreferences
    public let boardsEN: BoardPreferences
    public let starterProjectsZH: [String]
    public let starterProjectsEN: [String]

    public init(
        id: String,
        nameZH: String,
        nameEN: String,
        summaryZH: String,
        summaryEN: String,
        boardsZH: BoardPreferences,
        boardsEN: BoardPreferences,
        starterProjectsZH: [String],
        starterProjectsEN: [String]
    ) {
        self.id = id
        self.nameZH = nameZH
        self.nameEN = nameEN
        self.summaryZH = summaryZH
        self.summaryEN = summaryEN
        self.boardsZH = boardsZH
        self.boardsEN = boardsEN
        self.starterProjectsZH = starterProjectsZH
        self.starterProjectsEN = starterProjectsEN
    }

    public func name(chinese: Bool) -> String { chinese ? nameZH : nameEN }
    public func summary(chinese: Bool) -> String { chinese ? summaryZH : summaryEN }
    public func boards(chinese: Bool) -> BoardPreferences { chinese ? boardsZH : boardsEN }
    public func starterProjects(chinese: Bool) -> [String] { chinese ? starterProjectsZH : starterProjectsEN }
}

/// Shareable single-file JSON template format stored under templates/*.json.
public struct ShareableBoardTemplate: Codable, Equatable {
    public var version: Int = 1
    public var id: String
    public var name: String
    public var summary: String
    public var boards: BoardPreferences
    public var starterProjects: [String]?

    public init(
        id: String,
        name: String,
        summary: String,
        boards: BoardPreferences,
        starterProjects: [String]? = nil
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.boards = boards
        self.starterProjects = starterProjects
    }

    public static func decode(from data: Data, fallback: BoardPreferences) throws -> Self {
        let decoder = JSONDecoder()
        if let wrapped = try? decoder.decode(ShareableBoardTemplate.self, from: data), wrapped.version == 1 {
            var copy = wrapped
            copy.boards = wrapped.boards.normalized(fallback: fallback)
            return copy
        }
        // Also accept raw boards-config.json files directly.
        let bare = try decoder.decode(BoardPreferences.self, from: data)
        guard bare.version == 1 else {
            throw WorkbenchFailure.message("模板文件版本不支持")
        }
        return ShareableBoardTemplate(
            id: "custom-import",
            name: "Imported Template",
            summary: "",
            boards: bare.normalized(fallback: fallback),
            starterProjects: nil
        )
    }

    public func encodePretty() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

public enum BoardTemplateCatalog {
    public static let all: [BoardTemplate] = [
        BoardTemplate(
            id: "general",
            nameZH: "通用效率",
            nameEN: "General Focus",
            summaryZH: "适合多数个人知识工作者的三轨默认骨架",
            summaryEN: "Balanced three-track setup for general knowledge work",
            boardsZH: BoardPreferences.preset(
                researchTitle: "深度工作",
                policyTitle: "重点推进",
                dailyTitle: "日常事务",
                researchColor: .purple,
                policyColor: .blue,
                dailyColor: .green
            ),
            boardsEN: BoardPreferences.preset(
                researchTitle: "Deep Work",
                policyTitle: "Focus Projects",
                dailyTitle: "Everyday",
                researchColor: .purple,
                policyColor: .blue,
                dailyColor: .green
            ),
            starterProjectsZH: ["默认项目", "季度目标"],
            starterProjectsEN: ["General", "Quarterly Goals"]
        ),
        BoardTemplate(
            id: "academic",
            nameZH: "高校教师",
            nameEN: "Faculty Researcher",
            summaryZH: "兼顾学术研究、智库咨询、日常院系事务",
            summaryEN: "Structured for academic papers, advisory briefs, campus duties",
            boardsZH: BoardPreferences.preset(
                researchTitle: "理论研究",
                policyTitle: "政策研究",
                dailyTitle: "日常事务",
                researchColor: .purple,
                policyColor: .blue,
                dailyColor: .green
            ),
            boardsEN: BoardPreferences.preset(
                researchTitle: "Research",
                policyTitle: "Policy Briefs",
                dailyTitle: "Admin Duties",
                researchColor: .purple,
                policyColor: .blue,
                dailyColor: .green
            ),
            starterProjectsZH: ["在研课题", "论文投稿", "期刊审稿"],
            starterProjectsEN: ["Research Grants", "Manuscripts", "Peer Review"]
        ),
        BoardTemplate(
            id: "engineer",
            nameZH: "程序员",
            nameEN: "Software Engineer",
            summaryZH: "区分核心研发、代码评审、值班运维",
            summaryEN: "Separates deep coding, review collaboration, operational upkeep",
            boardsZH: BoardPreferences.preset(
                researchTitle: "深度研发",
                policyTitle: "评审联调",
                dailyTitle: "运维日常",
                researchColor: .teal,
                policyColor: .blue,
                dailyColor: .slate
            ),
            boardsEN: BoardPreferences.preset(
                researchTitle: "Engineering",
                policyTitle: "Code Review",
                dailyTitle: "Operations",
                researchColor: .teal,
                policyColor: .blue,
                dailyColor: .slate
            ),
            starterProjectsZH: ["核心架构", "版本迭代", "技术债清理"],
            starterProjectsEN: ["Core Architecture", "Release Sprint", "Tech Debt"]
        ),
        BoardTemplate(
            id: "student",
            nameZH: "硕博学生",
            nameEN: "Graduate Student",
            summaryZH: "聚焦学位论文、课程实验、校园生活安排",
            summaryEN: "Balances thesis milestones, coursework, campus errands",
            boardsZH: BoardPreferences.preset(
                researchTitle: "学位论文",
                policyTitle: "课程实验",
                dailyTitle: "校园日常",
                researchColor: .purple,
                policyColor: .amber,
                dailyColor: .green
            ),
            boardsEN: BoardPreferences.preset(
                researchTitle: "Thesis",
                policyTitle: "Coursework",
                dailyTitle: "Campus Life",
                researchColor: .purple,
                policyColor: .amber,
                dailyColor: .green
            ),
            starterProjectsZH: ["毕业论文", "文献阅读", "实验复现"],
            starterProjectsEN: ["Dissertation", "Reading List", "Lab Experiments"]
        ),
        BoardTemplate(
            id: "product",
            nameZH: "产品经理",
            nameEN: "Product Manager",
            summaryZH: "划分产品规划、跨组需求推进、日常协作",
            summaryEN: "Separates product strategy, delivery tracking, team rhythm",
            boardsZH: BoardPreferences.preset(
                researchTitle: "产品规划",
                policyTitle: "需求推进",
                dailyTitle: "团队协作",
                researchColor: .blue,
                policyColor: .coral,
                dailyColor: .green
            ),
            boardsEN: BoardPreferences.preset(
                researchTitle: "Strategy",
                policyTitle: "Delivery",
                dailyTitle: "Team Rhythm",
                researchColor: .blue,
                policyColor: .coral,
                dailyColor: .green
            ),
            starterProjectsZH: ["季度路线图", "核心需求", "用户调研"],
            starterProjectsEN: ["Roadmap", "Core Specs", "User Research"]
        ),
        BoardTemplate(
            id: "creator",
            nameZH: "独立创作者",
            nameEN: "Independent Creator",
            summaryZH: "适配长文创作、选题打磨、定时发布运营",
            summaryEN: "Tailored for long-form creation, editorial ideas, publishing",
            boardsZH: BoardPreferences.preset(
                researchTitle: "内容创作",
                policyTitle: "选题策划",
                dailyTitle: "发布运营",
                researchColor: .coral,
                policyColor: .amber,
                dailyColor: .teal
            ),
            boardsEN: BoardPreferences.preset(
                researchTitle: "Creation",
                policyTitle: "Editorial",
                dailyTitle: "Publishing",
                researchColor: .coral,
                policyColor: .amber,
                dailyColor: .teal
            ),
            starterProjectsZH: ["专栏长文", "视频脚本", "读者社群"],
            starterProjectsEN: ["Essays", "Video Scripts", "Newsletter"]
        ),
        BoardTemplate(
            id: "operations",
            nameZH: "运营管理",
            nameEN: "Operations Lead",
            summaryZH: "统筹战略项目、跨部门跟进、例行流程事务",
            summaryEN: "Tracks strategic initiatives, cross-team follow-up, routine ops",
            boardsZH: BoardPreferences.preset(
                researchTitle: "战略项目",
                policyTitle: "跨组跟进",
                dailyTitle: "例行事务",
                researchColor: .blue,
                policyColor: .amber,
                dailyColor: .slate
            ),
            boardsEN: BoardPreferences.preset(
                researchTitle: "Initiatives",
                policyTitle: "Follow-Up",
                dailyTitle: "Routine Ops",
                researchColor: .blue,
                policyColor: .amber,
                dailyColor: .slate
            ),
            starterProjectsZH: ["季度重点", "流程优化", "外部合作"],
            starterProjectsEN: ["Quarterly OKRs", "Process Design", "Partnerships"]
        )
    ]

    public static func template(id: String) -> BoardTemplate? {
        all.first { $0.id == id }
    }
}
