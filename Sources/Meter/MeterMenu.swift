import SwiftUI

@MainActor
final class MeterMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "Meter")
    private let store: MeterStore
    private let showSettings: () -> Void

    init(store: MeterStore, showSettings: @escaping () -> Void) {
        self.store = store
        self.showSettings = showSettings
        super.init()
        menu.delegate = self
        menuNeedsUpdate(menu)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if !store.connected.isEmpty {
            let readings = NSMenuItem()
            let view = NSHostingView(rootView: MeterPanel(store: store))
            view.setFrameSize(view.fittingSize)
            readings.view = view
            menu.addItem(readings)
            menu.addItem(.separator())
        }

        for provider in Provider.allCases {
            let state = store[provider]
            let signedOut = state.issue == .signedOut
            guard !store.connected.contains(provider) || signedOut else { continue }
            let title = if state.action == .signIn {
                "Cancel \(provider.rawValue) Sign-In"
            } else {
                "\(signedOut ? "Reconnect" : "Connect") \(provider.rawValue)…"
            }
            let item = command(title, #selector(connect(_:)))
            item.image = ProviderMark(provider: provider).image
            item.preferredImageVisibility = .visible
            item.representedObject = provider.rawValue
        }
        if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
        command("Settings…", #selector(settings), key: ",")
        command("Quit Meter", #selector(quit), key: "q")
    }

    @discardableResult
    private func command(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func connect(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String, let provider = Provider(rawValue: name) else { return }
        if store[provider].action == .signIn {
            store.cancel(provider)
        } else {
            store.perform(.signIn, for: provider)
            showSettings()
        }
    }

    @objc private func settings() { showSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}
