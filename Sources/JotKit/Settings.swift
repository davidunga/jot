import AppKit

extension Notification.Name {
    static let jotSettingsChanged = Notification.Name("JotSettingsChanged")
}

enum ThemePreference: String, CaseIterable {
    case system
    case dark
    case light

    var name: String {
        switch self {
        case .system: return "System"
        case .dark: return "Dark"
        case .light: return "Light"
        }
    }
}

/// Small persisted preference store. Anything that changes appearance posts a
/// single notification and every open pane re-reads it.
final class Settings {

    static let shared = Settings()
    static let defaultFontSize: CGFloat = 13

    private let defaults = UserDefaults.standard

    private init() {
        defaults.register(defaults: [
            "fontSize": Double(Self.defaultFontSize),
            "theme": ThemePreference.system.rawValue,
            "wrapsLines": false,
            "showsLineNumbers": true,
            "showsStatusBar": true,
            "tabWidth": 2,
            "insertsSpaces": false,
            "showsInvisibleMarks": true,
            "autosaves": true
        ])
    }

    /// Whether an edited file is written back to disk on its own. Off, saving a
    /// file is manual again — but untitled documents are still mirrored into
    /// the draft store either way, so nothing is ever lost by quitting.
    var autosaves: Bool {
        get { defaults.bool(forKey: "autosaves") }
        set { defaults.set(newValue, forKey: "autosaves"); changed() }
    }

    /// Whether a change made to a file by another program wins over unsaved
    /// edits here without asking.
    var acceptsExternalChanges: Bool {
        get { defaults.bool(forKey: "acceptsExternalChanges") }
        set { defaults.set(newValue, forKey: "acceptsExternalChanges"); changed() }
    }

    var fontSize: CGFloat {
        get { CGFloat(defaults.double(forKey: "fontSize")) }
        set { defaults.set(Double(min(max(newValue, 8), 48)), forKey: "fontSize"); changed() }
    }

    var themePreference: ThemePreference {
        get { ThemePreference(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system }
        set { defaults.set(newValue.rawValue, forKey: "theme"); changed() }
    }

    var wrapsLines: Bool {
        get { defaults.bool(forKey: "wrapsLines") }
        set { defaults.set(newValue, forKey: "wrapsLines"); changed() }
    }

    var showsLineNumbers: Bool {
        get { defaults.bool(forKey: "showsLineNumbers") }
        set { defaults.set(newValue, forKey: "showsLineNumbers"); changed() }
    }

    var showsStatusBar: Bool {
        get { defaults.bool(forKey: "showsStatusBar") }
        set { defaults.set(newValue, forKey: "showsStatusBar"); changed() }
    }

    var tabWidth: Int {
        get { max(1, defaults.integer(forKey: "tabWidth")) }
        set { defaults.set(min(max(newValue, 1), 16), forKey: "tabWidth"); changed() }
    }

    var insertsSpaces: Bool {
        get { defaults.bool(forKey: "insertsSpaces") }
        set { defaults.set(newValue, forKey: "insertsSpaces"); changed() }
    }

    var showsInvisibleMarks: Bool {
        get { defaults.bool(forKey: "showsInvisibleMarks") }
        set { defaults.set(newValue, forKey: "showsInvisibleMarks"); changed() }
    }

    /// Resolved against the current system appearance.
    func theme(for appearance: NSAppearance?) -> Theme {
        switch themePreference {
        case .dark: return .dark
        case .light: return .light
        case .system:
            let match = appearance?.bestMatch(from: [.aqua, .darkAqua]) ?? .aqua
            return match == .darkAqua ? .dark : .light
        }
    }

    private func changed() {
        NotificationCenter.default.post(name: .jotSettingsChanged, object: self)
    }
}

enum EditorFont {
    /// A monospaced face with an explicit fallback chain. SF Mono carries no
    /// Hebrew or Arabic glyphs, and left to its own devices CoreText will
    /// substitute a proportional system face — which shreds the column grid
    /// the moment a file mixes scripts. Naming monospaced fallbacks that *do*
    /// cover those scripts keeps RTL text on the same rhythm as the code.
    static func monospaced(size: CGFloat) -> NSFont {
        let base = NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        let fallbackNames = ["Menlo", "Courier New", "Arial Hebrew", "Geeza Pro", "Al Bayan", "Apple Symbols"]
        let descriptors = fallbackNames.map { NSFontDescriptor(fontAttributes: [.name: $0]) }
        let descriptor = base.fontDescriptor.addingAttributes([.cascadeList: descriptors])
        return NSFont(descriptor: descriptor, size: size) ?? base
    }
}
