import SwiftfulRouting
import SwiftUI
import WebKit

/// the running app over the window, unless it `docks` beside the chat (`MainScreen`), or its bar while it is put aside: at the foot of the list's column, which is the
/// whole window where there is no room for two, and the column as much shorter. sheets and covers lie over the bar, and it
/// steps aside for the keyboard, as telegram's does
struct WebxdcStage: ViewModifier {
    let host: WebxdcHost
    let docks: Bool
    @State private var isKeyboardUp = false
    @State private var foot: CGFloat = 0

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            content
            if let runner = host.minimized, !isKeyboardUp {
                WebxdcBar(runner: runner, card: host.card(runner.place))
                    // down to the home indicator, as the tabs' capsule
                    .padding(.bottom, -min(max(0, foot - SharedStyle.Space.x20), SharedStyle.Space.x12))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { foot = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
                  let screen = note.object as? UIScreen
            else { return }
            // a floating keyboard ends above the foot, one going away lies below it
            isKeyboardUp = frame.height > 0 && frame.minY < screen.bounds.maxY && frame.maxY >= screen.bounds.maxY
        }
        .fullScreenCover(item: Binding(get: { docks ? nil : host.shown }, set: { _ in })) { runner in
            RouterView { router in
                WebxdcScreen(router: router, runner: runner)
            }
        }
    }
}

/// says why an app is gone that the person did not close
struct WebxdcGoodbye: ViewModifier {
    let host: WebxdcHost
    @Environment(\.router) private var router

    func body(content: Content) -> some View {
        content.onChange(of: host.goodbye) { _, goodbye in
            guard let goodbye else { return }
            router.showStatusToast(.normal(
                iconName: "square.grid.2x2",
                title: String(localized: "Webxdc.closed.notInGroup", defaultValue: "\(goodbye.name) was closed: you are not in its group")
            ))
        }
    }
}

/// an app put aside, in one line: the cross, its icon and name, a dot when it has something for the person, the last line
/// its updates brought
struct WebxdcBar: View {
    static let height: CGFloat = SharedStyle.isMac ? 24 : 32
    /// a finger's room goes on under the bar, where nothing else takes a tap; the tabs and the message box over it keep theirs
    private static let reach = max(0, SharedStyle.Size.hitTarget - height)

    let runner: WebxdcRunner
    let card: WebxdcCard

    var body: some View {
        HStack(spacing: 0) {
            Button { runner.stop() } label: {
                Image(systemName: "xmark")
                    .font(SharedStyle.Fonts.subheadline.weight(.medium))
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: Self.height)
                    .modifier(Reach(under: Self.reach))
            }
            .buttonStyle(.plain)
            .kitLargeContent { Label(close, systemImage: "xmark") }
            .accessibilityLabel(close)
            Button { runner.restore() } label: {
                face.modifier(Reach(under: Self.reach))
            }
            .buttonStyle(.plain)
            .kitLargeContent { Text(runner.app.name) }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(String(localized: "Webxdc.bar.open", defaultValue: "Open \(runner.app.name)"))
            .accessibilityValue([waiting, news, line].compactMap { $0 }.joined(separator: ", "))
        }
        .padding(.horizontal, SharedStyle.Space.x4)
        .kitTextCap()
        .background(SharedStyle.Colors.Background.light.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { KitBarRule() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("webxdc.bar")
    }

    private var close: String { String(localized: "Webxdc.close", defaultValue: "Close app") }
    private var line: String { card.lines.last ?? runner.sender }

    private var waiting: String? {
        runner.isWaiting ? String(localized: "Webxdc.bar.waiting", defaultValue: "Waiting for you") : nil
    }

    private var news: String? {
        runner.hasNews ? String(localized: "Webxdc.bar.news", defaultValue: "New update") : nil
    }

    private var face: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            icon
            ViewThatFits(in: .horizontal) {
                HStack(spacing: SharedStyle.Space.x8) {
                    name
                    Text(line)
                        .font(SharedStyle.Fonts.footnote)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(minWidth: SharedStyle.Space.x48, idealWidth: SharedStyle.Space.x48, maxWidth: .infinity, alignment: .leading)
                }
                // a long name leaves the line no room: it is cut and the dot stays, clear of the screen's round corner
                name
                    .padding(.trailing, SharedStyle.Space.x12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .lineLimit(1)
        .frame(minHeight: Self.height)
    }

    private var name: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            Text(runner.app.name)
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.main)
            if runner.hasNews || runner.isWaiting {
                Circle()
                    .fill(SharedStyle.Colors.Elements.active)
                    .frame(width: SharedStyle.Space.x8, height: SharedStyle.Space.x8)
            }
        }
    }

    @ViewBuilder private var icon: some View {
        let side = SharedStyle.isMac ? SharedStyle.Space.x16 : SharedStyle.Space.x20
        if let image = card.icon {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.x4))
        } else {
            Image(systemName: "square.grid.2x2.fill")
                .font(SharedStyle.Fonts.footnote)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .frame(width: side, height: side)
        }
    }

    private struct Reach: ViewModifier {
        let under: CGFloat

        func body(content: Content) -> some View {
            content
                .padding(.bottom, under)
                .contentShape(Rectangle())
                .padding(.bottom, -under)
        }
    }
}

