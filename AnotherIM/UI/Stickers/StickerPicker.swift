import SwiftUI
import UIKit

/// The composer's stickers (anotherim-js sticker-picker.ts), a sheet on the phone and a popover over the
/// composer in the wide window: under the bar a search over every sticker's name and words, and the tabs, the
/// clock first (the last sent), then each pack as its first sticker (its long press: Open pack, Remove pack…);
/// under them the pack's stickers in square cells, a tap sending one and closing, a long press Send and Open
/// pack. "+" opens the Stickers page, where packs are found and added. The pictures are the reader's own.
struct StickerPicker: View {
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
            grid
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
                .kitBar(
                    leading: { KitCloseButton { dismiss() } },
                    title: { KitBarTitle(title: String(localized: "Stickers.title", defaultValue: "Stickers")) },
                    trailing: {
                        KitBarButton(systemImage: "plus", label: String(localized: "Stickers.addPacks", defaultValue: "Add stickers")) {
                            path.append(.packs)
                        }
                    },
                    strip: { searchAndTabs }
                )
                .stickerDestinations(library)
        }
        .confirmationDialog(
            removal.map { String(localized: "Stickers.pack.removeTitle", defaultValue: "Remove pack \(StickerRules.title(of: $0))?") } ?? "",
            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible,
            presenting: removal
        ) { pack in
            Button(String(localized: "Stickers.pack.removeConfirm", defaultValue: "Remove"), role: .destructive) { remove(pack) }
        } message: { _ in
            Text(String(localized: "Stickers.pack.removeMessage", defaultValue: "It goes from your other devices too"))
        }
        .alert(.globalError, isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
        .task {
            await library.pictures.forgetFailures()
            // read on first use and followed on `<PacksChanged>` since
            if library.packs == nil { await library.read() }
        }
        .onDisappear { actions.cancelAll() }
    }
}

private extension StickerPicker {
    var packs: [TackyTypes.StickerPack] { library.packs ?? [] }

    var shownTab: StickerTab? {
        StickerRules.shownTab(picked: picked, packs: packs, hasRecents: !library.recents.isEmpty)
    }

    var sections: [StickerSection] {
        StickerRules.sections(packs: packs, recents: library.recents, tab: shownTab, query: query, recentTitle: recentTitle)
    }

    var recentTitle: String {
        String(localized: "Stickers.recent", defaultValue: "Recently sent")
    }

