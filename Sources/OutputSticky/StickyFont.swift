import SwiftUI
import AppKit
import CoreText
import StickyCore

enum StickyFont {
    static let regularName = "SourceHanSerifCN-Regular"
    static let boldName = "SourceHanSerifCN-SemiBold"
    static let fallbackRegularName = "STSongti-SC-Regular"
    static let fallbackBoldName = "STSongti-SC-Bold"
    static let latinRegularName = "LMRoman10-Regular"
    static let latinBoldName = "LMRoman10-Bold"
    static let latinItalicName = "LMRoman10-Italic"
    static let latinBoldItalicName = "LMRoman10-BoldItalic"
    static let latinOpticalScale: CGFloat = 1.08
    static let cjkLatinGapRatio: CGFloat = 0.25
    static let italicSlant: CGFloat = 0.22
    static let styleKey = NSAttributedString.Key("\(AppProfile.current.bundleIdentifier).style")

    private struct CacheKey: Hashable {
        let kind: Int
        let sizeTenths: Int
        let bold: Bool
        let italic: Bool
    }

    private static let cacheLock = NSLock()
    private static var fontCache: [CacheKey: NSFont] = [:]
    private static let latinProbeFont: CTFont? = NSFont(name: latinRegularName, size: 12).map { $0 as CTFont }
    static let resolvedRegularCJKName: String? = {
        for candidate in [regularName, fallbackRegularName] {
            if NSFont(name: candidate, size: 12) != nil { return candidate }
        }
        return nil
    }()
    static let resolvedBoldCJKName: String? = {
        for candidate in [boldName, fallbackBoldName] {
            if NSFont(name: candidate, size: 12) != nil { return candidate }
        }
        return nil
    }()

    static var menu: NSFont? { nsFont(12) }

    static func styleBits(bold: Bool, italic: Bool) -> Int {
        (bold ? 1 : 0) | (italic ? 2 : 0)
    }

    static func decodeStyleBits(_ value: Any?, fallbackFont: NSFont?) -> (bold: Bool, italic: Bool) {
        if let bits = value as? Int {
            return ((bits & 1) != 0, (bits & 2) != 0)
        }
        if let font = fallbackFont {
            return (isBold(font), isItalic(font))
        }
        return (false, false)
    }

    static func regular(_ size: CGFloat) -> Font {
        Font(nsFont(size, bold: false, italic: false))
    }

    static func bold(_ size: CGFloat) -> Font {
        Font(nsFont(size, bold: true, italic: false))
    }

