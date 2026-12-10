import UIKit

/// Noto's own text attributes. They're plain values (strings, numbers), so they're kept with the text on disk.
extension NSAttributedString.Key {
    /// The kind of list marker this run is: "check", "bullet", "dash" or "number".
    static let notoList = NSAttributedString.Key("notoList")
    /// On a checkbox: whether it's ticked.
    static let notoChecked = NSAttributedString.Key("notoChecked")
    /// On a picture or file: its file name in the note's files folder.
    static let notoFile = NSAttributedString.Key("notoFile")
    /// On a file: the name it was added with.
    static let notoFileName = NSAttributedString.Key("notoFileName")
    /// On a paragraph: how many steps it's indented.
    static let notoIndent = NSAttributedString.Key("notoIndent")
    /// On a paragraph: "title", "heading", "subheading", "body" or "mono".
    static let notoStyle = NSAttributedString.Key("notoStyle")
}

enum NotoListKind: String, CaseIterable {
    case check, bullet, dash, number

    var title: String {
        switch self {
        case .check: "チェックリスト"
        case .bullet: "箇条書き"
        case .dash: "ダッシュ"
        case .number: "番号付きリスト"
        }
    }

    var symbol: String {
        switch self {
        case .check: "checklist"
        case .bullet: "list.bullet"
        case .dash: "list.dash"
        case .number: "list.number"
        }
    }
}

enum NotoParagraphStyle: String, CaseIterable {
    case title, heading, subheading, body, mono

    var label: String {
        switch self {
        case .title: "タイトル"
        case .heading: "見出し"
        case .subheading: "小見出し"
        case .body: "本文"
        case .mono: "等幅"
        }
    }

    var font: UIFont {
        switch self {
        case .title: UIFont.systemFont(ofSize: 28, weight: .bold)
        case .heading: UIFont.systemFont(ofSize: 22, weight: .bold)
        case .subheading: UIFont.systemFont(ofSize: 19, weight: .semibold)
        case .body: UIFont.systemFont(ofSize: 17)
        case .mono: UIFont.monospacedSystemFont(ofSize: 16, weight: .regular)
        }
    }
}

/// The colours text can take; "標準" follows light and dark.
enum NotoColor: String, CaseIterable {
    case standard, red, orange, yellow, green, blue, purple, gray

    var label: String {
        switch self {
        case .standard: "標準"
        case .red: "赤"
        case .orange: "オレンジ"
        case .yellow: "黄"
        case .green: "緑"
        case .blue: "青"
        case .purple: "紫"
        case .gray: "グレー"
        }
    }

    var color: UIColor {
        switch self {
        case .standard: .label
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .gray: .systemGray
        }
    }
}

enum NotoTheme {
    /// Noto's accent: a warm yellow, readable in light and dark.
    static let accent = UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xFFD54A) : UIColor(hex: 0xE0A800) }
    static let indentStep: CGFloat = 24
    static let bodyFont = NotoParagraphStyle.body.font

    static var typing: [NSAttributedString.Key: Any] {
        [.font: bodyFont, .foregroundColor: UIColor.label, .paragraphStyle: paragraph(indent: 0)]
    }

    static func paragraph(indent: Int) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        let inset = CGFloat(indent) * indentStep
        style.firstLineHeadIndent = inset
        style.headIndent = inset
        style.paragraphSpacing = 4
        style.lineSpacing = 2
        return style
    }
}

