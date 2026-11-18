import SwiftUI
import UIKit

/// Which pack a sticker pack page shows: a held one by its id, or the pack
/// at a URI (a received sticker's `sticker_pack_uri`, the catalogue's), and
/// the sticker tapped to get there, drawn large while the pack loads and
/// saved on its own when it names no pack.
struct StickerPackRequest: Hashable, Identifiable, Sendable {
    var packID = ""
    var uri = ""
    var url = ""
    var mime = ""
    var name = ""

    var id: String { [packID, uri, url].joined(separator: "\n") }
}

/// Where the sticker screens push to, inside whichever navigation stack
/// shows them (the picker's, a pack sheet's, the Stickers page's).
enum StickerRoute: Hashable, Sendable {
    case packs
    case pack(StickerPackRequest)
}

extension View {
    /// The sticker screens' destinations, for the stack at whose root this is.
    func stickerDestinations(_ library: StickerLibrary) -> some View {
        navigationDestination(for: StickerRoute.self) { route in
            switch route {
            case .packs:
                StickerPacksScreen(library: library)

            case .pack(let request):
                StickerPackView(library: library, request: request)
            }
        }
    }
}

/// The sticker pack page (anotherim-js views/sticker-pack-sheet.ts): what a
/// tap on a sticker in a chat opens (the user, 2026-10-21: "when i clicking
/// to sticker someone sent - it should direct me to this pack and I may add
/// this pack to my collection or not"), and a pack of the picker or the
/// Stickers page. Given a URI it asks `stickers fetch_pack` -- the tapped
/// sticker large and a line saying so meanwhile -- then draws the pack's
/// name, summary and count and its stickers in a grid, with one button:
/// "Add to my stickers" (`import_pack`), or "In your stickers" when the
/// account holds it, whose removal is on the menu. A restricted pack says it
/// cannot be added. A sticker with no pack, or whose pack could not be
/// fetched, is offered on its own: "Save sticker" (`stickers add`). A long
/// press on a sticker of a held pack takes it out (`stickers remove`),
/// which publishes the pack under a new id the page follows.
struct StickerPackView: View {
    @ObservedObject var library: StickerLibrary
    let request: StickerPackRequest
    /// The tapped sticker as the chat drew it.
    var hero: UIImage?

