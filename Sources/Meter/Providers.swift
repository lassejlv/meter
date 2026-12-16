import AppKit
import Foundation

struct SignInPage {
    let url: URL
    let deviceCode: String?

    init(url: URL, deviceCode: String? = nil) throws {
        guard url.scheme == "https", url.host == "auth.openai.com", url.user == nil, url.password == nil,
              url.port == nil else { throw ClientError.browser }
        self.url = url
        self.deviceCode = deviceCode
    }
}

@MainActor
protocol AccountClient {
    func signIn(show: (SignInPage) throws -> Void) async throws
    func account() async throws -> Account
    func limits() async throws -> [Limit]
    func signOut() async throws
    func close()
}

@MainActor
final class CodexClient: AccountClient {
    private let process: ClientProcess
    private var sequence = 0
    private var completion: LoginFinished?

    private struct Reply<Result: Decodable>: Decodable {
        var result: Result
    }
    private struct Envelope: Decodable {
        var id: Int?
        var method: String?
        var params: LoginFinished?
        enum CodingKeys: CodingKey { case id, method, params }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decodeIfPresent(Int.self, forKey: .id)
            method = try container.decodeIfPresent(String.self, forKey: .method)
            if method == "account/login/completed" {
                params = try container.decode(LoginFinished.self, forKey: .params)
            }
        }
    }
    private struct LoginFinished: Decodable {
        let loginId: String?
        let success: Bool
    }
    private struct LoginStart: Decodable {
        let authUrl: URL?
        let loginId: String
        let userCode: String?
        let verificationUrl: URL?
    }
    private struct Profile: Decodable {
        struct User: Decodable {
            var type: String
            var email: String?
            var planType: String?
        }
        var account: User?
    }
    private struct Empty: Decodable {}

    init(_ profile: ClientProfile, signingIn: Bool) throws {
        process = try ClientProcess(profile, ["app-server", "-c", "cli_auth_credentials_store=\"keyring\""],
                                    timeout: signingIn ? .seconds(300) : .seconds(30))
    }

    func close() { process.close() }

    private func receive() async throws -> (Int?, Data) {
        let data = try await process.line()
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        if let finished = envelope.params { completion = finished }
        return (envelope.id, data)
    }

    private func request<T: Decodable>(_ method: String, _ params: [String: Any] = [:]) async throws -> T {
        if sequence == 0 && method != "initialize" {
            let _: Empty = try await request("initialize", ["clientInfo": ["name": "meter", "version": "1.0.0"]])
            try process.write(Data("{\"method\":\"initialized\",\"params\":{}}\n".utf8))
        }
        sequence += 1
        let id = sequence
        var data = try JSONSerialization.data(withJSONObject: ["method": method, "params": params, "id": id],
                                               options: .withoutEscapingSlashes)
        data.append(10)
        try process.write(data)
        while true {
            let (replyID, reply) = try await receive()
            guard id == replyID else { continue }
            guard let response = try? JSONDecoder().decode(Reply<T>.self, from: reply) else {
                throw ClientError.unavailable
            }
            return response.result
        }
    }

    func signIn(show: (SignInPage) throws -> Void) async throws {
        let start: LoginStart
        do {
            start = try await request("account/login/start", ["type": "chatgpt"])
        } catch ClientError.unavailable {
            start = try await request("account/login/start", ["type": "chatgptDeviceCode"])
        }
        guard let url = start.authUrl ?? start.verificationUrl else { throw ClientError.login }
        try show(SignInPage(url: url, deviceCode: start.userCode))
        while completion?.loginId != start.loginId {
            _ = try await receive()
        }
        guard completion?.success == true else { throw ClientError.login }
    }

    func account() async throws -> Account {
        let profile: Profile = try await request("account/read", ["refreshToken": false])
        guard let user = profile.account, user.type == "chatgpt" else { throw ClientError.signedOut }
        return Account(email: user.email, plan: user.planType)
    }

    func limits() async throws -> [Limit] {
        let result: CodexLimits = try await request("account/rateLimits/read")
        return try result.limits()
    }

    func signOut() async throws {
        let _: Empty = try await request("account/logout")
    }
}

@MainActor
final class ClaudeClient: AccountClient {
    private let profile: ClientProfile
    private var process: ClientProcess?

    init(_ profile: ClientProfile) { self.profile = profile }

    func close() {
        process?.close()
        process = nil
    }

    private func auth(_ arguments: [String], timeout: Duration = .seconds(15)) async throws -> (Int32, Data) {
        let child = try ClientProcess(profile, ["auth"] + arguments, timeout: timeout)
        process = child
        defer { close() }
        return try await child.run()
    }

    func signIn(show: (SignInPage) throws -> Void) async throws {
        let (status, _) = try await auth(["login", "--claudeai"], timeout: .seconds(300))
        guard status == 0 else { throw ClientError.login }
    }

    func account() async throws -> Account {
        struct Status: Decodable {
            let loggedIn: Bool
            let email: String?
            let subscriptionType: String?
        }
        let (_, result) = try await auth(["status", "--json"])
        let identity = try JSONDecoder().decode(Status.self, from: result)
        guard identity.loggedIn else { throw ClientError.signedOut }
        return Account(email: identity.email, plan: identity.subscriptionType)
    }

    func limits() async throws -> [Limit] {
        let child = try ClientProcess(profile, ["/usage", "--safe-mode", "--strict-mcp-config", "--tools", ""],
                                      timeout: .seconds(22), terminal: true)
        process = child
        defer { close() }
        return try await child.usagePanel()
    }

    func signOut() async throws {
        let (status, _) = try await auth(["logout"])
        if status != 0 {
            do { _ = try await account() } catch ClientError.signedOut { return }
            throw ClientError.unavailable
        }
    }
}
