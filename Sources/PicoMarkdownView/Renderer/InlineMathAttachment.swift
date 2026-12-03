import Foundation
import SwiftMath

#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

#if canImport(UIKit)
typealias InlineMathPlatformFont = UIFont
#elseif canImport(AppKit)
typealias InlineMathPlatformFont = NSFont
#endif

enum InlineMathAttachment {
    static func mathString(tex: String, display: Bool, baseFont: InlineMathPlatformFont) -> NSAttributedString {
        let normalized = normalizedTeX(tex)
        if let rendered = renderedAttachmentString(tex: normalized, display: display, baseFont: baseFont) {
            return rendered
        }
        if let sanitized = sanitizedFallbackTeX(from: normalized), sanitized != normalized,
           let rendered = renderedAttachmentString(tex: sanitized, display: display, baseFont: baseFont) {
            return rendered
        }
        // Unrenderable TeX: show the source in the body font and the label color, so it
        // stays readable in dark mode instead of drawing in the default (black) color.
#if canImport(UIKit)
        let color = UIColor.label
#else
        let color = NSColor.labelColor
#endif
        return NSAttributedString(string: tex, attributes: [.font: baseFont, .foregroundColor: color])
    }

    static func sanitizedFallbackTeX(from tex: String) -> String? {
        let trimmed = tex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let unboxed = unwrapWrapper(command: "\\boxed", in: trimmed) {
            return unboxed
        }

        return nil
    }

    /// Rewrites common LaTeX commands SwiftMath doesn't know into ones it does.
    static func normalizedTeX(_ tex: String) -> String {
        guard tex.contains("\\") else { return tex }
        var out = tex
        // \pmod{n} / \pmod n -> (mod n); \pod{n} -> (n)
        out = replacing(#"\\pmod\s*(\{[^{}]*\}|\\?[A-Za-z0-9]+)"#, in: out) { arg in
            "\\;(\\mathrm{mod}\\;\(stripBraces(arg)))"
        }
        out = replacing(#"\\pod\s*(\{[^{}]*\}|\\?[A-Za-z0-9]+)"#, in: out) { arg in
            "\\;(\(stripBraces(arg)))"
        }
        out = replacing(#"\\bmod(?![A-Za-z])"#, in: out) { _ in "\\,\\mathrm{mod}\\," }
        out = replacing(#"\\mod(?![A-Za-z])"#, in: out) { _ in "\\;\\mathrm{mod}\\;" }
        out = replacing(#"\\operatorname\*?(?![A-Za-z])"#, in: out) { _ in "\\mathrm" }
        out = replacing(#"\\[dt]frac(?![A-Za-z])"#, in: out) { _ in "\\frac" }
        out = replacing(#"\\implies(?![A-Za-z])"#, in: out) { _ in "\\Rightarrow" }
        out = replacing(#"\\impliedby(?![A-Za-z])"#, in: out) { _ in "\\Leftarrow" }
        out = replacing(#"\\dots(?![A-Za-z])"#, in: out) { _ in "\\ldots" }
        out = replacing(#"\\tag\*?\s*\{[^{}]*\}"#, in: out) { _ in "" }
        return out
    }

    private static func stripBraces(_ arg: String) -> String {
        if arg.hasPrefix("{"), arg.hasSuffix("}") { return String(arg.dropFirst().dropLast()) }
        return arg
    }

    private static func replacing(_ pattern: String, in text: String, with make: (String) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var result = ""
        var last = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: match.range.location - last))
            let group = match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound
                ? ns.substring(with: match.range(at: 1)) : ""
            result += make(group)
            last = match.range.location + match.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    private static func renderedAttachmentString(tex: String,
                                                 display: Bool,
                                                 baseFont: InlineMathPlatformFont) -> NSAttributedString? {
        let fontSize = baseFont.pointSize
#if canImport(UIKit)
        let textColor = MTColor.label
#else
        let textColor = MTColor.labelColor
#endif
        let insets = MTEdgeInsets(top: 2, left: 1, bottom: 2, right: 1)

        // Fira Math is a sans-serif math font whose x-height and weight sit close to the
        // system font, so inline math reads as part of the sentence.
        var generator = MathImage(latex: tex,
                                  fontSize: fontSize,
                                  textColor: textColor,
                                  labelMode: display ? .display : .text,
                                  textAlignment: .left)
        generator.font = .firaFont
        generator.contentInsets = insets

        let (error, imageAny, layout) = generator.asImage()
        guard error == nil, let image = imageAny, let layout else { return nil }

        // Put the math baseline on the text baseline. MathImage centres the formula in the
        // image with the baseline `descent + bottom inset` above the bottom edge (it pads
        // formulas shorter than half the font size), so offset the attachment by that much.
        let size = image.size
        let inkHeight = max(layout.ascent + layout.descent, fontSize / 2)
        let available = size.height - insets.top - insets.bottom
        let baselineFromBottom = (available - inkHeight) / 2 + layout.descent + insets.bottom

        let attachment = NSTextAttachment()
        attachment.bounds = CGRect(x: 0, y: -baselineFromBottom, width: size.width, height: size.height)
        attachment.image = image
        return NSAttributedString(attachment: attachment)
    }

    private static func unwrapWrapper(command: String, in tex: String) -> String? {
        guard tex.hasPrefix(command) else { return nil }

        var index = tex.index(tex.startIndex, offsetBy: command.count)
        while index < tex.endIndex, tex[index].isWhitespace {
            index = tex.index(after: index)
        }

        guard index < tex.endIndex, tex[index] == "{" else { return nil }
        let contentStart = tex.index(after: index)
        var cursor = contentStart
        var depth = 1
        var escaped = false

        while cursor < tex.endIndex {
            let character = tex[cursor]

            if escaped {
                escaped = false
                cursor = tex.index(after: cursor)
                continue
            }

            if character == "\\" {
                escaped = true
                cursor = tex.index(after: cursor)
                continue
            }

            if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    let inner = String(tex[contentStart..<cursor])
                    let afterClose = tex.index(after: cursor)
                    let remainder = tex[afterClose...].trimmingCharacters(in: .whitespacesAndNewlines)
                    guard remainder.isEmpty else { return nil }
                    return inner
                }
            }

            cursor = tex.index(after: cursor)
        }

        return nil
    }
}
