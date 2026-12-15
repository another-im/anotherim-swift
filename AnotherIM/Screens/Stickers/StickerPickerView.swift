import SwiftUI

/// The composer's sticker picker (anotherim-js views/sticker-picker.ts),
/// in a sheet with detents on the phone and a popover over the composer in
/// the wide window. A search over everything (a sticker's name and its
/// `suggest` words, as Gajim searches); a row of tabs, the clock first (the
/// account's last sent stickers), then each pack as its first sticker's
/// picture, a long press on one offering Open pack and Remove pack; under
/// them the pack's name and its stickers in square cells, a tap sending one
/// to the open chat and closing the picker, a long press offering Send and
/// Open pack. "+" opens the Stickers page, where packs are found and added.
/// The pictures are the reader's own (`StickerPictures`, no `-auto`).
struct StickerPickerView: View {
    @ObservedObject var library: StickerLibrary
    let onSend: @MainActor (PackSticker) -> Void

    @State private var picked: StickerTab?
    @State private var query = ""
    @State private var path: [StickerRoute] = []
    @State private var removal: TackyTypes.StickerPack?
    @State private var actionError: String?
    @State private var actions = StickerViewTasks()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                tabs
                Divider()
                grid
            }
            .navigationTitle(String(localized: "Stickers.title", defaultValue: "Stickers"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(String(localized: "Stickers.search", defaultValue: "Search stickers"))
            )
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: StickerRoute.packs) {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(String(localized: "Stickers.addPacks", defaultValue: "Add stickers"))
                }
            }
            .stickerDestinations(library)
        }
        .confirmationDialog(
            removal.map { String(localized: "Stickers.pack.removeTitle", defaultValue: "Remove pack \(StickerRules.title(of: $0))?") } ?? "",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible,
            presenting: removal
        ) { pack in
            Button(String(localized: "Stickers.pack.removeConfirm", defaultValue: "Remove"), role: .destructive) {
                remove(pack)
            }
        } message: { _ in
            Text(String(localized: "Stickers.pack.removeMessage", defaultValue: "It goes from your other devices too"))
        }
        .alert(
            .globalError,
            isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .task {
            await library.pictures.forgetFailures()
            // Read on first use and followed on `<PacksChanged>` since: an
            // opening reads only while there is no list yet.
            if library.packs == nil { await library.read() }
        }
        .onDisappear { actions.cancelAll() }
    }
}

private extension StickerPickerView {
    var packs: [TackyTypes.StickerPack] { library.packs ?? [] }

    var shownTab: StickerTab? {
        StickerRules.shownTab(picked: picked, packs: packs, hasRecents: !library.recents.isEmpty)
    }

    var sections: [StickerSection] {
        StickerRules.sections(
            packs: packs,
            recents: library.recents,
            tab: shownTab,
            query: query,
            recentTitle: String(localized: "Stickers.recent", defaultValue: "Recently sent")
        )
    }

    var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SharedStyle.Space.x2) {
                if !library.recents.isEmpty {
                    tabButton(.recent, label: String(localized: "Stickers.recent", defaultValue: "Recently sent")) {
                        Image(systemName: "clock")
                            .font(SharedStyle.Fonts.glyph)
                    }
                }
                ForEach(packs, id: \.id) { pack in
                    tabButton(.pack(pack.id), label: StickerRules.title(of: pack)) {
                        if let first = pack.stickers.first {
                            StickerPictureView(url: first.url ?? "", mime: first.mime, name: first.name ?? "", pictures: library.pictures)
                        } else {
                            Image(systemName: "square.dashed")
                        }
                    }
                    .kitHoldMenu {
                        [
                            openPackItem(pack),
                            .item(KitMenuItem(
                                id: "pack.remove", title: String(localized: "Stickers.pack.remove", defaultValue: "Remove pack…"), systemImage: "trash",
                                role: .destructive
                            ) { removal = pack })
                        ]
                    }
                }
            }
            .padding(.horizontal, SharedStyle.Space.x8)
            .padding(.vertical, SharedStyle.Space.x4)
        }
    }

    func tabButton(_ tab: StickerTab, label: String, @ViewBuilder content: () -> some View) -> some View {
        let selected = !isSearching && tab == shownTab
        return Button {
            query = ""
            picked = tab
        } label: {
            content()
                .frame(width: 28, height: 28)
                .padding(SharedStyle.Space.x6)
                .foregroundStyle(selected ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
                .background(
                    selected ? SharedStyle.Colors.Elements.active.opacity(0.14) : Color.clear,
                    in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    var grid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(sections) { section in
                    Text(section.title)
                        .font(SharedStyle.Fonts.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(1)
                        .padding(.horizontal, SharedStyle.Space.x4)
                        .padding(.top, SharedStyle.Space.x12)
                        .padding(.bottom, SharedStyle.Space.x6)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: SharedStyle.Space.x4)], spacing: SharedStyle.Space.x4) {
                        ForEach(section.items) { item in
                            cell(item)
                        }
                    }
                }
                if sections.isEmpty {
                    empty
                }
            }
            .padding(.horizontal, SharedStyle.Space.x8)
            .padding(.bottom, SharedStyle.Space.x8)
        }
    }

    func cell(_ item: PackSticker) -> some View {
        Button {
            send(item)
        } label: {
            StickerPictureView(url: item.sticker.url ?? "", mime: item.sticker.mime, name: item.sticker.name ?? "", pictures: library.pictures)
                .padding(SharedStyle.Space.x4)
                .frame(height: 72)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((item.sticker.name ?? "").isEmpty ? String(localized: "Stickers.sticker", defaultValue: "Sticker") : item.sticker.name ?? "")
        .kitHoldMenu {
            [
                .item(KitMenuItem(id: "sticker.send", title: String(localized: "Stickers.send", defaultValue: "Send"), systemImage: "paperplane") { send(item) }),
                openPackItem(item.pack)
            ]
        }
    }

    @ViewBuilder
    var empty: some View {
        Group {
            if library.packs == nil {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if !packs.isEmpty {
                Text(String(localized: "Stickers.noMatch", defaultValue: "No sticker matches that"))
            } else {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    Text(String(localized: "Stickers.none", defaultValue: "No stickers yet: find packs with +"))
                    if let error = library.error {
                        Text(error)
                    }
                }
            }
        }
        .font(SharedStyle.Fonts.subheadline)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .padding(.vertical, SharedStyle.Space.x16)
        .padding(.horizontal, SharedStyle.Space.x4)
    }

    func send(_ item: PackSticker) {
        onSend(item)
        dismiss()
    }

    func openPackItem(_ pack: TackyTypes.StickerPack) -> KitMenuEntry {
        .item(KitMenuItem(id: "pack.open", title: String(localized: "Stickers.pack.open", defaultValue: "Open pack"), systemImage: "square.grid.2x2") {
            open(pack)
        })
    }

    func open(_ pack: TackyTypes.StickerPack) {
        path.append(.pack(StickerPackRequest(packID: pack.id, uri: pack.uri ?? "")))
    }

    func remove(_ pack: TackyTypes.StickerPack) {
        actions.run {
            try await library.removePack(id: pack.id)
        } onError: { error in
            actionError = XMPPError.from(error).message
        }
    }
}
