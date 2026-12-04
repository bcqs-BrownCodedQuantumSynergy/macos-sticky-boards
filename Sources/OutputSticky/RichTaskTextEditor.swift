import AppKit
import SwiftUI
import StickyCore

private let stickyRichPasteboardType = NSPasteboard.PasteboardType("\(AppProfile.current.bundleIdentifier).rich-text")

@MainActor final class RichTextFormatController: ObservableObject {
    @Published var isBold = false
    @Published var isItalic = false
    @Published var hasActiveEditor = false
    weak var activeTextView: RichFormattingTextView?

    func attach(_ textView: RichFormattingTextView) {
        activeTextView = textView
        hasActiveEditor = true
        syncState(from: textView)
    }

    func syncState(from textView: RichFormattingTextView) {
        guard activeTextView == nil || activeTextView === textView else { return }
        activeTextView = textView
        hasActiveEditor = true
        let state = textView.currentStyleState()
        if isBold != state.bold { isBold = state.bold }
        if isItalic != state.italic { isItalic = state.italic }
    }

    func toggleBold() {
        guard let textView = activeTextView else { return }
        if textView.window?.firstResponder !== textView {
            textView.window?.makeFirstResponder(textView)
        }
        textView.toggleTaskBold(nil)
    }

    func toggleItalic() {
        guard let textView = activeTextView else { return }
        if textView.window?.firstResponder !== textView {
            textView.window?.makeFirstResponder(textView)
        }
        textView.toggleTaskItalic(nil)
    }
}

struct RichFormatButtons: View {
    @ObservedObject var controller: RichTextFormatController

    var body: some View {
        HStack(spacing: 4) {
            Button(action: controller.toggleBold) {
                Text("B")
                    .font(StickyFont.font(11, bold: true))
                    .frame(width: 22, height: 20)
                    .foregroundStyle(controller.isBold ? Color.white : Ink.main)
                    .background(controller.isBold ? Ink.accent : Color.black.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!controller.hasActiveEditor)
            .help("加粗 (⌘B)")
            .accessibilityLabel("加粗")
            .accessibilityAddTraits(controller.isBold ? .isSelected : [])

            Button(action: controller.toggleItalic) {
                Text("I")
                    .font(StickyFont.font(11, italic: true))
                    .frame(width: 22, height: 20)
                    .foregroundStyle(controller.isItalic ? Color.white : Ink.main)
                    .background(controller.isItalic ? Ink.accent : Color.black.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!controller.hasActiveEditor)
            .help("斜体 (⌘I)")
            .accessibilityLabel("斜体")
            .accessibilityAddTraits(controller.isItalic ? .isSelected : [])
        }
    }
}

struct RichTaskTextEditor: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var minHeight: CGFloat = 62
    var autoFocus: Bool = false
    var accessibilityLabel: String
    var onSubmit: (() -> Void)? = nil
    @StateObject private var controller = RichTextFormatController()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(label).font(StickyFont.regular(11)).foregroundStyle(.secondary)
                Spacer()
                RichFormatButtons(controller: controller)
            }
            RichTextRepresentable(
                text: $text,
                placeholder: placeholder,
                fontSize: 12,
                singleLine: false,
                autoFocus: autoFocus,
                accessibilityLabel: accessibilityLabel,
                controller: controller,
                onSubmit: onSubmit
            )
            .frame(minHeight: minHeight, maxHeight: minHeight + 48)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.black.opacity(0.16), lineWidth: 1))
        }
    }
}

struct RichSingleLineField: View {
    let placeholder: String
    @Binding var text: String
    let controller: RichTextFormatController
    var accessibilityLabel: String
    var onSubmit: (() -> Void)? = nil

    var body: some View {
        RichTextRepresentable(
            text: $text,
            placeholder: placeholder,
            fontSize: 12,
            singleLine: true,
            autoFocus: false,
            accessibilityLabel: accessibilityLabel,
            controller: controller,
            onSubmit: onSubmit
        )
        .frame(height: 24)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.black.opacity(0.16), lineWidth: 1))
    }
}

