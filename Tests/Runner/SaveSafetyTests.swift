import AppKit

private let files = FileManager.default

private func folder(_ name: String) -> URL {
    let url = files.temporaryDirectory.appendingPathComponent("jot-safety-\(name)-\(UUID().uuidString)")
    try? files.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func file(_ bytes: Data, named name: String = "note.txt") -> URL {
    let url = folder("file").appendingPathComponent(name)
    try? bytes.write(to: url)
    return url
}

private func file(_ text: String, named name: String = "note.txt") -> URL {
    file(Data(text.utf8), named: name)
}

private func bytes(_ url: URL) -> Data? { try? Data(contentsOf: url) }
private func text(_ url: URL) -> String? { bytes(url).map { String(decoding: $0, as: UTF8.self) } }

private func store(_ directory: URL) -> DraftStore {
    let store = DraftStore(directory: directory,
                           defaults: UserDefaults(suiteName: "jot-tests-\(UUID().uuidString)")!)
    store.moveToTrash = { try files.removeItem(at: $0) }
    return store
}

/// Answers the workspace's questions from a script and records them.
private final class Script {
    var answers: [Prompt.Choice] = []
    var destinations: [URL] = []
    var asked: [Prompt] = []
    var notices: [String] = []

    /// A workspace whose questions come here. Unscripted ones are cancelled.
    func workspace(_ store: DraftStore) -> WorkspaceViewController {
        let workspace = WorkspaceViewController()
        workspace.draftStore = store
        workspace.dialogs = Dialogs(
            ask: { prompt, _ in
                self.asked.append(prompt)
                return self.answers.isEmpty ? .cancel : self.answers.removeFirst()
            },
            destination: { _ in self.destinations.isEmpty ? nil : self.destinations.removeFirst() },
            notify: { title, _, _ in self.notices.append(title) })
        _ = workspace.view
        return workspace
    }
}

private func type(_ pane: EditorPane, _ text: String) {
    pane.textView.insertText(text, replacementRange: pane.textView.selectedRange())
}

private func replaceAll(_ pane: EditorPane, _ text: String) {
    pane.textView.selectAll(nil)
    type(pane, text)
}

private func withAutosave(_ on: Bool, _ body: () -> Void) {
    let original = Settings.shared.autosaves
    Settings.shared.autosaves = on
    body()
    Settings.shared.autosaves = original
}

private func draftSafetyTests() {
    suite("Draft safety") {

        for autosaves in [true, false] {
            test("a draft that cannot be stored holds up closing (autosave \(autosaves ? "on" : "off"))") {
                withAutosave(autosaves) {
                    // A regular file where the draft directory should be.
                    let script = Script()
                    let first = script.workspace(store(file("in the way")))
                    let second = script.workspace(store(folder("fine")))
                    let pane = first.newTab(nil)
                    type(pane, "precious")
                    type(second.newTab(nil), "also here")

                    expectFalse(WorkspaceViewController.prepareToClose([first]), "closing the window")
                    expectFalse(WorkspaceViewController.prepareToClose([second, first]), "quitting")
                    expectEqual(script.asked.count, 2, "one question each, for the one at risk")
                    expectEqual(pane.textView.string, "precious")
                    expectTrue(pane.isAtRisk)

                    let output = folder("rescued").appendingPathComponent("kept.txt")
                    type(pane, " work")
                    script.answers = [.save]
                    script.destinations = [output]
                    expectTrue(WorkspaceViewController.prepareToClose([first]))
                    expectEqual(text(output), "precious work", "the latest revision")
                }
            }
        }

        test("a failed backup is reported once") {
            let script = Script()
            let workspace = script.workspace(store(file("in the way")))
            let pane = workspace.newTab(nil)
            type(pane, "a")
            pane.flushAutosave()
            type(pane, "b")
            pane.flushAutosave()
            expectEqual(script.notices.count, 1)
        }

        test("every question's default answer loses nothing") {
            let script = Script()
            let workspace = script.workspace(store(file("in the way")))
            let draft = workspace.newTab(nil)
            type(draft, "x")
            _ = WorkspaceViewController.prepareToClose([workspace])
            workspace.closeTab(at: 0)

            let target = file("A")
            workspace.open(url: target)
            replaceAll(workspace.currentPane!, "C")
            try? Data("B".utf8).write(to: target)
            for answer in [Prompt.Choice.overwrite, .reload] {
                script.answers = [answer]
                workspace.save(pane: workspace.currentPane!, forcingPanel: false)
            }
            expectEqual(script.asked.count, 6)
            for prompt in script.asked {
                expectFalse(prompt.buttons[0].choice.isDestructive, prompt.title)
                expectTrue(prompt.buttons.contains { $0.choice == .cancel }, prompt.title)
            }
        }

        test("an earlier backup does not stand in for a newer revision") {
            let directory = folder("stale")
            let drafts = store(directory)
            let script = Script()
            let workspace = script.workspace(drafts)
            let pane = workspace.newTab(nil)
            type(pane, "A")
            pane.flushAutosave()
            expectFalse(pane.isAtRisk)

            try? files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
            replaceAll(pane, "B")
            expectFalse(WorkspaceViewController.prepareToClose([workspace]))
            expectEqual(pane.textView.string, "B")

            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            script.answers = [.retry]
            expectTrue(WorkspaceViewController.prepareToClose([workspace]))
            workspace.windowDidClose()

            for launch in 1...2 {
                let next = Script().workspace(drafts)
                next.restoreDrafts()
                expectEqual(next.panes.map(\.textView.string), ["B"], "launch \(launch)")
                expectTrue(WorkspaceViewController.prepareToClose([next]))
                next.windowDidClose()
            }
        }

        test("losing only the metadata still leaves the text safe, once") {
            let directory = folder("sidecar")
            let drafts = store(directory)
            let id = UUID().uuidString
            // A directory squatting on the sidecar's path makes just that write fail.
            let sidecar = directory.appendingPathComponent("\(id).json")
            try? files.createDirectory(at: sidecar.appendingPathComponent("x"), withIntermediateDirectories: true)
            let workspace = Script().workspace(drafts)
            let pane = workspace.newTab(nil)
            pane.restore(draft: .init(id: id, text: "text", languageID: "plain", direction: 0, createdAt: 1))
            type(pane, "more ")
            pane.flushAutosave()
            expectFalse(pane.isAtRisk, "the text is on disk")
            expectEqual(drafts.loadAll().map(\.text), ["more text"])

            try? files.removeItem(at: sidecar)
            pane.language = Languages.named("swift")!
            pane.flushAutosave()
            expectEqual(drafts.loadAll().map(\.id), [id], "the retry used the same file")
            expectEqual(drafts.loadAll().first?.languageID, "swift")
        }

        test("a retry after a failed first write reuses its identity") {
            let directory = file("in the way")
            let drafts = store(directory)
            let pane = Script().workspace(drafts).newTab(nil)
            type(pane, "once")
            pane.flushAutosave()
            try? files.removeItem(at: directory)
            pane.flushAutosave()
            type(pane, " more")
            pane.flushAutosave()
            expectEqual(drafts.loadAll().map(\.text), ["once more"])
        }

        test("cancelling at a later document keeps an earlier one marked for discard") {
            let directory = file("in the way")
            let script = Script()
            let workspace = script.workspace(store(directory))
            let panes = ["one", "two"].map { words -> EditorPane in
                let pane = workspace.newTab(nil)
                type(pane, words)
                return pane
            }
            script.answers = [.discard, .cancel]
            expectFalse(WorkspaceViewController.prepareToClose([workspace]))
            expectEqual(panes.map(\.isRetired), [false, false])
            expectEqual(panes.map(\.textView.string), ["one", "two"])

            // And once it is decided, the flush on the way out does not undo it.
            script.answers = [.discard, .discard]
            expectTrue(WorkspaceViewController.prepareToClose([workspace]))
            try? files.removeItem(at: directory)
            workspace.windowDidClose()
            expectTrue(store(directory).loadAll().isEmpty)
        }

        test("closing a tab: Trash, a Trash that refuses, and Save As") {
            let directory = folder("tabs")
            let drafts = store(directory)
            let script = Script()
            let workspace = script.workspace(drafts)
            for words in ["trashed", "refused", "saved"] { type(workspace.newTab(nil), words) }
            workspace.panes.forEach { $0.flushAutosave() }

            workspace.closeTab(at: 0)
            expectEqual(Set(drafts.loadAll().map(\.text)), ["refused", "saved"])

            drafts.moveToTrash = { _ in throw CocoaError(.fileWriteNoPermission) }
            workspace.closeTab(at: 0)
            expectEqual(workspace.panes.count, 2, "cancelled")
            expectEqual(Set(drafts.loadAll().map(\.text)), ["refused", "saved"])

            let output = folder("tab-out").appendingPathComponent("saved.txt")
            script.answers = [.save]
            script.destinations = [output]
            workspace.closeTab(at: 1)
            expectEqual(text(output), "saved")
            expectEqual(drafts.loadAll().map(\.text), ["refused"], "only that tab's draft went")
        }

        test("a draft that cannot be deleted does not come back") {
            let directory = folder("undeletable")
            let drafts = store(directory)
            let id = UUID().uuidString
            _ = try? drafts.write(.init(id: id, text: "thrown away", languageID: "plain",
                                        direction: 0, createdAt: 0))
            try? files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
            drafts.remove(id: id)
            expectTrue(drafts.loadAll().isEmpty, "still on disk, but not restored")
            try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            expectTrue(drafts.loadAll().isEmpty)
            expectEqual((try? files.contentsOfDirectory(atPath: directory.path))?.count, 0, "swept up")
        }

        test("drafts are named for when they were started") {
            let directory = folder("names")
            let drafts = store(directory)
            let workspace = Script().workspace(drafts)
            for words in ["a", "b"] {
                let pane = workspace.newTab(nil)
                type(pane, words)
                pane.flushAutosave()
            }
            let names = drafts.loadAll().map(\.id)
            expectEqual(Set(names).count, 2, "even in the same second")
            for name in names {
                expectTrue(name.range(of: #"^\d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d( \d+)?$"#,
                                      options: .regularExpression) != nil, name)
            }
            let date = Date(timeIntervalSince1970: 0)
            let first = store(directory).newName(for: date)
            try? "x".write(to: directory.appendingPathComponent(first + ".txt"), atomically: true, encoding: .utf8)
            expectEqual(store(directory).newName(for: date), first + " 2", "never over an existing draft")
        }

        test("drafts left by earlier versions all come back") {
            let directory = folder("legacy")
            let ids = ["BFD05F25-5E4D-402E-82C2-000000000001", "BFD05F25-5E4D-402E-82C2-000000000002"]
            try? "let answer = 42".write(to: directory.appendingPathComponent(ids[0] + ".txt"),
                                         atomically: true, encoding: .utf8)
            try? #"{"createdAt":1,"direction":2,"language":"swift"}"#
                .write(to: directory.appendingPathComponent(ids[0] + ".json"), atomically: true, encoding: .utf8)
            try? "No metadata.".write(to: directory.appendingPathComponent(ids[1] + ".txt"),
                                      atomically: true, encoding: .utf8)
            for _ in 1...2 {
                let workspace = Script().workspace(store(directory))
                workspace.newTab(nil)
                workspace.restoreDrafts()
                expectEqual(workspace.panes.map(\.textView.string), ["No metadata.", "let answer = 42"])
                expectEqual(workspace.panes.map(\.language.id), ["plain", "swift"])
                expectEqual(workspace.panes.map(\.directionMode), [.auto, .forceRTL])
                workspace.windowDidClose()
            }
        }
    }
}

private func conflictTests() {
    suite("Files changed elsewhere") {

        test("no automatic path overwrites another program's revision") {
            withAutosave(true) {
                let target = file("A")
                let script = Script()
                let workspace = script.workspace(store(folder("drafts")))
                workspace.open(url: target)
                let pane = workspace.currentPane!
                replaceAll(pane, "C")
                try? Data("B".utf8).write(to: target)

                pane.flushAutosave()
                pane.flushAutosave()
                pane.checkDisk()
                pane.checkDisk()
                expectEqual(script.asked.count, 1, "asked once")
                NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: nil)
                expectFalse(WorkspaceViewController.prepareToClose([workspace]))
                workspace.closeTab(at: workspace.selectedIndex)
                workspace.save(pane: pane, forcingPanel: false)
                expectEqual(text(target), "B")
                expectEqual(pane.textView.string, "C")

                let copy = folder("copy").appendingPathComponent("mine.txt")
                script.answers = [.saveCopy]
                script.destinations = [copy]
                expectTrue(workspace.save(pane: pane, forcingPanel: false))
                expectEqual([text(target), text(copy)], ["B", "C"])
            }
        }

        test("a tab with no edits follows its file") {
            let target = file("one\ntwo\n")
            let script = Script()
            let workspace = script.workspace(store(folder("drafts")))
            workspace.open(url: target)
            let pane = workspace.currentPane!
            pane.textView.setSelectedRange(NSRange(location: 4, length: 0))
            for (round, atomic) in [false, true, true].enumerated() {
                // Nobody asks: the watch on the file has to notice by itself,
                // and to go on working once the file has been replaced.
                try? Data("one\ntwo\nround \(round)\n".utf8).write(to: target, options: atomic ? .atomic : [])
                let deadline = Date().addingTimeInterval(3)
                while !pane.textView.string.contains("round \(round)"), Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                }
                expectEqual(pane.textView.string, "one\ntwo\nround \(round)\n")
            }
            expectEqual(pane.textView.selectedRange().location, 4, "the caret stays")
            expectFalse(pane.isDirty)
            expectTrue(script.asked.isEmpty)
        }

        test("an edited tab asks as soon as its file changes") {
            withAutosave(false) {
                let target = file("A")
                let script = Script()
                let workspace = script.workspace(store(folder("drafts")))
                workspace.open(url: target)
                let pane = workspace.currentPane!
                replaceAll(pane, "C")
                try? Data("B".utf8).write(to: target)
                pane.checkDisk(canAsk: false)
                expectTrue(script.asked.isEmpty, "not while the user is elsewhere")
                pane.checkDisk()
                expectEqual(script.asked.map(\.title), ["“note.txt” has changed on disk."])
                expectEqual([text(target), pane.textView.string], ["B", "C"])
                script.answers = [.reload, .reload]
                try? Data("D".utf8).write(to: target)
                pane.checkDisk()
                expectEqual(pane.textView.string, "D", "a further change asks again")
            }
        }

        test("replacing and reloading each need a second yes") {
            let target = file("A")
            let script = Script()
            let workspace = script.workspace(store(folder("drafts")))
            workspace.open(url: target)
            let pane = workspace.currentPane!
            replaceAll(pane, "C")
            try? Data("B".utf8).write(to: target)

            for choice in [Prompt.Choice.overwrite, .reload] {
                script.answers = [choice, .cancel]
                expectFalse(workspace.save(pane: pane, forcingPanel: false))
                expectEqual([text(target), pane.textView.string], ["B", "C"])
            }
            script.answers = [.overwrite, .overwrite]
            expectTrue(workspace.save(pane: pane, forcingPanel: false))
            expectEqual(text(target), "C")

            replaceAll(pane, "E")
            try? Data("D".utf8).write(to: target)
            script.answers = [.reload, .reload]
            expectTrue(workspace.save(pane: pane, forcingPanel: false))
            expectEqual([text(target), pane.textView.string], ["D", "D"])
            expectFalse(pane.isDirty)
        }

        test("a missing file is not quietly created again") {
            withAutosave(true) {
                let target = file("A")
                let script = Script()
                let workspace = script.workspace(store(folder("drafts")))
                workspace.open(url: target)
                let pane = workspace.currentPane!
                type(pane, "new ")
                try? files.removeItem(at: target)
                pane.flushAutosave()
                expectFalse(workspace.save(pane: pane, forcingPanel: false))
                expectFalse(files.fileExists(atPath: target.path))
                script.answers = [.recreate]
                expectTrue(workspace.save(pane: pane, forcingPanel: false))
                expectEqual(text(target), "new A")
            }
        }

        test("a file that cannot be read back is left alone") {
            let target = file("A")
            let pane = EditorPane(theme: .dark)
            try? pane.loadDocument(from: target)
            type(pane, "x")
            try? files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: target.path)
            expectTrue((try? pane.save()) == nil)
            try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            expectEqual(text(target), "A")
            expectTrue(pane.isDirty)
        }

        test("the same text arriving from elsewhere is no conflict") {
            let target = file("A")
            let pane = EditorPane(theme: .dark)
            try? pane.loadDocument(from: target)
            replaceAll(pane, "B")
            try? Data("B".utf8).write(to: target, options: .atomic)
            expectNotNil(try? pane.save())
            expectFalse(pane.isDirty)
        }

        test("a file is open once, across windows, links and renames") {
            let target = file("A")
            let link = target.deletingLastPathComponent().appendingPathComponent("link.txt")
            try? files.createSymbolicLink(at: link, withDestinationURL: target)
            let (a, b) = (Script().workspace(store(folder("a"))), Script().workspace(store(folder("b"))))
            a.open(url: target)
            a.newTab(nil)
            b.open(url: link)
            expectTrue(b.panes.allSatisfy { $0.url == nil }, "not opened again")
            expectEqual(a.selectedIndex, 0, "but shown where it is")

            let moved = target.deletingLastPathComponent().appendingPathComponent("moved.txt")
            try? files.moveItem(at: target, to: moved)
            b.open(url: moved)
            expectEqual(a.panes[0].url?.lastPathComponent, "moved.txt")
            type(a.panes[0], "x")
            expectNotNil(try? a.panes[0].save())
            expectEqual(text(moved), "xA")

            // An atomic save changes what the path leads to; closing frees it.
            b.open(url: moved)
            expectTrue(b.panes.allSatisfy { $0.url == nil })
            a.closeTab(at: 0)
            b.open(url: moved)
            expectNotNil(b.currentPane?.url)
        }

        test("Save As will not land on a document open elsewhere") {
            let target = file("theirs")
            let script = Script()
            let (a, b) = (Script().workspace(store(folder("a"))), script.workspace(store(folder("b"))))
            a.open(url: target)
            let pane = b.newTab(nil)
            type(pane, "mine")
            script.destinations = [target]
            expectFalse(b.save(pane: pane, forcingPanel: true))
            expectEqual(text(target), "theirs")
            expectTrue(pane.url == nil)
        }

        test("saving through a link updates the real file and keeps its attributes") {
            let target = file("A")
            let link = target.deletingLastPathComponent().appendingPathComponent("link.txt")
            try? files.createSymbolicLink(at: link, withDestinationURL: target)
            try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
            setxattr(target.path, "user.mark", "yes", 3, 0, 0)

            let pane = EditorPane(theme: .dark)
            try? pane.loadDocument(from: link)
            type(pane, "x")
            expectNotNil(try? pane.save())
            expectEqual(text(target), "xA")
            expectNotNil(try? files.destinationOfSymbolicLink(atPath: link.path), "still a link")
            let attributes = try? files.attributesOfItem(atPath: target.path)
            expectEqual(attributes?[.posixPermissions] as? Int, 0o755)
            expectEqual(getxattr(target.path, "user.mark", nil, 0, 0, 0), 3)
            let left = try? files.contentsOfDirectory(atPath: target.deletingLastPathComponent().path)
            expectEqual(left?.sorted(), ["link.txt", "note.txt"], "nothing left behind")
        }
    }
}