    @State private var fetched: TackyTypes.StickerPack?
    @State private var loadError: String?
    @State private var isLoading = false
    /// The held pack's id since a sticker was taken out of it.
    @State private var renamedID: String?
    @State private var isBusy = false
    @State private var saved = false
    @State private var confirmsRemoval = false
    @State private var actionError: String?
    @State private var actions = StickerViewTasks()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x12) {
                if let pack = current {
                    packContent(pack)
                } else {
                    alone
                }
            }
            .padding(SharedStyle.Space.x16)
        }
        .safeAreaInset(edge: .bottom) {
            action
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.bottom, SharedStyle.Space.x8)
        }
        .navigationTitle(current.map(StickerRules.title(of:)) ?? String(localized: "Stickers.sticker", defaultValue: "Sticker"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let pack = current, isHeld {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(role: .destructive) {
                            confirmsRemoval = true
                        } label: {
                            Label(String(localized: "Stickers.pack.remove", defaultValue: "Remove pack…"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel(String(localized: "Stickers.more", defaultValue: "More"))
                    .confirmationDialog(
                        String(localized: "Stickers.pack.removeTitle", defaultValue: "Remove pack \(StickerRules.title(of: pack))?"),
                        isPresented: $confirmsRemoval,
                        titleVisibility: .visible
                    ) {
                        Button(String(localized: "Stickers.pack.removeConfirm", defaultValue: "Remove"), role: .destructive) {
                            remove(pack)
                        }
                    } message: {
                        Text(String(localized: "Stickers.pack.removeMessage", defaultValue: "It goes from your other devices too."))
                    }
                }
            }
        }
        .alert(
            .globalError,
            isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .task { await load() }
        .onDisappear { actions.cancelAll() }
    }
}

// MARK: - Content
private extension StickerPackView {
    /// A held pack as the account's own list has it now (a removal since
    /// shows once `<PacksChanged>` is read: till then the pack under its
    /// old id), else the pack fetched.
    var current: TackyTypes.StickerPack? {
        for id in [renamedID, request.packID, fetched?.id].compactMap(\.self) where !id.isEmpty {
            if let held = library.pack(id: id) { return held }
        }
        return fetched
    }

    var isHeld: Bool {
        current.map(library.holds) ?? false
    }

    /// The pack's owner, whose files its stickers are; `?` for none, which
    /// libtacky's autofetch rule refuses, so they wait for a tap.
    var owner: String {
        let owner = StickerRules.packOwner(current?.uri ?? request.uri)
        return owner.isEmpty ? "?" : owner
    }

    func packContent(_ pack: TackyTypes.StickerPack) -> some View {
        let editable = isHeld && !(pack.restricted ?? false) && pack.stickers.count > 1
        return VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            if let summary = pack.summary, !summary.isEmpty {
                Text(summary)
                    .font(SharedStyle.Fonts.callout)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            Text(String(localized: "Stickers.pack.count", defaultValue: "\(pack.stickers.count) stickers"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            if pack.restricted == true {
                Text(String(localized: "Stickers.pack.restricted", defaultValue: "This pack cannot be added."))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            let ownURLs = StickerRules.ownURLs(library.packs ?? [])
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: SharedStyle.Space.x4)], spacing: SharedStyle.Space.x4) {
                ForEach(pack.stickers, id: \.id) { sticker in
                    cell(sticker, of: pack, editable: editable, own: ownURLs.contains(sticker.url ?? ""))
                }
            }
            .padding(.top, SharedStyle.Space.x4)
        }
    }

    func cell(_ sticker: TackyTypes.Sticker, of pack: TackyTypes.StickerPack, editable: Bool, own: Bool) -> some View {
        let url = sticker.url ?? ""
        return StickerPictureView(url: url, mime: sticker.mime, name: sticker.name ?? "", pictures: library.pictures, from: own ? "" : owner)
            .padding(SharedStyle.Space.x4)
            .frame(height: 72)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .contextMenu {
                if editable {
                    Button(role: .destructive) {
                        removeSticker(sticker, from: pack)
                    } label: {
                        Label(String(localized: "Stickers.sticker.remove", defaultValue: "Remove sticker"), systemImage: "trash")
                    }
                }
            }
    }

    /// The tapped sticker large, and how the pack's read stands.
    var alone: some View {
        VStack(spacing: SharedStyle.Space.x12) {
            Group {
                if let hero {
                    Image(uiImage: hero)
                        .resizable()
                        .scaledToFit()
                } else if !request.url.isEmpty {
                    StickerPictureView(url: request.url, mime: request.mime, name: request.name, pictures: library.pictures, from: owner)
                }
            }
            .frame(maxWidth: 192, maxHeight: 192)
            .frame(maxWidth: .infinity)
            .padding(.vertical, SharedStyle.Space.x4)

            if isLoading {
                HStack(spacing: SharedStyle.Space.x4) {
                    ProgressView()
                    Text(String(localized: "Stickers.pack.loading", defaultValue: "Loading the sticker pack…"))
                }
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else if let loadError {
                Text(loadError)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
            }
        }
    }

    @ViewBuilder
    var action: some View {
        if let pack = current {
            if pack.restricted == true {
                EmptyView()
            } else if isHeld {
                wideButton(String(localized: "Stickers.pack.held", defaultValue: "In your stickers"), systemImage: "checkmark", enabled: false) {}
            } else {
                wideButton(String(localized: "Stickers.pack.add", defaultValue: "Add to my stickers"), systemImage: "plus", enabled: !isBusy) {
                    add(pack)
                }
            }
        } else if !isLoading, request.url.lowercased().hasPrefix("https://") {
            wideButton(
                saved ? String(localized: "Stickers.sticker.saved", defaultValue: "Saved") : String(localized: "Stickers.sticker.save", defaultValue: "Save sticker"),
                systemImage: saved ? "checkmark" : "square.and.arrow.down",
                enabled: !isBusy && !saved
            ) {
                save()
            }
        }
    }

    func wideButton(_ title: String, systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(SharedStyle.Fonts.callout.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(SharedStyle.Colors.Elements.activeFill)
        .disabled(!enabled)
    }
}

// MARK: - Actions
private extension StickerPackView {
    func load() async {
        await library.pictures.forgetFailures()
        if library.packs == nil { await library.read() }
        guard current == nil else { return }
        guard !request.uri.isEmpty else {
            loadError = String(localized: "Stickers.pack.none", defaultValue: "This sticker names no pack.")
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            fetched = try await library.fetchPack(uri: request.uri)
        } catch is CancellationError {
        } catch {
            loadError = XMPPError.from(error).message
        }
    }

    func run(_ body: @escaping @MainActor () async throws -> Void) {
        isBusy = true
        actions.run {
            defer { isBusy = false }
            try await body()
        } onError: { error in
            actionError = XMPPError.from(error).message
        }
    }

    func add(_ pack: TackyTypes.StickerPack) {
        let uri = (pack.uri ?? "").isEmpty ? request.uri : pack.uri ?? ""
        run { try await library.importPack(uri: uri) }
    }

    func remove(_ pack: TackyTypes.StickerPack) {
        run {
            try await library.removePack(id: pack.id)
            dismiss()
        }
    }

    func removeSticker(_ sticker: TackyTypes.Sticker, from pack: TackyTypes.StickerPack) {
        run {
            renamedID = try await library.removeSticker(sticker, from: pack)
        }
    }

    func save() {
        let url = request.url
        run {
            try await library.save(url: url)
            saved = true
        }
    }
}
