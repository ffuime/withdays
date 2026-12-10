import SwiftUI
import UIKit

/// What the editor's SwiftUI screen shows and asks for: undo / redo, the keyboard, and the attach menu's choices.
@MainActor
@Observable
final class NotoEditorState {
    enum Request: Identifiable {
        case photos, camera, scan, file

        var id: Self { self }
    }

    var canUndo = false
    var canRedo = false
    var keyboardShown = false
    var request: Request?
    /// A file to show in Quick Look.
    var preview: URL?
}

/// Runs a note's text view: saving, lists that continue on return, checkboxes, indent, moving lines, formatting,
/// pictures and files, and undo for all of it.
@MainActor
final class NotoEditorController: NSObject, UITextViewDelegate {
    let noteID: UUID
    let state: NotoEditorState
    let textView = UITextView()
    private let store = NotoStore.shared
    private var saveTask: Task<Void, Never>?
    private var dirty = false
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    init(noteID: UUID, state: NotoEditorState) {
        self.noteID = noteID
        self.state = state
        super.init()
        textView.delegate = self
        textView.backgroundColor = .clear
        textView.font = NotoTheme.bodyFont
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 20, bottom: 120, right: 20)
        textView.keyboardDismissMode = .interactive
        textView.alwaysBounceVertical = true
        textView.isFindInteractionEnabled = true
        textView.adjustsFontForContentSizeCategory = true
        textView.tintColor = NotoTheme.accent
        textView.attributedText = store.content(noteID)
        textView.typingAttributes = NotoTheme.typing
        textView.inputAccessoryView = makeAccessoryBar()
        let center = NotificationCenter.default
        for name in [Notification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshUndo() }
            })
        }
        observers.append(center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.state.keyboardShown = true }
        })
        observers.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.state.keyboardShown = false }
        })
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        })
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: Saving

    private func changed() {
        dirty = true
        refreshUndo()
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Writes the note now if anything changed (leaving the note, the app going away).
    func saveNow() {
        saveTask?.cancel()
        guard dirty else { return }
        dirty = false
        store.save(noteID, content: NSAttributedString(attributedString: textView.attributedText))
    }

    private func refreshUndo() {
        state.canUndo = textView.undoManager?.canUndo ?? false
        state.canRedo = textView.undoManager?.canRedo ?? false
    }

    func undo() {
        textView.undoManager?.undo()
        changed()
    }

    func redo() {
        textView.undoManager?.redo()
        changed()
    }

    // MARK: Text view

    func textViewDidChange(_ textView: UITextView) {
        changed()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        var typing = textView.typingAttributes
        for key in [NSAttributedString.Key.notoList, .notoChecked, .notoFile, .notoFileName, .attachment] {
            typing.removeValue(forKey: key)
        }
        if typing[.font] == nil { typing[.font] = NotoTheme.bodyFont }
        textView.typingAttributes = typing
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        let content = textView.attributedText ?? NSAttributedString()
        let paragraph = content.notoParagraph(at: range.location)
        if text == "\n", let kind = paragraph.kind {
            if content.notoLineText(paragraph).isEmpty {
                edit("リスト") { storage, selection in
                    storage.deleteCharacters(in: paragraph.marker)
                    selection = NSRange(location: paragraph.marker.location, length: 0)
                }
            } else {
                edit("改行") { storage, selection in
                    let next = self.marker(kind, number: 1, indent: paragraph.indent)
                    let insertion = NSMutableAttributedString(string: "\n", attributes: self.lineAttributes(indent: paragraph.indent))
                    insertion.append(next)
                    storage.replaceCharacters(in: range, with: insertion)
                    selection = NSRange(location: range.location + insertion.length, length: 0)
                    self.renumber(storage)
                }
            }
            return false
        }
        if text.isEmpty, range.length > 0, paragraph.kind != nil, NSIntersectionRange(range, paragraph.marker).length > 0,
           range.location >= paragraph.marker.location {
            edit("リスト") { storage, selection in
                storage.deleteCharacters(in: paragraph.marker)
                selection = NSRange(location: paragraph.marker.location, length: 0)
                self.renumber(storage)
            }
            return false
        }
        return true
    }

    /// Checkboxes tick, files open in Quick Look, pictures keep the system's action.
    func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
        guard case .textAttachment = textItem.content else { return defaultAction }
        let location = textItem.range.location
        let content = textView.attributedText ?? NSAttributedString()
        guard location < content.length else { return defaultAction }
        if (content.attribute(.notoList, at: location, effectiveRange: nil) as? String) == NotoListKind.check.rawValue {
            return UIAction { [weak self] _ in self?.toggleCheck(at: location) }
        }
        if let name = content.attribute(.notoFile, at: location, effectiveRange: nil) as? String,
           content.attribute(.notoFileName, at: location, effectiveRange: nil) != nil {
            let url = store.filesFolder(noteID).appendingPathComponent(name)
            return UIAction { [weak self] _ in self?.state.preview = url }
        }
        return defaultAction
    }

    // MARK: Editing with undo

    /// Changes the text as one step that undo can take back.
    func edit(_ name: String, _ change: (NSMutableAttributedString, inout NSRange) -> Void) {
        let before = NSAttributedString(attributedString: textView.attributedText)
        let working = NSMutableAttributedString(attributedString: before)
        var selection = textView.selectedRange
        change(working, &selection)
        apply(working, selection: selection, name: name)
    }

    private func apply(_ text: NSAttributedString, selection: NSRange, name: String) {
        let previous = NSAttributedString(attributedString: textView.attributedText)
        let previousSelection = textView.selectedRange
        textView.undoManager?.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated { target.apply(previous, selection: previousSelection, name: name) }
        }
        textView.undoManager?.setActionName(name)
        let typing = textView.typingAttributes
        textView.textStorage.setAttributedString(text)
        let location = min(selection.location, text.length)
        textView.selectedRange = NSRange(location: location, length: min(selection.length, text.length - location))
        textView.typingAttributes = typing
        textViewDidChangeSelection(textView)
        changed()
    }

    private func selectedParagraphs(in text: NSAttributedString, _ selection: NSRange) -> [NotoParagraph] {
        let string = text.string as NSString
        let span = string.paragraphRange(for: NSRange(location: min(selection.location, string.length), length: selection.length))
        var result: [NotoParagraph] = []
        var location = span.location
        repeat {
            let paragraph = text.notoParagraph(at: location)
            result.append(paragraph)
            location = NSMaxRange(paragraph.range)
        } while location < NSMaxRange(span)
        return result
    }

    private func lineAttributes(indent: Int) -> [NSAttributedString.Key: Any] {
        var attributes = textView.typingAttributes
        for key in [NSAttributedString.Key.notoList, .notoChecked, .notoFile, .notoFileName, .attachment] {
            attributes.removeValue(forKey: key)
        }
        attributes[.paragraphStyle] = NotoTheme.paragraph(indent: indent)
        attributes[.notoIndent] = indent
        return attributes
    }

    private func marker(_ kind: NotoListKind, number: Int, indent: Int) -> NSAttributedString {
        var attributes = lineAttributes(indent: indent)
        attributes[.font] = NotoTheme.bodyFont
        attributes[.foregroundColor] = UIColor.label
        attributes[.notoList] = kind.rawValue
        switch kind {
        case .check:
            let box = NSMutableAttributedString(attachment: NotoAttachments.checkbox(false))
            box.append(NSAttributedString(string: " "))
            var boxAttributes = attributes
            boxAttributes[.notoChecked] = false
            box.addAttributes(boxAttributes, range: NSRange(location: 0, length: box.length))
            return box
        case .bullet:
            return NSAttributedString(string: "• ", attributes: attributes)
        case .dash:
            return NSAttributedString(string: "– ", attributes: attributes)
        case .number:
            return NSAttributedString(string: "\(number). ", attributes: attributes)
        }
    }

    /// Numbers each run of numbered lines from 1, per indent.
    private func renumber(_ storage: NSMutableAttributedString) {
        var counters: [Int: Int] = [:]
        var location = 0
        while location < storage.length {
            let paragraph = storage.notoParagraph(at: location)
            if paragraph.kind == .number {
                let count = (counters[paragraph.indent] ?? 0) + 1
                counters[paragraph.indent] = count
                counters = counters.filter { $0.key <= paragraph.indent }
                let text = "\(count). "
                if (storage.string as NSString).substring(with: paragraph.marker) != text {
                    let attributes = storage.attributes(at: paragraph.marker.location, effectiveRange: nil)
                    storage.replaceCharacters(in: paragraph.marker, with: NSAttributedString(string: text, attributes: attributes))
                }
            } else {
                counters = counters.filter { $0.key < paragraph.indent }
            }
            let next = NSMaxRange(storage.notoParagraph(at: location).range)
            if next <= location { break }
            location = next
        }
    }

    // MARK: Lists, indent, moving lines

    func setList(_ kind: NotoListKind?) {
        edit(kind?.title ?? "リストなし") { storage, selection in
            var shift = 0
            for paragraph in selectedParagraphs(in: storage, selection).reversed() {
                if paragraph.marker.length > 0 {
                    storage.deleteCharacters(in: paragraph.marker)
                    shift -= paragraph.marker.length
                }
                if let kind {
                    let marker = self.marker(kind, number: 1, indent: paragraph.indent)
                    storage.insert(marker, at: paragraph.range.location)
                    shift += marker.length
                }
            }
            selection = NSRange(location: max(0, selection.location + shift), length: 0)
            self.renumber(storage)
        }
    }

    func indent(_ delta: Int) {
        edit(delta > 0 ? "インデント" : "インデント解除") { storage, selection in
            for paragraph in selectedParagraphs(in: storage, selection) {
                let level = max(0, min(8, paragraph.indent + delta))
                let range = paragraph.range.length > 0 ? paragraph.range : NSRange(location: paragraph.range.location, length: 0)
                if range.length > 0 {
                    storage.addAttribute(.notoIndent, value: level, range: range)
                    storage.addAttribute(.paragraphStyle, value: NotoTheme.paragraph(indent: level), range: range)
                }
                if paragraph.range.length == 0 || NSMaxRange(paragraph.range) == storage.length {
                    textView.typingAttributes[.paragraphStyle] = NotoTheme.paragraph(indent: level)
                    textView.typingAttributes[.notoIndent] = level
                }
            }
            self.renumber(storage)
        }
    }

    func moveLine(_ direction: Int) {
        edit(direction < 0 ? "行を上へ" : "行を下へ") { storage, selection in
            let string = storage.string as NSString
            let current = string.paragraphRange(for: NSRange(location: min(selection.location, string.length), length: 0))
            let offset = selection.location - current.location
            let first: NSRange
            let second: NSRange
            if direction < 0 {
                guard current.location > 0 else { return }
                first = string.paragraphRange(for: NSRange(location: current.location - 1, length: 0))
                second = current
            } else {
                guard NSMaxRange(current) < string.length else { return }
                first = current
                second = string.paragraphRange(for: NSRange(location: NSMaxRange(current), length: 0))
            }
            let upper = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: first))
            let lower = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: second))
            if !lower.string.hasSuffix("\n"), upper.string.hasSuffix("\n") {
                let newline = upper.attributedSubstring(from: NSRange(location: upper.length - 1, length: 1))
                upper.deleteCharacters(in: NSRange(location: upper.length - 1, length: 1))
                lower.append(newline)
            }
            let swapped = NSMutableAttributedString(attributedString: lower)
            swapped.append(upper)
            storage.replaceCharacters(in: NSUnionRange(first, second), with: swapped)
            let moved = direction < 0 ? first.location : first.location + lower.length
            selection = NSRange(location: moved + offset, length: 0)
            self.renumber(storage)
        }
    }

    private func toggleCheck(at location: Int) {
        edit("チェック") { storage, _ in
            let checked = (storage.attribute(.notoChecked, at: location, effectiveRange: nil) as? Bool) ?? false
            let range = NSRange(location: location, length: 1)
            storage.addAttribute(.notoChecked, value: !checked, range: range)
            storage.addAttribute(.attachment, value: NotoAttachments.checkbox(!checked), range: range)
        }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    // MARK: Formatting

    enum Trait {
        case bold, italic, underline, strikethrough
    }

    func toggle(_ trait: Trait) {
        let selection = textView.selectedRange
        if selection.length == 0 {
            var typing = textView.typingAttributes
            switch trait {
            case .bold, .italic:
                let font = typing[.font] as? UIFont ?? NotoTheme.bodyFont
                typing[.font] = font.notoToggling(trait == .bold ? .traitBold : .traitItalic)
            case .underline:
                typing[.underlineStyle] = (typing[.underlineStyle] as? Int ?? 0) == 0 ? NSUnderlineStyle.single.rawValue : 0
            case .strikethrough:
                typing[.strikethroughStyle] = (typing[.strikethroughStyle] as? Int ?? 0) == 0 ? NSUnderlineStyle.single.rawValue : 0
            }
            textView.typingAttributes = typing
            return
        }
        edit("書式") { storage, _ in
            switch trait {
            case .bold, .italic:
                let symbolic: UIFontDescriptor.SymbolicTraits = trait == .bold ? .traitBold : .traitItalic
                var all = true
                storage.enumerateAttribute(.font, in: selection) { value, _, _ in
                    if !((value as? UIFont)?.fontDescriptor.symbolicTraits.contains(symbolic) ?? false) { all = false }
                }
                storage.enumerateAttribute(.font, in: selection) { value, range, _ in
                    let font = value as? UIFont ?? NotoTheme.bodyFont
                    storage.addAttribute(.font, value: font.notoSetting(symbolic, on: !all), range: range)
                }
            case .underline, .strikethrough:
                let key: NSAttributedString.Key = trait == .underline ? .underlineStyle : .strikethroughStyle
                var all = true
                storage.enumerateAttribute(key, in: selection) { value, _, _ in
                    if (value as? Int ?? 0) == 0 { all = false }
                }
                if all {
                    storage.removeAttribute(key, range: selection)
                } else {
                    storage.addAttribute(key, value: NSUnderlineStyle.single.rawValue, range: selection)
                }
            }
        }
    }

    /// タイトル・見出し・小見出し・本文・等幅, for the lines in the selection (and what's typed next).
    func setStyle(_ style: NotoParagraphStyle) {
        textView.typingAttributes[.font] = style.font
        textView.typingAttributes[.notoStyle] = style.rawValue
        edit(style.label) { storage, selection in
            for paragraph in selectedParagraphs(in: storage, selection) where paragraph.contentRange.length > 0 {
                storage.addAttribute(.font, value: style.font, range: paragraph.contentRange)
                storage.addAttribute(.notoStyle, value: style.rawValue, range: paragraph.range)
            }
        }
    }

    func setColor(_ color: NotoColor) {
        let selection = textView.selectedRange
        if selection.length == 0 {
            textView.typingAttributes[.foregroundColor] = color.color
            return
        }
        edit("文字色") { storage, _ in
            storage.addAttribute(.foregroundColor, value: color.color, range: selection)
        }
    }

    // MARK: Pictures and files

    private var contentWidth: CGFloat {
        let width = textView.bounds.width - textView.textContainerInset.left - textView.textContainerInset.right - 10
        return width > 50 ? width : 300
    }

    func insertPictures(_ images: [UIImage]) {
        let items: [(String, UIImage)] = images.compactMap { image in
            guard let data = image.jpegData(compressionQuality: 0.85), let name = store.addFile(data, ext: "jpg", to: noteID) else { return nil }
            return (name, image)
        }
        guard !items.isEmpty else { return }
        insertAttachments(items.map { name, image in
            (NotoAttachments.picture(image, width: contentWidth), name, nil)
        }, name: "写真")
    }

    func insertFile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let name = store.addFile(data, ext: url.pathExtension, to: noteID) else { return }
        insertAttachments([(NotoAttachments.fileChip(url.lastPathComponent), name, url.lastPathComponent)], name: "ファイル")
    }

    private func insertAttachments(_ items: [(NSTextAttachment, String, String?)], name: String) {
        edit(name) { storage, selection in
            let block = NSMutableAttributedString()
            let attributes = lineAttributes(indent: 0)
            let string = storage.string as NSString
            if selection.location > 0, string.character(at: selection.location - 1) != 10 {
                block.append(NSAttributedString(string: "\n", attributes: attributes))
            }
            for (attachment, file, display) in items {
                let piece = NSMutableAttributedString(attachment: attachment)
                piece.addAttributes(attributes, range: NSRange(location: 0, length: piece.length))
                piece.addAttribute(.notoFile, value: file, range: NSRange(location: 0, length: piece.length))
                if let display { piece.addAttribute(.notoFileName, value: display, range: NSRange(location: 0, length: piece.length)) }
                block.append(piece)
                block.append(NSAttributedString(string: "\n", attributes: attributes))
            }
            storage.replaceCharacters(in: selection, with: block)
            selection = NSRange(location: selection.location + block.length, length: 0)
        }
    }

    /// Fits pictures to the width once the view has one.
    func fitPictures() {
        let width = contentWidth
        let storage = textView.textStorage
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment, let image = attachment.image,
                  storage.attribute(.notoFileName, at: range.location, effectiveRange: nil) == nil,
                  storage.attribute(.notoFile, at: range.location, effectiveRange: nil) != nil else { return }
            let scale = min(1, width / max(image.size.width, 1))
            attachment.bounds = CGRect(x: 0, y: 0, width: image.size.width * scale, height: image.size.height * scale)
        }
        storage.beginEditing()
        storage.edited(.editedAttributes, range: NSRange(location: 0, length: storage.length), changeInLength: 0)
        storage.endEditing()
    }

    /// The note's whole text, without pictures or checkboxes.
    var plainText: String {
        textView.attributedText.string.replacingOccurrences(of: "\u{FFFC} ", with: "").replacingOccurrences(of: "\u{FFFC}", with: "")
    }

    // MARK: The bar over the keyboard

    private func makeAccessoryBar() -> UIView {
        let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 0, height: 48), inputViewStyle: .keyboard)
        bar.allowsSelfSizing = true
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.distribution = .equalSpacing
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: bar.topAnchor),
            stack.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            bar.heightAnchor.constraint(equalToConstant: 48),
        ])
        let format = barButton("textformat", label: "書式", menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            done(self?.formatMenu() ?? [])
        }]))
        let indent = barButton("increase.indent", label: "インデント", menu: UIMenu(children: [
            UIAction(title: "左へ移動", image: UIImage(systemName: "decrease.indent")) { [weak self] _ in self?.indent(-1) },
            UIAction(title: "右へ移動", image: UIImage(systemName: "increase.indent")) { [weak self] _ in self?.indent(1) },
        ]))
        indent.addGestureRecognizer(SwipeStep(axis: .horizontal) { [weak self] step in self?.indent(step) })
        let move = barButton("arrow.up.arrow.down", label: "行の移動", menu: UIMenu(children: [
            UIAction(title: "上へ移動", image: UIImage(systemName: "arrow.up")) { [weak self] _ in self?.moveLine(-1) },
            UIAction(title: "下へ移動", image: UIImage(systemName: "arrow.down")) { [weak self] _ in self?.moveLine(1) },
        ]))
        move.addGestureRecognizer(SwipeStep(axis: .vertical) { [weak self] step in self?.moveLine(step) })
        let attach = barButton("paperclip", label: "リンク・添付", menu: UIMenu(children: [
            UIAction(title: "写真を挿入", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.state.request = .photos },
            UIAction(title: "写真を撮る", image: UIImage(systemName: "camera")) { [weak self] _ in self?.state.request = .camera },
            UIAction(title: "書類をスキャン", image: UIImage(systemName: "doc.viewfinder")) { [weak self] _ in self?.state.request = .scan },
            UIAction(title: "ファイルを添付", image: UIImage(systemName: "doc")) { [weak self] _ in self?.state.request = .file },
        ]))
        let list = barButton("checklist", label: "リスト", menu: UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] done in
            done(self?.listMenu() ?? [])
        }]))
        for button in [format, indent, move, attach, list] { stack.addArrangedSubview(button) }
        return bar
    }

    private func barButton(_ symbol: String, label: String, menu: UIMenu) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium))
        configuration.baseForegroundColor = .label
        let button = UIButton(configuration: configuration)
        button.menu = menu
        button.showsMenuAsPrimaryAction = true
        button.accessibilityLabel = label
        button.widthAnchor.constraint(equalToConstant: 48).isActive = true
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return button
    }

    private func formatMenu() -> [UIMenuElement] {
        let typing = textView.typingAttributes
        let font = typing[.font] as? UIFont ?? NotoTheme.bodyFont
        func state(_ on: Bool) -> UIMenuElement.State { on ? .on : .off }
        let traits = UIMenu(options: .displayInline, preferredElementSize: .small, children: [
            UIAction(title: "太字", image: UIImage(systemName: "bold"), state: state(font.fontDescriptor.symbolicTraits.contains(.traitBold))) { [weak self] _ in self?.toggle(.bold) },
            UIAction(title: "斜体", image: UIImage(systemName: "italic"), state: state(font.fontDescriptor.symbolicTraits.contains(.traitItalic))) { [weak self] _ in self?.toggle(.italic) },
            UIAction(title: "下線", image: UIImage(systemName: "underline"), state: state((typing[.underlineStyle] as? Int ?? 0) != 0)) { [weak self] _ in self?.toggle(.underline) },
            UIAction(title: "取り消し線", image: UIImage(systemName: "strikethrough"), state: state((typing[.strikethroughStyle] as? Int ?? 0) != 0)) { [weak self] _ in self?.toggle(.strikethrough) },
        ])
        let current = NotoParagraphStyle(rawValue: typing[.notoStyle] as? String ?? "") ?? .body
        let styles = UIMenu(options: .displayInline, children: NotoParagraphStyle.allCases.map { style in
            UIAction(title: style.label, attributes: [], state: state(style == current)) { [weak self] _ in self?.setStyle(style) }
        })
        let colors = UIMenu(title: "文字色", image: UIImage(systemName: "paintpalette"), children: NotoColor.allCases.map { color in
            UIAction(title: color.label, image: UIImage(systemName: "circle.fill")?.withTintColor(color.color, renderingMode: .alwaysOriginal)) { [weak self] _ in
                self?.setColor(color)
            }
        })
        return [traits, styles, colors]
    }

    private func listMenu() -> [UIMenuElement] {
        let content = textView.attributedText ?? NSAttributedString()
        let current = content.notoParagraph(at: textView.selectedRange.location).kind
        var items: [UIMenuElement] = [UIAction(title: "なし", image: UIImage(systemName: "text.alignleft"), state: current == nil ? .on : .off) { [weak self] _ in
            self?.setList(nil)
        }]
        for kind in NotoListKind.allCases {
            items.append(UIAction(title: kind.title, image: UIImage(systemName: kind.symbol), state: current == kind ? .on : .off) { [weak self] _ in
                self?.setList(kind)
            })
        }
        return items
    }
}

