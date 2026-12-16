import AppKit
import Testing
@testable import Meter

@MainActor
private final class MenuClient: AccountClient {
    func signIn(show: (SignInPage) throws -> Void) async throws {}
    func account() async throws -> Account { Account(email: nil, plan: "Pro") }
    func limits() async throws -> [Limit] { [Limit(.session, remaining: 65)] }
    func signOut() async throws {}
    func close() {}
}

@Test @MainActor func nativeMenuCommands() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = MeterStore(defaults: defaults) { _, _ in MenuClient() }
    var opened = 0
    let commands = MeterMenu(store: store) { opened += 1 }
    let menu = commands.menu
    menu.update()
    try #require(menu.items.map(\.title) == ["Connect Claude…", "Connect ChatGPT…", "", "Settings…", "Quit Meter"])
    #expect(menu.items.allSatisfy { $0.view == nil })
    #expect(menu.items.prefix(2).allSatisfy { $0.image != nil && $0.isEnabled })
    #expect(menu.items[3].keyEquivalent == ",")
    #expect(menu.items[4].keyEquivalent == "q")
    if let directory = ProcessInfo.processInfo.environment["METER_MENU_RENDER_DIR"] {
        let timer = Timer(timeInterval: 0.35, repeats: false) { _ in
            MainActor.assumeIsolated {
                defer { commands.menu.cancelTracking() }
                guard let view = NSApp.windows.first(where: {
                    $0.isVisible && $0.level.rawValue >= NSWindow.Level.popUpMenu.rawValue
                })?.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
                else { return }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(
                    to: URL(filePath: directory).appending(path: "Connect.png"))
            }
        }
        NSApp.setActivationPolicy(.accessory)
        RunLoop.main.add(timer, forMode: .eventTracking)
        menu.popUp(positioning: nil, at: NSPoint(x: 150, y: 280), in: nil)
        timer.invalidate()
    }
    menu.performActionForItem(at: 1)
    #expect(opened == 1)
    #expect(store[.chatGPT].action == .signIn)
    #expect(store[.claude].action == nil)
    await store.perform(.signIn, for: .chatGPT).value
    menu.delegate?.menuNeedsUpdate?(menu)
    menu.update()
    #expect(menu.items.first?.view?.frame.width == 294)
    #expect(menu.item(withTitle: "Connect ChatGPT…") == nil)
    #expect(menu.item(withTitle: "Connect Claude…") != nil)
    await store.perform(.signIn, for: .claude).value
    menu.delegate?.menuNeedsUpdate?(menu)
    menu.update()
    try #require(menu.items.count == 4)
    #expect(menu.items[1].isSeparatorItem)
    menu.performActionForItem(at: 2)
    #expect(opened == 2)
}
