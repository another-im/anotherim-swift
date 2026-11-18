import SwiftUI

/// A chat's scheduled messages (anotherim-js `views/scheduled-view.ts`),
/// opened from the chat header's menu: by their time under a heading per
/// day, each saying when it is sent -- a bell-off by it when it goes
/// quietly -- an upload still running, or a failure in red. A tap on one
/// offers Send now, Change time, Edit (words only) and Delete.
///
/// Edit is a sheet of its own here, where web puts the words back into the
/// composer's edit mode: this screen covers the composer.
struct ScheduledMessagesScreen: View {
    @ObservedObject var schedule: ChatSchedule
    let chatName: String

    @Environment(\.dismiss) private var dismiss
    @State private var changing: ScheduledMessage?
    @State private var editing: ScheduledMessage?
    @State private var deleting: ScheduledMessage?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(String(localized: "Chat.scheduled.title", defaultValue: "Scheduled messages — \(chatName)"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Chat.scheduled.done", defaultValue: "Done")) { dismiss() }
                    }
                }
        }
        .sheet(item: $changing) { message in
            ScheduleMessageSheet(mode: .change, horizon: schedule.horizon, startAt: message.scheduledAt) { at, _ in
                Task { await schedule.reschedule(message, at: at) }
            }
        }
        .sheet(item: $editing) { message in
            ScheduledMessageEditor(text: message.message.body) { body in
                Task { await schedule.edit(message, body: body) }
            }
        }
        .alert(
            String(localized: "Chat.scheduled.delete.title", defaultValue: "Delete scheduled message?"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { message in
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Chat.scheduled.delete", defaultValue: "Delete"), role: .destructive) {
                Task { await schedule.cancel(message) }
            }
        } message: { _ in
            Text(String(localized: "Chat.scheduled.delete.message", defaultValue: "It will not be sent."))
        }
        .alert(
            schedule.lastError ?? "",
            isPresented: Binding(get: { schedule.lastError != nil }, set: { if !$0 { schedule.lastError = nil } })
        ) {
            Button(String(localized: "Chat.scheduled.ok", defaultValue: "OK"), role: .cancel) {}
        }
        .task {
            await schedule.read()
        }
    }

    @ViewBuilder
    private var content: some View {
        if schedule.messages.isEmpty {
            ContentUnavailableView(
                String(localized: "Chat.scheduled.empty", defaultValue: "No scheduled messages in this chat."),
                systemImage: "clock"
            )
        } else {
            let now = Date()
            List {
                ForEach(ScheduleRules.days(of: schedule.messages), id: \.first?.id) { day in
                    SharedSection {
                        ForEach(day) { message in
                            row(message, now: now)
                        }
                    } header: {
                        Text(ScheduleRules.dayLabel(day.first?.scheduledAt ?? 0, now: now))
                    }
                }
            }
        }
    }

    private func row(_ message: ScheduledMessage, now: Date) -> some View {
        Menu {
            Button(String(localized: "Chat.scheduled.sendNow", defaultValue: "Send now"), systemImage: "paperplane") {
                Task { await schedule.sendNow(message) }
            }
            Button(String(localized: "Chat.schedule.changeTime", defaultValue: "Change time"), systemImage: "clock") {
                changing = message
            }
            if message.isEditable {
                Button(String(localized: "Chat.scheduled.edit", defaultValue: "Edit"), systemImage: "pencil") {
                    editing = message
                }
            }
            Divider()
            Button(String(localized: "Chat.scheduled.delete", defaultValue: "Delete"), systemImage: "trash", role: .destructive) {
                deleting = message
            }
        } label: {
            ScheduledMessageRow(message: message, now: now)
        }
        .swipeActions {
            Button(String(localized: "Chat.scheduled.delete", defaultValue: "Delete"), systemImage: "trash", role: .destructive) {
                deleting = message
            }
        }
    }
}

/// One scheduled message: when it goes, its words or its files, its state.
private struct ScheduledMessageRow: View {
    let message: ScheduledMessage
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.medium) {
            HStack(spacing: SharedStyle.Spacing.medium) {
                Image(systemName: "clock")
                Text(String(
                    localized: "Chat.scheduled.sends",
                    defaultValue: "Sends \(ScheduleRules.laterLabel(message.scheduledAt, now: now))"
                ))
                if message.silent {
                    Image(systemName: "bell.slash")
                        .accessibilityLabel(String(localized: "Chat.send.silent", defaultValue: "Send without sound"))
                }
            }
            .font(SharedStyle.Fonts.caption)
            .foregroundStyle(SharedStyle.Colors.Text.sub)

            ForEach(Array(message.message.attachments.enumerated()), id: \.offset) { entry in
                Label(entry.element.name, systemImage: "doc")
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            if !message.message.body.isEmpty {
                Text(message.message.body)
                    .font(SharedStyle.Fonts.callout)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.leading)
                    .lineLimit(6)
            }
            if message.isUploading {
                Text(String(localized: "Chat.scheduled.uploading", defaultValue: "Uploading…"))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            if message.isFailed {
                Text(
                    message.error.isEmpty
                        ? String(localized: "Chat.scheduled.failed", defaultValue: "Not scheduled")
                        : String(localized: "Chat.scheduled.failedWithError", defaultValue: "Not scheduled: \(message.error)")
                )
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(SharedStyle.Colors.Status.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, SharedStyle.Padding.small / 2)
        .contentShape(Rectangle())
    }
}

/// New words for a scheduled message (`schedule edit -body`).
private struct ScheduledMessageEditor: View {
    @State var text: String
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(SharedStyle.Fonts.body)
                .focused($focused)
                .padding(.horizontal, SharedStyle.Padding.default)
                .navigationTitle(String(localized: "Chat.scheduled.editTitle", defaultValue: "Edit scheduled message"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(.globalCancel) { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(String(localized: "Chat.schedule.save", defaultValue: "Save")) {
                            onSave(text)
                            dismiss()
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }
}

/// Over the composer while the chat has scheduled messages (anotherim-js
/// chat-view.ts `#scheduledChip`): "N scheduled", red with a warning when
/// one of them failed; a tap opens the list. Without it a message scheduled
/// leaves the composer with no trace in the chat.
struct ScheduledMessagesChip: View {
    @ObservedObject var schedule: ChatSchedule
    let action: () -> Void

    var body: some View {
        if !schedule.messages.isEmpty {
            let failed = schedule.messages.contains(where: \.isFailed)
            Button(action: action) {
                Label(
                    String(localized: "Chat.scheduled.chip", defaultValue: "\(schedule.messages.count) scheduled"),
                    systemImage: failed ? "exclamationmark.triangle" : "clock"
                )
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(failed ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.main)
                .padding(.horizontal, SharedStyle.Padding.medium)
                .padding(.vertical, SharedStyle.Padding.small)
                // A pill, as web's.
                .materialBackground(cornerRadius: 100)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .accessibilityHint(String(localized: "Chat.scheduled.menu", defaultValue: "Scheduled messages"))
        }
    }
}
