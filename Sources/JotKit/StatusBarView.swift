import AppKit

protocol StatusBarViewDelegate: AnyObject {
    func statusBar(_ bar: StatusBarView, didSelectLanguageID id: String)
    func statusBar(_ bar: StatusBarView, didSelectDirection mode: DirectionMode)
}

final class StatusBarView: NSView {

    static let preferredHeight: CGFloat = 26

    weak var delegate: StatusBarViewDelegate?
    var theme: Theme = .dark { didSet { applyTheme() } }

    private let positionLabel = NSTextField(labelWithString: "")
    private let directionLabel = NSTextField(labelWithString: "")
    private let infoLabel = NSTextField(labelWithString: "")
    private let languagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let directionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let stack = NSStackView()
    private let spacer = NSView()

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    init() {
        super.init(frame: .zero)

        for label in [positionLabel, directionLabel, infoLabel] {
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            label.lineBreakMode = .byTruncatingTail
        }

        for popup in [languagePopup, directionPopup] {
            popup.isBordered = false
            popup.controlSize = .small
            popup.font = .systemFont(ofSize: 11)
            popup.target = self
            popup.autoenablesItems = false
        }
        languagePopup.action = #selector(languageChanged)
        directionPopup.action = #selector(directionChanged)

        for language in Languages.selectable {
            let item = NSMenuItem(title: language.name, action: nil, keyEquivalent: "")
            item.representedObject = language.id
            languagePopup.menu?.addItem(item)
        }
        for mode in [DirectionMode.auto, .forceLTR, .forceRTL] {
            let item = NSMenuItem(title: directionTitle(mode), action: nil, keyEquivalent: "")
            item.tag = mode.rawValue
            directionPopup.menu?.addItem(item)
        }

        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        [positionLabel, spacer, directionLabel, directionPopup, languagePopup, infoLabel]
            .forEach { stack.addArrangedSubview($0) }
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        applyTheme()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    private func directionTitle(_ mode: DirectionMode) -> String {
        switch mode {
        case .auto: return "Direction: Auto"
        case .forceLTR: return "Direction: LTR"
        case .forceRTL: return "Direction: RTL"
        }
    }

    private func applyTheme() {
        positionLabel.textColor = theme.muted
        infoLabel.textColor = theme.muted
        directionLabel.textColor = theme.accent
        languagePopup.contentTintColor = theme.muted
        directionPopup.contentTintColor = theme.muted
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.chrome.setFill()
        // See BackgroundView: the dirty rect spans the window, not this view.
        dirtyRect.intersection(bounds).fill()
        theme.chromeBorder.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    func update(with pane: EditorPane?) {
        guard let pane else {
            positionLabel.stringValue = ""
            directionLabel.stringValue = ""
            infoLabel.stringValue = ""
            return
        }

        let position = pane.caretPosition
        var text = "Ln \(position.line), Col \(position.column)"
        if position.selection > 0 {
            text += "  (\(position.selection) selected)"
        }
        positionLabel.stringValue = text

        // In Auto mode the useful signal is the direction of the paragraph the
        // caret is actually in, not the document's overall base direction.
        let caretDirection = pane.caretParagraphDirection
        directionLabel.stringValue = caretDirection == .rtl ? "\u{2190} RTL" : "\u{2192} LTR"

        infoLabel.stringValue = "\(pane.lineEnding.label)  ·  \(encodingName(pane.encoding))"

        languagePopup.selectItem(withTitle: pane.language.name)
        directionPopup.selectItem(at: pane.directionMode.rawValue)
    }

    private func encodingName(_ encoding: String.Encoding) -> String {
        switch encoding {
        case .utf8: return "UTF-8"
        case .utf16, .utf16LittleEndian, .utf16BigEndian: return "UTF-16"
        case .isoLatin1: return "Latin-1"
        case .macOSRoman: return "Mac Roman"
        default: return "Text"
        }
    }

    @objc private func languageChanged() {
        guard let id = languagePopup.selectedItem?.representedObject as? String else { return }
        delegate?.statusBar(self, didSelectLanguageID: id)
    }

    @objc private func directionChanged() {
        guard let item = directionPopup.selectedItem,
              let mode = DirectionMode(rawValue: item.tag) else { return }
        delegate?.statusBar(self, didSelectDirection: mode)
    }
}
