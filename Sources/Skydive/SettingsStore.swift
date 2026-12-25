import Core
import Foundation

enum SettingsStore {
    private static let key = "settings"
    /// Claude comes first for now. Nothing goes out until the person adds a key.
    private static var firstSettings: AppSettings {
        var settings = AppSettings()
        settings.mode = .claude
        return settings
    }

    static func load() -> AppSettings {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) } ?? firstSettings
    }

    static func save(_ settings: AppSettings) {
        UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: key)
    }
}
