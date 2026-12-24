import Combine
import Foundation
import SuperCaptureCore

@MainActor
public final class PreferencesStore: ObservableObject {
    @Published public var preferences: AppPreferences {
        didSet { persist() }
    }

    private let defaultsKey = "io.github.kaylaoneal.SuperCapture.preferences.v1"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(AppPreferences.self, from: data) {
            self.preferences = decoded
        } else {
            self.preferences = AppPreferences()
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(preferences) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    public func resetToDefaults() {
        preferences = AppPreferences()
    }
}
