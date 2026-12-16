import SwiftUI
import Testing
@testable import Meter

@Test(.enabled(if: ProcessInfo.processInfo.environment["METER_CHECK_CLIENTS"] == "1"))
@MainActor func installedClientsWithEmptyProfiles() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    for provider in Provider.allCases {
        let profile = try ClientProfile(provider: provider, root: root)
        let client: any AccountClient
        if provider == .claude { client = ClaudeClient(profile) }
        else { client = try CodexClient(profile, signingIn: false) }
        defer { client.close() }
        do {
            _ = try await client.account()
            Issue.record("Expected an empty \(provider.rawValue) profile.")
            return
        } catch ClientError.signedOut {}
        if provider == .claude {
            do {
                _ = try await client.limits()
                Issue.record("Expected first-run Claude Code setup.")
            } catch ClientError.setup {}
        } else {
            let login = try CodexClient(profile, signingIn: true)
            defer { login.close() }
            var ready = false
            do {
                try await login.signIn { page in
                    ready = page.url.host == "auth.openai.com"
                    throw CancellationError()
                }
            } catch is CancellationError {}
            #expect(ready)
        }
    }
}

@MainActor
private final class SampleClient: AccountClient {
    var provider: Provider
    var didClose = false
    var signedOut = false
    var pause = false
    var failure: ClientError?

    init(_ provider: Provider) { self.provider = provider }
    func signIn(show: (SignInPage) throws -> Void) async throws {
        if pause { try await Task.sleep(for: .seconds(30)) }
    }
    func account() async throws -> Account {
        if let failure { throw failure }
        return Account(email: "demo@example.com", plan: provider == .claude ? "Max 20×" : "Pro")
    }
    func limits() async throws -> [Limit] {
        let claude = provider == .claude
        return [
            Limit(.session, remaining: claude ? 38 : 84, reset: Date.now.addingTimeInterval(claude ? 8040 : 14880)),
            Limit(.weekly, remaining: claude ? 72 : 56, reset: Date.now.addingTimeInterval(claude ? 280800 : 439200))
        ]
    }
    func signOut() async throws { signedOut = true }
    func close() { didClose = true }
}

@Test @MainActor func connectionLifecycle() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let mock = SampleClient(.chatGPT)
    let store = MeterStore(defaults: defaults) { _, _ in mock }
    mock.pause = true
    let login = store.perform(.signIn, for: .chatGPT)
    await Task.yield()
    store.cancel(.chatGPT)
    await login.value
    #expect(store.connected.isEmpty)
    #expect(store[.chatGPT].action == nil)
    mock.pause = false
    await store.perform(.signIn, for: .chatGPT).value
    #expect(store.balance(at: .now) == 84)
    #expect(mock.didClose)
    #expect(MeterStore(defaults: defaults).visible == [.chatGPT])
    mock.failure = .unavailable
    await store.perform(.refresh, for: .chatGPT).value
    #expect(store.balance(at: .now) == 84)
    #expect(store[.chatGPT].issue == .unavailable)
    mock.failure = .signedOut
    await store.perform(.refresh, for: .chatGPT).value
    #expect(store.balance(at: .now) == nil)
    await store.perform(.disconnect, for: .chatGPT).value
    #expect(mock.signedOut)
    #expect(MeterStore(defaults: defaults).visible.isEmpty)
}

@Test @MainActor func clientsHandleOfficialCommands() async throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let executable = dir.appending(path: "fake")
    let script = #"""
    #!/bin/sh
    case "$1" in
      auth)
        case "$2" in
          status) echo '{"loggedIn":true,"subscriptionType":"max"}';;
          login|logout) test -n "$CLAUDE_CONFIG_DIR";;
          *) exit 1;;
        esac;;
      /usage)
        test -t 1 || exit 1
        printf 'Current session\n24%% used\nCurrent week (all models)\n63%% used\n'
        ;;
      app-server)
        test -n "$CODEX_HOME" || exit 1
        while read -r line; do
          case "$line" in
            *initialized*) continue;;
            *initialize*) echo '{"id":1,"result":{}}';;
            *account/login/start*)
              echo '{"id":2,"result":{"loginId":"demo","authUrl":"https://auth.openai.com/oauth/authorize"}}'
              echo '{"method":"account/login/completed","params":{"loginId":"demo","success":true}}';;
            *account/read*) echo '{"id":3,"result":{"account":{"type":"chatgpt","planType":"plus"}}}';;
            *rateLimits*) echo '{"id":4,"result":{"rateLimits":{"primary":{"usedPercent":17},"secondary":{"usedPercent":21}}}}';;
            *logout*) echo '{"id":5,"result":{}}';;
            *) exit 1;;
          esac
        done;;
    esac
    """#
    try script.write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
    for provider in Provider.allCases {
        let profile = try ClientProfile(provider: provider, root: dir, executable: executable)
        let client: any AccountClient
        if provider == .claude { client = ClaudeClient(profile) }
        else { client = try CodexClient(profile, signingIn: true) }
        defer { client.close() }
        var shown = false
        try await client.signIn { page in shown = page.url.host == "auth.openai.com" }
        #expect(shown == (provider == .chatGPT))
        let account = try await client.account()
        #expect(account.plan == (provider == .claude ? "Max" : "Plus"))
        let limits = try await client.limits()
        #expect(limits.map(\.remaining) == (provider == .claude ? [76, 37] : [83, 79]))
        try await client.signOut()
    }
}

@Test @MainActor func panelLayout() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = MeterStore(defaults: defaults) { provider, _ in SampleClient(provider) }
    for provider in Provider.allCases {
        await store.perform(.signIn, for: provider).value
    }
    #expect(store.balance(at: .now) == 38)
    for scheme in [ColorScheme.light, .dark] {
        let panel = MeterPanel(store: store)
            .background(scheme == .dark ? Color(white: 0.13) : Color(white: 0.96))
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: panel)
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        #expect(image.size.width == 294)
        #expect(abs(image.size.height - 222) <= 2)
        if let output = ProcessInfo.processInfo.environment["METER_RENDER_DIR"] {
            let tiff = try #require(image.tiffRepresentation)
            let bitmap = try #require(NSBitmapImageRep(data: tiff))
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(filePath: output).appending(path: "\(scheme).png"))
        }
    }
}
