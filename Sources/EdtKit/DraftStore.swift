import Foundation

/// On-disk home for documents the user has never saved.
///
/// An untitled tab is mirrored here a couple of seconds after each edit, and on
/// quitting: the drafts come back as untitled tabs on the next launch, still
/// marked unsaved. A crash can cost whatever was typed since the last write. Text and metadata
/// live in separate files so the text stays a plain, readable `.txt`; if Edt
/// ever fails to restore a draft the user can still open the folder and find
/// their words.
final class DraftStore {

    /// Replaced by the test runner, so that no test can reach the user's drafts.
    static var shared = DraftStore(directory: DraftStore.defaultDirectory)

    struct Draft {
        /// The name of its files, without an extension: when the document was
        /// started. Those from before Edt 1.11 have a UUID instead.
        var id: String
        var text: String
        var languageID: String
        var direction: Int
        /// When the tab was first opened, not when it was last written — it is
        /// what puts restored tabs back in the order they were created.
        var createdAt: TimeInterval
    }

    let directory: URL
    private let fileManager = FileManager.default

    /// Injectable so tests do not fill the user's real Trash.
    var moveToTrash: (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }

    private let defaults: UserDefaults
    private static let retiredKey = "retiredDrafts"

    init(directory: URL, defaults: UserDefaults = .standard) {
        self.directory = directory
        self.defaults = defaults
    }

    /// The folder keeps the name it has always had, like the bundle identifier:
    /// renaming either would leave existing drafts and settings behind.
    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base.appendingPathComponent("Jot", isDirectory: true)
                   .appendingPathComponent("Drafts", isDirectory: true)
    }

    // MARK: - Names

    /// Names given out but perhaps not written yet.
    private var reservedNames: Set<String> = []

    private static let nameFormat: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return format
    }()

    /// A date and time, as in `2026-12-25 14.03.22`, numbered if several
    /// documents were started in the same second.
    func newName(for date: Date) -> String {
        let base = Self.nameFormat.string(from: date)
        let retired = retiredIDs
        var name = base
        var suffix = 2
        while reservedNames.contains(name) || retired.contains(name)
                || fileManager.fileExists(atPath: textURL(for: name).path) {
            name = "\(base) \(suffix)"
            suffix += 1
        }
        reservedNames.insert(name)
        return name
    }

    private static func isDraftName(_ name: String) -> Bool {
        UUID(uuidString: name) != nil || name.range(
            of: #"^\d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d( \d+)?$"#, options: .regularExpression) != nil
    }

    // MARK: - Paths

    private func textURL(for id: String) -> URL {
        directory.appendingPathComponent(id).appendingPathExtension("txt")
    }

    private func metadataURL(for id: String) -> URL {
        directory.appendingPathComponent(id).appendingPathExtension("json")
    }

    // MARK: - Reading and writing

    /// Throws only if the text did not reach the disk. Returns false if the text
    /// did but its metadata did not: the words are safe, and what would be lost
    /// is the language and direction they were shown in.
    @discardableResult
    func write(_ draft: Draft) throws -> Bool {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try draft.text.write(to: textURL(for: draft.id), atomically: true, encoding: .utf8)
        let metadata: [String: Any] = [
            "language": draft.languageID,
            "direction": draft.direction,
            "createdAt": draft.createdAt
        ]
        do {
            let data = try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys])
            try data.write(to: metadataURL(for: draft.id), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// A draft that cannot be removed is remembered as retired, so that text the
    /// user has saved or thrown away does not come back on the next launch.
    func remove(id: String) {
        try? fileManager.removeItem(at: metadataURL(for: id))
        var retired = retiredIDs
        if deleteText(of: id) {
            guard retired.remove(id) != nil else { return }
        } else {
            retired.insert(id)
        }
        retiredIDs = retired
    }

    private var retiredIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.retiredKey) ?? []) }
        set {
            defaults.set(newValue.isEmpty ? nil : newValue.sorted(), forKey: Self.retiredKey)
        }
    }

    private func deleteText(of id: String) -> Bool {
        do {
            try fileManager.removeItem(at: textURL(for: id))
            return true
        } catch CocoaError.fileNoSuchFile {
            return true
        } catch {
            return false
        }
    }

    /// Puts a discarded document in the Trash as a plain `.txt` named after its
    /// opening line — a UUID would be no help to someone looking for it there.
    /// Throws, with any stored draft left alone, if it could not be moved.
    func trash(text: String, id: String?) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = DraftStore.fileName(for: text)
        var url = directory.appendingPathComponent("\(name).txt")
        var suffix = 2
        while fileManager.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(name) \(suffix).txt")
            suffix += 1
        }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            try moveToTrash(url)
        } catch {
            try? fileManager.removeItem(at: url)
            throw error
        }
        if let id { remove(id: id) }
    }

    /// The first line with anything on it, made safe to use as a file name.
    static func fileName(for text: String) -> String {
        // Bounded: a pasted buffer can be a single enormous line.
        let head = text.drop(while: \.isWhitespace).prefix(40).prefix(while: { !$0.isNewline })
        let unsafe = CharacterSet(charactersIn: "/:").union(.controlCharacters)
        let name = head.components(separatedBy: unsafe).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".-")))
        return name.isEmpty ? "Untitled" : name
    }

    /// Every stored draft, oldest first. Metadata is best-effort: a draft whose
    /// sidecar is missing or unreadable still comes back, just as plain text.
    func loadAll() -> [Draft] {
        let entries = (try? fileManager.contentsOfDirectory(at: directory,
                                                            includingPropertiesForKeys: nil)) ?? []
        // Another go at whatever could not be removed before.
        let retired = retiredIDs
        retired.forEach(remove)

        var drafts: [Draft] = []
        for url in entries where url.pathExtension == "txt" {
            let id = url.deletingPathExtension().lastPathComponent
            guard Self.isDraftName(id), !retired.contains(id),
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
        return drafts.sorted {
            ($0.createdAt, $0.id) < ($1.createdAt, $1.id)
        }
    }
}
