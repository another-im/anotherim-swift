import SwiftUI

/// The Stickers page (anotherim-js views/sticker-packs-sheet.ts), from the
/// picker's "+": WhatsApp's layout, which the user pointed at (2026-10-21).
/// Two tabs: "All stickers", the server's public packs (`stickers
/// catalogue`, node urn:xmpp:stickers:0 on pubsub.<domain>, where an
/// admin's `tackyd stickers publish` and the Telegram gateway put them), and
/// "My stickers", the account's own. A pack is a row: its name and summary,
/// its first five stickers under them, and at the right a round button, the
/// download arrow adding it or the tick saying it is held; a tap on the row
/// opens the pack. The menu adds a sticker from a link (`stickers add`) or
/// a pack from its address (`import_pack`).
struct StickerPacksScreen: View {
    enum Tab: Hashable {
        case all
        case mine
    }

    @ObservedObject var library: StickerLibrary
    @State private var tab = Tab.all
    @State private var importing = Set<String>()
    @State private var prompt: Prompt?
    @State private var promptText = ""
    @State private var actionError: String?
    @State private var actions = StickerViewTasks()

    /// Which of the menu's two questions is up.
    enum Prompt: Identifiable {
        case stickerLink
        case packAddress

        var id: Self { self }
    }

    var body: some View {
        List {
            SharedSection {
                Picker(String(localized: "Stickers.title", defaultValue: "Stickers"), selection: $tab) {
                    Text(String(localized: "Stickers.tab.all", defaultValue: "All stickers")).tag(Tab.all)
                    Text(String(localized: "Stickers.tab.mine", defaultValue: "My stickers")).tag(Tab.mine)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            switch tab {
            case .all:
                packRows(library.catalogue, error: library.catalogueError, empty: String(
                    localized: "Stickers.catalogue.empty",
                    defaultValue: "No public packs on this server yet."
                ))

            case .mine:
                packRows(library.packs, error: library.error, empty: String(
                    localized: "Stickers.mine.empty",
                    defaultValue: "You have no sticker packs yet: add one from All stickers."
                ))
            }
        }
        .navigationTitle(String(localized: "Stickers.title", defaultValue: "Stickers"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            if tab == .all { await library.readCatalogue(refresh: true) } else { await library.read() }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(String(localized: "Stickers.addLink", defaultValue: "Add sticker from link…"), systemImage: "link") {
                        ask(.stickerLink)
                    }
                    Button(String(localized: "Stickers.importAddress", defaultValue: "Import pack from address…"), systemImage: "square.and.arrow.down") {
                        ask(.packAddress)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(String(localized: "Stickers.more", defaultValue: "More"))
            }
        }
        .alert(promptTitle, isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } })) {
            TextField(promptPlaceholder, text: $promptText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button(.globalCancel, role: .cancel) {}
            Button(prompt == .stickerLink
                ? String(localized: "Stickers.add", defaultValue: "Add")
                : String(localized: "Stickers.import", defaultValue: "Import")) {
                answer()
            }
        } message: {
            if prompt == .stickerLink {
                Text(String(localized: "Stickers.addLink.message", defaultValue: "A picture at an https: link goes into your own pack, on all your devices."))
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
        .task { await library.readCatalogue() }
        .onDisappear { actions.cancelAll() }
    }
}

private extension StickerPacksScreen {
    @ViewBuilder
    func packRows(_ packs: [TackyTypes.StickerPack]?, error: String?, empty: String) -> some View {
        if let packs {
            if packs.isEmpty {
                Text(error ?? empty)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            let ownURLs = StickerRules.ownURLs(library.packs ?? [])
            ForEach(packs, id: \.id) { pack in
                row(pack, ownURLs: ownURLs)
            }
        } else {
            HStack {
                Spacer()
                ProgressView()
                Spacer()
            }
        }
    }

    func row(_ pack: TackyTypes.StickerPack, ownURLs: Set<String>) -> some View {
        let held = library.holds(pack)
        let owner = StickerRules.packOwner(pack.uri)
        return HStack(spacing: SharedStyle.Space.x12) {
            NavigationLink(value: StickerRoute.pack(StickerPackRequest(packID: pack.id, uri: pack.uri ?? ""))) {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    Text(StickerRules.title(of: pack))
                        .font(SharedStyle.Fonts.callout.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                    if let summary = pack.summary, !summary.isEmpty {
                        Text(summary)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(1)
                    }
                    HStack(spacing: SharedStyle.Space.x4) {
                        ForEach(pack.stickers.prefix(5), id: \.id) { sticker in
                            let url = sticker.url ?? ""
                            StickerPictureView(
                                url: url,
                                mime: sticker.mime,
                                name: sticker.name ?? "",
                                pictures: library.pictures,
                                from: held && ownURLs.contains(url) ? "" : (owner.isEmpty ? "?" : owner)
                            )
                            .frame(width: 48, height: 48)
                        }
                    }
                }
            }
            if held {
                Image(systemName: "checkmark.circle.fill")
                    .font(SharedStyle.Fonts.title2)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .accessibilityLabel(String(localized: "Stickers.pack.held", defaultValue: "In your stickers"))
            } else if pack.restricted != true {
                Button {
                    add(pack)
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(SharedStyle.Fonts.title2)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                }
                .buttonStyle(.borderless)
                .disabled(importing.contains(pack.id))
                .accessibilityLabel(String(localized: "Stickers.pack.add", defaultValue: "Add to my stickers"))
            }
        }
    }

    var promptTitle: String {
        prompt == .stickerLink
            ? String(localized: "Stickers.addLink.title", defaultValue: "Add sticker from link")
            : String(localized: "Stickers.importAddress.title", defaultValue: "Import pack")
    }

    var promptPlaceholder: String {
        prompt == .stickerLink
            ? String(localized: "Stickers.addLink.field", defaultValue: "Link")
            : String(localized: "Stickers.importAddress.field", defaultValue: "Pack address")
    }

    func ask(_ which: Prompt) {
        promptText = ""
        prompt = which
    }

    func answer() {
        let text = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        switch prompt {
        case .stickerLink:
            guard lower.hasPrefix("https://") else {
                actionError = String(localized: "Stickers.addLink.https", defaultValue: "Only an https: link can be added.")
                return
            }
            run { try await library.save(url: text) }

        case .packAddress:
            guard lower.hasPrefix("xmpp:") || lower.hasPrefix("https://") else {
                actionError = String(localized: "Stickers.importAddress.scheme", defaultValue: "A pack address begins with xmpp: or https:.")
                return
            }
            run { try await library.importPack(uri: text) }

        case nil:
            break
        }
    }

    func add(_ pack: TackyTypes.StickerPack) {
        guard let uri = pack.uri, !uri.isEmpty else { return }
        importing.insert(pack.id)
        run {
            defer { importing.remove(pack.id) }
            try await library.importPack(uri: uri)
        }
    }

    func run(_ body: @escaping @MainActor () async throws -> Void) {
        actions.run(body) { error in
            actionError = XMPPError.from(error).message
        }
    }
}
