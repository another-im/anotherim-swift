import SwiftUI
import UIKit

struct LogActionsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @State private var sharePayload: SharePayload?
    @State private var alertMessage: String?
    @State private var isDeleting = false

    var body: some View {
        Form {
            Section {
                Button("Share log") {
                    Task {
                        await shareLog()
                    }
                }

                Button("Delete log", role: .destructive) {
                    Task {
                        await deleteLog()
                    }
                }
                .disabled(isDeleting)
            }
        }
        .background(Color.Material.Background.light)
        .sharedTopBar(
            title: "Log Actions",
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
        .sheet(item: $sharePayload) { payload in
            ActivityView(items: [payload.url])
        }
        .alert(
            "Logs",
            isPresented: Binding(
                get: { alertMessage != nil },
                set: { _ in alertMessage = nil }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(alertMessage ?? "")
        }
    }

    @MainActor
    private func shareLog() async {
        do {
            guard let url = try await env.exportLogURL() else {
                alertMessage = "No log file available yet."
                return
            }

            sharePayload = SharePayload(url: url)
        } catch {
            alertMessage = "Unable to share log."
        }
    }

    @MainActor
    private func deleteLog() async {
        isDeleting = true
        defer {
            isDeleting = false
        }

        do {
            try await env.clearLogs()
            alertMessage = "Log deleted."
        } catch {
            alertMessage = "Unable to delete log."
        }
    }
}

private struct SharePayload: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}