/// Pictures, files and checkboxes in the text: built from the marker attributes when a note is read, and made when one
/// is added.
enum NotoAttachments {
    static func rebuild(in text: NSMutableAttributedString, files: URL) {
        let full = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.notoList, in: full) { value, range, _ in
            guard (value as? String) == NotoListKind.check.rawValue else { return }
            let checked = (text.attribute(.notoChecked, at: range.location, effectiveRange: nil) as? Bool) ?? false
            text.addAttribute(.attachment, value: checkbox(checked), range: NSRange(location: range.location, length: 1))
        }
        text.enumerateAttribute(.notoFile, in: full) { value, range, _ in
            guard let name = value as? String else { return }
            let url = files.appendingPathComponent(name)
            let attachment: NSTextAttachment
            if let display = text.attribute(.notoFileName, at: range.location, effectiveRange: nil) as? String {
                attachment = fileChip(display)
            } else if let image = UIImage(contentsOfFile: url.path) {
                attachment = picture(image)
            } else {
                attachment = fileChip(name)
            }
            text.addAttribute(.attachment, value: attachment, range: NSRange(location: range.location, length: 1))
        }
    }

    static func checkbox(_ checked: Bool) -> NSTextAttachment {
        let config = UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
        let image = UIImage(systemName: checked ? "checkmark.circle.fill" : "circle", withConfiguration: config)?
            .withTintColor(checked ? NotoTheme.accent : .tertiaryLabel, renderingMode: .alwaysOriginal)
        let attachment = NSTextAttachment(image: image ?? UIImage())
        attachment.bounds = CGRect(x: 0, y: -4, width: 22, height: 22)
        return attachment
    }

    /// A picture fitted to the text's width (set again when the width is known).
    static func picture(_ image: UIImage, width: CGFloat = 300) -> NSTextAttachment {
        let attachment = NSTextAttachment(image: image)
        let scale = min(1, width / max(image.size.width, 1))
        attachment.bounds = CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
        return attachment
    }

    /// A file shown as its icon and name.
    static func fileChip(_ name: String) -> NSTextAttachment {
        let size = CGSize(width: 260, height: 44)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIColor.secondarySystemFill.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: 10).fill()
            let icon = UIImage(systemName: "doc.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18))?
                .withTintColor(NotoTheme.accent, renderingMode: .alwaysOriginal)
            icon?.draw(in: CGRect(x: 12, y: 11, width: 18, height: 22))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: UIColor.label]
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingMiddle
            var withParagraph = attributes
            withParagraph[.paragraphStyle] = paragraph
            (name as NSString).draw(in: CGRect(x: 40, y: 12, width: size.width - 52, height: 20), withAttributes: withParagraph)
        }
        let attachment = NSTextAttachment(image: image)
        attachment.bounds = CGRect(origin: CGPoint(x: 0, y: -14), size: size)
        return attachment
    }
}

/// A paragraph (one line of the note) and its list marker, if any.
struct NotoParagraph {
    let range: NSRange
    /// The marker at its start ("• ", "– ", "3. ", or a checkbox and a space); length 0 when it has none.
    let marker: NSRange
    let kind: NotoListKind?
    let indent: Int

    var contentRange: NSRange {
        NSRange(location: marker.location + marker.length, length: range.length - marker.length)
    }
}

extension NSAttributedString {
    func notoParagraph(at location: Int) -> NotoParagraph {
        let string = self.string as NSString
        let range = string.paragraphRange(for: NSRange(location: min(location, string.length), length: 0))
        var kind: NotoListKind?
        var marker = NSRange(location: range.location, length: 0)
        if range.length > 0, let raw = attribute(.notoList, at: range.location, effectiveRange: nil) as? String {
            kind = NotoListKind(rawValue: raw)
            var effective = NSRange()
            _ = attribute(.notoList, at: range.location, longestEffectiveRange: &effective, in: range)
            marker = NSRange(location: range.location, length: effective.length)
        }
        let indent = range.length > 0 || range.location < length
            ? (attribute(.notoIndent, at: min(range.location, max(length - 1, 0)), effectiveRange: nil) as? Int ?? 0)
            : 0
        return NotoParagraph(range: range, marker: marker, kind: kind, indent: length == 0 ? 0 : indent)
    }

    /// The paragraph's text without its line break.
    func notoLineText(_ paragraph: NotoParagraph) -> String {
        let text = (string as NSString).substring(with: paragraph.contentRange)
        return text.trimmingCharacters(in: .newlines)
    }
}