/// A swipe on a bar button that steps once per 28 points: left / up is -1, right / down is +1. Moving the finger
/// cancels the button's menu, so a tap still opens it.
final class SwipeStep: UIPanGestureRecognizer {
    enum Axis {
        case horizontal, vertical
    }

    private let axis: Axis
    private let onStep: (Int) -> Void
    private var carried: CGFloat = 0
    private static let step: CGFloat = 28

    init(axis: Axis, onStep: @escaping (Int) -> Void) {
        self.axis = axis
        self.onStep = onStep
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(handle))
        cancelsTouchesInView = true
    }

    @objc private func handle() {
        guard let view else { return }
        let translation = translation(in: view)
        let distance = axis == .horizontal ? translation.x : translation.y
        switch state {
        case .began:
            carried = 0
        case .changed:
            let moved = distance - carried
            if abs(moved) >= Self.step {
                let direction = moved > 0 ? 1 : -1
                carried += CGFloat(direction) * Self.step
                onStep(direction)
                UISelectionFeedbackGenerator().selectionChanged()
            }
        default:
            carried = 0
        }
    }
}

private extension UIFont {
    func notoToggling(_ trait: UIFontDescriptor.SymbolicTraits) -> UIFont {
        notoSetting(trait, on: !fontDescriptor.symbolicTraits.contains(trait))
    }

    func notoSetting(_ trait: UIFontDescriptor.SymbolicTraits, on: Bool) -> UIFont {
        var traits = fontDescriptor.symbolicTraits
        if on { traits.insert(trait) } else { traits.remove(trait) }
        guard let descriptor = fontDescriptor.withSymbolicTraits(traits) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}