    static func font(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> Font {
        Font(nsFont(size, bold: bold, italic: italic))
    }

    static func latin(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> Font {
        Font(latinNSFont(size, bold: bold, italic: italic))
    }

    static func latinNSFont(_ size: CGFloat, bold: Bool = false, italic: Bool = false, opticallyScaled: Bool = false) -> NSFont {
        let effectiveSize = opticallyScaled ? size * latinOpticalScale : size
        return cached(kind: 1, size: effectiveSize, bold: bold, italic: italic) {
            let name: String
            switch (bold, italic) {
            case (false, false): name = latinRegularName
            case (true, false): name = latinBoldName
            case (false, true): name = latinItalicName
            case (true, true): name = latinBoldItalicName
            }
            if let font = NSFont(name: name, size: effectiveSize) { return font }
            return cjkNSFont(size, bold: bold, italic: italic)
        }
    }

    static func cjkNSFont(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        cached(kind: 2, size: size, bold: bold, italic: italic) {
            let resolved = bold ? resolvedBoldCJKName : resolvedRegularCJKName
            let base = resolved.flatMap { NSFont(name: $0, size: size) }
                ?? (bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size))
            guard italic else { return base }
            var slant = CGAffineTransform(a: 1, b: 0, c: italicSlant, d: 1, tx: 0, ty: 0)
            return CTFontCreateCopyWithAttributes(base as CTFont, size, &slant, nil) as NSFont
        }
    }

    /// Composite font: Latin Modern Roman for digits, English, cascading to Source Han Serif CN (or Songti SC) for Chinese.
    static func nsFont(_ size: CGFloat, bold: Bool = false, italic: Bool = false) -> NSFont {
        cached(kind: 0, size: size, bold: bold, italic: italic) {
            let latin = latinNSFont(size, bold: bold, italic: italic)
            if let cjkName = bold ? resolvedBoldCJKName : resolvedRegularCJKName, latin.fontName != cjkName {
                var cjkDesc = NSFontDescriptor(name: cjkName, size: size)
                if italic {
                    cjkDesc = cjkDesc.withMatrix(AffineTransform(m11: 1, m12: 0, m21: italicSlant, m22: 1, tX: 0, tY: 0))
                }
                let descriptor = latin.fontDescriptor.addingAttributes([.cascadeList: [cjkDesc]])
                if let composite = NSFont(descriptor: descriptor, size: size) {
                    return composite
                }
            }
            return cjkNSFont(size, bold: bold, italic: italic)
        }
    }

    static func isLatinFont(_ font: NSFont) -> Bool {
        let name = font.fontName
        return name == latinRegularName || name == latinBoldName || name == latinItalicName || name == latinBoldItalicName
    }

    static func expectedFontSize(for font: NSFont, baseSize: CGFloat) -> CGFloat {
        isLatinFont(font) ? baseSize * latinOpticalScale : baseSize
    }

    static func isBold(_ font: NSFont) -> Bool {
        let name = font.fontName
        if name == boldName || name == fallbackBoldName || name == latinBoldName || name == latinBoldItalicName { return true }
        if NSFontManager.shared.traits(of: font).contains(.boldFontMask) { return true }
        return NSFontManager.shared.weight(of: font) >= 8
    }

    static func isItalic(_ font: NSFont) -> Bool {
        let name = font.fontName
        if name == latinItalicName || name == latinBoldItalicName { return true }
        let matrix = CTFontGetMatrix(font as CTFont)
        if abs(matrix.c) > 0.05 { return true }
        return NSFontManager.shared.traits(of: font).contains(.italicFontMask)
    }

    static func usesLatinFont(for scalar: Unicode.Scalar) -> Bool {
        guard let probe = latinProbeFont else { return false }
        if scalar.value > 0xFFFF { return false }
        var unichar = UniChar(scalar.value)
        var glyph: CGGlyph = 0
        return CTFontGetGlyphsForCharacters(probe, &unichar, &glyph, 1) && glyph != 0
    }

    static func isCJKIdeograph(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF, 0x20000...0x3134F:
            return true
        default:
            return false
        }
    }

