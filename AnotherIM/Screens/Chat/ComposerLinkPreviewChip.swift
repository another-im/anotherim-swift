import SwiftUI

/// The composer's link preview (the setting `link_previews` at `always`,
/// XEP-0511), anotherim-js `state/link-previews.ts`. Nothing is fetched
/// while the user types or pastes: a link pasted and deleted unsent must
/// not have been fetched already. While the words have an https address the
/// composer offers it as a chip with Show preview and a cross. Only a tap
/// on Show preview asks libtacky's `linkmeta preview` before the send, and
/// the chip then shows what will be attached; otherwise the page is read at
/// Send by libtacky's send itself, as the setting says. The cross sends
/// with `link_preview` 0: nothing attached, nothing fetched. libtacky keeps
/// an answer ten minutes, so the send reuses the page it read for the chip.
///
/// One chat's composer: the chat view model owns it (`ChatViewModel.linkPreviews`)
/// and tells it every new draft (`typed`, web's `typed()`): the first link
/// is found there once, not on every redraw, and what was done about a
/// link is forgotten as soon as the draft's first link is another.
@MainActor
final class ComposerLinkPreviews: ObservableObject {
    /// What the chip shows for the words in the field.
    enum Chip: Equatable {
        /// An address offered before any preview is read; `loading` while Show preview is out.
        case offer(url: String, host: String, loading: Bool)
        /// The preview that goes with the words.
        case preview(TackyLinkPreview)
    }

    /// The address the user acted on (Show preview, the cross), and what came of it.
    struct Entry: Equatable {
        let url: String
        var preview: TackyLinkPreview?
        var dismissed = false
        /// Show preview was tapped: asked, or answered.
        var asked = false
        /// The answer had nothing to show, or was a refusal.
        var failed = false
    }

    @Published private(set) var setting: TackyLinkPreviewSetting
    @Published private(set) var entry: Entry?
    /// The draft's first https address, `""` for none.
    @Published private(set) var link = ""

    private let fetch: @MainActor (String) async throws -> TackyTypes.LinkMetadata
    private var watchTask: Task<Void, Never>?

    init(setting: TackyLinkPreviewSetting = .sender, fetch: @escaping @MainActor (String) async throws -> TackyTypes.LinkMetadata) {
        self.setting = setting
        self.fetch = fetch
    }

    /// The chat's model: previews fetched for `acc`, the setting read now
    /// and followed as it changes (Settings, another window).
    convenience init(appEnv: AppEnvironment, acc: String) {
        self.init { url in
            try await appEnv.api().linkmetaPreview(acc, url: url)
        }
        watchTask = Task { [weak self] in
            guard let runtime = try? appEnv.xmppRuntime() else { return }
            // Subscribed before the read, so a change between the two is not lost.
            let changes = await runtime.events { event in
                if case .settingChanged(let key, _) = event.kind { return key == TackyLinkPreviewSetting.settingKey }
                return false
            }
            let current = await runtime.api.linkPreviewSetting()
            self?.apply(current)
            for await event in changes {
                if case .settingChanged(_, let value) = event.kind {
                    self?.apply(TackyLinkPreviewSetting(setting: value))
                }
            }
        }
    }

    deinit {
        watchTask?.cancel()
    }

    /// Whether the composer previews at all: only libtacky's send makes ours, and only at `always`.
    var isActive: Bool {
        setting == .always
    }

    func apply(_ setting: TackyLinkPreviewSetting) {
        guard setting != self.setting else { return }
        self.setting = setting
        if setting != .always { entry = nil }
    }

    /// The draft changed: its first link is found again, and the chip's
    /// entry goes when that link is no longer the one it was about.
    func typed(_ text: String) {
        let url = LinkPreviewRules.firstHttpsLink(text)
        if url != link { link = url }
        if let entry, entry.url != url { self.entry = nil }
    }

    /// The chip for the draft: the address offered, its preview, or none
    /// (no https link, the setting off, removed, or nothing to show).
    var chip: Chip? {
        guard isActive else { return nil }
        let url = link
        guard !url.isEmpty else { return nil }
        guard let entry, entry.url == url else {
            return .offer(url: url, host: LinkPreviewRules.webHost(url) ?? url, loading: false)
        }
        if entry.dismissed || entry.failed { return nil }
        if let preview = entry.preview { return .preview(preview) }
        return .offer(url: url, host: LinkPreviewRules.webHost(url) ?? url, loading: entry.asked)
    }

