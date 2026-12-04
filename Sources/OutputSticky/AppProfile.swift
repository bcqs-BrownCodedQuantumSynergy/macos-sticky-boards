import Foundation
import StickyCore

/// Single-file edition profile for downstream forks.
/// Override these fields in a private fork without touching shared core modules.
struct AppProfile {
    let appName: String
    let menuTooltip: String
    let bundleIdentifier: String
    let supportFolderName: String
    let fixtureSupportFolderName: String
    let windowIdentifier: String
    let defaultSyncMode: SyncMode
    let supportsWorkbenchMenu: Bool
    let defaultCalendarEnabled: Bool
    let preferCalDAVCalendars: Bool
    let defaultLocalProjectName: String
    let defaultBoards: BoardPreferences

    private static var prefersChinese: Bool {
        Locale.preferredLanguages.first?.hasPrefix("zh") == true
    }

    static let current = AppProfile(
        appName: prefersChinese ? "工作便签" : "Sticky Boards",
        menuTooltip: prefersChinese ? "工作便签 · 多板块本地待办" : "Sticky Boards",
        bundleIdentifier: "io.github.stickyboards.app",
        supportFolderName: "StickyBoards",
        fixtureSupportFolderName: "StickyBoards-Fixture",
        windowIdentifier: "StickyBoardsPanel",
        defaultSyncMode: .localOnly,
        supportsWorkbenchMenu: false,
        defaultCalendarEnabled: false,
        preferCalDAVCalendars: false,
        defaultLocalProjectName: prefersChinese ? "默认项目" : "General",
        defaultBoards: BoardPreferences.preset(
            researchTitle: prefersChinese ? "深度工作" : "Deep Work",
            policyTitle: prefersChinese ? "重点推进" : "Focus Projects",
            dailyTitle: prefersChinese ? "日常事务" : "Everyday"
        )
    )
}