private func fidelityTests() {
    suite("Byte fidelity") {

        test("editing one line leaves every other terminator alone") {
            let target = file("one\r\ntwo\nthree\rfour")
            let pane = EditorPane(theme: .dark)
            try? pane.loadDocument(from: target)
            expectEqual(pane.textView.string, "one\ntwo\nthree\nfour")
            pane.textView.setSelectedRange(NSRange(location: 4, length: 3))
            type(pane, "TWO")
            expectNotNil(try? pane.save())
            expectEqual(text(target), "one\r\nTWO\nthree\rfour")

            // The next save is measured from that one.
            pane.textView.setSelectedRange(NSRange(location: 0, length: 4))
            pane.textView.delete(nil)
            expectNotNil(try? pane.save())
            expectEqual(text(target), "TWO\nthree\rfour")
        }

        test("random edits never disturb an untouched line's terminator") {
            var random = SplitMix64(seed: 7)
            for _ in 0..<300 {
                // Every line is distinct, so each one's terminator can be known.
                let count = Int.random(in: 1...60, using: &random)
                var expected: [String: String] = [:]
                var lines: [String] = []
                var source = ""
                for line in 0..<count {
                    let ending = ["\n", "\r\n", "\r"].randomElement(using: &random)!
                    lines.append("line \(line)")
                    expected["line \(line)"] = ending
                    source += "line \(line)" + ending
                }
                let (normal, endings) = LineEndings.normalize(source)
                expectEqual(endings.apply(to: normal), source)
                for edit in 0..<Int.random(in: 1...5, using: &random) {
                    let at = Int.random(in: 0...lines.count, using: &random)
                    if Bool.random(using: &random) || lines.isEmpty {
                        lines.insert("new \(edit)", at: at)
                    } else {
                        lines.remove(at: min(at, lines.count - 1))
                    }
                }
                let edited = lines.map { $0 + "\n" }.joined()
                let saved = endings.realigned(from: normal, to: edited).apply(to: edited)
                for line in lines where expected[line] != nil {
                    let whole = "\(line)\(expected[line]!)"
                    if !saved.unicodeScalars.map(String.init).joined().contains(whole) {
                        check(false, "\(whole.debugDescription) lost in \(saved.debugDescription)")
                    }
                }
            }
        }

        test("a large rewrite keeps the terminators of surviving lines") {
            var source = "", edited = "", expected = ""
            for line in 0..<3_000 {
                let ending = line % 3 == 0 ? "\r\n" : "\n"
                source += "line \(line)" + ending
                if line % 2 == 0 { edited += "line \(line)\n"; expected += "line \(line)" + ending }
            }
            let (normal, endings) = LineEndings.normalize(source)
            let ms = elapsedMilliseconds {
                expectTrue(endings.realigned(from: normal, to: edited).apply(to: edited) == expected)
            }
            expectTrue(ms < 1_000, "took \(ms) ms")
        }

        test("byte order marks and encodings survive a save") {
            let hebrew = "one\r\nשלום\r\n"
            let cases: [(name: String, mark: [UInt8], encoding: String.Encoding)] = [
                ("UTF-8 with mark", [0xEF, 0xBB, 0xBF], .utf8),
                ("UTF-16 LE", [0xFF, 0xFE], .utf16LittleEndian),
                ("UTF-16 BE", [0xFE, 0xFF], .utf16BigEndian)
            ]
            for (name, mark, encoding) in cases {
                let target = file(Data(mark) + hebrew.data(using: encoding)!)
                let pane = EditorPane(theme: .dark)
                try? pane.loadDocument(from: target)
                expectEqual(pane.textView.string, "one\nשלום\n", name)
                type(pane, "x")
                expectNotNil(try? pane.save(), name)
                expectEqual(bytes(target), Data(mark) + ("x" + hebrew).data(using: encoding)!, name)
            }
        }

        test("characters an encoding lacks are never substituted") {
            let original = Data([0x63, 0x61, 0x66, 0xE9])   // "café" in Latin-1
            let target = file(original)
            let script = Script()
            let workspace = script.workspace(store(folder("drafts")))
            workspace.open(url: target)
            let pane = workspace.currentPane!
            expectEqual(pane.textView.string, "café")
            type(pane, "ש")
            expectFalse(workspace.save(pane: pane, forcingPanel: false))
            expectEqual(bytes(target), original)
            script.answers = [.convert]
            expectTrue(workspace.save(pane: pane, forcingPanel: false))
            expectEqual(text(target), "שcafé")

            let again = EditorPane(theme: .dark)
            try? again.loadDocument(from: target)
            expectEqual(again.textView.string, "שcafé", "and reads back as what it now is")
        }

        test("opening and saving without an edit changes nothing") {
            for source in ["", "\n", "\r", "a\r\r\nb", "x\u{200E}\u{2067}y\u{2069}\r\n", "no newline"] {
                let target = file(source)
                let pane = EditorPane(theme: .dark)
                try? pane.loadDocument(from: target)
                expectNotNil(try? pane.save())
                expectEqual(bytes(target), Data(source.utf8), source.debugDescription)
            }
        }
    }
}

