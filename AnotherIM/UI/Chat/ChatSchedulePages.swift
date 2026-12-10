import SwiftUI

/// "Schedule message" (anotherim-js schedule-sheet.ts), from Send's menu, and "Change time" from a scheduled
/// message: a form sheet, Cancel and Schedule (or Save) in its bar; three presets, each with the time it means,
/// sending at once; a date and a time of one's own, none past what the chat's scheduler takes; Without sound for a
/// new one. It sends nothing itself: `onPick` gets the time in microseconds and the switch. A preset counts from
/// the tap, and every time is checked then, so a sheet left open does not send into the past.
struct ChatScheduleSheet: View {
    enum Mode {
        /// a new one, from the composer
        case send
        /// a new time for one already scheduled
        case change
    }

    let mode: Mode
    /// how far ahead the scheduler takes a message (microseconds, `ChatSchedule.horizon`); 0 for no limit known
    let horizon: Int64
    /// the time a change starts from (microseconds), 0 for a new one
    var startAt: Int64 = 0
    let onPick: (Int64, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    /// now, as the sheet opened: what the presets count from
    @State private var opened = Date()
    @State private var picked = Date().addingTimeInterval(3600)
    @State private var silent = false
    @State private var problem: String?

    var body: some View {
        KitFormSheet(
            title: mode == .change
                ? String(localized: "Chat.schedule.changeTime", defaultValue: "Change time")
                : String(localized: "Chat.schedule.title", defaultValue: "Schedule message"),
            confirmTitle: mode == .change
                ? String(localized: "Chat.schedule.save", defaultValue: "Save")
                : String(localized: "Chat.schedule.confirm", defaultValue: "Schedule"),
            error: problem,
            onCancel: { dismiss() },
            onConfirm: { done(ScheduleRules.microseconds(picked)) },
            content: { scheduleForm }
        )
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            opened = Date()
            // the time being changed, else an hour from now; one already past (a failed one) starts at now
            picked = startAt > 0 ? max(ScheduleRules.date(startAt), opened) : opened.addingTimeInterval(3600)
        }
    }

    @ViewBuilder private var scheduleForm: some View {
        KitSection(title: String(localized: "Chat.schedule.whenToSend", defaultValue: "When to send")) {
            preset(String(localized: "Chat.schedule.inOneHour", defaultValue: "In 1 hour"), \.inOneHour)
            preset(String(localized: "Chat.schedule.inEightHours", defaultValue: "In 8 hours"), \.inEightHours)
            preset(String(localized: "Chat.schedule.tomorrowMorning", defaultValue: "Tomorrow at 9:00"), \.tomorrowMorning)
        }
        KitSection {
            DatePicker(
                String(localized: "Chat.schedule.pick", defaultValue: "Pick date and time"),
                selection: $picked,
                in: range,
                displayedComponents: [.date, .hourAndMinute]
            )
            .font(SharedStyle.Fonts.body)
            .onChange(of: picked) { _, _ in problem = nil }
        }
        if mode == .send {
            KitSection {
                KitToggleRow(title: String(localized: "Chat.schedule.silent", defaultValue: "Without sound"), systemImage: "bell.slash", tint: Color(.systemRed), isOn: $silent)
            }
        }
    }

    private var maxAt: Int64 {
        ScheduleRules.maxAt(horizon: horizon, now: opened)
    }

    private var range: ClosedRange<Date> {
        let upper = maxAt > 0 ? ScheduleRules.date(maxAt) : Date.distantFuture
        return opened ... max(opened, upper)
    }

    private func preset(_ title: String, _ preset: KeyPath<ScheduleRules.Presets, Int64>) -> some View {
        let at = ScheduleRules.presets(now: opened)[keyPath: preset]
        return Button {
            done(ScheduleRules.presets(now: Date())[keyPath: preset])
        } label: {
            KitRow(title, systemImage: "clock", tint: Color(.systemBlue), subtitle: ScheduleRules.laterLabel(at, now: opened))
        }
        .buttonStyle(.plain)
        .disabled(maxAt > 0 && at > maxAt)
        .opacity(maxAt > 0 && at > maxAt ? SharedStyle.Dim.muted : 1)
    }

    private func done(_ at: Int64) {
        let now = Date()
        if let problem = ScheduleRules.problem(at: at, now: now, maxAt: ScheduleRules.maxAt(horizon: horizon, now: now)) {
            self.problem = problem
            return
        }
        onPick(at, silent)
        dismiss()
    }
}

/// Send's "Schedule message…" (anotherim-js chat-view.ts `#onSendMenu`): greyed with the reason where the chat's
/// scheduler will not take it.
enum ScheduleSendMenuItem {
    @MainActor
    static func entry(_ schedule: ChatSchedule, action: @escaping () -> Void) -> KitMenuEntry {
        let reason = ScheduleRules.unavailableReason(schedule.support)
        return .item(KitMenuItem(
            id: "schedule",
            title: String(localized: "Chat.schedule.menu", defaultValue: "Schedule message…"),
            subtitle: reason,
            systemImage: "clock",
            isEnabled: reason == nil,
            action: action
        ))
    }
}

/// A chat's scheduled messages (anotherim-js scheduled-view.ts), from the header's menu, under the sheet's bar:
/// by their time under a heading per day, each saying when it goes (a bell-off when quietly), its files and
/// words, an upload still running or a failure in red. A tap offers Send now, Change time, Edit (words only) and
/// Delete; a swipe Delete.
struct ChatScheduledPage: View {
    @ObservedObject var schedule: ChatSchedule
    let chatName: String

