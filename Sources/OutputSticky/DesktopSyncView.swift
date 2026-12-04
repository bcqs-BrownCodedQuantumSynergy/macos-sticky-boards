import SwiftUI
import StickyCore

struct DesktopSyncView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("多机同步").font(StickyFont.bold(15))
            Text("科研待办、日常待办、分类、完成时间和排序共用同一个工作台。窗口位置和日历授权保留在各自电脑。")
                .font(StickyFont.regular(12))
            if !model.desktopSyncError.isEmpty {
                Text(model.desktopSyncError).font(StickyFont.regular(11)).foregroundStyle(Ink.unfinished)
            } else if let time = model.desktopLastSync {
                Text("最近同步：" + WorkbenchDate.display(time)).font(StickyFont.regular(11))
            } else {
                Text("本机待办已保留，等待连接工作台。").font(StickyFont.regular(11))
            }
            if !model.desktopConflictMessages.isEmpty {
                Text("不同电脑修改了相同内容：" + model.desktopConflictMessages.joined(separator: "、"))
                    .font(StickyFont.regular(11))
                Text("选择只处理冲突部分，两端互不冲突的更改都会保留。").font(StickyFont.regular(11))
                HStack {
                    Button("冲突处采用本机") { Task { await model.resolveDesktopConflict(useLocal: true) } }
                    Button("冲突处采用云端") { Task { await model.resolveDesktopConflict(useLocal: false) } }
                }.disabled(model.desktopSyncing)
            }
            HStack {
                Button("立即同步") { Task { await model.refresh() } }.disabled(model.refreshing)
                Spacer()
                Button("完成") { model.showingDesktopSync = false }
            }
        }
        .padding(22).frame(width: 410).foregroundStyle(Ink.main)
        .background(FrostedSurface(cornerRadius: 0, raised: true)).quietFocusAppearance()
    }
}