final class RichFormattingTextView: NSTextView {
    var fixedFontSize: CGFloat = 12
    var singleLine: Bool = false
    var placeholderText: String = ""
    var onSubmitAction: (() -> Void)?
    var onFocusChanged: ((RichFormattingTextView) -> Void)?
    var onStyleStateChanged: ((RichFormattingTextView) -> Void)?

    override var usesFontPanel: Bool { get { false } set {} }
    override var usesRuler: Bool { get { false } set {} }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty && !hasMarkedText() {
            let origin = textContainerOrigin
            let padding = textContainer?.lineFragmentPadding ?? 0
            let drawRect = NSRect(
                x: origin.x + padding,
                y: origin.y,
                width: max(0, bounds.width - origin.x - padding * 2),
                height: max(0, bounds.height - origin.y)
            )
            StickyFont.nsPlainAttributed(placeholderText, size: fixedFontSize, color: .placeholderTextColor).draw(in: drawRect)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            ensureValidTypingAttributes()
            onFocusChanged?(self)
            onStyleStateChanged?(self)
        }
        return ok
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        ensureValidTypingAttributes()
        onStyleStateChanged?(self)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == .command {
            let key = event.charactersIgnoringModifiers?.lowercased()
            if key == "b" {
                toggleTaskBold(nil)
                return true
            }
            if key == "i" {
                toggleTaskItalic(nil)
                return true
            }
            if !singleLine && (event.keyCode == 36 || event.keyCode == 76) {
                onSubmitAction?()
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    override func insertTab(_ sender: Any?) {
        window?.selectNextKeyView(self)
    }

    override func insertBacktab(_ sender: Any?) {
        window?.selectPreviousKeyView(self)
    }

    override func insertNewline(_ sender: Any?) {
        if singleLine {
            onSubmitAction?()
        } else {
            super.insertNewline(sender)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if let next = nextResponder, next.tryToPerform(#selector(NSResponder.cancelOperation(_:)), with: sender) {
            return
        }
        window?.performClose(sender)
    }

    override func copy(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0, let storage = textStorage else {
            super.copy(sender)
            return
        }
        let slice = storage.attributedSubstring(from: range)
        let serialized = StickyFont.serialize(slice)
        let plain = slice.string
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(plain, forType: .string)
        pb.setString(serialized, forType: stickyRichPasteboardType)
    }

    override func cut(_ sender: Any?) {
        let range = selectedRange()
        guard range.length > 0 else { return }
        copy(sender)
        if shouldChangeText(in: range, replacementString: "") {
            textStorage?.replaceCharacters(in: range, with: "")
            didChangeText()
            onStyleStateChanged?(self)
        }
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if let serialized = pb.string(forType: stickyRichPasteboardType) {
            let sanitized = singleLine ? serialized.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ") : serialized
            let incoming = StickyFont.nsAttributed(sanitized, size: fixedFontSize, color: .labelColor)
            let range = selectedRange()
            if shouldChangeText(in: range, replacementString: incoming.string) {
                textStorage?.replaceCharacters(in: range, with: incoming)
                setSelectedRange(NSRange(location: range.location + incoming.length, length: 0))
                didChangeText()
                onStyleStateChanged?(self)
            }
            return
        }
        guard let plain = pb.string(forType: .string) else { return }
        let sanitized = singleLine ? plain.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ") : plain
        ensureValidTypingAttributes()
        let attrs = typingAttributes
        let incoming = NSAttributedString(string: sanitized, attributes: attrs)
        let range = selectedRange()
        if shouldChangeText(in: range, replacementString: sanitized) {
            textStorage?.replaceCharacters(in: range, with: incoming)
            setSelectedRange(NSRange(location: range.location + incoming.length, length: 0))
            didChangeText()
            onStyleStateChanged?(self)
        }
    }

    @objc func toggleTaskBold(_ sender: Any?) {
        toggleStyle(targetBold: true, targetItalic: false)
    }

    @objc func toggleTaskItalic(_ sender: Any?) {
        toggleStyle(targetBold: false, targetItalic: true)
    }

    func currentStyleState() -> (bold: Bool, italic: Bool) {
        let range = selectedRange()
        if range.length > 0, let storage = textStorage, NSMaxRange(range) <= storage.length {
            var allBold = true
            var allItalic = true
            storage.enumerateAttributes(in: range, options: []) { attrs, _, _ in
                let state = StickyFont.decodeStyleBits(attrs[StickyFont.styleKey], fallbackFont: attrs[.font] as? NSFont)
                if !state.bold { allBold = false }
                if !state.italic { allItalic = false }
            }
            return (allBold, allItalic)
        }
        return StickyFont.decodeStyleBits(typingAttributes[StickyFont.styleKey], fallbackFont: typingAttributes[.font] as? NSFont)
    }

    func ensureValidTypingAttributes() {
        var attrs = typingAttributes
        let state = StickyFont.decodeStyleBits(attrs[StickyFont.styleKey], fallbackFont: attrs[.font] as? NSFont)
        attrs[.font] = StickyFont.nsFont(fixedFontSize, bold: state.bold, italic: state.italic)
        attrs[StickyFont.styleKey] = StickyFont.styleBits(bold: state.bold, italic: state.italic)
        attrs[.foregroundColor] = NSColor.labelColor
        attrs.removeValue(forKey: .kern)
        typingAttributes = attrs
    }

    func reapplyScriptFontsIfNeeded() {
        guard !hasMarkedText(), let storage = textStorage, storage.length > 0 else { return }
        StickyFont.normalizeTypography(in: storage, size: fixedFontSize, color: .labelColor)
    }

    private func toggleStyle(targetBold: Bool, targetItalic: Bool) {
        let range = selectedRange()
        if range.length > 0, let storage = textStorage, NSMaxRange(range) <= storage.length {
            let state = currentStyleState()
            let enableBold = targetBold ? !state.bold : nil
            let enableItalic = targetItalic ? !state.italic : nil
            var updates: [(NSRange, Bool, Bool)] = []
            storage.enumerateAttributes(in: range, options: []) { attrs, subrange, _ in
                let existing = StickyFont.decodeStyleBits(attrs[StickyFont.styleKey], fallbackFont: attrs[.font] as? NSFont)
                let b = enableBold ?? existing.bold
                let i = enableItalic ?? existing.italic
                updates.append((subrange, b, i))
            }
            guard shouldChangeText(in: range, replacementString: nil) else { return }
            storage.beginEditing()
            for (subrange, b, i) in updates {
                StickyFont.applyStyle(bold: b, italic: i, size: fixedFontSize, color: .labelColor, to: storage, in: subrange)
            }
            storage.endEditing()
            didChangeText()
            if let last = updates.last {
                var attrs = typingAttributes
                attrs[.font] = StickyFont.nsFont(fixedFontSize, bold: last.1, italic: last.2)
                attrs[StickyFont.styleKey] = StickyFont.styleBits(bold: last.1, italic: last.2)
                attrs[.foregroundColor] = NSColor.labelColor
                attrs.removeValue(forKey: .kern)
                typingAttributes = attrs
            }
            onStyleStateChanged?(self)
        } else {
            let state = currentStyleState()
            let nextBold = targetBold ? !state.bold : state.bold
            let nextItalic = targetItalic ? !state.italic : state.italic
            var attrs = typingAttributes
            attrs[.font] = StickyFont.nsFont(fixedFontSize, bold: nextBold, italic: nextItalic)
            attrs[StickyFont.styleKey] = StickyFont.styleBits(bold: nextBold, italic: nextItalic)
            attrs[.foregroundColor] = NSColor.labelColor
            attrs.removeValue(forKey: .kern)
            typingAttributes = attrs
            onStyleStateChanged?(self)
        }
    }
}

private struct RichTextRepresentable: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let fontSize: CGFloat
    let singleLine: Bool
    let autoFocus: Bool
    let accessibilityLabel: String
    let controller: RichTextFormatController
    let onSubmit: (() -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = !singleLine
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.focusRingType = .none

        let textView = RichFormattingTextView()
        textView.fixedFontSize = fontSize
        textView.singleLine = singleLine
        textView.placeholderText = placeholder
        textView.onSubmitAction = onSubmit
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = true
        textView.usesFontPanel = false
        textView.usesRuler = false
        textView.importsGraphics = false
        textView.allowsImageEditing = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.focusRingType = .none
        textView.insertionPointColor = .labelColor
        textView.setAccessibilityLabel(accessibilityLabel)
        textView.textContainerInset = singleLine ? NSSize(width: 4, height: 3) : NSSize(width: 5, height: 6)
        textView.textContainer?.lineFragmentPadding = 2

        if singleLine {
            textView.isHorizontallyResizable = true
            textView.isVerticallyResizable = false
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 24)
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: 24)
        } else {
            textView.isHorizontallyResizable = false
            textView.isVerticallyResizable = true
            textView.autoresizingMask = [.width]
            textView.textContainer?.widthTracksTextView = true
            textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }

        textView.textStorage?.setAttributedString(StickyFont.nsAttributed(text, size: fontSize, color: .labelColor))
        textView.typingAttributes = [
            .font: StickyFont.nsFont(fontSize),
            StickyFont.styleKey: 0,
            .foregroundColor: NSColor.labelColor
        ]
        context.coordinator.lastSyncedText = text

        textView.onFocusChanged = { [weak controller] tv in
            Task { @MainActor in controller?.attach(tv) }
        }
        textView.onStyleStateChanged = { [weak controller] tv in
            Task { @MainActor in controller?.syncState(from: tv) }
        }

        scroll.documentView = textView

        if autoFocus {
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
                textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
                controller.attach(textView)
            }
        } else if !controller.hasActiveEditor {
            DispatchQueue.main.async {
                if !controller.hasActiveEditor { controller.attach(textView) }
            }
        }

        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? RichFormattingTextView else { return }
        textView.placeholderText = placeholder
        textView.onSubmitAction = onSubmit
        textView.setAccessibilityLabel(accessibilityLabel)
        guard !textView.hasMarkedText() else { return }
        if text != context.coordinator.lastSyncedText {
            let currentSerialized = StickyFont.serialize(textView.attributedString())
            if currentSerialized != text {
                let savedRange = textView.selectedRange()
                context.coordinator.suppressDelegate = true
                textView.textStorage?.setAttributedString(StickyFont.nsAttributed(text, size: fontSize, color: .labelColor))
                let clamped = min(savedRange.location, textView.string.utf16.count)
                textView.setSelectedRange(NSRange(location: clamped, length: 0))
                textView.ensureValidTypingAttributes()
                textView.needsDisplay = true
                context.coordinator.suppressDelegate = false
            }
            context.coordinator.lastSyncedText = text
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: RichTextRepresentable
        var lastSyncedText = ""
        var suppressDelegate = false

        init(_ parent: RichTextRepresentable) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !suppressDelegate, let textView = notification.object as? RichFormattingTextView else { return }
            guard !textView.hasMarkedText() else { return }
            suppressDelegate = true
            textView.reapplyScriptFontsIfNeeded()
            suppressDelegate = false
            let serialized = StickyFont.serialize(textView.attributedString())
            lastSyncedText = serialized
            if parent.text != serialized {
                parent.text = serialized
            }
            textView.needsDisplay = true
            let controller = parent.controller
            Task { @MainActor in controller.syncState(from: textView) }
        }
    }
}
