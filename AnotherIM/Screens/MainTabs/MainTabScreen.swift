import SwiftUI
import UIKit

struct MainTabScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var accounts: [AccountRecord] = []
    @State private var errorMessage: String?
    @State private var exportedLogURL: URL?
    @State private var showsShareSheet = false

    var body: some View {
        NavigationStack {
            List {
                Section("Accounts") {
                    if accounts.isEmpty {
                        Text("No accounts")
                    } else {
                        ForEach(accounts) { account in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(account.bareJID.rawValue)
                                Text(account.enabled ? "Enabled" : "Disabled")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Integration status") {
                    Text("Pure C runtime and account storage are active.")
                    Text("Roster, chats, calls, push and attachments are temporarily disabled until the next integration patches.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section {
                    Button("Export debug log") {
                        Task {
                            do {
                                exportedLogURL = try await env.exportLogURL()
                                showsShareSheet = exportedLogURL != nil
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }

                    Button("Lock", role: .destructive) {
                        Task {
                            await env.lock()
                        }
                    }
                }
            }
            .navigationTitle("another.im")
            .task {
                do {
                    accounts = try await env.store?.accounts() ?? []
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            .sheet(isPresented: $showsShareSheet) {
                if let exportedLogURL {
                    ActivityView(items: [exportedLogURL])
                }
            }
            .alert("Error", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

#if false
// TODO: Restore tabs as roster, chats, and settings move to the pure-C runtime.
import SwiftfulRouting
import SwiftUI

struct MainTabScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var selectedTab: MainTab = .chats

    var body: some View {
        SharedTabBar(selectedTab: $selectedTab) {
            selectedTab.rootView(env: env)
        }
    }
}

enum MainTab: SharedTabBarItem {
    case chats
    case contacts
    case settings

    static let allCases: [MainTab] = [.contacts, .chats, .settings]

    var title: String {
        switch self {
        case .chats:
            return L10n.Tabs.Name.conversations

        case .contacts:
            return L10n.Tabs.Name.contacts

        case .settings:
            return L10n.Tabs.Name.settings
        }
    }

    var icon: String {
        switch self {
        case .chats:
            return "bubble.left.fill"

        case .contacts:
            return "person.2.fill"

        case .settings:
            return "gearshape.fill"
        }
    }

    var badge: AnyView? {
        nil
    }

    @ViewBuilder
    @MainActor
    func rootView(env: AppEnvironment) -> some View {
        switch self {
        case .chats:
            ChatsListScreen(viewModel: .init(appEnv: env))

        case .contacts:
            ContactsListScreen(viewModel: .init(appEnv: env))

        case .settings:
            SettingsScreen(viewModel: .init(appEnv: env, from: .main))
        }
    }
}
#endif
