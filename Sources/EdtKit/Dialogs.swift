import AppKit

/// A question about work that might be lost.
struct Prompt {
    enum Choice {
        case save, saveCopy, retry, overwrite, throughLink, reload, convert, discard, open, cancel

        var isDestructive: Bool {
            switch self {
            case .overwrite, .throughLink, .reload, .discard, .convert: return true
            default: return false
            }
        }
    }

    var title: String
    var detail: String
    var buttons: [(choice: Choice, title: String)]
    /// The one answered by Return: the first that loses nothing.
    var defaultChoice: Choice? { buttons.first { !$0.choice.isDestructive }?.choice }
}

/// Everything the workspace asks the user while saving and closing. Injectable
/// so that tests can answer in their place.
struct Dialogs {

    static func alert(for prompt: Prompt) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = prompt.title
        alert.informativeText = prompt.detail
        alert.alertStyle = .warning
        for (choice, title) in prompt.buttons {
            let button = alert.addButton(withTitle: title)
            button.hasDestructiveAction = choice.isDestructive
            button.keyEquivalent = choice == prompt.defaultChoice ? "\r" : choice == .cancel ? "\u{1b}" : ""
        }
        return alert
    }

    var ask: (Prompt, NSWindow?) -> Prompt.Choice = { prompt, window in
        let alert = Self.alert(for: prompt)
        let response: NSApplication.ModalResponse
        if let window, window.isVisible, window.attachedSheet == nil {
            // A sheet shows which window is being asked about; running it
            // modally gives quitting an answer to wait for.
            alert.beginSheetModal(for: window) { NSApp.stopModal(withCode: $0) }
            response = NSApp.runModal(for: alert.window)
        } else {
            response = alert.runModal()
        }
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return prompt.buttons.indices.contains(index) ? prompt.buttons[index].choice : .cancel
    }

    /// Where to save, given a suggested name. Nil if the user cancelled.
    var destination: (String) -> URL? = { name in
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    var notify: (_ title: String, _ detail: String, NSWindow?) -> Void = { title, detail, window in
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        if let window {
            alert.beginSheetModal(for: window, completionHandler: nil)
        } else {
            alert.runModal()
        }
    }
}
