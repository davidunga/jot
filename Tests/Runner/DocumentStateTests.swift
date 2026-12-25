import AppKit

private func scratchDirectory(_ name: String) -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("jot-tests-\(name)-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A pane wired to a throwaway draft directory, so tests never touch the real
/// Application Support folder.
private func makePane(drafts: URL? = nil) -> EditorPane {
    let pane = EditorPane(theme: .dark)
    pane.draftStore = DraftStore(directory: drafts ?? scratchDirectory("drafts"))
    return pane
}

private func type(_ pane: EditorPane, _ text: String) {
    pane.textView.insertText(text, replacementRange: pane.textView.selectedRange())
}

/// An off-screen window, never ordered front and needing no NSApplication.
/// NSTextView takes its undo manager from its window, so undo is only
/// reachable from a pane that lives in one.
private func hostInWindow(_ pane: EditorPane) {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: true)
    window.contentView?.addSubview(pane)
    pane.frame = window.contentView?.bounds ?? .zero
    windows.append(window)
}

private nonisolated(unsafe) var windows: [NSWindow] = []

func documentStateTests() {
    suite("Dirty state") {

        test("a fresh document is clean") {
            expectFalse(makePane().isDirty)
        }

        test("typing marks the document dirty") {
            let pane = makePane()
            type(pane, "hello")
            expectTrue(pane.isDirty)
        }

        test("returning to the saved text clears the mark") {
            let file = scratchDirectory("open").appendingPathComponent("note.txt")
            try? "hello\n".write(to: file, atomically: true, encoding: .utf8)

            let pane = makePane()
            try? pane.loadDocument(from: file)
            expectFalse(pane.isDirty, "a freshly opened file is clean")

            pane.textView.setSelectedRange(NSRange(location: 5, length: 0))
            type(pane, "!")
            expectTrue(pane.isDirty)

            pane.textView.deleteBackward(nil)
            expectFalse(pane.isDirty, "the buffer matches the file again")
        }

        test("a same-length edit is still seen, and still undone") {
            // The length check is the fast path out of the comparison; a
            // replacement that keeps the length has to fall through to it.
            let file = scratchDirectory("swap").appendingPathComponent("note.txt")
            try? "hello".write(to: file, atomically: true, encoding: .utf8)

            let pane = makePane()
            try? pane.loadDocument(from: file)

            pane.textView.setSelectedRange(NSRange(location: 4, length: 1))
            type(pane, "O")
            expectEqual(pane.textView.string, "hellO")
            expectTrue(pane.isDirty)

            pane.textView.setSelectedRange(NSRange(location: 4, length: 1))
            type(pane, "o")
            expectFalse(pane.isDirty, "same length, same bytes — nothing has changed")
        }

        test("undo back to the saved text clears the mark") {
            let file = scratchDirectory("undo").appendingPathComponent("note.txt")
            try? "hello\n".write(to: file, atomically: true, encoding: .utf8)

            let pane = makePane()
            hostInWindow(pane)
            try? pane.loadDocument(from: file)

            pane.textView.setSelectedRange(NSRange(location: 5, length: 0))
            type(pane, " world")
            expectTrue(pane.isDirty)

            // Ends the typing coalescing group, which a run-loop turn would
            // otherwise do for us.
            pane.textView.breakUndoCoalescing()
            pane.textView.undoManager?.undo()
            expectEqual(pane.textView.string, "hello\n")
            expectFalse(pane.isDirty, "the edit was taken back, so there is no change to mark")
        }

        test("saving makes the new text the clean baseline") {
            let pane = makePane()
            type(pane, "first")
            let file = scratchDirectory("save").appendingPathComponent("out.txt")
            _ = try? pane.save(to: file)
            expectFalse(pane.isDirty)

            type(pane, " and second")
            expectTrue(pane.isDirty)
            _ = try? pane.save()
            expectFalse(pane.isDirty)
            expectEqual(try? String(contentsOf: file, encoding: .utf8), "first and second")
        }
    }

    suite("Untitled drafts") {

        test("an untitled document is mirrored to the draft store") {
            let directory = scratchDirectory("mirror")
            let store = DraftStore(directory: directory)
            let pane = makePane(drafts: directory)
            pane.language = Languages.named("swift") ?? Languages.plain
            type(pane, "let note = 1")
            pane.flushAutosave()

            let drafts = store.loadAll()
            expectEqual(drafts.count, 1)
            expectEqual(drafts.first?.text, "let note = 1")
            expectEqual(drafts.first?.languageID, "swift")
            expectTrue(pane.isDirty, "a mirrored draft is still unsaved work")
        }

        test("saving to a real file drops the mirror") {
            let directory = scratchDirectory("promote")
            let store = DraftStore(directory: directory)
            let pane = makePane(drafts: directory)
            type(pane, "scratch")
            pane.flushAutosave()
            expectEqual(store.loadAll().count, 1)

            _ = try? pane.save(to: scratchDirectory("promote-out").appendingPathComponent("kept.txt"))
            expectTrue(store.loadAll().isEmpty, "the file is the document now")
        }

        test("emptying an untitled document removes its draft") {
            let directory = scratchDirectory("empty")
            let store = DraftStore(directory: directory)
            let pane = makePane(drafts: directory)
            type(pane, "typo")
            pane.flushAutosave()
            expectEqual(store.loadAll().count, 1)

            pane.textView.setSelectedRange(NSRange(location: 0, length: 4))
            pane.textView.delete(nil)
            pane.flushAutosave()
            expectTrue(store.loadAll().isEmpty)
        }

        test("a restored draft comes back unsaved") {
            let pane = makePane()
            pane.restore(draft: DraftStore.Draft(id: UUID().uuidString,
                                                 text: "half a thought",
                                                 languageID: "python",
                                                 direction: DirectionMode.forceRTL.rawValue,
                                                 createdAt: 0))
            expectEqual(pane.textView.string, "half a thought")
            expectEqual(pane.language.id, "python")
            expectEqual(pane.directionMode, .forceRTL)
            expectTrue(pane.isDirty, "restored work has still never been saved")
        }

        test("drafts come back in the order they were created") {
            let store = DraftStore(directory: scratchDirectory("order"))
            let ids = (0..<3).map { _ in UUID().uuidString }
            for (index, id) in ids.enumerated().reversed() {
                try? store.write(DraftStore.Draft(id: id,
                                                  text: "draft \(index)",
                                                  languageID: "plain",
                                                  direction: 0,
                                                  createdAt: TimeInterval(index)))
            }
            expectEqual(store.loadAll().map(\.text), ["draft 0", "draft 1", "draft 2"])
        }

        test("removing a draft clears both of its files") {
            let directory = scratchDirectory("remove")
            let store = DraftStore(directory: directory)
            let id = UUID().uuidString
            try? store.write(DraftStore.Draft(id: id, text: "gone soon",
                                              languageID: "plain", direction: 0, createdAt: 0))
            store.remove(id: id)
            expectTrue(store.loadAll().isEmpty)
            let left = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            expectTrue(left.isEmpty, "left behind: \(left)")
        }

        test("discarding an untitled document moves its text to the Trash") {
            let directory = scratchDirectory("trash")
            let pane = makePane(drafts: directory)
            var trashed: [String: String] = [:]
            pane.draftStore.moveToTrash = { url in
                trashed[url.lastPathComponent] = try String(contentsOf: url, encoding: .utf8)
                try FileManager.default.removeItem(at: url)
            }
            type(pane, "Shopping: milk/eggs\nbread")
            pane.flushAutosave()
            type(pane, " and jam")

            expectTrue(pane.trashDraft())
            expectEqual(trashed, ["Shopping- milk-eggs.txt": "Shopping: milk/eggs\nbread and jam"])
            let left = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            expectTrue(left.isEmpty, "left behind: \(left)")
        }

        test("a document the Trash refuses keeps its draft") {
            let directory = scratchDirectory("trash-fails")
            let pane = makePane(drafts: directory)
            pane.draftStore.moveToTrash = { _ in throw CocoaError(.fileWriteNoPermission) }
            type(pane, "precious")
            pane.flushAutosave()

            expectFalse(pane.trashDraft())
            expectEqual(DraftStore(directory: directory).loadAll().map(\.text), ["precious"])
            let left = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            expectEqual(left.count, 2, "only the draft and its metadata")
        }

        test("blank and saved documents are not sent to the Trash") {
            let pane = makePane()
            var count = 0
            pane.draftStore.moveToTrash = { _ in count += 1 }
            type(pane, " \n ")
            expectTrue(pane.trashDraft())

            type(pane, "kept")
            _ = try? pane.save(to: scratchDirectory("trash-saved").appendingPathComponent("a.txt"))
            type(pane, " edited")
            expectFalse(pane.trashDraft(), "a real file is not a draft")
            expectEqual(count, 0)
        }

        test("only an untitled document with text closes to the Trash") {
            let pane = makePane()
            expectFalse(pane.closesToTrash, "nothing in it")
            type(pane, " \n ")
            expectFalse(pane.closesToTrash, "blank space only")
            type(pane, "words")
            expectTrue(pane.closesToTrash)
            _ = try? pane.save(to: scratchDirectory("closes").appendingPathComponent("a.txt"))
            expectFalse(pane.closesToTrash, "it is a file now")
        }

        test("a trashed document is named after its first line") {
            expectEqual(DraftStore.fileName(for: "\n\n  hello there \nmore"), "hello there")
            expectEqual(DraftStore.fileName(for: "...\n"), "Untitled")
            expectEqual(DraftStore.fileName(for: "שלום עולם"), "שלום עולם")
        }
    }
}
