import SwiftUI

/// "Edit history" (style guide, the modal bar note of 2026-11-20): every form of one message libtacky kept, oldest
/// first, under the sheet's bar with the cross at the leading edge: what it said at first, each edit, its
/// retraction, each with its time.
struct ChatHistorySheet: View {
    let load: () async throws -> [TackyTypes.MessageRevision]

    /// nil while the read is out
    @State private var revisions: [TackyTypes.MessageRevision]?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
            .kitSheetBar(String(localized: "Chat.message.actions.history", defaultValue: "Edit history"), close: { dismiss() })
            .task {
                revisions = (try? await load()) ?? []
            }
    }

    @ViewBuilder private var content: some View {
        if let revisions {
            if revisions.isEmpty {
                KitEmptyState(
                    title: String(localized: "Chat.history.empty", defaultValue: "No earlier versions of this message were kept"),
                    systemImage: "clock.arrow.circlepath"
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(revisions.enumerated()), id: \.offset) { index, revision in
                            row(revision, first: index == 0)
                        }
                    }
                }
            }
        } else {
            ProgressView()
        }
    }

    private func row(_ revision: TackyTypes.MessageRevision, first: Bool) -> some View {
        let retracted = revision.kind == "retract"
        return VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            HStack(alignment: .firstTextBaseline) {
                Text(Self.label(revision, first: first))
                Spacer(minLength: SharedStyle.Space.x8)
                Text(dateFromMicroseconds(revision.timestamp).formatted(date: .abbreviated, time: .shortened))
            }
            .font(SharedStyle.Fonts.caption)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            Text(Self.text(revision))
                .font(SharedStyle.Fonts.body)
                .italic(retracted)
                .foregroundStyle(retracted ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x12)
        .overlay(alignment: .bottom) { KitRowSeparator(leadingInset: SharedStyle.Space.x16) }
        .accessibilityElement(children: .combine)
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

    /// the form's words, else its files' names; a retraction's line
    static func text(_ revision: TackyTypes.MessageRevision) -> String {
        if revision.kind == "retract" {
            return String(localized: "Chat.history.retractedLine", defaultValue: "Message retracted")
        }
        if !revision.body.isEmpty { return revision.body }
        return revision.attachments.compactMap { $0["name"]?.stringValue }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
