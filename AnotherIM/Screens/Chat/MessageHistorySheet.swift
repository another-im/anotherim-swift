import SwiftUI

/// "Edit history": every form of one message libtacky kept (`message
/// revisions`), oldest first -- what it said at first, each edit, and its
/// retraction (anotherim-js `message-history.ts`).
struct MessageHistorySheet: View {
    let load: () async throws -> [TackyTypes.MessageRevision]

    /// `nil` while the read is out.
    @State private var revisions: [TackyTypes.MessageRevision]?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sharedTopBar(
                leads: false,
                centred: true,
                onSheet: true,
                leading: {
                    SharedTopBarButton(image: Image(systemName: "xmark"), action: { dismiss() })
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel(String(localized: "Main.info.close", defaultValue: "Close"))
                },
                identity: {
                    SharedTopBarTitle(title: String(localized: "Chat.message.actions.history", defaultValue: "Edit history"), subtitle: nil, centred: true)
                }
            )
            .sharedTopBarOverWindow()
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
            .task {
                revisions = (try? await load()) ?? []
            }
    }

    @ViewBuilder
    private var content: some View {
        if let revisions {
            if revisions.isEmpty {
                ContentUnavailableView(
                    String(localized: "Chat.history.empty", defaultValue: "No earlier versions of this message were kept"),
                    systemImage: "clock.arrow.circlepath"
                )
            } else {
                List(Array(revisions.enumerated()), id: \.offset) { entry in
                    row(entry.element, first: entry.offset == 0)
                }
            }
        } else {
            ProgressView()
        }
    }

    private func row(_ revision: TackyTypes.MessageRevision, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            HStack {
                Text(Self.label(revision, first: first))
                Spacer()
                Text(Date(timeIntervalSince1970: TimeInterval(revision.timestamp) / 1_000_000).formatted(date: .abbreviated, time: .shortened))
            }
            .font(SharedStyle.Fonts.caption2)
            .foregroundStyle(SharedStyle.Colors.Text.sub)

            Text(Self.text(revision))
                .font(SharedStyle.Fonts.callout)
                .italic(revision.kind == "retract")
                .foregroundStyle(revision.kind == "retract" ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
                .textSelection(.enabled)
        }
        .padding(.vertical, SharedStyle.Space.x8)
    }

    static func label(_ revision: TackyTypes.MessageRevision, first: Bool) -> String {
        if revision.kind == "retract" {
            return String(localized: "Chat.history.retracted", defaultValue: "Retracted")
        }
        if revision.kind == "original" || first {
            return String(localized: "Chat.history.original", defaultValue: "Original")
        }
        return String(localized: "Chat.history.edited", defaultValue: "Edited")
    }

    /// The form's words, else its files' names; a retraction's line.
    static func text(_ revision: TackyTypes.MessageRevision) -> String {
        if revision.kind == "retract" {
            return String(localized: "Chat.history.retractedLine", defaultValue: "Message retracted")
        }
        if !revision.body.isEmpty { return revision.body }
        return revision.attachments.compactMap { $0["name"]?.stringValue }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
