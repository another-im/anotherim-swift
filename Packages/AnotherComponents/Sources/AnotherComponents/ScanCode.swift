import SwiftUI
#if os(iOS)
import VisionKit
#endif

/// Reads a QR code off the camera and hands its text over: a device's
/// sign-in link, a contact's keys, an invitation. iOS only; the Mac pastes.
public struct ScanCodeButton: View {
    let onCode: (String) -> Void
    @State private var scanning = false

    public init(onCode: @escaping (String) -> Void) {
        self.onCode = onCode
    }

    public var body: some View {
        #if os(iOS)
        Button { scanning = true } label: {
            Label { Text("Scan Code", bundle: .module) } icon: { Image(systemName: "qrcode.viewfinder") }
        }
        .accessibilityIdentifier("scan.code")
        .sheet(isPresented: $scanning) {
            ScannerSheet { code in
                scanning = false
                onCode(code)
            }
        }
        #endif
    }
}

#if os(iOS)
private struct ScannerSheet: View {
    let onCode: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
                    Scanner(onCode: onCode).ignoresSafeArea()
                } else {
                    ContentUnavailableView {
                        Label { Text("No camera to scan with", bundle: .module) } icon: { Image(systemName: "camera") }
                    } description: {
                        Text("Copy the code's link on the other device and paste it here instead.", bundle: .module)
                    }
                }
            }
            .navigationTitle(Text("Scan Code", bundle: .module))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() }
                }
            }
        }
    }
}

/// VisionKit's scanner, QR codes only; the first code read is the answer.
private struct Scanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context _: Context) {
        // Scanning starts once the view is on screen.
        if !scanner.isScanning { try? scanner.startScanning() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        private var done = false

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems _: [RecognizedItem]) {
            guard !done else { return }
            for item in addedItems {
                if case .barcode(let code) = item, let text = code.payloadStringValue {
                    done = true
                    onCode(text)
                    return
                }
            }
        }
    }
}
#endif
