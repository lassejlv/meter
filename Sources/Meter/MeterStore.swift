import AppKit
import Observation

struct Connection {
    enum Action { case signIn, refresh, disconnect }

    var account: Account?
    var limits: [Limit] = []
    var updated: Date?
    var action: Action?
    var issue: ClientError?
    var page: SignInPage?

    func validLimits(at date: Date) -> [Limit] {
        guard let updated, date.timeIntervalSince(updated) < 600 else { return [] }
        return limits.filter { ($0.reset ?? .distantFuture) > date }
    }
}

@MainActor
@Observable
final class MeterStore {
    typealias Factory = @MainActor (Provider, Bool) throws -> any AccountClient
    private let factory: Factory
    private let defaults: UserDefaults
    private var connections: [Provider: Connection] = [:]
    private(set) var connected: Set<Provider>
    private(set) var tick = Date.now
    private var jobs: [Provider: Task<Void, Never>] = [:]
    private var clients: [Provider: any AccountClient] = [:]
    private var timer: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, factory: @escaping Factory = MeterStore.makeClient) {
        self.factory = factory
        self.defaults = defaults
        connected = Set((defaults.stringArray(forKey: "providers") ?? []).compactMap(Provider.init(rawValue:)))
    }

    private static func makeClient(_ provider: Provider, signingIn: Bool) throws -> any AccountClient {
        let root = URL.applicationSupportDirectory.appending(path: "dev.lasse.Meter", directoryHint: .isDirectory)
        let profile = try ClientProfile(provider: provider, root: root)
        switch provider {
        case .chatGPT: return try CodexClient(profile, signingIn: signingIn)
        case .claude: return ClaudeClient(profile)
        }
    }

    func start() {
        guard timer == nil else { return }
        refresh()
        timer = Task { [weak self] in
            var lastCheck = Date.now
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard let self else { return }
                tick = .now
                if tick.timeIntervalSince(lastCheck) >= 300 {
                    refresh(automatic: true)
                    lastCheck = tick
                }
            }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        for job in jobs.values { job.cancel() }
        for client in clients.values { client.close() }
    }

    subscript(_ provider: Provider) -> Connection { connections[provider] ?? Connection() }

    var visible: [Provider] {
        Provider.allCases.filter(connected.contains)
    }

    func balance(at now: Date) -> Int? {
        let limits = visible.flatMap { self[$0].validLimits(at: now) }
        let sessions = limits.filter { $0.period == .session }
        return (sessions.isEmpty ? limits : sessions).map(\.remaining).min()
    }

    func refresh(automatic: Bool = false) {
        for provider in visible where self[provider].issue != .signedOut {
            if automatic, self[provider].issue == .setup { continue }
            perform(.refresh, for: provider)
        }
    }

    func cancel(_ provider: Provider) {
        jobs[provider]?.cancel()
    }

    @discardableResult
    func perform(_ action: Connection.Action, for provider: Provider) -> Task<Void, Never> {
        if let running = jobs[provider] { return running }
        connections[provider, default: Connection()].action = action
        connections[provider]?.issue = nil
        let job = Task {
            defer {
                clients.removeValue(forKey: provider)?.close()
                connections[provider]?.page = nil
                connections[provider]?.action = nil
                jobs[provider] = nil
            }
            do {
                try Task.checkCancellation()
                let client = try factory(provider, action == .signIn)
                clients[provider] = client
                if action == .disconnect {
                    try await client.signOut()
                    connected.remove(provider)
                    connections[provider] = nil
                    save()
                    return
                }
                if action == .signIn {
                    try await client.signIn { page in
                        try Task.checkCancellation()
                        connections[provider]?.page = page
                        guard NSWorkspace.shared.open(page.url) else { throw ClientError.browser }
                    }
                    try Task.checkCancellation()
                    connections[provider] = Connection(action: .refresh)
                    connected.insert(provider)
                    save()
                }
                let account = try await client.account()
                try Task.checkCancellation()
                if account != connections[provider]?.account { connections[provider]?.limits = [] }
                connections[provider]?.account = account
                let limits = try await client.limits()
                try Task.checkCancellation()
                tick = .now
                connections[provider]?.limits = limits
                connections[provider]?.updated = tick
            } catch {
                guard !Task.isCancelled else { return }
                let issue = error as? ClientError ?? .unavailable
                if issue == .signedOut { connections[provider] = Connection() }
                connections[provider]?.issue = issue
            }
        }
        jobs[provider] = job
        return job
    }

    private func save() {
        defaults.set(visible.map(\.rawValue), forKey: "providers")
    }
}