/// Lets timers and file watches run until `done`, or three seconds have gone.
private func wait(until done: () -> Bool) {
    let deadline = Date().addingTimeInterval(3)
    while !done(), Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
}

private func alias(to target: URL, in folder: URL, named name: String = "alias") -> URL {
    let url = folder.appendingPathComponent(name)
    if let data = try? target.bookmarkData(options: .suitableForBookmarkFile) {
        try? URL.writeBookmarkData(data, to: url)
    }
    return url
}

private func symlink(to target: URL, in folder: URL) -> URL {
    let url = folder.appendingPathComponent("link.txt")
    try? files.createSymbolicLink(at: url, withDestinationURL: target)
    return url
}

private func openDescriptors() -> Int {
    (try? files.contentsOfDirectory(atPath: "/dev/fd").count) ?? 0
}

private func admissionTests() {
    suite("Opening only text") {

        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let binaries: [(String, Data)] = [
            ("image.png", picture.representation(using: .png, properties: [:])!),
            ("archive.zip", Data([0x50, 0x4B, 3, 4, 20, 0, 0, 0, 8, 0]) + Data("a.txt".utf8)),
            ("paper.pdf", Data("%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\nstartxref\n9\n%%EOF\n".utf8)),
            ("renamed.txt", Data((0..<4000).map { UInt8(truncatingIfNeeded: $0 &* 167 &+ $0 >> 3) })),
            ("without-nul", Data((0..<4000).map { UInt8($0 * 167 % 255 + 1) }))
        ]

        test("binary files are refused, and nothing is disturbed") {
            for (name, data) in binaries {
                let target = file(data, named: name)
                let script = Script()
                let workspace = script.workspace(store(folder("drafts")))
                let blank = workspace.newTab(nil)
                workspace.open(url: target)
                expectEqual(script.notices, ["Could not open “\(name)”"], name)
                expectTrue(workspace.panes == [blank] && blank.url == nil, "the blank tab is still blank")
                type(blank, "mine")
                workspace.open(url: target)
                expectTrue(workspace.panes == [blank] && workspace.currentPane === blank)
                expectEqual([blank.textView.string, blank.title], ["mine", "Untitled"])
                blank.flushAutosave()
                expectEqual(bytes(target), data)
            }
        }

        test("folders, pipes and dead links are refused without waiting") {
            let place = folder("special")
            let pipe = place.appendingPathComponent("pipe")
            mkfifo(pipe.path, 0o600)
            let dead = symlink(to: place.appendingPathComponent("nothing"), in: place)
            for (url, problem) in [(place, OpenProblem.folder), (pipe, .notAFile), (dead, .brokenLink)] {
                var thrown: OpenProblem?
                let ms = elapsedMilliseconds {
                    do { try EditorPane(theme: .dark).loadDocument(from: url) } catch { thrown = error as? OpenProblem }
                }
                expectEqual(thrown, problem)
                expectTrue(ms < 1000)
            }
        }

        test("real text of every kind still opens and comes back exactly") {
            let texts: [(String, Data)] = [
                ("Latin-1", "Crème brûlée à la façon de Zoë\n".data(using: .isoLatin1)!),
                ("Windows quotes", "\u{201C}smart\u{201D} \u{2013} quotes\u{2026}\n".data(using: .windowsCP1252)!),
                ("Shift-JIS", "日本語のテキストです。\n".data(using: .shiftJIS)!),
                ("UTF-8", Data("שלום مرحبا 日本 🎉\n".utf8)),
                ("bidi controls", Data("\u{202B}\u{2067}a\u{2069}\u{202C}\u{200F}\u{200E}\u{FEFF}\u{061C}\n".utf8)),
                ("UTF-8 mark", Data([0xEF, 0xBB, 0xBF]) + Data("abc".utf8)),
                ("UTF-16", Data([0xFF, 0xFE]) + "abc שלום\n".data(using: .utf16LittleEndian)!),
                ("UTF-16 BE", Data([0xFE, 0xFF]) + "abc\n".data(using: .utf16BigEndian)!),
                ("UTF-32", Data([0xFF, 0xFE, 0, 0]) + "abc\n".data(using: .utf32LittleEndian)!),
                ("tabs and terminators", Data("a\tb\r\nc\rd\n\u{0C}\n".utf8)),
                ("a coloured log", Data("\u{1B}[31mred\u{1B}[0m\n".utf8)),
                ("a script", Data("#!/bin/sh\necho hi\n".utf8)),
                ("notes on PDF", Data("%PDF-1.4 is how a PDF begins\n".utf8)),
                ("empty", Data())
            ]
            for (name, data) in texts {
                let target = file(data, named: "no-extension")
                let pane = EditorPane(theme: .dark)
                expectNotNil(try? pane.loadDocument(from: target), name)
                replaceAll(pane, pane.textView.string + "x")
                pane.textView.undoManager?.undo()
                expectNotNil(try? pane.save(), name)
                expectEqual(bytes(target), data, name)
            }
        }

        test("a file replaced by something else does not reach the tab") {
            for edited in [false, true] {
                let target = file("keep me")
                let script = Script()
                let workspace = script.workspace(store(folder("drafts")))
                workspace.open(url: target)
                let pane = workspace.currentPane!
                if edited { withAutosave(false) { type(pane, "x") } }
                let binary = binaries[0].1
                try? binary.write(to: target, options: .atomic)
                script.answers = [.reload, .reload]
                pane.checkDisk()
                pane.checkDisk()
                expectEqual(pane.textView.string, edited ? "xkeep me" : "keep me")
                expectEqual([pane.isDirty, script.notices.count == 1], [edited, edited], "one report at most")
                expectEqual(pane.fileState, .notText)
                type(pane, "y")
                pane.flushAutosave()
                expectEqual(bytes(target), binary, "not written over")
            }
        }

        test("very large files and very long lines ask first") {
            let big = file("small")
            truncate(big.path, off_t(TextFile.largeSize + 1))
            let long = file(String(repeating: "a", count: TextFile.largeLine + 1))
            let script = Script()
            let workspace = script.workspace(store(folder("drafts")))
            let blank = workspace.newTab(nil)
            workspace.open(url: big)
            workspace.open(url: long)
            expectEqual(script.asked.map { $0.buttons.map(\.choice) }, [[.cancel, .open], [.cancel, .open]])
            expectTrue(blank.url == nil && workspace.panes.count == 1)
            script.answers = [.open]
            workspace.open(url: long)
            expectEqual(blank.url?.lastPathComponent, long.lastPathComponent)
        }
    }
}

