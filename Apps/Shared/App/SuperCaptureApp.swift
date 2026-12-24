import AppKit
import Foundation
import SuperCaptureCore

@main
@MainActor
final class SuperCaptureAppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: AppCoordinator?

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = SuperCaptureAppDelegate()
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let provider = PlatformProviderFactory.makeProvider()
        let coordinator = AppCoordinator(capabilityProvider: provider)
        self.coordinator = coordinator

        if CommandLine.arguments.contains("--self-test") {
            Task { @MainActor in
                let exitCode = await coordinator.runSelfTest()
                exit(exitCode)
            }
            return
        }

        coordinator.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.shutdown()
    }
}
