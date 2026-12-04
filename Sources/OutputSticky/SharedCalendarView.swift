import SwiftUI
import AppKit
import StickyCore

struct SharedCalendarButton: View {
    @ObservedObject var coordinator: CalendarSyncCoordinator
    let refresh: () -> Void
    @State private var showing = false

    private var buttonTitle: String {
        coordinator.settings.isGoogleAccount ? "Google 日程" : "系统日程"
    }

    var body: some View {
        Button { showing = true } label: {
            Label { Text(buttonTitle).subtleDepth() } icon: { Image(systemName: "calendar") }
                .font(StickyFont.regular(9))
        }
        .buttonStyle(.plain).foregroundStyle(coordinator.settings.enabled ? Ink.accent : Ink.muted)
        .help(coordinator.statusText).accessibilityLabel("查看\(buttonTitle)")
        .popover(isPresented: $showing, arrowEdge: .top) {
            SharedCalendarView(coordinator: coordinator, refresh: refresh)
        }
    }
}

struct SharedCalendarView: View {
    @ObservedObject var coordinator: CalendarSyncCoordinator
    let refresh: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var events: [SharedCalendarEvent] {
        let start = WorkbenchDate.calendar.startOfDay(for: Date())
        let end = WorkbenchDate.calendar.date(byAdding: .day, value: 7, to: start)!
        return coordinator.events.filter { event in
            guard let eventStart = event.startDate else { return false }
            return eventStart < end && (event.endDate ?? eventStart) > start
        }.sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }
    }

    private var days: [String] { Set(events.map(\.day)).sorted() }
    private var googleURL: URL? {
        guard coordinator.settings.isGoogleAccount else { return nil }
        var components = URLComponents(string: "https://calendar.google.com/calendar/")!
        if !coordinator.account.isEmpty {
            components.queryItems = [URLQueryItem(name: "authuser", value: coordinator.account)]
        }
        return components.url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(coordinator.settings.isGoogleAccount ? "Google 日程" : "系统日程").font(StickyFont.bold(14))
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(PrimaryButton())
            }
            Toggle("启用系统日历同步", isOn: Binding(
                get: { coordinator.settings.enabled },
                set: { enabled in Task { await coordinator.setEnabled(enabled) } }
            ))
            .font(StickyFont.regular(11))

            if coordinator.settings.enabled {
                if !coordinator.availableCalendars.isEmpty {
                    Picker("同步日历", selection: Binding(
                        get: { coordinator.settings.calendarID },
                        set: { id in
                            if let chosen = coordinator.availableCalendars.first(where: { $0.id == id }) {
                                coordinator.selectCalendar(chosen)
                            }
                        }
                    )) {
                        Text("请选择目标日历").tag("")
                        ForEach(coordinator.availableCalendars) { option in
                            Text(option.displayLabel).tag(option.id)
                        }
                    }
                    .labelsHidden().frame(maxWidth: .infinity)
                } else if !coordinator.account.isEmpty {
                    Text(coordinator.account).font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                        .textSelection(.enabled)
                }
                HStack(spacing: 5) {
                    Circle().fill(coordinator.connected && coordinator.error.isEmpty ? Ink.completed : Color.orange).frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                    Text(coordinator.statusText).font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                    Spacer(minLength: 0)
                    if coordinator.isSyncing { ProgressView().controlSize(.mini).accessibilityLabel("正在同步日历") }
                }
                if !coordinator.error.isEmpty {
                    Text(coordinator.error).font(StickyFont.regular(10)).foregroundStyle(Ink.unfinished)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                HStack {
                    if !coordinator.connected {
                        Button("连接系统日历") { Task { await coordinator.connect() } }
                            .buttonStyle(PrimaryButton()).disabled(coordinator.isSyncing)
                    } else {
                        Button("刷新日程", action: refresh).buttonStyle(PrimaryButton())
                            .disabled(coordinator.isSyncing)
                    }
                    Spacer()
                    if let url = googleURL {
                        Link("打开 Google 日历 ↗", destination: url).font(StickyFont.regular(10))
                    }
                }
                Divider().overlay(Ink.line)
                Text("未来七天").font(StickyFont.bold(11))
                if events.isEmpty {
                    Text(coordinator.connected ? "未来七天暂无日程" : "连接日历即可查看日程")
                        .font(StickyFont.regular(11)).foregroundStyle(Ink.muted)
                        .frame(maxWidth: .infinity, minHeight: 70, alignment: .center)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(days, id: \.self) { day in
                                Text(day).font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                                    .padding(.top, 3)
                                ForEach(events.filter { $0.day == day }) { event in eventRow(event) }
                            }
                        }
                    }
                    .frame(maxHeight: 300)
                }
                Text("通过 macOS 日历读取、写回选定日历；完成数量仍记录在工作日历中。")
                    .font(StickyFont.regular(9)).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("系统日历同步属于可选功能。开启即可从本机 macOS 日历中任选一个可写日历（iCloud、Google、Outlook、本机日历）进行双向日期同步。")
                    .font(StickyFont.regular(10)).foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(StickyFont.regular(11))
        .padding(14).frame(width: 302)
        .background(Ink.paper).foregroundStyle(Ink.main).tint(Ink.accent)
        .quietFocusAppearance()
        .onAppear {
            if coordinator.settings.enabled {
                Task { await coordinator.loadAvailableCalendars() }
            }
        }
    }

    private func eventRow(_ event: SharedCalendarEvent) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(event.timeLabel).font(StickyFont.regular(10)).monospacedDigit().foregroundStyle(Ink.accent)
                .frame(width: 66, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.summary).font(StickyFont.regular(11)).fixedSize(horizontal: false, vertical: true)
                if !event.location.isEmpty {
                    Text(event.location).font(StickyFont.regular(9)).foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(7).frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.35), in: RoundedRectangle(cornerRadius: 5))
        .accessibilityElement(children: .combine)
    }
}
