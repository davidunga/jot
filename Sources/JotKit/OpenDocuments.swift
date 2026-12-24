import Foundation

/// Every pane showing a file, across all windows, so that no file is ever open
/// for editing twice.
///
/// Files are compared by looking at the disk at the moment of asking. Atomic
/// saves give a file a new identity each time, ours and other programs' alike,
/// so a remembered one would soon be out of date.
final class OpenDocuments {

    static let shared = OpenDocuments()

    private let panes = NSHashTable<EditorPane>.weakObjects()

    func add(_ pane: EditorPane) { panes.add(pane) }
    func remove(_ pane: EditorPane) { panes.remove(pane) }

    func pane(showing url: URL, excluding excluded: EditorPane? = nil) -> EditorPane? {
        let others = panes.allObjects.filter { $0 !== excluded && $0.url != nil }
        if let match = others.first(where: { TextFile.isSameFile($0.url!, url) }) { return match }
        // A file renamed while open: its old path leads nowhere, and what it
        // was when last read or written is now at the new one.
        guard let identity = TextFile.Identity(of: url) else { return nil }
        return others.first {
            $0.fileIdentity == identity && TextFile.Identity(of: $0.url!) == nil
        }
    }
}