    static func isLatinOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A) {
            return true
        }
        if v >= 0x00C0 && v <= 0x024F && v != 0x00D7 && v != 0x00F7 {
            return true
        }
        return false
    }

    static func needsCJKLatinGap(between prev: Unicode.Scalar, and next: Unicode.Scalar) -> Bool {
        (isCJKIdeograph(prev) && isLatinOrDigit(next)) || (isLatinOrDigit(prev) && isCJKIdeograph(next))
    }

    static func cjkLatinKern(for size: CGFloat) -> CGFloat {
        size * cjkLatinGapRatio
    }

    /// SwiftUI Text(AttributedString) renders LMRoman10 (1.08x) for Latin/digits, Source Han Serif CN for Chinese,
    /// with 0.25em display-layer CJK-Latin kerning without mutating stored text.
    static func attributed(_ raw: String, size: CGFloat) -> AttributedString {
        buildSwiftUIAttributed(runs: RichTaskText.parse(raw), size: size)
    }

    static func plainAttributed(_ text: String, size: CGFloat, bold: Bool = false, italic: Bool = false) -> AttributedString {
        guard !text.isEmpty else { return AttributedString() }
        return buildSwiftUIAttributed(runs: [StyledTextRun(text, bold: bold, italic: italic)], size: size)
    }

    static func nsAttributed(_ raw: String, size: CGFloat, color: NSColor = .labelColor) -> NSAttributedString {
        let runs = RichTaskText.parse(raw)
        let mutable = NSMutableAttributedString()
        for run in runs {
            appendStyled(run.text, size: size, bold: run.bold, italic: run.italic, color: color, includeStyleKey: true, into: mutable)
        }
        applyCJKSpacing(to: mutable, size: size)
        return mutable
    }

    static func nsPlainAttributed(_ text: String, size: CGFloat, bold: Bool = false, italic: Bool = false,
                                  color: NSColor = .labelColor, shadow: NSShadow? = nil) -> NSAttributedString {
        let mutable = NSMutableAttributedString()
        appendStyled(text, size: size, bold: bold, italic: italic, color: color, includeStyleKey: false, into: mutable)
        if let shadow, mutable.length > 0 {
            mutable.addAttribute(.shadow, value: shadow, range: NSRange(location: 0, length: mutable.length))
        }
        applyCJKSpacing(to: mutable, size: size)
        return mutable
    }

    static func applyStyle(bold: Bool, italic: Bool, size: CGFloat, color: NSColor,
                           to storage: NSTextStorage, in range: NSRange) {
        guard range.length > 0, NSMaxRange(range) <= storage.length else { return }
        let bits = styleBits(bold: bold, italic: italic)
        storage.addAttributes([styleKey: bits, .foregroundColor: color], range: range)
        let sub = (storage.string as NSString).substring(with: range)
        var offset = range.location
        for segment in splitByScript(sub) {
            let len = (segment.text as NSString).length
            let font = segment.isLatin
                ? latinNSFont(size, bold: bold, italic: italic, opticallyScaled: true)
                : cjkNSFont(size, bold: bold, italic: italic)
            storage.addAttribute(.font, value: font, range: NSRange(location: offset, length: len))
            offset += len
        }
        applyCJKSpacing(to: storage, size: size)
    }

    static func normalizeTypography(in storage: NSTextStorage, size: CGFloat, color: NSColor) {
        guard storage.length > 0 else { return }
        let full = NSRange(location: 0, length: storage.length)
        let nsString = storage.string as NSString
        var fontUpdates: [(NSRange, NSFont, Int)] = []
        storage.enumerateAttributes(in: full, options: []) { attrs, range, _ in
            let state = decodeStyleBits(attrs[styleKey], fallbackFont: attrs[.font] as? NSFont)
            let bits = styleBits(bold: state.bold, italic: state.italic)
            let existingFont = attrs[.font] as? NSFont
            let existingBits = attrs[styleKey] as? Int
            let sub = nsString.substring(with: range)
            var offset = range.location
            for segment in splitByScript(sub) {
                let len = (segment.text as NSString).length
                let targetFont = segment.isLatin
                    ? latinNSFont(size, bold: state.bold, italic: state.italic, opticallyScaled: true)
                    : cjkNSFont(size, bold: state.bold, italic: state.italic)
                if existingFont != targetFont || existingBits != bits {
                    fontUpdates.append((NSRange(location: offset, length: len), targetFont, bits))
                }
                offset += len
            }
        }
        let spacingUpdates = computeCJKSpacingUpdates(in: storage, size: size)
        guard !fontUpdates.isEmpty || !spacingUpdates.isEmpty else { return }
        storage.beginEditing()
        for (range, font, bits) in fontUpdates {
            storage.addAttributes([.font: font, styleKey: bits, .foregroundColor: color], range: range)
        }
        for (range, kern) in spacingUpdates {
            if let kern {
                storage.addAttribute(.kern, value: kern, range: range)
            } else {
                storage.removeAttribute(.kern, range: range)
            }
        }
        storage.endEditing()
    }

    static func applyCJKSpacing(to mutable: NSMutableAttributedString, size: CGFloat) {
        let updates = computeCJKSpacingUpdates(in: mutable, size: size)
        for (range, kern) in updates {
            if let kern {
                mutable.addAttribute(.kern, value: kern, range: range)
            } else {
                mutable.removeAttribute(.kern, range: range)
            }
        }
    }

    static func serialize(_ attributed: NSAttributedString) -> String {
        guard attributed.length > 0 else { return "" }
        let full = NSRange(location: 0, length: attributed.length)
        let nsString = attributed.string as NSString
        var runs: [StyledTextRun] = []
        attributed.enumerateAttributes(in: full, options: []) { attrs, range, _ in
            let piece = nsString.substring(with: range)
            let state = decodeStyleBits(attrs[styleKey], fallbackFont: attrs[.font] as? NSFont)
            runs.append(StyledTextRun(piece, bold: state.bold, italic: state.italic))
        }
        return RichTaskText.serialize(runs)
    }

    private static func buildSwiftUIAttributed(runs: [StyledTextRun], size: CGFloat) -> AttributedString {
        let mutable = NSMutableAttributedString()
        for run in runs {
            appendStyled(run.text, size: size, bold: run.bold, italic: run.italic, color: nil, includeStyleKey: false, into: mutable)
        }
        applyCJKSpacing(to: mutable, size: size)
        var attr = AttributedString(mutable)
        for run in attr.runs {
            if let kern = run.appKit.kern {
                attr[run.range].kern = kern
            }
        }
        return attr
    }

    private static func computeCJKSpacingUpdates(in attributed: NSAttributedString, size: CGFloat) -> [(NSRange, CGFloat?)] {
        let text = attributed.string
        guard !text.isEmpty else { return [] }
        let kernValue = cjkLatinKern(for: size)
        let chars = Array(text)
        var updates: [(NSRange, CGFloat?)] = []
        var offset = 0
        for index in chars.indices {
            let current = chars[index]
            let utf16Len = current.utf16.count
            let range = NSRange(location: offset, length: utf16Len)
            var shouldKern = false
            if index + 1 < chars.count,
               let prevScalar = current.unicodeScalars.last,
               let nextScalar = chars[index + 1].unicodeScalars.first {
                shouldKern = needsCJKLatinGap(between: prevScalar, and: nextScalar)
            }
            let existing = (attributed.attribute(.kern, at: offset, effectiveRange: nil) as? NSNumber)?.doubleValue
            if shouldKern {
                if existing == nil || abs(existing! - Double(kernValue)) > 0.001 {
                    updates.append((range, kernValue))
                }
            } else if existing != nil {
                updates.append((range, nil))
            }
            offset += utf16Len
        }
        return updates
    }

    private static func appendStyled(_ text: String, size: CGFloat, bold: Bool, italic: Bool,
                                     color: NSColor?, includeStyleKey: Bool, into target: NSMutableAttributedString) {
        guard !text.isEmpty else { return }
        let bits = styleBits(bold: bold, italic: italic)
        func makeAttrs(_ font: NSFont) -> [NSAttributedString.Key: Any] {
            var attrs: [NSAttributedString.Key: Any] = [.font: font]
            if let color { attrs[.foregroundColor] = color }
            if includeStyleKey { attrs[styleKey] = bits }
            return attrs
        }
        for segment in splitByScript(text) {
            let font = segment.isLatin
                ? latinNSFont(size, bold: bold, italic: italic, opticallyScaled: true)
                : cjkNSFont(size, bold: bold, italic: italic)
            target.append(NSAttributedString(string: segment.text, attributes: makeAttrs(font)))
        }
    }

    private static func splitByScript(_ text: String) -> [(text: String, isLatin: Bool)] {
        var result: [(text: String, isLatin: Bool)] = []
        var buffer = ""
        var currentLatin: Bool?
        for ch in text {
            let isLatin = ch.unicodeScalars.allSatisfy(usesLatinFont(for:))
            if currentLatin == isLatin {
                buffer.append(ch)
            } else {
                if !buffer.isEmpty, let prev = currentLatin {
                    result.append((buffer, prev))
                }
                buffer = String(ch)
                currentLatin = isLatin
            }
        }
        if !buffer.isEmpty, let prev = currentLatin {
            result.append((buffer, prev))
        }
        return result
    }

    private static func cached(kind: Int, size: CGFloat, bold: Bool, italic: Bool, build: () -> NSFont) -> NSFont {
        let key = CacheKey(kind: kind, sizeTenths: Int((size * 10).rounded()), bold: bold, italic: italic)
        cacheLock.lock()
        if let existing = fontCache[key] {
            cacheLock.unlock()
            return existing
        }
        cacheLock.unlock()
        let created = build()
        cacheLock.lock()
        fontCache[key] = created
        cacheLock.unlock()
        return created
    }
}
