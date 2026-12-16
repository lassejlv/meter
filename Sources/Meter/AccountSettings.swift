import SwiftUI

struct AccountSettings: View {
    let store: MeterStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Provider.allCases) { provider in
                if provider != Provider.allCases.first { Divider().padding(.leading, 36) }
                AccountRow(provider: provider, store: store)
                    .padding(.vertical, 14)
            }
            Divider()
            HStack(spacing: 8) {
                if store.connected.isEmpty {
                    Text("Signing in won’t change your terminal accounts.")
                } else {
                    Text("Usage updates every 5 minutes.")
                    Spacer()
                    Button("Refresh", systemImage: "arrow.clockwise") { store.refresh() }
                        .keyboardShortcut("r", modifiers: .command)
                        .disabled(store.visible.contains { store[$0].action != nil })
                        .foregroundStyle(.primary)
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.top, 14)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 18)
        .frame(width: 416)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, ignoresSafeAreaEdges: .all)
    }
}

private struct AccountRow: View {
    let provider: Provider
    let store: MeterStore
    @State private var confirm = false
    @State private var setupError = false
    private var connection: Connection { store[provider] }
    private var linked: Bool { store.connected.contains(provider) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ProviderMark(provider: provider, size: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(provider.rawValue).fontWeight(.medium)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                if let action = connection.action {
                    ProgressView().controlSize(.small)
                    if action == .signIn {
                        Button("Cancel") { store.cancel(provider) }
                    }
                } else if case .missing = connection.issue {
                    Link("Install \(provider.clientName)", destination: provider == .claude
                         ? URL(string: "https://code.claude.com/docs/en/quickstart")!
                         : URL(string: "https://developers.openai.com/codex/cli/")!)
                    Button("Retry") { store.perform(linked ? .refresh : .signIn, for: provider) }
                } else if !linked || connection.issue == .signedOut {
                    Button(linked ? "Reconnect" : "Connect") { store.perform(.signIn, for: provider) }
                } else {
                    Button("Disconnect…") { confirm = true }
                }
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            if let page = connection.page {
                if let code = page.deviceCode {
                    Text("Enter this code in your browser: \(code)").textSelection(.enabled)
                }
                Button("Reopen browser") { NSWorkspace.shared.open(page.url) }.buttonStyle(.link)
            }
            if let issue = connection.issue {
                Text(issue.localizedDescription).foregroundStyle(.secondary)
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if issue == .setup {
                    Text("Complete the prompts in Terminal. Once you see Usage, quit Claude Code and click Refresh.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Finish Setup in Terminal…") {
                        if let file = Bundle.module.url(forResource: "Claude Setup", withExtension: "command", subdirectory: "Art") {
                            setupError = !NSWorkspace.shared.open(file)
                        } else { setupError = true }
                    }
                    if setupError { Text("Couldn’t open Terminal.").font(.caption) }
                }
            }
        }
        .alert("Disconnect \(provider.rawValue)?", isPresented: $confirm) {
            Button("Cancel", role: .cancel) {}
            Button("Disconnect", role: .destructive) { store.perform(.disconnect, for: provider) }
        } message: {
            Text("This signs out of Meter’s local \(provider.clientName) profile.")
        }
    }

    private var detail: String {
        switch connection.action {
        case .signIn: return "Continue in your browser…"
        case .disconnect: return "Disconnecting…"
        case .refresh: return connection.account?.email ?? "Checking usage…"
        case nil:
            if connection.issue == .signedOut { return "Signed out" }
            return connection.account?.email ?? (linked ? "Connected" : provider.clientName)
        }
    }
}
