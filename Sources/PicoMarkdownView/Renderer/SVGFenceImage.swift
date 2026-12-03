#if canImport(UIKit)
import Foundation
import UIKit

/// Draws a closed ```` ```svg ```` fence as a picture on iOS, using the same
/// CoreGraphics rasterizer as Mermaid diagrams. Models draw SVGs for a white
/// page, so the drawing sits on a light card inside the dark code block.
enum SVGFenceImage {
    static let cardPadding: CGFloat = 10
    static let cardCornerRadius: CGFloat = 8
    static let cardColor = UIColor(red: 0.973, green: 0.980, blue: 0.988, alpha: 1)

    /// The rendered card, or nil when the source isn't an SVG the rasterizer
    /// can draw (the caller then shows the source as code).
    static func make(source: String, scale: CGFloat) -> UIImage? {
        guard source.utf8.count <= 1_048_576,
              !source.localizedCaseInsensitiveContains("<!DOCTYPE"),
              !source.localizedCaseInsensitiveContains("<!ENTITY"),
              let document = PeleSVGDocument(svg: source) else { return nil }
        SVGStylesheet.apply(to: document.root)
        guard let cgImage = document.makeCGImage(scale: scale) else { return nil }
        let drawing = UIImage(cgImage: cgImage, scale: scale, orientation: .up)

        let size = CGSize(width: document.width + cardPadding * 2, height: document.height + cardPadding * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            cardColor.setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: cardCornerRadius).fill()
            drawing.draw(in: CGRect(x: cardPadding, y: cardPadding, width: document.width, height: document.height))
        }
    }
}
#endif

/// Applies the simple rules of an SVG's `<style>` elements to the parsed tree,
/// so the rasterizer, which reads presentation attributes and inline `style`,
/// sees them. Supports type, `.class` and `#id` selectors (and compounds of
/// them, such as `text.label`) in comma lists; other selectors are skipped.
enum SVGStylesheet {
    private struct Rule {
        var element: String?
        var classes: [String]
        var id: String?
        var declarations: String
        var specificity: Int
        var order: Int
    }

    static func apply(to root: PeleSVGElement) {
        var css = ""
        collectStyles(in: root, into: &css)
        let rules = parse(css)
        guard !rules.isEmpty else { return }
        visit(root, rules: rules)
    }

    private static func collectStyles(in element: PeleSVGElement, into css: inout String) {
        for child in element.children {
            guard case let .element(child) = child else { continue }
            if child.name == "style" {
                for case let .text(text) in child.children { css += text + "\n" }
            } else {
                collectStyles(in: child, into: &css)
            }
        }
    }

    private static func parse(_ css: String) -> [Rule] {
        var text = css
        if let comments = try? NSRegularExpression(pattern: #"/\*[\s\S]*?\*/"#) {
            text = comments.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                     withTemplate: "")
        }
        var rules: [Rule] = []
        var order = 0
        var depth = 0
        var selector = ""
        var body = ""
        var skipping = false
        for character in text {
            switch character {
            case "{":
                depth += 1
                // At-rules (@media and friends) and their nested blocks are skipped.
                if depth == 1 {
                    skipping = selector.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("@")
                    body = ""
                } else {
                    skipping = true
                }
            case "}":
                depth = max(0, depth - 1)
                if depth == 0 {
                    if !skipping {
                        let declarations = body.replacingOccurrences(of: "!important", with: "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        for part in selector.split(separator: ",") {
                            if var rule = parseSelector(part.trimmingCharacters(in: .whitespacesAndNewlines)) {
                                rule.declarations = declarations
                                rule.order = order
                                order += 1
                                rules.append(rule)
                            }
                        }
                    }
                    selector = ""
                    body = ""
                    skipping = false
                }
            default:
                if depth == 0 { selector.append(character) } else if depth == 1 { body.append(character) }
            }
        }
        return rules
    }

    private static func parseSelector(_ selector: String) -> Rule? {
        guard !selector.isEmpty,
              selector.rangeOfCharacter(from: CharacterSet(charactersIn: " \t\n>+~:[]()")) == nil else { return nil }
        var element: String?
        var classes: [String] = []
        var id: String?
        var current = ""
        var kind: Character = "e"
        func flush() {
            guard !current.isEmpty else { return }
            switch kind {
            case ".": classes.append(current)
            case "#": id = current
            default: element = current == "*" ? nil : current
            }
            current = ""
        }
        for character in selector {
            if character == "." || character == "#" {
                flush()
                kind = character
            } else {
                current.append(character)
            }
        }
        flush()
        let specificity = (id == nil ? 0 : 100) + classes.count * 10 + (element == nil ? 0 : 1)
        return Rule(element: element, classes: classes, id: id, declarations: "", specificity: specificity, order: 0)
    }

    private static func visit(_ element: PeleSVGElement, rules: [Rule]) {
        let classes = Set((element.attributes["class"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
        let matching = rules.filter { rule in
            if let name = rule.element, name != element.name { return false }
            if let id = rule.id, id != element.attributes["id"] { return false }
            return rule.classes.allSatisfy(classes.contains)
        }.sorted { ($0.specificity, $0.order) < ($1.specificity, $1.order) }
        if !matching.isEmpty {
            // Stylesheet rules beat presentation attributes but lose to the
            // element's own `style`, so they go first in the inline style.
            let sheet = matching.map(\.declarations).joined(separator: ";")
            if let inline = element.attributes["style"], !inline.isEmpty {
                element.attributes["style"] = sheet + ";" + inline
            } else {
                element.attributes["style"] = sheet
            }
        }
        for case let .element(child) in element.children {
            visit(child, rules: rules)
        }
    }
}
