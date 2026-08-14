import Foundation

/// On-disk home for documents the user has never saved.
///
/// An untitled tab is mirrored here a couple of seconds after each edit, so
/// quitting Jot — or losing it to a crash — costs nothing: the drafts come back
/// as untitled tabs on the next launch, still marked unsaved. Text and metadata
/// live in separate files so the text stays a plain, readable `.txt`; if Jot
/// ever fails to restore a draft the user can still open the folder and find
/// their words.
final class DraftStore {

    static let shared = DraftStore(directory: DraftStore.defaultDirectory)

    struct Draft {
        var id: UUID
        var text: String
        var languageID: String
        var direction: Int
        /// When the tab was first opened, not when it was last written — it is
        /// what puts restored tabs back in the order they were created.
        var createdAt: TimeInterval
    }

    let directory: URL
    private let fileManager = FileManager.default

    init(directory: URL) {
        self.directory = directory
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("Jot", isDirectory: true)
                   .appendingPathComponent("Drafts", isDirectory: true)
    }

    // MARK: - Paths

    private func textURL(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("txt")
    }

    private func metadataURL(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    // MARK: - Reading and writing

    func write(_ draft: Draft) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try draft.text.write(to: textURL(for: draft.id), atomically: true, encoding: .utf8)
        let metadata: [String: Any] = [
            "language": draft.languageID,
            "direction": draft.direction,
            "createdAt": draft.createdAt
        ]
        let data = try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys])
        try data.write(to: metadataURL(for: draft.id), options: .atomic)
    }

    func remove(id: UUID) {
        try? fileManager.removeItem(at: textURL(for: id))
        try? fileManager.removeItem(at: metadataURL(for: id))
    }

    /// Every stored draft, oldest first. Metadata is best-effort: a draft whose
    /// sidecar is missing or unreadable still comes back, just as plain text.
    func loadAll() -> [Draft] {
        let entries = (try? fileManager.contentsOfDirectory(at: directory,
                                                            includingPropertiesForKeys: nil)) ?? []
        var drafts: [Draft] = []
        for url in entries where url.pathExtension == "txt" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            // An empty draft holds nothing worth restoring; sweep up the
            // leftovers rather than reopening a blank tab for each one.
            guard !text.isEmpty else {
                remove(id: id)
                continue
            }
            let metadata = (try? Data(contentsOf: metadataURL(for: id)))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
            drafts.append(Draft(id: id,
                                text: text,
                                languageID: metadata["language"] as? String ?? "plain",
                                direction: metadata["direction"] as? Int ?? DirectionMode.auto.rawValue,
                                createdAt: metadata["createdAt"] as? TimeInterval ?? 0))
        }
        return drafts.sorted { $0.createdAt < $1.createdAt }
    }
}
