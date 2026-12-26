import AppKit

/// Keeps the Open Recent submenu in sync without a nib binding.
private final class RecentMenuDelegate: NSObject, NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let urls = NSDocumentController.shared.recentDocumentURLs
        if urls.isEmpty {
            let empty = NSMenuItem(title: "No Recent Files", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }
        for url in urls {
            let item = NSMenuItem(title: url.lastPathComponent,
                                  action: #selector(openRecent(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = url
            item.toolTip = url.path
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let clear = NSMenuItem(title: "Clear Menu", action: #selector(clearRecents(_:)), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        AppDelegate.shared?.application(NSApp, open: [url])
    }

    @objc private func clearRecents(_ sender: Any?) {
        NSDocumentController.shared.clearRecentDocuments(nil)
    }
}

enum MenuBuilder {

    private static let recentDelegate = RecentMenuDelegate()

    private static func item(_ title: String,
                             _ action: Selector?,
                             _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command,
                             tag: Int = 0,
                             represented: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        item.tag = tag
        item.representedObject = represented
        return item
    }

    private static func arrow(_ code: Int) -> String {
        String(UnicodeScalar(UInt32(code))!)
    }

    static func build() -> NSMenu {
        let main = NSMenu()

        main.addItem(appMenu())
        main.addItem(fileMenu())
        main.addItem(editMenu())
        let viewItem = NSMenuItem()
        viewItem.submenu = viewMenu()
        main.addItem(viewItem)
        main.addItem(textMenu())
        main.addItem(languageMenu())
        main.addItem(windowMenu())

        return main
    }

    // MARK: - Application

    private static func appMenu() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Edt")

        menu.addItem(item("About Edt", #selector(AppDelegate.showAbout(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Hide Edt", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Quit Edt", #selector(NSApplication.terminate(_:)), "q"))

        root.submenu = menu
        return root
    }

    // MARK: - File

    private static func fileMenu() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "File")

        menu.addItem(item("New Tab", #selector(WorkspaceViewController.newTabAction(_:)), "n"))
        menu.addItem(item("New Window", #selector(AppDelegate.newWindow(_:)), "n", [.command, .shift]))
        menu.addItem(item("Open…", #selector(WorkspaceViewController.openFileAction(_:)), "o"))

        let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Open Recent")
        recentMenu.delegate = recentDelegate
        recentItem.submenu = recentMenu
        menu.addItem(recentItem)

        menu.addItem(.separator())
        menu.addItem(item("Close Tab", #selector(WorkspaceViewController.closeTabAction(_:)), "w"))
        menu.addItem(item("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Save", #selector(WorkspaceViewController.saveFileAction(_:)), "s"))
        menu.addItem(item("Save As…", #selector(WorkspaceViewController.saveFileAsAction(_:)), "s", [.command, .shift]))
        menu.addItem(item("Autosave", #selector(WorkspaceViewController.toggleAutosave(_:))))
        menu.addItem(item("Always Accept External Changes",
                          #selector(WorkspaceViewController.toggleAcceptsExternalChanges(_:))))

        root.submenu = menu
        return root
    }

    // MARK: - Edit

    private static func editMenu() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Edit")

        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        menu.addItem(.separator())

        let findItem = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        let findMenu = NSMenu(title: "Find")
        let finder = #selector(NSTextView.performTextFinderAction(_:))
        findMenu.addItem(item("Find…", finder, "f", .command,
                              tag: NSTextFinder.Action.showFindInterface.rawValue))
        findMenu.addItem(item("Find and Replace…", finder, "f", [.command, .option],
                              tag: NSTextFinder.Action.showReplaceInterface.rawValue))
        findMenu.addItem(item("Find Next", finder, "g", .command,
                              tag: NSTextFinder.Action.nextMatch.rawValue))
        findMenu.addItem(item("Find Previous", finder, "g", [.command, .shift],
                              tag: NSTextFinder.Action.previousMatch.rawValue))
        findMenu.addItem(item("Use Selection for Find", finder, "e", .command,
                              tag: NSTextFinder.Action.setSearchString.rawValue))
        findItem.submenu = findMenu
        menu.addItem(findItem)

        menu.addItem(item("Go to Line…", #selector(WorkspaceViewController.goToLine(_:)), "l"))
        menu.addItem(.separator())
        menu.addItem(item("Toggle Comment", #selector(EditorTextView.toggleComment(_:)), "/"))
        menu.addItem(item("Shift Right", #selector(EditorTextView.indentSelection(_:)), "]"))
        menu.addItem(item("Shift Left", #selector(EditorTextView.outdentSelection(_:)), "["))
        menu.addItem(.separator())
        menu.addItem(item("Duplicate Line", #selector(EditorTextView.duplicateLine(_:)), "d", [.command, .shift]))
        menu.addItem(item("Delete Line", #selector(EditorTextView.deleteLine(_:)), "k", [.control, .shift]))
        menu.addItem(item("Move Line Up", #selector(EditorTextView.moveLineUp(_:)),
                          arrow(NSUpArrowFunctionKey), [.option]))
        menu.addItem(item("Move Line Down", #selector(EditorTextView.moveLineDown(_:)),
                          arrow(NSDownArrowFunctionKey), [.option]))

        root.submenu = menu
        return root
    }

    // MARK: - View

    /// For the titlebar of each window: theme and font size in a row apiece,
    /// then the rest of the View menu. The menu bar keeps an item for each, as
    /// that is where their shortcuts come from.
    static func compactViewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        for (title, row) in [("Theme", ViewMenuRow.theme()), ("Font Size", ViewMenuRow.fontSize())] {
            let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            entry.view = row
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        addDisplayOptions(to: menu)
        return menu
    }

    private static func addDisplayOptions(to menu: NSMenu) {
        menu.addItem(item("Wrap Lines", #selector(WorkspaceViewController.toggleWrapsLines(_:)), "w", [.command, .option]))
        menu.addItem(item("Line Numbers", #selector(WorkspaceViewController.toggleLineNumbers(_:))))
        menu.addItem(item("Status Bar", #selector(WorkspaceViewController.toggleStatusBar(_:))))
        menu.addItem(item("Show Invisible Marks", #selector(WorkspaceViewController.toggleInvisibleMarks(_:))))
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")

        menu.addItem(item("Increase Font Size", #selector(WorkspaceViewController.increaseFontSize(_:)), "+"))
        menu.addItem(item("Decrease Font Size", #selector(WorkspaceViewController.decreaseFontSize(_:)), "-"))
        menu.addItem(item("Reset Font Size", #selector(WorkspaceViewController.resetFontSize(_:)), "0"))
        menu.addItem(.separator())
        addDisplayOptions(to: menu)
        menu.addItem(.separator())

        let themeItem = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        let themeMenu = NSMenu(title: "Theme")
        let setTheme = #selector(WorkspaceViewController.setThemePreference(_:))
        for preference in [ThemePreference.system, .light, .dark] {
            themeMenu.addItem(item(preference.name, setTheme, "", [], represented: preference.rawValue))
        }
        themeItem.submenu = themeMenu
        menu.addItem(themeItem)

        return menu
    }

    // MARK: - Text direction

    private static func textMenu() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Text")

        // Left arrow for right-to-left, pointing where the text goes: this is
        // the system's shortcut for a paragraph, and the document's is Shift
        // on top of it.
        let paragraph: [(String, Selector, Int?)] = [
            ("Paragraph: Automatic", #selector(NSResponder.makeBaseWritingDirectionNatural(_:)), nil),
            ("Paragraph: Left-to-Right", #selector(NSResponder.makeBaseWritingDirectionLeftToRight(_:)),
             NSRightArrowFunctionKey),
            ("Paragraph: Right-to-Left", #selector(NSResponder.makeBaseWritingDirectionRightToLeft(_:)),
             NSLeftArrowFunctionKey)
        ]
        for (title, action, key) in paragraph {
            menu.addItem(item(title, action, key.map(arrow) ?? "", [.command, .control]))
        }
        menu.addItem(.separator())

        let action = #selector(WorkspaceViewController.setDirectionMode(_:))
        menu.addItem(item("Document: Automatic", action, "", [], tag: DirectionMode.auto.rawValue))
        menu.addItem(item("Document: Left-to-Right", action, arrow(NSRightArrowFunctionKey),
                          [.command, .control, .shift], tag: DirectionMode.forceLTR.rawValue))
        menu.addItem(item("Document: Right-to-Left", action, arrow(NSLeftArrowFunctionKey),
                          [.command, .control, .shift], tag: DirectionMode.forceRTL.rawValue))
        menu.addItem(.separator())

        let controlsItem = NSMenuItem(title: "Insert Bidi Control", action: nil, keyEquivalent: "")
        let controlsMenu = NSMenu(title: "Insert Bidi Control")
        let insert = #selector(EditorTextView.insertBidiControl(_:))
        let controls: [(String, Int)] = [
            ("Left-to-Right Mark (LRM)", 0x200E),
            ("Right-to-Left Mark (RLM)", 0x200F),
            ("Arabic Letter Mark (ALM)", 0x061C),
            ("—", 0),
            ("Left-to-Right Isolate (LRI)", 0x2066),
            ("Right-to-Left Isolate (RLI)", 0x2067),
            ("First Strong Isolate (FSI)", 0x2068),
            ("Pop Directional Isolate (PDI)", 0x2069),
            ("—", 0),
            ("Left-to-Right Embedding (LRE)", 0x202A),
            ("Right-to-Left Embedding (RLE)", 0x202B),
            ("Left-to-Right Override (LRO)", 0x202D),
            ("Right-to-Left Override (RLO)", 0x202E),
            ("Pop Directional Formatting (PDF)", 0x202C)
        ]
        for (title, scalar) in controls {
            if scalar == 0 {
                controlsMenu.addItem(.separator())
            } else {
                controlsMenu.addItem(item(title, insert, "", [], tag: scalar))
            }
        }
        controlsItem.submenu = controlsMenu
        menu.addItem(controlsItem)

        root.submenu = menu
        return root
    }

    // MARK: - Language

    private static func languageMenu() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Language")
        let action = #selector(WorkspaceViewController.setLanguage(_:))
        for language in Languages.selectable {
            menu.addItem(item(language.name, action, "", [], represented: language.id))
        }
        root.submenu = menu
        return root
    }

    // MARK: - Window

    private static func windowMenu() -> NSMenuItem {
        let root = NSMenuItem()
        let menu = NSMenu(title: "Window")

        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Next Tab", #selector(WorkspaceViewController.selectNextTab(_:)),
                          "\t", [.control]))
        menu.addItem(item("Previous Tab", #selector(WorkspaceViewController.selectPreviousTab(_:)),
                          "\t", [.control, .shift]))
        menu.addItem(.separator())
        let numbered = #selector(WorkspaceViewController.selectTabByNumber(_:))
        for index in 0..<8 {
            menu.addItem(item("Tab \(index + 1)", numbered, "\(index + 1)", .command, tag: index))
        }
        menu.addItem(item("Last Tab", numbered, "9", .command, tag: 9))

        root.submenu = menu
        NSApp.windowsMenu = menu
        return root
    }
}
