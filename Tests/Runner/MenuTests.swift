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
    }
}
