import SwiftUI
import UIKit

/// The one-to-one call's screen over the app, while it is not folded into `CallMinimisedBar`. On the iPhone and the
/// iPad an incoming call rings in the system's banner alone (`CallPresentation.showsScreen`).
struct CallOverlay: View {
    @ObservedObject var calls: CallsModel
    let avatars: AvatarService

    var body: some View {
        if let call = calls.activeCall, CallPresentation.showsScreen(call, minimised: calls.isMinimised) {
            CallScreen(calls: calls, call: call, avatars: avatars)
                .id(call.id)
                .onAppear {
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil,
                        from: nil,
                        for: nil
                    )
                }
                .transition(.opacity)
                .zIndex(1000)
        }
    }
}

/// A live call put aside: a slim bar over the app with who and how long, white on the green, a tap brings the call's
/// screen back. On a phone and an iPad the button reaches up under the status area, its words below it, and only
/// they and their padding take room from the app (`CallBarRoom`), the status area making up the touch's height; on
/// the Mac it stands under the title bar at the touch's height. Laid out once as it comes and once as it goes; only
/// the time ticks, once a second.
struct CallMinimisedBar: View {
    @ObservedObject var calls: CallsModel
    let room: CallWindowRoom
    @State private var statusArea: CGFloat = 0

    var body: some View {
        if calls.isMinimised, let call = calls.activeCall, call.isLive {
            let reachesUp = CallBarRoom.movesWindow
            Button(action: calls.restore) {
                HStack(spacing: SharedStyle.Space.x6) {
                    Text(call.name)
                        .lineLimit(1)
                    CallStatusLabel(call: call)
                        .monospacedDigit()
                }
                .font(SharedStyle.Fonts.footnote.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.primaryButton)
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.vertical, reachesUp ? SharedStyle.Space.x4 : 0)
                .frame(maxWidth: .infinity)
                .padding(.top, statusArea)
                .frame(minHeight: SharedStyle.Size.hitTarget, alignment: reachesUp ? .bottom : .center)
                .background {
                    (call.state == .connected ? SharedStyle.Colors.Status.green : SharedStyle.Colors.Elements.inactive)
                        .ignoresSafeArea(edges: .top)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(String(localized: "Rooms.call.open", defaultValue: "Return to the call"))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { room.place(.bar, $0) }
            // up out of the safe area by the status area, read where the bar stands below it
            .padding(.top, -statusArea)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { statusArea = reachesUp ? $0 : 0 }
            .onDisappear { room.place(.bar, nil) }
        }
    }
}