/// a running app over the whole screen or in a column beside the chat: the cross, its name and who sent it, the way down to the bar, the app
struct WebxdcScreen: View {
    let router: AnyRouter
    let runner: WebxdcRunner
    var isDocked = false
    @State private var width: CGFloat = 0
    /// how far the header was pulled down
    @State private var pull: CGFloat = 0
    @GestureState private var isPulling = false

    var body: some View {
        ZStack {
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()
            if let webView = runner.webView {
                WebxdcWebView(webView: webView)
            }
        }
        .ignoresSafeArea(.keyboard)
        .kitBar {
            KitCloseButton { runner.stop() }
        } title: {
            KitBarTitle(title: runner.app.name, subtitle: runner.sender)
                .background { grip }
                .gesture(pullDown, isEnabled: !isDocked)
        } trailing: {
            KitBarButton(systemImage: "chevron.down", label: String(localized: "Webxdc.minimize", defaultValue: "Minimize")) { runner.minimize() }
            if let source = runner.sourceCode {
                Menu {
                    Button(String(localized: "Webxdc.source", defaultValue: "Source code…")) {
                        Task { await runner.openLink(source) }
                    }
                } label: {
                    KitBarGlyph(systemImage: "ellipsis")
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: isDocked, initial: true) { runner.isDocked = isDocked }
        // let go too early, or taken away by the system
        .onChange(of: isPulling) {
            if !isPulling, !runner.isMinimized { withAnimation(SharedStyle.Motion.bar) { pull = 0 } }
        }
        .offset(y: pull)
        .background { SharedStyle.Colors.Background.light.ignoresSafeArea() }
        .alert(runner.question?.title ?? "", isPresented: isAsked(runner.question?.id), presenting: runner.question) { question in
            if question.field != nil { TextField("", text: Bindable(runner).words) }
            // with nothing to say no to, ok is the way out: the system adds a cancel beside "close app" otherwise
            Button(question.yes, role: question.hasNo ? nil : .cancel) { runner.reply(question.field == nil ? "" : runner.words) }
            if question.hasNo { Button(role: .cancel) { runner.reply(nil) } label: { Text(.globalCancel) } }
            if question.offersClosing {
                Button(String(localized: "Webxdc.close", defaultValue: "Close app"), role: .destructive) { runner.stop() }
            }
        } message: { question in
            Text(verbatim: question.text)
        }
        .onChange(of: runner.notice, initial: true) { _, notice in
            guard let notice else { return }
            router.showStatusToast(.warning(title: notice))
            runner.notice = nil
        }
    }

    /// the header between its buttons, never the app's own area: that one keeps its swipes
    private var grip: some View {
        Color.clear
            .frame(width: max(0, width - 4 * SharedStyle.Size.hitTarget - 2 * SharedStyle.Space.x12), height: SharedStyle.Size.hitTarget)
            .contentShape(Rectangle())
    }

    private var pullDown: some Gesture {
        DragGesture(minimumDistance: SharedStyle.Space.x8, coordinateSpace: .global)
            .updating($isPulling) { _, state, _ in state = true }
            .onChanged { pull = max(0, $0.translation.height) }
            .onEnded { drag in
                if drag.translation.height > 80 || drag.predictedEndTranslation.height > 240 { runner.minimize() }
            }
    }

    /// the alert's own closing answers its question, never the one that came after it
    private func isAsked(_ id: UUID?) -> Binding<Bool> {
        Binding(
            get: { runner.question != nil },
            set: { if !$0, let id, runner.question?.id == id { runner.reply(nil) } }
        )
    }
}

private struct WebxdcWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context _: Context) -> WKWebView { webView }

    func updateUIView(_: WKWebView, context _: Context) {}
}
