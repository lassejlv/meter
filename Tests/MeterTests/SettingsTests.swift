import AppKit
import ScreenCaptureKit
import Testing
@testable import Meter

@Test @MainActor func settingsWindowLayout() async throws {
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let window = MeterApp.settingsWindow(store: MeterStore(defaults: defaults))
    defer { window.close() }
    #expect(window.contentView != nil)
    window.layoutIfNeeded()
    #expect(window.toolbarStyle == .unified)
    #expect(window.titlebarSeparatorStyle == .none)
    #expect(window.frame.width == 416)
    #expect(window.contentLayoutRect.height >= 155)
    guard let path = ProcessInfo.processInfo.environment["METER_SETTINGS_RENDER_DIR"] else { return }
    NSApp.setActivationPolicy(.accessory)
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
    let available = try await SCShareableContent.currentProcess
    let ownWindow = try #require(available.windows.first { $0.windowID == window.windowNumber })
    let filter = SCContentFilter(desktopIndependentWindow: ownWindow)
    let config = SCStreamConfiguration()
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    config.width = Int(window.frame.width * window.backingScaleFactor)
    config.height = Int(window.frame.height * window.backingScaleFactor)
    for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        window.appearance = NSAppearance(named: appearance)
        try await Task.sleep(for: .milliseconds(400))
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let bitmap = NSBitmapImageRep(cgImage: image)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: URL(filePath: path).appending(path: "settings-\(name).png"))
    }
}
