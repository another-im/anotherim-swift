import SwiftfulRouting
import SwiftUI
import UIKit

/// The debugging tools, together behind Settings' Debug switch: what each
/// account's server supports (XEP-0030, `ServerCapabilitiesScreen`, once on
/// every account's page), and in a Debug build the app's logs (share,
/// delete) and the push diagnostics, once two sections of Settings itself.
/// A Release build writes no logs, so it has the servers' page alone.
struct DebugSettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment

    let accounts: [AccountRecord]

    @State private var showsDeleteLogsAlert = false
    @State private var sharePayload: DebugSharePayload?
    @State private var isExportingLogs = false
    @State private var isDeletingLogs = false
    #if DEBUG
        @State private var pushDiagnostics: AppPushDiagnosticsSnapshot?
    #endif

    var body: some View {
        Form {
            serversSection
            #if DEBUG
                logsSection
                pushDiagnosticsSection
            #endif
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: "Settings.debug.open", defaultValue: "Debug"),
            subtitle: nil,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        #if DEBUG
            .task {
                await refreshPushDiagnostics()
            }
        #endif
        .alert(
            String(localized: .settingsDiagnosticsDeleteLogs),
            isPresented: $showsDeleteLogsAlert
        ) {
            Button(.globalCancel, role: .cancel) {}
            Button(.settingsDiagnosticsDeleteLogs, role: .destructive) {
                Task {
                    await deleteLogs()
                }
            }
        } message: {
            Text(.settingsDiagnosticsDeleteConfirmation)
        }
        .sheet(item: $sharePayload) { payload in
            DebugActivityView(items: [payload.url])
        }
    }
}

private extension DebugSettingsScreen {
    /// One row per account: what its server answered to service discovery.
    var serversSection: some View {
        Section(String(localized: .settingsAccountCapabilitiesHeader)) {
            ForEach(accounts, id: \.bareJID) { account in
                SharedListAttributedRow(
                    iconName: "server.rack",
                    title: account.bareJID.rawValue,
                    actionIconType: .app,
                    action: {
                        router.showScreen(.push) { _ in
                            ServerCapabilitiesScreen(appEnv: env, account: account.bareJID)
                        }
                    }
                )
            }
        }
    }

    var logsSection: some View {
        Section(String(localized: .settingsDiagnosticsHeader)) {
            SharedListAttributedRow(
                iconName: "square.and.arrow.up",
                title: String(localized: .settingsDiagnosticsShareLogs),
                role: .normal,
                actionIconType: .none,
                action: {
                    Task {
                        await shareLogs()
                    }
                }
            )
            .disabled(isDeletingLogs)
            SharedListAttributedRow(
                iconName: "trash",
                title: String(localized: .settingsDiagnosticsDeleteLogs),
                role: .destructive,
                actionIconType: .none,
                action: {
                    showsDeleteLogsAlert = true
                }
            )
            .disabled(isDeletingLogs)
        }
    }

    #if DEBUG
        var pushDiagnosticsSection: some View {
            Section("Push diagnostics") {
                if let pushDiagnostics {
                    pushDiagnosticRow("APNs environment (project)", pushDiagnostics.apsEnvironment)
                    pushDiagnosticRow("Notification authorization", pushDiagnostics.authorization)
                    pushDiagnosticRow("Alerts / sounds", "\(pushDiagnostics.alerts) / \(pushDiagnostics.sounds)")
                    pushDiagnosticRow("APNs token", pushDiagnostics.regularToken)
                    pushDiagnosticRow("PushKit token", pushDiagnostics.voIPToken)
                    pushDiagnosticRow("Service", pushDiagnostics.serviceJID)
                    pushDiagnosticRow("Push module (APNs token)", pushDiagnostics.pushModule)
                    pushDiagnosticRow("Push module (PushKit token)", pushDiagnostics.voipPushModule)
                    pushDiagnosticRow("Regular call-push", pushDiagnostics.regularCallPush)
                    pushDiagnosticRow("VoIP call-push", pushDiagnostics.voIPCallPush)
                    pushDiagnosticRow("Encryption key SHA-256", pushDiagnostics.publicKeyFingerprint)
                    pushDiagnosticRow("Last regular enable", pushDiagnostics.regularRegistration)
                    pushDiagnosticRow("Last VoIP enable", pushDiagnostics.voIPRegistration)
                    pushDiagnosticRow("Last NSE push", pushDiagnostics.regularPush)
                    pushDiagnosticRow("Last NSE decrypt", pushDiagnostics.regularDecrypt)
                    pushDiagnosticRow("Last VoIP push", pushDiagnostics.voIPPush)
                    pushDiagnosticRow("Last VoIP decrypt", pushDiagnostics.voIPDecrypt)
                    pushDiagnosticRow("Last CallKit report", pushDiagnostics.voIPCallKit)
                    pushDiagnosticRow("Last JMI", pushDiagnostics.voIPJMI)
                } else {
                    ProgressView()
                }

                Button {
                    Task {
                        await refreshPushDiagnostics()
                    }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }

        func pushDiagnosticRow(_ title: String, _ value: String) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                Text(value)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        @MainActor
        func refreshPushDiagnostics() async {
            pushDiagnostics = await env.pushDiagnosticsSnapshot()
        }
    #endif

    @MainActor
    func shareLogs() async {
        guard !isExportingLogs else { return }
        isExportingLogs = true
        defer { isExportingLogs = false }

        do {
            guard let url = try await env.exportLogURL() else {
                router.showStatusToast(.warning(title: String(localized: .settingsDiagnosticsNoLogs)))
                return
            }
            sharePayload = DebugSharePayload(url: url)
        } catch {
            router.showStatusToast(.warning(title: String(localized: .settingsDiagnosticsExportFailed)))
        }
    }

    @MainActor
    func deleteLogs() async {
        guard !isDeletingLogs else { return }
        isDeletingLogs = true
        defer { isDeletingLogs = false }

        do {
            try await env.clearLogs()
            router.showStatusToast(.normal(
                iconName: "trash",
                title: String(localized: .settingsDiagnosticsDeleteSuccess)
            ))
        } catch {
            router.showStatusToast(.warning(title: String(localized: .settingsDiagnosticsDeleteFailed)))
        }
    }
}

private struct DebugSharePayload: Identifiable {
    let id = UUID()
    let url: URL
}

private struct DebugActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}
