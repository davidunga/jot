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

func saveSafetyTests() {
    draftSafetyTests()
    conflictTests()
    fidelityTests()
}
