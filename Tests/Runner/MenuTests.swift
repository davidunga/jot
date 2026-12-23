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

        test("the titlebar dropdown is the View menu") {
            let controller = MainWindowController()
            let button = controller.workspace.viewMenuButton
            expectTrue(button.window === controller.window, "the button is in the window")
            expectEqual(button.menu?.items.map(\.title), submenu("View")?.items.map(\.title))
            for item in button.menu?.items ?? [] {
                guard let action = item.action, item.submenu == nil else { continue }
                expectTrue(controller.workspace.responds(to: action), item.title)
            }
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
