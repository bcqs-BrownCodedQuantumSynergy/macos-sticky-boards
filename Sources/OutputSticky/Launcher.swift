import AppKit
import SwiftUI
import StickyCore

final class StickyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// A click on an inactive sticky must reach its controls on the first attempt.
final class InteractiveHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor final class StickyDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let model = AppModel()
    private var panel: StickyWindow!
    private var statusItem: NSStatusItem!
    private var activityObservers: [NSObjectProtocol] = []

    func applicationWillUpdate(_ notification: Notification) {
        FocusAppearance.apply(to: NSApp.windows)
        if let button = statusItem?.button { FocusAppearance.apply(to: button) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureApplicationMenu()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width: CGFloat = 380
        let height: CGFloat = min(720, screen.height - 70)
        panel = StickyWindow(contentRect: NSRect(x: screen.maxX - width - 28,
            y: screen.maxY - height - 35, width: width, height: height),
            styleMask: [.titled, .closable, .fullSizeContentView, .resizable], backing: .buffered, defer: false)
        panel.title = AppConfiguration.isFixture ? "\(AppProfile.current.appName)（界面验收）" : AppProfile.current.appName
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.identifier = NSUserInterfaceItemIdentifier(AppProfile.current.windowIdentifier)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.minSize = NSSize(width: 340, height: 680)
        panel.maxSize = NSSize(width: 580, height: screen.height)
        panel.isMovableByWindowBackground = false
        panel.contentView = InteractiveHostingView(rootView: StickyView(model: model, hide: { [weak self] in self?.hideSticky() }))
        let restored = panel.setFrameUsingName(AppProfile.current.windowIdentifier)
        panel.setFrameAutosaveName(AppProfile.current.windowIdentifier)
        if restored {
            let visible = NSScreen.screens.first(where: { $0.visibleFrame.intersects(panel.frame) })?.visibleFrame ?? screen
            var frame = panel.frame
            let oldTop = frame.maxY
            frame.size.width = min(max(frame.width, panel.minSize.width), min(580, visible.width))
            frame.size.height = min(max(frame.height, panel.minSize.height), visible.height)
            frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
            frame.origin.y = min(max(oldTop - frame.height, visible.minY), visible.maxY - frame.height)
            panel.setFrame(frame, display: false)
        }
        applyWindowSettings()
        model.onWindowSettingsChanged = { [weak self] in self?.applyWindowSettings() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button { FocusAppearance.apply(to: button) }
        statusItem.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: AppProfile.current.appName)
        statusItem.button?.toolTip = AppProfile.current.menuTooltip
        let menu = NSMenu(); menu.font = StickyFont.menu; menu.delegate = self; statusItem.menu = menu
        panel.orderFrontRegardless()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(showSticky),
            name: SingleInstance.showExistingNotification, object: nil, suspensionBehavior: .deliverImmediately)
        let center = NSWorkspace.shared.notificationCenter
        activityObservers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.model.refresh() }
        })
        model.start()
    }

    /// NSTextView's editing shortcuts are dispatched through the app's native menu.
    private func configureApplicationMenu() {
        let main = NSMenu()
        main.font = StickyFont.menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: AppProfile.current.appName)
        appMenu.font = StickyFont.menu
        appMenu.addItem(withTitle: "退出\(AppProfile.current.appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        edit.font = StickyFont.menu
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(.separator())
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let formatItem = NSMenuItem()
        let format = NSMenu(title: "格式")
        format.font = StickyFont.menu
        format.addItem(withTitle: "加粗", action: Selector(("toggleTaskBold:")), keyEquivalent: "b")
        format.addItem(withTitle: "斜体", action: Selector(("toggleTaskItalic:")), keyEquivalent: "i")
        formatItem.submenu = format
        main.addItem(formatItem)
        NSApp.mainMenu = main
    }
    func applyWindowSettings() {
        panel.level = model.alwaysOnTop ? .floating : .normal
        var behavior: NSWindow.CollectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        if model.onAllSpaces { behavior.insert(.canJoinAllSpaces) }
        panel.collectionBehavior = behavior
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.font = StickyFont.menu
        menu.removeAllItems()
        add(menu, "显示便签", #selector(showSticky), key: "o")
        add(menu, "收起便签", #selector(hideSticky))
        add(menu, "智能提取（短信/邮件）…", #selector(openLLMInbox), key: "l")
        add(menu, "板块设置…", #selector(openBoardSettings), key: ",")
        if AppProfile.current.supportsWorkbenchMenu && model.syncMode == .remoteHTTP {
            menu.addItem(.separator())
            add(menu, "刷新工作台", #selector(refreshSource), key: "r")
            add(menu, "打开科研工作台", #selector(openWorkbench))
        }
        menu.addItem(.separator())
        add(menu, "始终置顶", #selector(toggleTop)).state = model.alwaysOnTop ? .on : .off
        add(menu, "所有桌面显示", #selector(toggleSpaces)).state = model.onAllSpaces ? .on : .off
        add(menu, "登录时启动", #selector(toggleLogin)).state = model.launchAtLogin ? .on : .off
        menu.addItem(.separator())
        add(menu, "退出\(AppProfile.current.appName)", #selector(quit), key: "q")
    }
    @discardableResult private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key); item.target = self
        menu.addItem(item); return item
    }
    @objc func showSticky() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }
    @objc func hideSticky() { panel.orderOut(nil) }
    @objc func openBoardSettings() {
        showSticky()
        model.showingBoardSettings = true
    }
    @objc func openLLMInbox() {
        showSticky()
        model.showingLLMInbox = true
    }
    @objc func refreshSource() { Task { await model.refresh() } }
    @objc func openWorkbench() { model.openWorkbench() }
    @objc func toggleTop() { model.alwaysOnTop.toggle(); model.changeWindowSettings() }
    @objc func toggleSpaces() { model.onAllSpaces.toggle(); model.changeWindowSettings() }
    @objc func toggleLogin() { model.setLogin(!model.launchAtLogin) }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showSticky(); return true }
    func applicationWillTerminate(_ notification: Notification) {
        model.connection.stop()
        DistributedNotificationCenter.default().removeObserver(self, name: SingleInstance.showExistingNotification, object: nil)
        panel?.saveFrame(usingName: AppProfile.current.windowIdentifier)
    }
}

@main struct StickyApplication {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        if arguments.contains("--check-fixture") {
            guard let url = fixtureURL(arguments) else {
                fputs("集成检查只接受独立的本机测试端口\n", stderr); exit(2)
            }
            Task {
                do {
                    try await checkFixture(WorkbenchClient(base: url))
                    print("集成检查通过：新增多项、编辑保留其他项、状态同步、产出任务数量与版本冲突")
                    exit(0)
                } catch { fputs("集成检查失败：\(error.localizedDescription)\n", stderr); exit(1) }
            }
            dispatchMain()
        } else if arguments.contains("--check-desktop-sync") {
            guard let url = fixtureURL(arguments) else { exit(2) }
            AppConfiguration.isFixture = true
            Task {
                do { try await DesktopSyncChecks.run(client: WorkbenchClient(base: url)); exit(0) }
                catch { fputs("多Mac检查失败：\(error.localizedDescription)\n", stderr); exit(1) }
            }
            dispatchMain()
        } else if arguments.contains("--check-llm") {
            guard let url = fixtureURL(arguments) else {
                fputs("LLM mock check requires an isolated loopback URL\n", stderr); exit(2)
            }
            AppConfiguration.isFixture = true
            Task {
                do { try await OfflineChecks.runLLMMock(baseURL: url); exit(0) }
                catch { fputs("LLM mock check failed: \(error.localizedDescription)\n", stderr); exit(1) }
            }
            dispatchMain()
        } else if arguments.contains("--check-local") {
            AppConfiguration.isFixture = true
            Task {
                do { try await OfflineChecks.runLocalOnly(); exit(0) }
                catch { fputs("Local checks failed: \(error.localizedDescription)\n", stderr); exit(1) }
            }
            dispatchMain()
        } else if arguments.contains("--check-offline") {
            guard let url = fixtureURL(arguments) else {
                fputs("离线检查只接受独立的本机测试端口\n", stderr); exit(2)
            }
            AppConfiguration.isFixture = true
            Task {
                do { try await OfflineChecks.run(client: WorkbenchClient(base: url)); exit(0) }
                catch { fputs("离线集成失败：\(error.localizedDescription)\n", stderr); exit(1) }
            }
            dispatchMain()
        } else if arguments.contains("--check-source") {
            Task {
                do {
                    let client = WorkbenchClient()
                    let source = try await client.snapshot()
                    let store = try await client.deliveries()
                    let report: [String: Any] = ["ok": true, "date": WorkbenchDate.key(),
                        "projects": source.projects.count, "papers": source.papers.count,
                        "events": source.events.count, "reviews": source.reviews.count,
                        "tasks": store.tasks.count, "completed": store.tasks.filter(\.completed).count,
                        "completedToday": DeliveryCalendar.counts(in: store.tasks)[WorkbenchDate.key()] ?? 0,
                        "revision": store.revision]
                    let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                    print(String(decoding: data, as: UTF8.self)); exit(0)
                } catch { fputs("同步检查失败：\(error.localizedDescription)\n", stderr); exit(1) }
            }
            dispatchMain()
        } else {
            if arguments.contains("--ui-fixture") {
                guard let url = fixtureURL(arguments) else {
                    fputs("界面验收只接受独立的本机测试端口\n", stderr); exit(2)
                }
                AppConfiguration.baseURL = url
                AppConfiguration.isFixture = true
            }
            let ownership: InstanceLock
            do {
                guard let acquired = try InstanceLock.acquire(at: SingleInstance.lockURL) else {
                    SingleInstance.showExisting()
                    return
                }
                ownership = acquired
            } catch {
                fputs("工作便签启动限制读取失败：\(error.localizedDescription)\n", stderr)
                exit(1)
            }
            let app = NSApplication.shared
            let delegate = StickyDelegate()
            app.delegate = delegate
            withExtendedLifetime(ownership) { app.run() }
        }
    }

    private static func fixtureURL(_ arguments: [String]) -> URL? {
        guard arguments.count == 3, let url = URL(string: arguments[2]),
              url.scheme == "http", url.host == "127.0.0.1", let port = url.port,
              port > 1024, port != 9527, port != 9528,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    @MainActor private static func checkFixture(_ client: WorkbenchClient) async throws {
        let source = try await client.snapshot()
        guard let first = source.projects.first ?? source.papers.first else {
            throw WorkbenchFailure.message("隔离服务缺少项目")
        }
        let project = ProjectChoice(name: first.title,
            type: source.projects.isEmpty ? "papers" : "projects", recordID: first.id)
        let original = try await client.deliveries()
        let future = WorkbenchDate.key(WorkbenchDate.calendar.date(byAdding: .day, value: 2, to: Date())!)
        var a = DeliveryDraft(id: "fixture-task-a", title: "撰写第一节", projectKey: project.id, dueDate: future)
        let b = DeliveryDraft(id: "fixture-task-b", title: "整理结果表", projectKey: project.id, dueDate: future)
        var store = try await client.upsert(a, project: project, revision: original.revision)
        store = try await client.upsert(b, project: project, revision: store.revision)
        guard store.tasks.count == original.tasks.count + 2,
              original.tasks.allSatisfy({ store.tasks.contains($0) }),
              let bSaved = store.tasks.first(where: { $0.id == b.id }) else {
            throw WorkbenchFailure.message("新增任务覆盖了既有任务")
        }
        a.title = "完成第一节初稿"
        store = try await client.upsert(a, project: project, revision: store.revision)
        guard store.tasks.first(where: { $0.id == b.id }) == bSaved else {
            throw WorkbenchFailure.message("编辑任务影响了另一项任务")
        }
        let stale = store.revision
        store = try await client.complete(a.id, completed: true, revision: store.revision)
        let today = WorkbenchDate.key()
        guard let done = store.tasks.first(where: { $0.id == a.id }), done.completed,
              done.completionDay == today, done.dueDate == future,
              DeliveryCalendar.counts(in: store.tasks)[today] == 1,
              store.tasks.first(where: { $0.id == b.id }) == bSaved else {
            throw WorkbenchFailure.message("完成状态或按实际日期统计产出任务数量有误")
        }
        var rejected = false
        do { _ = try await client.complete(b.id, completed: true, revision: stale) }
        catch { rejected = true }
        guard rejected else { throw WorkbenchFailure.message("旧版本修改未被拒绝") }
        store = try await client.complete(a.id, completed: false, revision: store.revision)
        guard DeliveryCalendar.counts(in: store.tasks)[today, default: 0] == 0 else {
            throw WorkbenchFailure.message("取消完成时产出任务数量未更新")
        }
        store = try await client.complete(a.id, completed: true, revision: store.revision)
        let verified = try await client.deliveries()
        guard verified == store, verified.tasks.first(where: { $0.id == b.id }) == bSaved else {
            throw WorkbenchFailure.message("任务状态回读不一致")
        }
        guard let event = source.events.first else { throw WorkbenchFailure.message("隔离服务缺少会议征稿目录") }
        var linked = bSaved
        linked.projectType = "events"; linked.projectID = event.id; linked.projectName = event.title
        store = try await client.synchronize(linked, revision: verified.revision)
        let eventReadback = try await client.deliveries()
        guard eventReadback == store,
              eventReadback.tasks.first(where: { $0.id == b.id })?.projectKey == "events/\(event.id)",
              eventReadback.tasks.first(where: { $0.id == b.id })?.projectName == event.title,
              eventReadback.tasks.first(where: { $0.id == a.id }) == verified.tasks.first(where: { $0.id == a.id }) else {
            throw WorkbenchFailure.message("会议征稿关联同步或其他任务保留有误")
        }
        guard let review = source.reviews.first else { throw WorkbenchFailure.message("隔离服务缺少审稿目录") }
        var reviewLinked = bSaved
        reviewLinked.projectType = "reviews"; reviewLinked.projectID = review.id; reviewLinked.projectName = review.title
        store = try await client.synchronize(reviewLinked, revision: eventReadback.revision)
        let reviewReadback = try await client.deliveries()
        guard reviewReadback == store,
              reviewReadback.tasks.first(where: { $0.id == b.id })?.projectKey == "reviews/\(review.id)",
              reviewReadback.tasks.first(where: { $0.id == b.id })?.projectName == review.title,
              reviewReadback.tasks.first(where: { $0.id == a.id }) == verified.tasks.first(where: { $0.id == a.id }) else {
            throw WorkbenchFailure.message("审稿关联同步或其他任务保留有误")
        }
    }
}
