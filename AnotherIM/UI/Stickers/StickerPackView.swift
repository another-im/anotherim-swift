import SwiftUI
import UIKit

/// A sticker pack, or a sticker alone whose pack is not known: the summary, the count, the stickers in a grid (one of
/// a held pack removed from its menu), and at the foot the kit's wide button, Add to my stickers or Save sticker;
/// a held pack's bar menu removes it after a question.
struct StickerPackView: View {
    @ObservedObject var library: StickerLibrary
    let request: StickerPackRequest
    var hero: UIImage?

    @State private var fetched: TackyTypes.StickerPack?
    @State private var loadError: String?
    @State private var isLoading = false
    /// the pack's id after a sticker's removal renamed it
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
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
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
                        Text(String(localized: "Stickers.pack.removeMessage", defaultValue: "It goes from your other devices too"))
                    }
                }
            }
        }
        .tint(SharedStyle.Colors.Elements.active)
        .alert(.globalError, isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .task { await load() }
        .onDisappear { actions.cancelAll() }
    }
}

private extension StickerPackView {
    /// the held copy first, so a change made here shows at once
    var current: TackyTypes.StickerPack? {
        for id in [renamedID, request.packID, fetched?.id].compactMap(\.self) where !id.isEmpty {
            if let held = library.pack(id: id) { return held }
        }
        return fetched
    }

    var isHeld: Bool {
        current.map(library.holds) ?? false
    }

    var owner: String {
        let owner = StickerRules.packOwner(current?.uri ?? request.uri)
        return owner.isEmpty ? "?" : owner
    }

    func packContent(_ pack: TackyTypes.StickerPack) -> some View {
        let editable = isHeld && !(pack.restricted ?? false) && pack.stickers.count > 1
        let ownURLs = StickerRules.ownURLs(library.packs ?? [])
        let side = SharedStyle.scaled(72)
        return VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            if let summary = pack.summary, !summary.isEmpty {
                Text(summary)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            Text(String(localized: "Stickers.pack.count", defaultValue: "\(pack.stickers.count) stickers"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            if pack.restricted == true {
                Text(String(localized: "Stickers.pack.restricted", defaultValue: "This pack cannot be added"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: side), spacing: SharedStyle.Space.x4)], spacing: SharedStyle.Space.x4) {
                ForEach(pack.stickers, id: \.id) { sticker in
                    let url = sticker.url ?? ""
                    StickerPictureView(url: url, mime: sticker.mime, name: sticker.name ?? "", pictures: library.pictures, from: ownURLs.contains(url) ? "" : owner)
                        .padding(SharedStyle.Space.x4)
                        .frame(height: side)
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
            }
            .padding(.top, SharedStyle.Space.x4)
        }
    }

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
                SettingsQuietRow(text: String(localized: "Stickers.pack.loading", defaultValue: "Loading the sticker pack…"), isWorking: true)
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
            SignInButtonLabel(title: title, systemImage: systemImage, isWorking: isBusy)
        }
        .buttonStyle(.kitPrimary)
        .disabled(!enabled)
    }

    func load() async {
        await library.pictures.forgetFailures()
        if library.packs == nil { await library.read() }
        guard current == nil else { return }
        guard !request.uri.isEmpty else {
            loadError = String(localized: "Stickers.pack.none", defaultValue: "This sticker names no pack")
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