    /// Show preview: the one fetch before Send, at the user's asking.
    func show() {
        guard isActive else { return }
        let url = link
        guard !url.isEmpty else { return }
        if let entry, entry.url == url, entry.asked || entry.dismissed { return }
        entry = Entry(url: url, asked: true)
        Task { [weak self] in
            let meta = try? await self?.fetch(url)
            self?.settle(url, meta)
        }
    }

    /// The cross: this address goes without a preview.
    func dismiss() {
        guard !link.isEmpty else { return }
        entry = Entry(url: link, dismissed: true)
    }

    /// The words go: `false` when they go without a preview (the chip was
    /// removed from the address that is still their first), else `nil`,
    /// which leaves it to the setting; the chip goes with them.
    func take(_ body: String) -> Bool? {
        let taken = entry
        entry = nil
        guard isActive, let taken, taken.dismissed, LinkPreviewRules.firstHttpsLink(body) == taken.url else { return nil }
        return false
    }

    /// The words came back (a scheduling refused): what was done about
    /// their link comes back with them, so a resend does not attach a
    /// preview the user removed. A fetch that was out when they went has
    /// lost its answer: that link is offered afresh.
    func restore(_ taken: Entry?) {
        guard let taken, taken.url == link, entry == nil else { return }
        if taken.asked, taken.preview == nil, !taken.failed { return }
        entry = taken
    }

    private func settle(_ url: String, _ meta: TackyTypes.LinkMetadata?) {
        // Still the address asked about.
        guard var current = entry, current.url == url, !current.dismissed else { return }
        if let meta, let preview = LinkPreviewRules.preview(
            url: meta.url.isEmpty ? url : meta.url, title: meta.title ?? "", description: meta.description ?? "",
            site: meta.site ?? "", image: meta.image ?? ""
        ) {
            current.preview = preview
        } else {
            current.failed = true
        }
        entry = current
    }
}

/// The chip over the composer's field (anotherim-js `views/composer.ts`,
/// `#linkChip` and `#linkOfferChip`): the address's host with "A preview
/// goes with the link when you send it", Show preview and a cross; once
/// shown, the picture, the site and the title, and the cross. Drawn only
/// in a chat whose screen put the model into the environment, and never
/// while a message is being edited: a correction carries no preview.
struct ComposerLinkPreviewChip: View {
    @Environment(\.composerLinkPreviews) private var model

    let isEditing: Bool

    var body: some View {
        if let model, !isEditing {
            ComposerLinkPreviewChipContent(model: model)
        }
    }
}

private struct ComposerLinkPreviewChipContent: View {
    @ObservedObject var model: ComposerLinkPreviews

    var body: some View {
        if let chip = model.chip {
            HStack(spacing: SharedStyle.Space.x8) {
                Capsule()
                    .fill(SharedStyle.Colors.Elements.active)
                    .frame(width: 3)
                    .frame(maxHeight: .infinity)
                switch chip {
                case let .offer(_, host, loading):
                    lines(host, String(localized: "Chat.linkPreview.offer", defaultValue: "A preview goes with the link when you send it"))
                    Spacer(minLength: 0)
                    if loading {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel(String(localized: "Chat.linkPreview.loading", defaultValue: "Loading…"))
                    } else {
                        Button(String(localized: "Chat.linkPreview.show", defaultValue: "Show preview")) {
                            model.show()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .tint(SharedStyle.Colors.Elements.active)
                    }

                case let .preview(preview):
                    if let image = LinkPreviewImageCache.image(preview) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 36, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .accessibilityHidden(true)
                    }
                    lines(preview.site.isEmpty ? preview.host : preview.site, [preview.title, preview.summary].first { !$0.isEmpty } ?? preview.url)
                    Spacer(minLength: 0)
                }
                Button {
                    model.dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Chat.linkPreview.remove", defaultValue: "Remove link preview"))
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, SharedStyle.Space.x8)
            .padding(.vertical, SharedStyle.Space.x6)
            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
            .accessibilityElement(children: .contain)
        }
    }

    private func lines(_ headline: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
            Text(headline)
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .lineLimit(1)
            Text(detail)
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .lineLimit(2)
        }
    }
}