private func linkTests() {
    suite("Links and aliases") {

        test("an alias edits the file it leads to") {
            let target = file("A")
            let link = alias(to: target, in: folder("alias"))
            let before = bytes(link)
            expectTrue(TextFile.isLink(link))
            let workspace = Script().workspace(store(folder("drafts")))
            workspace.open(url: link)
            let pane = workspace.currentPane!
            expectEqual(pane.textView.string, "A")
            expectEqual(pane.url?.lastPathComponent, "note.txt")
            type(pane, "x")
            expectTrue(workspace.save(pane: pane, forcingPanel: false))
            expectEqual(text(target), "xA")
            expectTrue(TextFile.isLink(link) && bytes(link) == before, "the alias is as it was")
            try? Data("outside".utf8).write(to: target)
            wait { pane.textView.string == "outside" }
            expectEqual(pane.textView.string, "outside", "changes are noticed through it")
        }

        test("a file and its alias are one document, either way round") {
            for aliasFirst in [false, true] {
                let target = file("A")
                let link = alias(to: target, in: folder("alias"))
                let (a, b) = (Script().workspace(store(folder("a"))), Script().workspace(store(folder("b"))))
                a.open(url: aliasFirst ? link : target)
                b.open(url: aliasFirst ? target : link)
                expectEqual(a.panes.count, 1)
                expectTrue(b.panes.allSatisfy { $0.url == nil })
            }
        }

        test("pointing a link elsewhere does not take the document along") {
            for isAlias in [false, true] {
                let (target, other, place) = (file("A"), file("A"), folder("links"))
                let link = isAlias ? alias(to: target, in: place) : symlink(to: target, in: place)
                let pane = EditorPane(theme: .dark)
                expectNotNil(try? pane.loadDocument(from: link))
                try? files.removeItem(at: link)
                _ = isAlias ? alias(to: other, in: place) : symlink(to: other, in: place)
                type(pane, "x")
                expectNotNil(try? pane.save())
                expectEqual([text(target), text(other)], ["xA", "A"])
            }
        }

        test("a link put in the file's place is not followed or replaced") {
            let (target, other) = (file("A"), file("A"))
            let script = Script()
            let workspace = script.workspace(store(folder("drafts")))
            workspace.open(url: target)
            let pane = workspace.currentPane!
            try? files.removeItem(at: target)
            try? files.createSymbolicLink(at: target, withDestinationURL: other)
            pane.checkDisk()
            expectEqual(pane.fileState, .replacedByLink)
            type(pane, "x")
            script.answers = [.cancel]
            expectFalse(workspace.save(pane: pane, forcingPanel: false))
            expectEqual(script.asked.last?.buttons.map(\.choice), [.saveCopy, .cancel])
            pane.flushAutosave()
            expectEqual(text(other), "A")
            expectTrue(TextFile.isLink(target))
        }

        test("a file moved away with a link left behind is followed") {
            let target = file("A")
            let moved = folder("dotfiles").appendingPathComponent("moved.txt")
            let pane = EditorPane(theme: .dark)
            try? pane.loadDocument(from: target)
            try? files.moveItem(at: target, to: moved)
            try? files.createSymbolicLink(at: target, withDestinationURL: moved)
            type(pane, "x")
            expectNotNil(try? pane.save())
            expectEqual(text(moved), "xA")
            expectTrue(TextFile.isLink(target))
        }

        test("Save As onto a link asks about the file it leads to") {
            for isAlias in [false, true] {
                let target = file("theirs")
                let place = folder("links")
                let link = isAlias ? alias(to: target, in: place) : symlink(to: target, in: place)
                let script = Script()
                let workspace = script.workspace(store(folder("drafts")))
                let pane = workspace.newTab(nil)
                type(pane, "mine")
                script.destinations = [link, link]
                expectFalse(workspace.save(pane: pane, forcingPanel: true))
                expectEqual(text(target), "theirs")
                expectTrue(script.asked[0].detail.contains("note.txt"))
                script.answers = [.throughLink]
                expectTrue(workspace.save(pane: pane, forcingPanel: true))
                expectEqual(text(target), "mine")
                expectTrue(TextFile.isLink(link))
            }
        }

        test("an alias follows a moved file, and a broken one opens nothing") {
            let target = file("A")
            let link = alias(to: target, in: folder("alias"))
            let moved = target.deletingLastPathComponent().appendingPathComponent("moved.txt")
            try? files.moveItem(at: target, to: moved)
            let script = Script()
            let workspace = script.workspace(store(folder("drafts")))
            workspace.open(url: link)
            expectEqual(workspace.currentPane?.url?.lastPathComponent, "moved.txt")
            workspace.closeTab(at: 0)
            try? files.removeItem(at: moved)
            workspace.open(url: link)
            expectEqual(script.notices.count, 1)
            expectTrue(workspace.currentPane?.url == nil)
        }
    }
}

