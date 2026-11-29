#if canImport(UIKit)
import UIKit

extension NSAttributedString.Key {
    static let picoCodeBlockID = NSAttributedString.Key("PicoMarkdownCodeBlockID")
    static let picoCodeBlockBackgroundColor = NSAttributedString.Key("PicoMarkdownCodeBlockBackgroundColor")
    static let picoCodeBlockToolbarHeight = NSAttributedString.Key("PicoMarkdownCodeBlockToolbarHeight")
    /// The fence's code, exactly as copied. Set on the block's first paragraph.
    static let picoCodeBlockSource = NSAttributedString.Key("PicoMarkdownCodeBlockSource")
    static let picoCodeBlockLanguage = NSAttributedString.Key("PicoMarkdownCodeBlockLanguage")
}

/// UIKit counterpart of the macOS code block decoration: a full-width rounded
/// block with a reserved header for the language label and a Copy button.
///
/// As on macOS, no characters or attachments are inserted, so selection and
/// the source stay independent of the header.
enum UIKitCodeBlock {
    static let toolbarHeight: CGFloat = 34
    static let buttonSize: CGFloat = 30
    static let horizontalPadding: CGFloat = 12
    static let bottomPadding: CGFloat = 10
    static let cornerRadius: CGFloat = 10

    static func applying(to attributed: NSAttributedString, id: BlockID, code: RenderedCodeBlock) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: attributed)
        guard result.length > 0 else { return result }
        let full = NSRange(location: 0, length: result.length)
        let color = result.attribute(.backgroundColor, at: result.length - 1, effectiveRange: nil) as? UIColor
            ?? result.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? UIColor
            ?? .secondarySystemBackground

        // Character backgrounds only sit behind glyphs; the layout fragment
        // paints the whole block instead.
        result.removeAttribute(.backgroundColor, range: full)
        result.addAttributes([
            .picoCodeBlockID: NSNumber(value: id),
            .picoCodeBlockBackgroundColor: color
        ], range: full)

        let string = result.string as NSString
        let firstParagraph = string.paragraphRange(for: NSRange(location: 0, length: 0))
        let lastParagraph = string.paragraphRange(for: NSRange(location: result.length - 1, length: 0))

        // Inset the text from the block's edges and leave room below the last line.
        result.enumerateAttribute(.paragraphStyle, in: full) { value, range, _ in
            let style = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
            style.firstLineHeadIndent += horizontalPadding
            style.headIndent += horizontalPadding
            style.tailIndent -= horizontalPadding
            if NSIntersectionRange(range, lastParagraph).length > 0 {
                if lastParagraph.length == 1, lastParagraph.location > 0 {
                    // The fence's closing line break: shrink that empty line so
                    // it serves as the bottom padding instead of adding to it.
                    style.lineHeightMultiple = 0
                    style.minimumLineHeight = bottomPadding
                    style.maximumLineHeight = bottomPadding
                } else {
                    style.paragraphSpacing += bottomPadding
                }
            }
            result.addAttribute(.paragraphStyle, value: style, range: range)
        }

        result.addAttribute(.picoCodeBlockToolbarHeight, value: toolbarHeight, range: firstParagraph)
        result.addAttribute(.picoCodeBlockSource, value: code.code, range: firstParagraph)
        if let language = code.language?.split(whereSeparator: \.isWhitespace).first, !language.isEmpty {
            result.addAttribute(.picoCodeBlockLanguage, value: String(language), range: firstParagraph)
        }
        return result
    }

    /// Fragment-local geometry of a code paragraph's slice of the block.
    struct Slice {
        var rect: CGRect
        var header: CGRect?
        var isLast: Bool
        var color: UIColor
    }

    static func slice(for fragment: NSTextLayoutFragment) -> Slice? {
        guard let paragraph = fragment.textElement as? NSTextParagraph,
              paragraph.attributedString.length > 0,
              let id = paragraph.attributedString.attribute(.picoCodeBlockID, at: 0, effectiveRange: nil) as? NSNumber,
              let color = paragraph.attributedString.attribute(.picoCodeBlockBackgroundColor, at: 0, effectiveRange: nil) as? UIColor,
              let manager = fragment.textLayoutManager,
              let container = manager.textContainer else { return nil }
        let lines = fragment.textLineFragments.filter { $0.characterRange.length > 0 }
        guard let first = lines.first, let last = lines.last else { return nil }

        let style = paragraph.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        let left = max(0, min(style?.headIndent ?? 0, style?.firstLineHeadIndent ?? 0) - horizontalPadding)
        let tail = style?.tailIndent ?? 0
        let right = (tail > 0 ? tail : container.size.width + tail) + horizontalPadding
        let width = right - left
        guard width.isFinite, width > 0 else { return nil }

        let frame = fragment.layoutFragmentFrame
        let headerHeight = paragraph.attributedString.attribute(.picoCodeBlockToolbarHeight, at: 0, effectiveRange: nil) as? CGFloat ?? 0
        let top = first.typographicBounds.minY - headerHeight

        // The paragraph after this one belongs to the same block unless the
        // block ends here; in between, paint through to the fragment's edge so
        // consecutive lines join without seams.
        var isLast = true
        if let storage = manager.textContentManager as? NSTextContentStorage,
           let text = storage.textStorage,
           let range = paragraph.elementRange {
            let end = storage.offset(from: storage.documentRange.location, to: range.endLocation)
            if end < text.length,
               text.attribute(.picoCodeBlockID, at: end, effectiveRange: nil) as? NSNumber == id {
                isLast = false
            }
        }
        let closesWithEmptyLine = isLast && paragraph.attributedString.length == 1
        // Overlap the next slice slightly so fractional heights leave no seam.
        let bottom = isLast
            ? last.typographicBounds.maxY + (closesWithEmptyLine ? 0 : bottomPadding)
            : max(last.typographicBounds.maxY, frame.height) + 1
        guard bottom > top else { return nil }

        let x = left - frame.minX
        let header = headerHeight > 0 ? CGRect(x: x, y: top, width: width, height: headerHeight) : nil
        return Slice(rect: CGRect(x: x, y: top, width: width, height: bottom - top),
                     header: header, isLast: isLast, color: color)
    }
}

