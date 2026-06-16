import SwiftUI
import UIKit

struct LogActionsScreen: View {
    @State private var sharePayload: SharePayload?
    @State private var alertMessage: String?
    @State private var isDeleting = false

    var body: some View {
        List {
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
        .navigationTitle("Log Actions")
        .navigationBarTitleDisplayMode(.inline)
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
            guard let url = try await uiLogger.exportLogURL() else {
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
            try await uiLogger.clearLogs()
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

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