private func disappearanceTests() {
    suite("Files that go missing") {

        test("a file that goes is noted, and its return noticed") {
            let target = file("A")
            let script = Script()
            let workspace = script.workspace(store(folder("drafts")))
            workspace.open(url: target)
            let pane = workspace.currentPane!
            try? files.removeItem(at: target)
            wait { pane.fileState == .missing }
            expectEqual(pane.fileState, .missing)
            expectEqual([pane.textView.string, "\(pane.isDirty)"], ["A", "false"])
            expectTrue(pane.toolTipText.hasSuffix("File is missing"))
            try? Data("A".utf8).write(to: target)
            wait { pane.fileState == .present }
            expectEqual(pane.fileState, .present)

            // The folder can go too.
            let home = target.deletingLastPathComponent()
            try? files.removeItem(at: home)
            wait { pane.fileState == .missing }
            try? files.createDirectory(at: home, withIntermediateDirectories: true)
            try? Data("B".utf8).write(to: target)
            wait { pane.textView.string == "B" }
            expectEqual(pane.textView.string, "B")
            expectEqual([script.asked.count, script.notices.count], [0, 0])
        }

        test("edits made while it was away are kept for the user to decide") {
            withAutosave(false) {
                let target = file("A")
                let script = Script()
                let workspace = script.workspace(store(folder("drafts")))
                workspace.open(url: target)
                let pane = workspace.currentPane!
                type(pane, "x")
                try? files.removeItem(at: target)
                pane.checkDisk()
                pane.checkDisk()
                expectEqual(pane.fileState, .missing)
                expectTrue(pane.isDirty)
                expectFalse(files.fileExists(atPath: target.path))
                try? Data("B".utf8).write(to: target)
                pane.checkDisk()
                expectEqual(script.asked.map(\.title), ["“note.txt” has changed on disk."])
                expectEqual([text(target), pane.textView.string], ["B", "xA"])
            }
        }

        test("a missing file is reported once, and saved again once it is back") {
            withAutosave(true) {
                let target = file("A")
                let script = Script()
                let workspace = script.workspace(store(folder("drafts")))
                workspace.open(url: target)
                let pane = workspace.currentPane!
                try? files.removeItem(at: target)
                for _ in 0..<3 { type(pane, "x"); pane.flushAutosave() }
                expectEqual(script.notices.count, 1)
                expectFalse(files.fileExists(atPath: target.path), "not created again")
                pane.checkDisk()
                pane.checkDisk()
                try? Data("A".utf8).write(to: target)
                pane.checkDisk()
                expectEqual(pane.fileState, .present)
                pane.flushAutosave()
                expectEqual(text(target), "xxxA")
            }
        }

        test("losing permission to read is its own state, and passes") {
            let target = file("A")
            let pane = EditorPane(theme: .dark)
            try? pane.loadDocument(from: target)
            chmod(target.path, 0)
            wait { pane.fileState == .unreadable }
            expectEqual(pane.fileState, .unreadable)
            expectEqual(pane.textView.string, "A")
            chmod(target.path, 0o600)
            wait { pane.fileState == .present }
            expectEqual(pane.fileState, .present)
        }

        test("a program that deletes before writing raises nothing") {
            let target = file("A")
            let pane = EditorPane(theme: .dark)
            try? pane.loadDocument(from: target)
            try? files.removeItem(at: target)
            pane.checkDisk()
            expectEqual(pane.fileState, .present, "not on the first look")
            try? Data("A".utf8).write(to: target)
            pane.checkDisk()
            expectEqual(pane.fileState, .present)
        }

        test("closing leaves no watch behind") {
            autoreleasepool {
                let targets = (0..<8).map { _ in file("A") }
                let workspace = Script().workspace(store(folder("drafts")))
                workspace.newTab(nil)
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
                let before = openDescriptors()
                targets.forEach { workspace.open(url: $0) }
                expectEqual(openDescriptors(), before + 8)
                for (pane, target) in zip(workspace.panes, targets) {
                    try? files.removeItem(at: target)
                    pane.checkDisk()
                    pane.checkDisk()
                }
                while workspace.panes.contains(where: { $0.url != nil }) { workspace.closeTab(at: 0) }
                wait { openDescriptors() <= before }
                expectEqual(openDescriptors(), before)
            }
        }
    }
}