final class UIKitCodeBlockLayoutFragment: NSTextLayoutFragment {
    private var paragraphAttributes: [NSAttributedString.Key: Any] {
        guard let paragraph = textElement as? NSTextParagraph,
              paragraph.attributedString.length > 0 else { return [:] }
        return paragraph.attributedString.attributes(at: 0, effectiveRange: nil)
    }

    override var topMargin: CGFloat {
        super.topMargin + (paragraphAttributes[.picoCodeBlockToolbarHeight] as? CGFloat ?? 0)
    }

    override var renderingSurfaceBounds: CGRect {
        guard let slice = UIKitCodeBlock.slice(for: self) else { return super.renderingSurfaceBounds }
        return super.renderingSurfaceBounds.union(slice.rect)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        if let slice = UIKitCodeBlock.slice(for: self) {
            context.saveGState()
            UIGraphicsPushContext(context)
            var corners: UIRectCorner = []
            if slice.header != nil { corners.formUnion([.topLeft, .topRight]) }
            if slice.isLast { corners.formUnion([.bottomLeft, .bottomRight]) }
            let radius = UIKitCodeBlock.cornerRadius
            slice.color.setFill()
            UIBezierPath(roundedRect: slice.rect.offsetBy(dx: point.x, dy: point.y),
                         byRoundingCorners: corners,
                         cornerRadii: CGSize(width: radius, height: radius)).fill()

            if let header = slice.header, let language = paragraphAttributes[.picoCodeBlockLanguage] as? String {
                let label = NSAttributedString(string: language, attributes: [
                    .font: UIFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: UIColor.secondaryLabel
                ])
                let size = label.size()
                label.draw(at: CGPoint(x: point.x + header.minX + UIKitCodeBlock.horizontalPadding,
                                       y: point.y + header.midY - size.height / 2))
            }
            UIGraphicsPopContext()
            context.restoreGState()
        }
        super.draw(at: point, in: context)
    }
}

/// The Copy button that floats in a code block's header.
final class UIKitCodeBlockCopyButton: UIButton {
    var source = ""
    private var resetTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        tintColor = .secondaryLabel
        accessibilityLabel = "Copy code"
        showsLargeContentViewer = true
        setSymbol("doc.on.doc")
        addAction(UIAction { [weak self] _ in self?.copy() }, for: .primaryActionTriggered)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setSymbol(_ name: String) {
        let configuration = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        setImage(UIImage(systemName: name, withConfiguration: configuration), for: .normal)
    }

    private func copy() {
        UIPasteboard.general.string = source
        setSymbol("checkmark")
        accessibilityLabel = "Copied"
        UIAccessibility.post(notification: .announcement, argument: "Copied")
        resetTask?.cancel()
        resetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.setSymbol("doc.on.doc")
            self?.accessibilityLabel = "Copy code"
        }
    }
}
#endif
