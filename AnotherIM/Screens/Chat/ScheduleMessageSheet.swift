import SwiftUI

/// "Schedule message" (anotherim-js `views/schedule-sheet.ts`): opened from
/// the Send button's menu, and as "Change time" from a scheduled message.
/// Three presets -- in an hour, in eight hours, tomorrow at nine -- each
/// with the time it means under it, then a date and a time of one's own,
/// none past what the chat's scheduler takes (`horizon`). A "Without sound"
/// switch goes with a new one, as in Telegram, since the two combine; a
/// change of time keeps the message as it was sent.
///
/// It sends nothing itself: `onPick` gets the time in microseconds and the
/// switch, and the sheet closes. A preset counts from the moment it is
/// tapped, and every time is checked then: a sheet left open past a
/// preset's time does not send it into the past.
struct ScheduleMessageSheet: View {
    enum Mode {
        /// A new one, from the composer.
        case send
        /// A new time for one already scheduled.
        case change
    }

    let mode: Mode
    /// How far ahead the scheduler takes a message (microseconds, `ChatSchedule.horizon`); 0 for no limit known.
    let horizon: Int64
    /// The time a change starts from (microseconds), 0 for a new one.
    var startAt: Int64 = 0
    let onPick: (Int64, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    /// Now, as the sheet was opened: what the presets count from.
    @State private var opened = Date()
    @State private var picked = Date().addingTimeInterval(3600)
    @State private var silent = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                SharedSection {
                    presetRow(String(localized: "Chat.schedule.inOneHour", defaultValue: "In 1 hour"), \.inOneHour)
                    presetRow(String(localized: "Chat.schedule.inEightHours", defaultValue: "In 8 hours"), \.inEightHours)
                    presetRow(String(localized: "Chat.schedule.tomorrowMorning", defaultValue: "Tomorrow at 9:00"), \.tomorrowMorning)
                } header: {
                    Text(String(localized: "Chat.schedule.whenToSend", defaultValue: "When to send"))
                }

                SharedSection {
                    DatePicker(
                        String(localized: "Chat.schedule.pick", defaultValue: "Pick date and time"),
                        selection: $picked,
                        in: pickerRange,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .onChange(of: picked) { _, _ in problem = nil }
                    Button(
                        mode == .change
                            ? String(localized: "Chat.schedule.save", defaultValue: "Save")
                            : String(localized: "Chat.schedule.confirm", defaultValue: "Schedule")
                    ) {
                        done(ScheduleRules.microseconds(picked))
                    }
                    if let problem {
                        Text(problem)
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    }
                }

                if mode == .send {
                    SharedSection {
                        Toggle(isOn: $silent) {
                            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                                Text(String(localized: "Chat.schedule.silent", defaultValue: "Without sound"))
                                Text(String(localized: "Chat.schedule.silent.subtitle", defaultValue: "They get it without a sound or a vibration."))
                                    .font(SharedStyle.Fonts.caption)
                                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                            }
                        }
                    }
                }
            }
            .navigationTitle(
                mode == .change
                    ? String(localized: "Chat.schedule.changeTime", defaultValue: "Change time")
                    : String(localized: "Chat.schedule.title", defaultValue: "Schedule message")
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.globalCancel) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            opened = Date()
            // The picker starts on the time being changed, else an hour from
            // now; a time already past (a failed one) starts at now, the
            // picker's lower bound.
            picked = startAt > 0 ? max(ScheduleRules.date(startAt), opened) : opened.addingTimeInterval(3600)
        }
    }

    private var maxAt: Int64 {
        ScheduleRules.maxAt(horizon: horizon, now: opened)
    }

    private var pickerRange: ClosedRange<Date> {
        let upper = maxAt > 0 ? ScheduleRules.date(maxAt) : Date.distantFuture
        return opened ... max(opened, upper)
    }

    private func presetRow(_ title: String, _ preset: KeyPath<ScheduleRules.Presets, Int64>) -> some View {
        let at = ScheduleRules.presets(now: opened)[keyPath: preset]
        return Button {
            // Counted from the tap: the sheet may have been open a while.
            done(ScheduleRules.presets(now: Date())[keyPath: preset])
        } label: {
            HStack(spacing: SharedStyle.Space.x12) {
                Image(systemName: "clock")
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(title)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    Text(ScheduleRules.laterLabel(at, now: opened))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
        }
        .disabled(maxAt > 0 && at > maxAt)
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

/// The Send button's "Schedule message…" (anotherim-js chat-view.ts
/// `#onSendMenu`): greyed with the reason where the chat's scheduler will
/// not take it. Its own view so the schedule's answer redraws it.
struct ScheduleSendMenuItem: View {
    @ObservedObject var schedule: ChatSchedule
    let action: () -> Void

    var body: some View {
        let reason = ScheduleRules.unavailableReason(schedule.support)
        Button(action: action) {
            Label(String(localized: "Chat.schedule.menu", defaultValue: "Schedule message…"), systemImage: "clock")
            if let reason {
                Text(reason)
            }
        }
        .disabled(reason != nil)
    }
}