private func workspaceTests() {
    suite("Tabs and appearance") {

        /// A, B, C and D, with the caret somewhere in each.
        func four(_ script: Script = Script()) -> WorkspaceViewController {
            let workspace = script.workspace(store(folder("drafts")))
            for name in ["A", "B", "C", "D"] { workspace.open(url: file("text of \(name)", named: name)) }
            for pane in workspace.panes { pane.textView.setSelectedRange(NSRange(location: 3, length: 2)) }
            return workspace
        }

        test("closing another tab leaves the selected one selected") {
            for selected in [1, 2] {
                for closed in [0, 3] {
                    for quietly in [true, false] {
                        let workspace = four()
                        workspace.select(index: selected)
                        let pane = workspace.currentPane!
                        if quietly { _ = workspace.closeTabQuietly(at: closed) } else { workspace.closeTab(at: closed) }
                        expectTrue(workspace.currentPane === pane)
                        expectEqual(workspace.selectedIndex, closed == 0 ? selected - 1 : selected)
                        expectEqual(pane.textView.selectedRange(), NSRange(location: 3, length: 2))
                        expectNotNil(pane.superview)
                    }
                }
            }
        }

        test("closing the selected tab goes to its neighbour, and the last to a blank") {
            let workspace = four()
            workspace.select(index: 1)
            workspace.closeTab(at: 1)
            expectEqual(workspace.currentPane?.title, "C")
            for _ in 0..<3 { workspace.closeTab(at: workspace.selectedIndex) }
            expectEqual(workspace.panes.map(\.title), ["Untitled"])
        }

        test("a background tab with something to ask gives way again") {
            withAutosave(false) {
                for answer in [Prompt.Choice.cancel, .discard, .save] {
                    let script = Script()
                    let workspace = four(script)
                    type(workspace.panes[3], "x")
                    let (first, last) = (workspace.panes[0], workspace.panes[3])
                    workspace.select(index: 0)
                    script.answers = [answer]
                    workspace.closeTab(at: 3)
                    expectTrue(workspace.currentPane === first)
                    expectEqual(workspace.panes.contains(last), answer == .cancel)
                    expectEqual(last.textView.string, "texxof D")
                    if answer == .save { expectEqual(text(last.url!), last.textView.string) }
                    if answer == .discard { expectEqual(text(last.url!), "text of D") }
                }
            }
        }

        test("System follows the system, before and after a fixed theme") {
            let settings = Settings.shared
            let (preference, appearance) = (settings.themePreference, NSApplication.shared.appearance)
            defer {
                settings.themePreference = preference
                NSApplication.shared.appearance = appearance
            }
            func system(_ dark: Bool) {
                NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            }
            settings.themePreference = .system
            system(false)
            let controller = MainWindowController()
            let workspace = controller.workspace
            let window = controller.window!
            let pane = workspace.newTab(nil)
            type(pane, "hello")
            pane.textView.setSelectedRange(NSRange(location: 1, length: 2))
            func expectDark(_ dark: Bool, _ message: String) {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                expectEqual([workspace.theme.isDark, pane.theme.isDark, workspace.viewMenuButton.theme.isDark],
                            [dark, dark, dark], message)
                for name in [window.effectiveAppearance, workspace.view.effectiveAppearance,
                             workspace.viewMenuButton.effectiveAppearance].map(\.name) {
                    expectEqual(name, dark ? .darkAqua : .aqua, message)
                }
                expectEqual(window.backgroundColor, workspace.theme.chrome, message)
            }
            expectDark(false, "at first")
            system(true)
            expectDark(true, "system goes dark")
            system(false)
            expectDark(false, "and light again")
            settings.themePreference = .dark
            expectDark(true, "dark on a light system")
            settings.themePreference = .system
            expectDark(false, "back to system")
            system(true)
            settings.themePreference = .light
            expectDark(false, "light on a dark system")
            system(false)
            system(true)
            expectDark(false, "fixed, whatever the system does")
            settings.themePreference = .system
            expectDark(true, "back to a dark system")
            expectEqual(pane.textView.string, "hello")
            expectEqual(pane.textView.selectedRange(), NSRange(location: 1, length: 2))
            workspace.windowDidClose()
        }
    }
}

