import SwiftUI

@main
@MainActor
final class MeterApp: NSObject, NSApplicationDelegate {
    private let store = MeterStore()
    private var statusItem: NSStatusItem?
    private var menu: MeterMenu?
    private var settings: NSWindow?

    static func main() {
        let app = NSApplication.shared
        let delegate = MeterApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let commands = MeterMenu(store: store) { [weak self] in self?.showSettings() }
        item.menu = commands.menu
        statusItem = item
        menu = commands
        updateIcon()
        store.start()
    }

    private func updateIcon() {
        let balance = withObservationTracking {
            store.balance(at: store.tick)
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateIcon() }
        }
        guard let button = statusItem?.button else { return }
        button.image = balance.map(Self.icon) ?? NSImage(systemSymbolName: "gauge.with.dots.needle.50percent",
                                                        accessibilityDescription: "Meter")
        button.title = balance.map { "\($0)%" } ?? ""
        button.imagePosition = balance == nil ? .imageOnly : .imageLeading
        button.setAccessibilityLabel(balance.map { "Meter, \($0)% left" } ?? "Meter")
    }

    private func showSettings() {
        if settings == nil { settings = Self.settingsWindow(store: store) }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
    }

    static func settingsWindow(store: MeterStore) -> NSWindow {
        let controller = NSHostingController(rootView: AccountSettings(store: store))
        controller.sizingOptions = [.preferredContentSize, .minSize, .maxSize]
        let window = NSWindow(contentViewController: controller)
        window.title = "Meter Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.toolbar = NSToolbar(identifier: "MeterSettings")
        window.titlebarSeparatorStyle = .none
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.setContentSize(controller.view.fittingSize)
        window.center()
        return window
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stop()
    }

    static func icon(_ value: Int) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 20), flipped: false) { _ in
            let center = NSPoint(x: 9, y: 10)
            let circle = NSBezierPath(ovalIn: NSRect(x: 2.5, y: 3.5, width: 13, height: 13))
            circle.lineWidth = 2.7
            NSColor.black.withAlphaComponent(0.32).setStroke()
            circle.stroke()
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: 6.5, startAngle: 90,
                          endAngle: 90 - 3.6 * CGFloat(value), clockwise: true)
            arc.lineWidth = 2.7
            arc.lineCapStyle = .round
            NSColor.black.setStroke()
            if value != 0 { arc.stroke() }
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct ProviderMark: View {
    let provider: Provider
    var size: CGFloat = 16

    var image: NSImage? {
        guard let url = Bundle.module.url(forResource: provider.cli, withExtension: "svg", subdirectory: "Art"),
              let original = NSImage(contentsOf: url) else { return nil }
        let inset: CGFloat = provider == .claude ? 0 : -size / 4
        let mark = NSImage(size: NSSize(width: size, height: size), flipped: false) { bounds in
            original.draw(in: bounds.insetBy(dx: inset, dy: inset))
            return true
        }
        mark.isTemplate = provider == .chatGPT
        return mark
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
            } else {
                Image(systemName: "circle.dashed")
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct MeterPanel: View {
    let store: MeterStore

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(spacing: 0) {
                ForEach(store.visible) { provider in
                    if provider != store.visible.first { Divider() }
                    ProviderSection(provider: provider, connection: store[provider], now: context.date)
                }
            }
            .font(.system(size: 13))
            .frame(width: 266)
            .padding(.horizontal, 14)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ProviderSection: View {
    let provider: Provider
    let connection: Connection
    let now: Date

    var body: some View {
        let rows = connection.validLimits(at: now)
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ProviderMark(provider: provider)
                Text(provider.rawValue).fontWeight(.semibold)
                Spacer()
                if let plan = connection.account?.plan {
                    Text(plan).font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .frame(height: 24)
            .padding(.bottom, 6)
            ForEach(rows) { limit in
                LimitRow(limit: limit, now: now)
                    .padding(.vertical, 2)
            }
            if let issue = connection.issue {
                Text(rows.isEmpty ? issue.localizedDescription : "Showing the last reading. Refresh in Settings.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 3)
            } else if rows.isEmpty {
                Text(connection.action == nil ? "Waiting for the next update" : "Checking usage…")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 24)
            }
        }
        .padding(.vertical, 12)
    }
}

struct LimitRow: View {
    let limit: Limit
    let now: Date

    var body: some View {
        HStack(spacing: 0) {
            Text(limit.period.rawValue)
                .font(.system(size: 13))
                .frame(width: 57, alignment: .leading)
            Text(limit.countdown(at: now))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            Capsule()
                .fill(.primary.opacity(0.12))
                .frame(width: 87, height: 4)
                .overlay(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.78))
                        .frame(width: 87 * CGFloat(limit.remaining) / 100)
                }
            Text("\(limit.remaining)% left")
                .fontWeight(.medium)
                .frame(width: 60, alignment: .trailing)
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .lineLimit(1)
        .frame(height: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(limit.period.rawValue)
        .accessibilityValue("\(limit.remaining)% left")
        .accessibilityHint(limit.reset.map { "Resets \($0.formatted())" } ?? "Reset time unavailable")
        .help(limit.reset.map { "Resets \($0.formatted())" } ?? "Reset time unavailable")
    }
}
