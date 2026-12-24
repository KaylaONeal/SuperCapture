import AppKit
import SuperCaptureCore

@MainActor
public final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let onTrayAction: (TrayClickAction) -> Void
    private let bindingsProvider: () -> TrayMouseBindings
    private let menuBuilder: () -> NSMenu

    public init(
        bindingsProvider: @escaping () -> TrayMouseBindings,
        menuBuilder: @escaping () -> NSMenu,
        onTrayAction: @escaping (TrayClickAction) -> Void
    ) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.bindingsProvider = bindingsProvider
        self.menuBuilder = menuBuilder
        self.onTrayAction = onTrayAction
        super.init()

        if let button = statusItem.button {
            let symbol = NSImage(
                systemSymbolName: "viewfinder",
                accessibilityDescription: "SuperCapture"
            )
            symbol?.isTemplate = true
            button.image = symbol
            button.toolTip = "SuperCapture"
            button.target = self
            button.action = #selector(handleStatusButtonClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp, .otherMouseUp])
        }
    }

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let bindings = bindingsProvider()
        let action: TrayClickAction

        switch event?.type {
        case .rightMouseUp:
            action = bindings.rightClick
        case .otherMouseUp:
            action = bindings.middleClick
        default:
            if event?.modifierFlags.contains(.option) == true {
                action = bindings.optionLeftClick
            } else {
                action = bindings.leftClick
            }
        }

        if action == .openMenu {
            showMenu(from: sender)
        } else {
            onTrayAction(action)
        }
    }

    public func showMenu(from button: NSStatusBarButton? = nil) {
        let menu = menuBuilder()
        statusItem.menu = menu
        (button ?? statusItem.button)?.performClick(nil)
        statusItem.menu = nil
    }
}
