import Foundation

public struct StyledTextRun: Equatable {
    public var text: String
    public var bold: Bool
    public var italic: Bool

    public init(_ text: String, bold: Bool = false, italic: Bool = false) {
        self.text = text
        self.bold = bold
        self.italic = italic
    }
}

/// Lightweight inline bold/italic encoding (`**bold**`, `*italic*`, `***both***`) stored in task titles.
/// Plain text without paired formatting markers stays verbatim; literal asterisks escape only when needed.
public enum RichTaskText {
    private enum Marker: Hashable {
        case bold
        case italic
        var width: Int { self == .bold ? 2 : 1 }
    }

    private enum Token {
        case text(String)
        case stars(Int)
    }

    private struct OpenKey: Hashable {
        let index: Int
        let marker: Marker
    }

    public static func plainText(_ raw: String) -> String {
        parse(raw).map(\.text).joined()
    }

    public static func hasFormatting(_ raw: String) -> Bool {
        parse(raw).contains { $0.bold || $0.italic }
    }

    public static func parse(_ raw: String) -> [StyledTextRun] {
        guard !raw.isEmpty else { return [] }
        let tokens = tokenize(raw)
        var blocked = Set<OpenKey>()
        let limit = tokens.count * 2 + 2

        for _ in 0..<limit {
            var stack: [(marker: Marker, index: Int)] = []
            var runs: [StyledTextRun] = []

            func append(_ piece: String) {
                guard !piece.isEmpty else { return }
                let bold = stack.contains { $0.marker == .bold }
                let italic = stack.contains { $0.marker == .italic }
                if let last = runs.last, last.bold == bold && last.italic == italic {
                    runs[runs.count - 1].text += piece
                } else {
                    runs.append(StyledTextRun(piece, bold: bold, italic: italic))
                }
            }

            for (idx, token) in tokens.enumerated() {
                switch token {
                case .text(let s):
                    append(s)
                case .stars(let count):
                    var rem = count
                    while let top = stack.last, rem >= top.marker.width {
                        stack.removeLast()
                        rem -= top.marker.width
                    }
                    if rem >= 2, !stack.contains(where: { $0.marker == .bold }), !blocked.contains(OpenKey(index: idx, marker: .bold)) {
                        stack.append((.bold, idx))
                        rem -= 2
                    }
                    if rem >= 1, !stack.contains(where: { $0.marker == .italic }), !blocked.contains(OpenKey(index: idx, marker: .italic)) {
                        stack.append((.italic, idx))
                        rem -= 1
                    }
                    if rem > 0 {
                        append(String(repeating: "*", count: rem))
                    }
                }
            }

            if stack.isEmpty {
                return runs
            }
            for unclosed in stack {
                blocked.insert(OpenKey(index: unclosed.index, marker: unclosed.marker))
            }
        }
        return [StyledTextRun(raw, bold: false, italic: false)]
    }

    public static func serialize(_ input: [StyledTextRun]) -> String {
        let runs = coalesce(input)
        guard !runs.isEmpty else { return "" }

        if !runs.contains(where: { $0.bold || $0.italic }) {
            let plain = runs.map(\.text).joined()
            if parse(plain) == [StyledTextRun(plain, bold: false, italic: false)] {
                return plain
            }
            return escapeLiteral(plain, followedByStar: false)
        }

        var stack: [Marker] = []
        var output = ""

        func transition(bold: Bool, italic: Bool) -> String {
            var target: [Marker] = []
            if bold { target.append(.bold) }
            if italic { target.append(.italic) }
            var common = 0
            while common < stack.count && common < target.count && stack[common] == target[common] {
                common += 1
            }
            var stars = 0
            while stack.count > common {
                stars += stack.removeLast().width
            }
            for marker in target[common...] {
                stack.append(marker)
                stars += marker.width
            }
            return stars > 0 ? String(repeating: "*", count: stars) : ""
        }

        for (index, run) in runs.enumerated() {
            output += transition(bold: run.bold, italic: run.italic)
            let nextIsStar = (index + 1 < runs.count) || !stack.isEmpty
            output += escapeLiteral(run.text, followedByStar: nextIsStar)
        }
        output += transition(bold: false, italic: false)
        return output
    }

    public static func trimmed(_ raw: String) -> String {
        var runs = parse(raw)
        while let first = runs.first {
            let trimmedStart = String(first.text.drop(while: { $0.isWhitespace || $0.isNewline }))
            if trimmedStart.isEmpty {
                runs.removeFirst()
            } else {
                runs[0].text = trimmedStart
                break
            }
        }
        while let last = runs.last {
            var text = last.text
            while let ch = text.last, ch.isWhitespace || ch.isNewline { text.removeLast() }
            if text.isEmpty {
                runs.removeLast()
            } else {
                runs[runs.count - 1].text = text
                break
            }
        }
        return serialize(runs)
    }

    private static func coalesce(_ input: [StyledTextRun]) -> [StyledTextRun] {
        var result: [StyledTextRun] = []
        for run in input where !run.text.isEmpty {
            if let last = result.last, last.bold == run.bold && last.italic == run.italic {
                result[result.count - 1].text += run.text
            } else {
                result.append(run)
            }
        }
        return result
    }

    private static func tokenize(_ raw: String) -> [Token] {
        let chars = Array(raw)
        var tokens: [Token] = []
        var buffer = ""
        var i = 0

        func flush() {
            if !buffer.isEmpty {
                tokens.append(.text(buffer))
                buffer = ""
            }
        }

        while i < chars.count {
            if chars[i] == "\\" {
                var slashEnd = i
                while slashEnd < chars.count && chars[slashEnd] == "\\" { slashEnd += 1 }
                let slashCount = slashEnd - i
                if slashEnd < chars.count && chars[slashEnd] == "*" {
                    buffer += String(repeating: "\\", count: slashCount / 2)
                    if slashCount % 2 == 1 {
                        buffer.append("*")
                        i = slashEnd + 1
                    } else {
                        i = slashEnd
                    }
                } else {
                    buffer += String(repeating: "\\", count: slashCount)
                    i = slashEnd
                }
            } else if chars[i] == "*" {
                flush()
                var starEnd = i
                while starEnd < chars.count && chars[starEnd] == "*" { starEnd += 1 }
                tokens.append(.stars(starEnd - i))
                i = starEnd
            } else {
                buffer.append(chars[i])
                i += 1
            }
        }
        flush()
        return tokens
    }

    private static func escapeLiteral(_ text: String, followedByStar: Bool) -> String {
        let chars = Array(text)
        var out = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "\\" {
                var slashEnd = i
                while slashEnd < chars.count && chars[slashEnd] == "\\" { slashEnd += 1 }
                let slashCount = slashEnd - i
                if slashEnd < chars.count && chars[slashEnd] == "*" {
                    out += String(repeating: "\\", count: slashCount * 2 + 1)
                    out.append("*")
                    i = slashEnd + 1
                } else if slashEnd == chars.count && followedByStar {
                    out += String(repeating: "\\", count: slashCount * 2)
                    i = slashEnd
                } else {
                    out += String(repeating: "\\", count: slashCount)
                    i = slashEnd
                }
            } else if chars[i] == "*" {
                out += "\\*"
                i += 1
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }
}