private func review0c717f2Tests() {
    suite("Edt 1.11 follow-up — file identity, consent and fidelity") {
        // Each test owns one disposable directory. Use scripted prompts only.
        func example(_ body: (URL, WorkspaceViewController) throws -> Void) {
            let root = folder("followup")
            let workspace = Script().workspace(store(root.appendingPathComponent("drafts")))
            defer {
                workspace.panes.forEach { $0.retire() }
                try? files.removeItem(at: root)
            }
            do { try body(root, workspace) }
            catch { check(false, "Unexpected fixture or I/O error: \(error)") }
        }

        test("Save As consent is specific to the link target shown") {
            example { root, workspace in
                let a = root.appendingPathComponent("A.txt")
                let b = root.appendingPathComponent("B.txt")
                let link = root.appendingPathComponent("choice.txt")
                try Data("A".utf8).write(to: a)
                try Data("B".utf8).write(to: b)
                try files.createSymbolicLink(at: link, withDestinationURL: a)
                let pane = workspace.newTab(nil)
                type(pane, "mine")
                workspace.dialogs.destination = { _ in link }
                var asked = false
                workspace.dialogs.ask = { prompt, _ in
                    guard !asked, prompt.detail.contains("A.txt"),
                          prompt.buttons.contains(where: { $0.choice == .throughLink }) else { return .cancel }
                    asked = true
                    do {
                        try files.removeItem(at: link)
                        try files.createSymbolicLink(at: link, withDestinationURL: b)
                    } catch { check(false, "Cannot switch fixture link: \(error)"); return .cancel }
                    return .throughLink
                }
                _ = workspace.save(pane: pane, forcingPanel: true)
                expectTrue(asked)
                expectEqual(text(b), "B", "B was never approved")
                expectTrue(text(a) == "A" || text(a) == "mine")
            }
        }

        test("Put It Back cannot overwrite a file restored during the prompt") {
            example { root, workspace in
                let a = root.appendingPathComponent("A.txt")
                try Data("old".utf8).write(to: a)
                let pane = workspace.newTab(nil)
                try pane.loadDocument(from: a)
                replaceAll(pane, "local")
                try files.removeItem(at: a)
                var asked = false
                workspace.dialogs.ask = { prompt, _ in
                    guard !asked, prompt.buttons.contains(where: { $0.choice == .recreate })
                    else { return .cancel }
                    asked = true
                    do { try Data("restored".utf8).write(to: a) }
                    catch { check(false, "Cannot restore fixture: \(error)"); return .cancel }
                    return .recreate
                }
                expectFalse(workspace.save(pane: pane, forcingPanel: false))
                expectTrue(asked)
                expectEqual(text(a), "restored")
                expectTrue(pane.isDirty && pane.textView.string == "local")
            }
        }

        test("a same-byte replacement supersedes the former identity") {
            example { root, workspace in
                let a = root.appendingPathComponent("A.txt")
                let old = root.appendingPathComponent("old.txt")
                try Data("same".utf8).write(to: a)
                let pane = workspace.newTab(nil)
                try pane.loadDocument(from: a)
                try files.moveItem(at: a, to: old)
                try Data("same".utf8).write(to: a)
                pane.checkDisk(canAsk: false)
                expectTrue(TextFile.Identity(of: old) != TextFile.Identity(of: a))
                expectEqual(pane.fileIdentity, TextFile.Identity(of: a))
                try files.removeItem(at: a)
                try files.createSymbolicLink(at: a, withDestinationURL: old)
                replaceAll(pane, "local")
                withAutosave(true) { pane.flushAutosave(quietly: true) }
                expectEqual(text(old), "same", "must not follow a stale identity")
                expectTrue(pane.isDirty)
            }
        }

        test("opening a moved file before the watcher runs reveals its existing pane") {
            example { root, workspace in
                let a = root.appendingPathComponent("A.txt")
                let moved = root.appendingPathComponent("moved.txt")
                try Data("same".utf8).write(to: a)
                let original = workspace.newTab(nil)
                try original.loadDocument(from: a)
                try files.moveItem(at: a, to: moved)
                try files.createSymbolicLink(at: a, withDestinationURL: moved)
                workspace.open(url: moved)
                expectEqual(workspace.panes.count, 1)
                expectTrue(workspace.currentPane === original)
            }
        }

        test("emptying a line between CR and LF preserves both breaks on reopen") {
            let (original, endings) = LineEndings.normalize("a\rb\nc")
            let edited = "a\n\nc"
            let output = endings.realigned(from: original, to: edited).apply(to: edited)
            expectEqual(Data(LineEndings.normalize(output).text.utf8), Data(edited.utf8))
        }

        test("a distinct Unicode scalar sequence is a real local edit") {
            example { root, workspace in
                let a = root.appendingPathComponent("A.txt")
                try Data("old".utf8).write(to: a)
                let pane = workspace.newTab(nil)
                try pane.loadDocument(from: a)
                let local = "e\u{0301}"
                let external = "\u{00E9}"
                replaceAll(pane, local)
                expectEqual(Data(pane.storage.string.utf8), Data(local.utf8), "fixture")
                try Data(external.utf8).write(to: a)
                pane.checkDisk(canAsk: false)
                expectTrue(pane.isDirty)
                expectEqual(Data(pane.storage.string.utf8), Data(local.utf8))
                expectEqual(bytes(a), Data(external.utf8))
            }
        }
    }
}