    @Environment(\.dismiss) private var dismiss
    @State private var changing: ScheduledMessage?
    @State private var editing: ScheduledMessage?
    @State private var deleting: ScheduledMessage?

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .kitSheetBar(String(localized: "Chat.scheduled.heading", defaultValue: "Scheduled messages"), subtitle: chatName, close: { dismiss() })
            .sheet(item: $changing) { message in
                ChatScheduleSheet(mode: .change, horizon: schedule.horizon, startAt: message.scheduledAt) { at, _ in
                    Task { await schedule.reschedule(message, at: at) }
                }
            }
            .sheet(item: $editing) { message in
                ChatScheduledEditor(text: message.message.body) { body in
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
                Text(String(localized: "Chat.scheduled.delete.message", defaultValue: "It will not be sent"))
            }
            .alert(schedule.lastError ?? "", isPresented: Binding(get: { schedule.lastError != nil }, set: { if !$0 { schedule.lastError = nil } })) {
                Button(String(localized: "Chat.scheduled.ok", defaultValue: "OK"), role: .cancel) {}
            }
            .task { await schedule.read() }
    }

    @ViewBuilder private var content: some View {
        if schedule.messages.isEmpty {
            KitEmptyState(title: String(localized: "Chat.scheduled.empty", defaultValue: "No scheduled messages in this chat"), systemImage: "clock")
        } else {
            let now = Date()
            KitList {
                ForEach(ScheduleRules.days(of: schedule.messages), id: \.first?.id) { day in
                    KitSection(title: ScheduleRules.dayLabel(day.first?.scheduledAt ?? 0, now: now)) {
                        ForEach(day) { message in
                            row(message, now: now)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func entries(_ message: ScheduledMessage) -> [KitMenuEntry] {
        var entries: [KitMenuEntry] = [
            .item(KitMenuItem(id: "send", title: String(localized: "Chat.scheduled.sendNow", defaultValue: "Send now"), systemImage: "paperplane") {
                Task { await schedule.sendNow(message) }
            }),
            .item(KitMenuItem(id: "time", title: String(localized: "Chat.schedule.changeTime", defaultValue: "Change time"), systemImage: "clock") {
                changing = message
            })
        ]
        if message.isEditable {
            entries.append(.item(KitMenuItem(id: "edit", title: String(localized: "Chat.scheduled.edit", defaultValue: "Edit"), systemImage: "pencil") {
                editing = message
            }))
        }
        entries.append(.separator("delete"))
        entries.append(.item(KitMenuItem(id: "delete", title: String(localized: "Chat.scheduled.delete", defaultValue: "Delete"), systemImage: "trash", role: .destructive) {
            deleting = message
        }))
        return entries
    }

    private func row(_ message: ScheduledMessage, now: Date) -> some View {
        KitMenuButton(entries: { entries(message) }, label: {
            ChatScheduledRow(message: message, now: now)
        })
        .swipeActions {
            Button(String(localized: "Chat.scheduled.delete", defaultValue: "Delete"), systemImage: "trash", role: .destructive) {
                deleting = message
            }
        }
    }
}

/// One scheduled message: when it goes, its files and words, its state.
private struct ChatScheduledRow: View {
    let message: ScheduledMessage
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            HStack(spacing: SharedStyle.Space.x4) {
                Image(systemName: "clock")
                    .accessibilityHidden(true)
                Text(String(localized: "Chat.scheduled.sends", defaultValue: "Sends \(ScheduleRules.laterLabel(message.scheduledAt, now: now))"))
                if message.silent {
                    Image(systemName: "bell.slash")
                        .accessibilityLabel(String(localized: "Chat.send.silent", defaultValue: "Send without sound"))
                }
            }
            .font(SharedStyle.Fonts.footnote)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            ForEach(Array(message.message.attachments.enumerated()), id: \.offset) { entry in
                Label(entry.element.name, systemImage: AttachmentFormatting.iconName(mediaType: entry.element.mime))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if !message.message.body.isEmpty {
                Text(message.message.body)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .multilineTextAlignment(.leading)
                    .lineLimit(6)
            }
            if message.isUploading {
                Text(String(localized: "Chat.scheduled.uploading", defaultValue: "Uploading…"))
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            if message.isFailed {
                Text(message.error.isEmpty
                    ? String(localized: "Chat.scheduled.failed", defaultValue: "Not scheduled")
                    : String(localized: "Chat.scheduled.failedWithError", defaultValue: "Not scheduled: \(message.error)"))
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, SharedStyle.Space.x4)
        .contentShape(Rectangle())
    }
}

/// New words for a scheduled message (`schedule edit -body`).
private struct ChatScheduledEditor: View {
    @State var text: String
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        KitFormSheet(
            title: String(localized: "Chat.scheduled.editTitle", defaultValue: "Edit scheduled message"),
            confirmTitle: String(localized: "Chat.schedule.save", defaultValue: "Save"),
            canConfirm: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            onCancel: { dismiss() },
            onConfirm: {
                onSave(text)
                dismiss()
            },
            content: {
                TextField(String(localized: "Chat.scheduled.editTitle", defaultValue: "Edit scheduled message"), text: $text, axis: .vertical)
                    .font(SharedStyle.Fonts.body)
                    .lineLimit(3 ... 12)
                    .focused($focused)
            }
        )
        .presentationDetents([.medium, .large])
        .onAppear { focused = true }
    }
}
