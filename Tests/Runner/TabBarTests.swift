import AppKit

private func makeTabBar() -> TabBarView {
    let bar = TabBarView(frame: NSRect(x: 0, y: 0, width: 600, height: TabBarView.preferredHeight))
    bar.items = [
        TabItem(title: "notes.md", isDirty: false, tooltip: "/tmp/notes.md",
                url: URL(fileURLWithPath: "/tmp/notes.md")),
        TabItem(title: "Untitled", isDirty: true, tooltip: "a first line", url: nil,
                closesToTrash: true)
    ]
    return bar
}

func tabBarTests() {
    suite("Tab bar") {

        test("the context menu offers the path commands") {
            let menu = makeTabBar().contextMenu(forTabAt: 0)
            expectEqual(menu?.items.map(\.title), ["Copy Path", "Reveal in Finder"])
            expectTrue(menu?.items.allSatisfy(\.isEnabled) ?? false, "the tab has a file")
            // The tag carries the tab the menu was raised on, not the selected
            // one — right-clicking does not change tabs.
            expectEqual(menu?.items.map(\.tag), [0, 0])
        }

        test("a document with no file has nothing to copy or reveal") {
            let menu = makeTabBar().contextMenu(forTabAt: 1)
            expectEqual(menu?.items.map(\.title), ["Copy Path", "Reveal in Finder"],
                        "the commands stay visible")
            expectTrue(menu?.items.allSatisfy { !$0.isEnabled } ?? false, "but are unavailable")
        }

        test("there is no menu for an index with no tab") {
            expectTrue(makeTabBar().contextMenu(forTabAt: 5) == nil)
        }

        test("each tab answers with its own tooltip") {
            let bar = makeTabBar()
            func tooltip(at x: CGFloat) -> String {
                bar.view(bar, stringForToolTip: 0, point: NSPoint(x: x, y: 17), userData: nil)
            }
            // Two tabs in 600pt come out 200pt wide from an 8pt inset, so these
            // land well inside the first and the second.
            expectEqual(tooltip(at: 100), "/tmp/notes.md", "a saved file shows its path")
            // An untitled draft has no path, so the strip falls back to
            // whatever tells one draft from another.
            expectEqual(tooltip(at: 300), "a first line")
            // Close buttons sit at the right-hand end of each tab.
            expectEqual(tooltip(at: 194), "/tmp/notes.md", "closing a file is only closing it")
            expectEqual(tooltip(at: 394), "Move to Trash")
            expectEqual(tooltip(at: 590), "", "past the last tab")
        }
    }
}
