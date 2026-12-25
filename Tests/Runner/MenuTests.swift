import AppKit

private func submenu(_ path: String...) -> NSMenu? {
    // `build()` installs the Window menu on the shared application.
    _ = NSApplication.shared
    var menu: NSMenu? = MenuBuilder.build()
    for title in path {
        menu = menu?.items.compactMap(\.submenu).first { $0.title == title }
    }
    return menu
}

func menuTests() {

    suite("Menus") {

        test("the View menu offers a theme selector rather than a toggle") {
            guard let theme = submenu("View", "Theme") else {
                check(false, "no Theme submenu in the View menu")
                return
            }
            expectEqual(theme.items.map(\.title), ["System", "Light", "Dark"])
            let picks = #selector(WorkspaceViewController.setThemePreference(_:))
            expectTrue(theme.items.allSatisfy { $0.action == picks },
                       "every theme item picks a preference outright")
        }

        test("the theme selector marks the current preference and changes it") {
            guard let theme = submenu("View", "Theme") else {
                check(false, "no Theme submenu in the View menu")
                return
            }
            let workspace = WorkspaceViewController()
            _ = workspace.view

            let original = Settings.shared.themePreference
            defer { Settings.shared.themePreference = original }

            for preference in ThemePreference.allCases {
                Settings.shared.themePreference = preference
                for item in theme.items { _ = workspace.validateMenuItem(item) }
                let checked = theme.items.filter { $0.state == .on }.map(\.title)
                expectEqual(checked, [preference.name], "exactly the current theme is checked")
            }

            guard let light = theme.items.first(where: { $0.title == "Light" }) else { return }
            Settings.shared.themePreference = .dark
            workspace.setThemePreference(light)
            expectEqual(Settings.shared.themePreference, .light)
        }

        test("the titlebar dropdown has theme and font size rows, then the other options") {
            let controller = MainWindowController()
            let button = controller.workspace.viewMenuButton
            expectTrue(button.window === controller.window, "the button is in the window")
            expectEqual(button.menu?.items.map(\.title), ["Theme", "Font Size", "", "Wrap Lines",
                                                          "Line Numbers", "Status Bar", "Show Invisible Marks"])
            for item in button.menu?.items ?? [] {
                guard let action = item.action else { continue }
                expectTrue(controller.workspace.responds(to: action), item.title)
            }

            let (theme, size) = (Settings.shared.themePreference, Settings.shared.fontSize)
            defer { Settings.shared.themePreference = theme; Settings.shared.fontSize = size }
            // Real mouse events: a momentary control does not take a selection
            // made from code the way it takes a click.
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 280, height: 32),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.orderOut(nil) }
            func click(_ row: ViewMenuRow, _ segment: Int) {
                if window.contentView !== row {
                    window.contentView = row
                    window.layoutIfNeeded()
                }
                let control = row.control
                let x = control.bounds.width * (CGFloat(segment) + 0.5) / CGFloat(control.segmentCount)
                let point = control.convert(NSPoint(x: x, y: control.bounds.midY), to: nil)
                func event(_ type: NSEvent.EventType) -> NSEvent {
                    NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                       timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil,
                                       eventNumber: 0, clickCount: 1, pressure: 1)!
                }
                NSApplication.shared.postEvent(event(.leftMouseUp), atStart: false)
                control.mouseDown(with: event(.leftMouseDown))
            }
            let (themeRow, sizeRow) = (ViewMenuRow.theme(), ViewMenuRow.fontSize())
            for (segment, preference) in [ThemePreference.system, .light, .dark].enumerated() {
                click(themeRow, segment)
                expectEqual(Settings.shared.themePreference, preference)
            }
            Settings.shared.themePreference = .light
            expectEqual(themeRow.control.selectedSegment, 1, "follows a change made elsewhere")

            Settings.shared.fontSize = 15
            click(sizeRow, 1)
            expectEqual(Settings.shared.fontSize, 16)
            for row in [themeRow, sizeRow] {
                for segment in 0..<3 {
                    expectFalse(row.control.image(forSegment: segment)?.accessibilityDescription?.isEmpty ?? true,
                                "every icon has a name for VoiceOver")
                }
            }
            click(sizeRow, 0)
            expectEqual(Settings.shared.fontSize, 15)
            click(sizeRow, 2)
            expectEqual(Settings.shared.fontSize, Settings.defaultFontSize)
        }

        test("the View menu hides the status bar and gives its space to the editor") {
            guard let item = submenu("View")?.items.first(where: { $0.title == "Status Bar" }) else {
                check(false, "no Status Bar item in the View menu")
                return
            }
            let original = Settings.shared.showsStatusBar
            defer { Settings.shared.showsStatusBar = original }
            Settings.shared.showsStatusBar = true

            let workspace = WorkspaceViewController()
            let window = NSWindow(contentViewController: workspace)
            window.setContentSize(NSSize(width: 800, height: 600))
            let pane = workspace.newTab(nil)
            window.layoutIfNeeded()
            let shownHeight = pane.frame.height

            _ = workspace.validateMenuItem(item)
            expectEqual(item.state, .on)
            expectEqual(pane.superview?.frame.minY, StatusBarView.preferredHeight)

            workspace.toggleStatusBar(item)
            window.layoutIfNeeded()
            _ = workspace.validateMenuItem(item)
            expectEqual(item.state, .off)
            expectTrue(workspace.statusBar.isHidden)
            expectEqual(pane.superview?.frame.minY, 0, "the editor reaches the window's edge")
            expectEqual(pane.frame.height, shownHeight + StatusBarView.preferredHeight)

            // A window opened while the bar is off starts without it.
            let second = WorkspaceViewController()
            _ = second.view
            expectTrue(second.statusBar.isHidden)

            workspace.toggleStatusBar(item)
            window.layoutIfNeeded()
            expectTrue(!workspace.statusBar.isHidden)
            expectEqual(pane.frame.height, shownHeight)
        }
    }
}
