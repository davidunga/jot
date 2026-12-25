import AppKit

protocol StatusBarViewDelegate: AnyObject {
    func statusBar(_ bar: StatusBarView, didSelectLanguageID id: String)
}

final class StatusBarView: NSView {

    static let preferredHeight: CGFloat = 26

    weak var delegate: StatusBarViewDelegate?
    var theme: Theme = .dark { didSet { applyTheme() } }

    private let positionLabel = NSTextField(labelWithString: "")
    private let languagePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let stack = NSStackView()
    private let spacer = NSView()

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    init() {
        super.init(frame: .zero)

        positionLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        positionLabel.lineBreakMode = .byTruncatingTail

        languagePopup.isBordered = false
        languagePopup.controlSize = .small
        languagePopup.font = .systemFont(ofSize: 11)
        languagePopup.target = self
        languagePopup.autoenablesItems = false
        languagePopup.action = #selector(languageChanged)

        for language in Languages.selectable {
            let item = NSMenuItem(title: language.name, action: nil, keyEquivalent: "")
            item.representedObject = language.id
            languagePopup.menu?.addItem(item)
        }

        spacer.setContentHuggingPriority(.init(1), for: .horizontal)

        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        stack.translatesAutoresizingMaskIntoConstraints = false
        [positionLabel, spacer, languagePopup].forEach { stack.addArrangedSubview($0) }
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

    private func applyTheme() {
        positionLabel.textColor = theme.muted
        languagePopup.contentTintColor = theme.muted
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
            return
        }

        let position = pane.caretPosition
        var text = "Ln \(position.line), Col \(position.column)"
        if position.selection > 0 {
            text += "  (\(position.selection) selected)"
        }
        if let name = pane.invisibleAtCaret { text += "   \(name)" }
        if let note = pane.fileState.note { text += "   \(note)" }
        positionLabel.stringValue = text

        languagePopup.selectItem(withTitle: pane.language.name)
    }

    @objc private func languageChanged() {
        guard let id = languagePopup.selectedItem?.representedObject as? String else { return }
        delegate?.statusBar(self, didSelectLanguageID: id)
    }
}
