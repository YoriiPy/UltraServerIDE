import SwiftUI

struct GlassCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .cyan.opacity(0.12), .white.opacity(0.05)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
    }
}


// MARK: - ANSI terminal colors
func ansiAttributed(_ raw: String) -> AttributedString {
    // Keep rendering bounded for speed on long sessions.
    let source = raw.count > 60_000 ? String(raw.suffix(60_000)) : raw
    var result = AttributedString()
    var color: Color = .green.opacity(0.95)
    var bold = false
    var i = source.startIndex
    var buffer = ""
    func flush() {
        guard !buffer.isEmpty else { return }
        var part = AttributedString(buffer)
        part.foregroundColor = color
        if bold { part.font = .system(size: 12, weight: .bold, design: .monospaced) }
        result += part
        buffer = ""
    }
    while i < source.endIndex {
        let ch = source[i]
        if ch == "\u{1B}" {
            let next = source.index(after: i)
            if next < source.endIndex && source[next] == "[" {
                var j = source.index(after: next)
                var params = ""
                while j < source.endIndex && !source[j].isLetter {
                    params.append(source[j]); j = source.index(after: j)
                }
                if j < source.endIndex {
                    let final = source[j]
                    if final == "m" {
                        flush()
                        let codes = params.isEmpty ? [0] : params.split(separator: ";").map { Int($0) ?? 0 }
                        for code in codes {
                            switch code {
                            case 0: color = .green.opacity(0.95); bold = false
                            case 1: bold = true
                            case 30: color = .gray
                            case 31: color = .red
                            case 32: color = .green
                            case 33: color = .yellow
                            case 34: color = .blue
                            case 35: color = .purple
                            case 36: color = .cyan
                            case 37: color = .white
                            case 90: color = .gray
                            case 91: color = .red.opacity(0.85)
                            case 92: color = .green.opacity(0.85)
                            case 93: color = .yellow.opacity(0.9)
                            case 94: color = .blue.opacity(0.85)
                            case 95: color = .pink
                            case 96: color = .mint
                            case 97: color = .white
                            default: break
                            }
                        }
                    }
                    i = source.index(after: j)
                    continue
                }
            }
            if next < source.endIndex && source[next] == "]" {
                var j = next
                while j < source.endIndex && source[j] != "\u{07}" { j = source.index(after: j) }
                i = j < source.endIndex ? source.index(after: j) : source.endIndex
                continue
            }
        }
        if ch != "\r" { buffer.append(ch) }
        i = source.index(after: i)
    }
    flush()
    return result
}

// MARK: - Sparkline for monitor history
struct Sparkline: View {
    var values: [Double]
    var color: Color
    var body: some View {
        Canvas { ctx, size in
            guard values.count > 1 else { return }
            let maxV = max(values.max() ?? 1, 0.01)
            var path = Path()
            for (idx, v) in values.enumerated() {
                let x = size.width * Double(idx) / Double(values.count - 1)
                let y = size.height - (size.height * min(v / maxV, 1))
                if idx == 0 { path.move(to: CGPoint(x: x, y: y)) }
                else { path.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.stroke(path, with: .color(color), lineWidth: 2)
        }
        .frame(height: 36)
    }
}

// MARK: - Colored git diff / log output
func diffAttributed(_ text: String) -> AttributedString {
    var result = AttributedString()
    for line in text.components(separatedBy: "\n") {
        var part = AttributedString(line + "\n")
        if line.hasPrefix("+") && !line.hasPrefix("+++") { part.foregroundColor = .green }
        else if line.hasPrefix("-") && !line.hasPrefix("---") { part.foregroundColor = .red }
        else if line.hasPrefix("@@") { part.foregroundColor = .cyan }
        else if line.hasPrefix("diff ") || line.hasPrefix("commit ") { part.foregroundColor = .yellow }
        else { part.foregroundColor = .white.opacity(0.9) }
        result += part
    }
    return result
}

// MARK: - Extra syntax highlighting (strings, comments, numbers)
func highlightExtra(_ result: inout AttributedString, text: String) {
    guard text.count < 200_000 else { return }
    // Strings
    var inString: Character? = nil
    var start: String.Index? = nil
    var i = text.startIndex
    while i < text.endIndex {
        let ch = text[i]
        if let q = inString {
            if ch == q {
                if let s = start,
                   let lo = AttributedString.Index(s, within: result),
                   let hi = AttributedString.Index(text.index(after: i), within: result) {
                    result[lo..<hi].foregroundColor = .orange
                }
                inString = nil; start = nil
            }
        } else if ch == "\"" || ch == "'" {
            inString = ch; start = i
        }
        i = text.index(after: i)
    }
    // Comments: // and # to end of line
    for lineRange in text.ultraLineRanges {
        let line = text[lineRange]
        for marker in ["//", "#"] {
            if let r = line.range(of: marker) {
                let loIdx = r.lowerBound
                if let lo = AttributedString.Index(loIdx, within: result),
                   let hi = AttributedString.Index(lineRange.upperBound, within: result) {
                    result[lo..<hi].foregroundColor = .gray
                }
                break
            }
        }
    }
}

extension String {
    var ultraLineRanges: [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var start = startIndex
        var i = startIndex
        while i < endIndex {
            if self[i] == "\n" {
                ranges.append(start..<i)
                start = index(after: i)
            }
            i = index(after: i)
        }
        if start < endIndex { ranges.append(start..<endIndex) }
        return ranges
    }
}

func simpleHash(_ s: String) -> Int {
    var h = 5381
    for b in s.utf8 { h = ((h << 5) &+ h) &+ Int(b) }
    return h
}