    var isSearching: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var searchAndTabs: some View {
        VStack(spacing: 0) {
            KitSearchField(prompt: String(localized: "Stickers.search", defaultValue: "Search stickers"), text: $query)
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.vertical, SharedStyle.Space.x6)
            if !packs.isEmpty || !library.recents.isEmpty {
                KitPictureTabs(
                    tabs: tabs,
                    selection: isSearching ? nil : shownTab,
                    onSelect: { tab in
                        query = ""
                        picked = tab
                    },
                    picture: { tab in tabPicture(tab) },
                    menu: tabMenu
                )
            }
        }
    }

    var tabs: [KitPictureTab<StickerTab>] {
        var list: [KitPictureTab<StickerTab>] = []
        if !library.recents.isEmpty { list.append(.init(id: .recent, label: recentTitle)) }
        list += packs.map { .init(id: .pack($0.id), label: StickerRules.title(of: $0)) }
        return list
    }

    @ViewBuilder func tabPicture(_ tab: StickerTab) -> some View {
        if case .pack(let id) = tab, let pack = packs.first(where: { $0.id == id }) {
            if let first = pack.stickers.first {
                StickerPicture(url: first.url ?? "", mime: first.mime, name: first.name ?? "", pictures: library.pictures)
            } else {
                Image(systemName: "square.dashed")
            }
        } else {
            Image(systemName: "clock").font(SharedStyle.Fonts.glyph)
        }
    }

    func tabMenu(_ tab: StickerTab) -> [KitMenuEntry] {
        guard case .pack(let id) = tab, let pack = packs.first(where: { $0.id == id }) else { return [] }
        return [
            .item(KitMenuItem(id: "open", title: String(localized: "Stickers.pack.open", defaultValue: "Open pack"), systemImage: "square.grid.2x2") { open(pack) }),
            .item(KitMenuItem(id: "remove", title: String(localized: "Stickers.pack.remove", defaultValue: "Remove pack…"), systemImage: "trash", role: .destructive) { removal = pack })
        ]
    }

    var grid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(sections) { section in
                    KitSectionTitle(text: section.title)
                        .lineLimit(1)
                        .padding(.horizontal, SharedStyle.Space.x8)
                        .padding(.top, SharedStyle.Space.x12)
                        .padding(.bottom, SharedStyle.Space.x6)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: StickerPicture.cell), spacing: SharedStyle.Space.x4)], spacing: SharedStyle.Space.x4) {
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
        .scrollDismissesKeyboard(.immediately)
    }

    func cell(_ item: PackSticker) -> some View {
        Button { send(item) } label: {
            StickerPicture(url: item.sticker.url ?? "", mime: item.sticker.mime, name: item.sticker.name ?? "", pictures: library.pictures)
                .padding(SharedStyle.Space.x4)
                .frame(height: StickerPicture.cell)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityLabel((item.sticker.name ?? "").isEmpty ? String(localized: "Stickers.sticker", defaultValue: "Sticker") : item.sticker.name ?? "")
        .kitHoldMenu {
            [
                .item(KitMenuItem(id: "send", title: String(localized: "Stickers.send", defaultValue: "Send"), systemImage: "paperplane") { send(item) }),
                .item(KitMenuItem(id: "open", title: String(localized: "Stickers.pack.open", defaultValue: "Open pack"), systemImage: "square.grid.2x2") { open(item.pack) })
            ]
        }
    }

    @ViewBuilder var empty: some View {
        if library.packs == nil {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, SharedStyle.Space.x32)
        } else if !packs.isEmpty {
            KitEmptyState(title: String(localized: "Stickers.noMatch", defaultValue: "No sticker matches that"), systemImage: "magnifyingglass")
                .padding(.top, SharedStyle.Space.x32)
        } else {
            KitEmptyState(
                title: String(localized: "Stickers.none", defaultValue: "No stickers yet: find packs with +"),
                systemImage: "face.smiling",
                message: library.error
            ) {
                Button(String(localized: "Stickers.addPacks", defaultValue: "Add stickers")) { path.append(.packs) }
                    .buttonStyle(.kitSecondary)
            }
            .padding(.top, SharedStyle.Space.x32)
        }
    }

    func send(_ item: PackSticker) {
        onSend(item)
        dismiss()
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

/// A sticker's picture in a cell, fitted to the space given: the decoded image once here (`StickerPictures`), a
/// dim square meanwhile, the load where the autofetch rule held it back or it failed, a tap then loading it as the
/// reader's own ask. One that moves is never fetched: its emoji stands for it.
struct StickerPicture: View {
    let url: String
    let mime: String
    let name: String
    let pictures: StickerPictures
    /// `""` for the reader's own pictures; else whose they are (the pack's owner)
    var from = ""

    /// a cell's side in a grid of stickers
    static let cell: CGFloat = 72

    @State private var image: UIImage?
    @State private var failed = false
    /// taps on the load; each asks again, as the reader's own
    @State private var taps = 0

    var body: some View {
        ZStack {
            if let image = image ?? StickerPictures.cached(url) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if !StickerRules.isStill(mime: mime, url: url) {
                Text(name)
                    .font(SharedStyle.Fonts.largeTitle)
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
            } else if failed {
                Button {
                    failed = false
                    taps += 1
                } label: {
                    ground.overlay {
                        Image(systemName: "arrow.down")
                            .font(SharedStyle.Fonts.glyph)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Chat.Attachments.tapToLoad", defaultValue: "Tap to load"))
            } else {
                ground
            }
        }
        // the view's own task: a cell scrolled away calls its ask off
        .task(id: Load(url: url, taps: taps)) {
            guard image == nil, StickerRules.isStill(mime: mime, url: url) else { return }
            let got = await pictures.image(url: url, from: from, automatic: taps == 0)
            guard !Task.isCancelled else { return }
            image = got
            failed = got == nil
        }
        .accessibilityLabel(name.isEmpty ? String(localized: "Stickers.sticker", defaultValue: "Sticker") : name)
    }

    private var ground: some View {
        RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous)
            .fill(Color(.secondarySystemFill))
    }

    private struct Load: Hashable {
        let url: String
        let taps: Int
    }
}
