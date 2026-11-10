import SwiftUI

/// "Schedule message" (anotherim-js `views/schedule-sheet.ts`): opened from
/// the Send button's menu, and as "Change time" from a scheduled message.
/// Three presets -- in an hour, in eight hours, tomorrow at nine -- each
/// with the time it means under it, then a date and a time of one's own,
/// none past what the chat's scheduler takes (`maxAt`). A "Without sound"
/// switch goes with a new one, as in Telegram, since the two combine; a
/// change of time keeps the message as it was sent.
///
/// It sends nothing itself: `onPick` gets the time in microseconds and the
/// switch, and the sheet closes.
struct ScheduleMessageSheet: View {
    enum Mode {
        /// A new one, from the composer.
        case send
        /// A new time for one already scheduled.
        case change
    }

    let mode: Mode
    /// The latest time the scheduler takes (microseconds); 0 for none known.
    let maxAt: Int64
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
                Section {
                    presetRow(String(localized: "Chat.schedule.inOneHour", defaultValue: "In 1 hour"), at: presets.inOneHour)
                    presetRow(String(localized: "Chat.schedule.inEightHours", defaultValue: "In 8 hours"), at: presets.inEightHours)
                    presetRow(String(localized: "Chat.schedule.tomorrowMorning", defaultValue: "Tomorrow at 9:00"), at: presets.tomorrowMorning)
                } header: {
                    Text(String(localized: "Chat.schedule.whenToSend", defaultValue: "When to send"))
                }

                Section {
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
                            : String(localized: "Chat.schedule.confirm", defaultValue: "Schedule"),
                        action: pickCustom
                    )
                    if let problem {
                        Text(problem)
                            .font(SharedStyle.Fonts.body4)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    }
                }

                if mode == .send {
                    Section {
                        Toggle(isOn: $silent) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(localized: "Chat.schedule.silent", defaultValue: "Without sound"))
                                Text(String(localized: "Chat.schedule.silent.subtitle", defaultValue: "They get it without a sound or a vibration."))
                                    .font(SharedStyle.Fonts.body4)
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
            // The picker starts on the time being changed, else an hour from now.
            picked = startAt > 0 ? ScheduleRules.date(startAt) : opened.addingTimeInterval(3600)
        }
    }

    private var presets: ScheduleRules.Presets {
        ScheduleRules.presets(now: opened)
    }

    private var pickerRange: ClosedRange<Date> {
        let upper = maxAt > 0 ? ScheduleRules.date(maxAt) : Date.distantFuture
        return opened ... max(opened, upper)
    }

    private func presetRow(_ title: String, at: Int64) -> some View {
        Button {
            done(at)
        } label: {
            HStack(spacing: SharedStyle.Spacing.default) {
                Image(systemName: "clock")
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                    Text(ScheduleRules.laterLabel(at, now: opened))
                        .font(SharedStyle.Fonts.body4)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
        }
        .disabled(maxAt > 0 && at > maxAt)
    }

    private func pickCustom() {
        let at = ScheduleRules.microseconds(picked)
        if let problem = ScheduleRules.problem(at: at, now: Date(), maxAt: maxAt) {
            self.problem = problem
            return
        }
        done(at)
    }

    private func done(_ at: Int64) {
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
