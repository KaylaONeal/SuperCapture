import Combine
import Foundation
import SuperCaptureCore

@MainActor
public final class PreferencesStore: ObservableObject {
    @Published public var preferences: AppPreferences {
        didSet {
            let reachable = preferences.trayMouseBindings.ensuringMenuReachable
            if preferences.trayMouseBindings != reachable {
                preferences.trayMouseBindings = reachable
                return
            }
            persist()
        }
    }

    private let defaultsKey = "io.github.kaylaoneal.SuperCapture.preferences.v1"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: defaultsKey),
           var decoded = try? JSONDecoder().decode(AppPreferences.self, from: data) {
            decoded.trayMouseBindings = decoded.trayMouseBindings.ensuringMenuReachable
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