private func secondReviewTests() {
    suite("Second review — wider cases") {

        func setUp(_ autosave: Bool = false, _ body: (URL, Script, WorkspaceViewController) -> Void) {
            let root = folder("second")
            let script = Script()
            let workspace = script.workspace(store(root.appendingPathComponent("drafts")))
            withAutosave(autosave) { body(root, script, workspace) }
            workspace.panes.forEach { $0.retire() }
            try? files.removeItem(at: root)
        }
        func put(_ text: String, _ url: URL) { try? Data(text.utf8).write(to: url, options: .atomic) }
        /// Answers with `choices` in turn, doing something just before each.
        func answer(_ workspace: WorkspaceViewController, _ choices: [(Prompt.Choice, () -> Void)]) -> () -> Int {
            var asked = 0
            workspace.dialogs.ask = { _, _ in
                defer { asked += 1 }
                guard asked < choices.count else { return .cancel }
                choices[asked].1()
                return choices[asked].0
            }
            return { asked }
        }

        test("a yes to a link covers that file as it was, by symlink or alias") {
            enum Change: CaseIterable { case none, otherTarget, otherContents }
            for isAlias in [false, true] {
                for change in Change.allCases {
                    setUp { root, _, workspace in
                        let (a, b) = (root.appendingPathComponent("A.txt"), root.appendingPathComponent("B.txt"))
                        put("A", a)
                        put("B", b)
                        let make = { isAlias ? alias(to: $0, in: root, named: "link.txt") : symlink(to: $0, in: root) }
                        let link = make(a)
                        let pane = workspace.newTab(nil)
                        type(pane, "mine")
                        workspace.dialogs.destination = { _ in link }
                        _ = answer(workspace, [(.throughLink, {
                            switch change {
                            case .none: break
                            case .otherTarget: try? files.removeItem(at: link); _ = make(b)
                            case .otherContents: put("newer", a)
                            }
                        })])
                        expectEqual(workspace.save(pane: pane, forcingPanel: true), change == .none)
                        expectEqual(text(a), change == .none ? "mine" : change == .otherContents ? "newer" : "A")
                        expectEqual(text(b), "B")
                        expectTrue(TextFile.isLink(link))
                    }
                }
            }
        }

        test("a destination that changes during another question is not written") {
            setUp { root, _, workspace in
                let (own, target) = (root.appendingPathComponent("own.txt"), root.appendingPathComponent("to.txt"))
                try? "é".data(using: .isoLatin1)!.write(to: own)
                put("theirs", target)
                workspace.open(url: own)
                let pane = workspace.currentPane!
                type(pane, "שלום")
                workspace.dialogs.destination = { _ in target }
                _ = answer(workspace, [(.convert, { put("newer", target) })])
                expectFalse(workspace.save(pane: pane, forcingPanel: true))
                expectEqual(text(target), "newer")
                _ = answer(workspace, [(.convert, {})])
                expectTrue(workspace.save(pane: pane, forcingPanel: true))
                expectEqual(text(target), "שלוםé")
            }
        }

        test("Put It Back creates, and only creates") {
            for (returned, saved) in [(nil, true), ("local", true), ("old", true), ("other", false)] as [(String?, Bool)] {
                setUp { root, _, workspace in
                    let a = root.appendingPathComponent("A.txt")
                    put("old", a)
                    workspace.open(url: a)
                    let pane = workspace.currentPane!
                    replaceAll(pane, "local")
                    try? files.removeItem(at: a)
                    let asked = answer(workspace, [(.recreate, { if let returned { put(returned, a) } })])
                    expectEqual(workspace.save(pane: pane, forcingPanel: false), saved, returned ?? "nothing")
                    expectEqual(text(a), saved ? "local" : "other")
                    expectEqual([pane.isDirty, asked() == 2], [!saved, !saved], "asked again about the new file")
                    expectEqual(pane.textView.string, "local")
                }
            }
            let taken = file("taken")
            var refused = false
            do { try TextFile.write(Data("x".utf8), format: TextFormat(), to: taken, expecting: [.absent]) }
            catch SaveProblem.changedOnDisk { refused = true } catch {}
            expectTrue(refused)
            expectEqual(text(taken), "taken")
        }

        test("Replace covers the version it was asked about") {
            setUp { root, _, workspace in
                let a = root.appendingPathComponent("A.txt")
                put("old", a)
                workspace.open(url: a)
                let pane = workspace.currentPane!
                replaceAll(pane, "local")
                put("second", a)
                let asked = answer(workspace, [(.overwrite, {}), (.overwrite, { put("third", a) })])
                expectFalse(workspace.save(pane: pane, forcingPanel: false))
                expectEqual([asked(), pane.isDirty ? 1 : 0], [3, 1])
                expectEqual(text(a), "third")
                _ = answer(workspace, [(.overwrite, {}), (.overwrite, {})])
                expectTrue(workspace.save(pane: pane, forcingPanel: false))
                expectEqual(text(a), "local")
            }
        }

        test("every small edit reads back as it was typed") {
            func all(_ pieces: [String], upTo length: Int) -> [String] {
                var (result, last) = ([""], [""])
                for _ in 0..<length {
                    last = last.flatMap { start in pieces.map { start + $0 } }
                    result += last
                }
                return result
            }
            var wrong: [String] = []
            for source in all(["a", "b", "\r", "\n", "\r\n"], upTo: 4) {
                let (original, endings) = LineEndings.normalize(source)
                for edited in all(["a", "\n"], upTo: 4) {
                    let once = endings.realigned(from: original, to: edited)
                    let written = once.apply(to: edited)
                    let twice = once.realigned(from: edited, to: edited).apply(to: edited)
                    let undone = once.realigned(from: edited, to: original).apply(to: original)
                    if !LineEndings.normalize(written).text.utf8.elementsEqual(edited.utf8)
                        || !twice.utf8.elementsEqual(written.utf8)
                        || !LineEndings.normalize(undone).text.utf8.elementsEqual(original.utf8) {
                        wrong.append("\(source.debugDescription) → \(edited.debugDescription)")
                    }
                }
            }
            expectEqual(wrong.prefix(5).joined(separator: ", "), "")
        }

        test("emptying a line leaves the other lines' terminators alone") {
            let kinds = ["\r", "\n", "\r\n"]
            for a in kinds { for b in kinds { for c in kinds {
                let (original, endings) = LineEndings.normalize("a\(a)b\(b)c\(c)d")
                let edited = "a\n\nc\nd"
                let written = endings.realigned(from: original, to: edited).apply(to: edited)
                let middle = a == "\r" && b == "\n" ? "\r\n" : b
                expectTrue(written.utf8.elementsEqual("a\(a)\(middle)c\(c)d".utf8), (a + b + c).debugDescription)
            } } }
        }

        test("a moved file has one tab, whichever way it is come across") {
            for isAlias in [false, true] {
                for checksFirst in [false, true] {
                    setUp { root, script, workspace in
                        let (a, moved) = (root.appendingPathComponent("A.txt"), root.appendingPathComponent("moved.txt"))
                        put("same", a)
                        workspace.open(url: a)
                        let pane = workspace.currentPane!
                        try? files.moveItem(at: a, to: moved)
                        _ = isAlias ? alias(to: moved, in: root, named: "A.txt")
                            : { try? files.createSymbolicLink(at: a, withDestinationURL: moved); return a }()
                        if checksFirst { pane.checkDisk(canAsk: false) }

                        let other = script.workspace(store(folder("other")))
                        let theirs = other.newTab(nil)
                        type(theirs, "theirs")
                        script.destinations = [moved]
                        expectFalse(other.save(pane: theirs, forcingPanel: true), "Save As from another window")
                        expectEqual(text(moved), "same")
                        other.open(url: moved)
                        expectEqual([other.panes.count, workspace.panes.count], [1, 1])
                        expectEqual(pane.url?.lastPathComponent, "moved.txt")
                        type(pane, "x")
                        expectNotNil(try? pane.save())
                        expectEqual(text(moved), "xsame")
                        theirs.retire()
                    }
                }
            }
        }

        test("a link to an unrelated file does not make that file this document's") {
            setUp { root, script, workspace in
                let (a, b) = (root.appendingPathComponent("A.txt"), root.appendingPathComponent("B.txt"))
                put("same", a)
                put("same", b)
                workspace.open(url: a)
                let pane = workspace.currentPane!
                try? files.removeItem(at: a)
                try? files.createSymbolicLink(at: a, withDestinationURL: b)
                workspace.open(url: b)
                expectEqual(workspace.panes.count, 2)
                expectEqual(pane.url?.lastPathComponent, "A.txt")
            }
        }

        test("after a same-byte replacement the new file can be followed") {
            setUp { root, _, workspace in
                let (a, moved) = (root.appendingPathComponent("A.txt"), root.appendingPathComponent("moved.txt"))
                put("same", a)
                workspace.open(url: a)
                let pane = workspace.currentPane!
                put("same", a)
                pane.checkDisk()
                try? files.moveItem(at: a, to: moved)
                workspace.open(url: moved)
                expectTrue(workspace.panes == [pane])
                expectEqual(pane.url?.lastPathComponent, "moved.txt")
            }
        }

        test("a different file without permission is picked up once it has it") {
            for edited in [false, true] {
                for removedFirst in [false, true] {
                    setUp { root, _, workspace in
                        let (a, new) = (root.appendingPathComponent("A.txt"), root.appendingPathComponent("new.txt"))
                        put("old", a)
                        workspace.open(url: a)
                        let pane = workspace.currentPane!
                        if edited { type(pane, "x") }
                        put("new", new)
                        chmod(new.path, 0)
                        if removedFirst {
                            try? files.removeItem(at: a)
                            wait { pane.fileState == .missing }
                        }
                        rename(new.path, a.path)
                        wait { pane.fileState == .unreadable }
                        expectEqual(pane.fileState, .unreadable)
                        chmod(a.path, 0o600)
                        wait { pane.fileState == .present }
                        expectEqual(pane.fileState, .present)
                        expectEqual(pane.textView.string, edited ? "xold" : "new")
                        expectEqual(pane.isDirty, edited)
                    }
                }
            }
        }

        test("a file that grows very large is loaded only on a yes, asked once") {
            setUp { root, script, workspace in
                let a = root.appendingPathComponent("A.txt")
                put("small", a)
                workspace.open(url: a)
                let pane = workspace.currentPane!
                put(String(repeating: "a", count: TextFile.largeLine + 1), a)
                pane.checkDisk()
                pane.checkDisk()
                expectEqual([script.asked.count, pane.storage.length], [1, 5])
                expectEqual(pane.fileState, .tooLarge)
                put("b", a)
                truncate(a.path, off_t(TextFile.largeSize + 1))
                pane.checkDisk()
                pane.checkDisk()
                expectEqual([script.asked.count, pane.storage.length], [2, 5])
                put("small again", a)
                pane.checkDisk()
                expectEqual(pane.textView.string, "small again")
                script.answers = [.open]
                put(String(repeating: "b", count: TextFile.largeLine + 1), a)
                pane.checkDisk()
                expectEqual(pane.storage.length, TextFile.largeLine + 1)
                expectEqual(pane.fileState, .present)
            }
        }
    }
}

func saveSafetyTests() {
    secondReviewTests()
    review0c717f2Tests()
    draftSafetyTests()
    conflictTests()
    fidelityTests()
    admissionTests()
    linkTests()
    disappearanceTests()
    workspaceTests()
}
