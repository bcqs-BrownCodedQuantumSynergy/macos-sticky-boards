import AppKit
import SwiftUI

extension View {
    @ViewBuilder func quietFocusAppearance() -> some View {
        if #available(macOS 14, *) {
            focusEffectDisabled()
                .background(FocusRingAnchor().frame(width: 0, height: 0)
                    .allowsHitTesting(false).accessibilityHidden(true))
        } else {
            background(FocusRingAnchor().frame(width: 0, height: 0)
                .allowsHitTesting(false).accessibilityHidden(true))
        }
    }
}

@MainActor enum FocusAppearance {
    static func apply(to windows: [NSWindow]) {
        for window in windows {
            if let content = window.contentView { apply(to: content) }
        }
    }

    static func apply(to view: NSView) {
        var changed = false
        if view.focusRingType != .none {
            view.focusRingType = .none
            changed = true
        }
        if let cell = (view as? NSControl)?.cell, cell.focusRingType != .none {
            cell.focusRingType = .none
            changed = true
        }
        if changed {
            view.noteFocusRingMaskChanged()
            view.needsDisplay = true
        }
        for child in view.subviews { apply(to: child) }
    }
}

private struct FocusRingAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> AnchorView { AnchorView() }
    func updateNSView(_ view: AnchorView, context: Context) { view.scheduleAppearance() }

    final class AnchorView: NSView {
        private var scheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            scheduleAppearance()
        }

        func scheduleAppearance() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                defer { self.scheduled = false }
                guard let window = self.window else { return }
                window.contentView?.layoutSubtreeIfNeeded()
                FocusAppearance.apply(to: [window])
            }
        }
    }
}
