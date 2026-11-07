import AnotherComponents
import AnotherDesign
import AnotherModels
import ConversationCore
import SwiftUI

/// The account's sticker packs, a pack at a time: a tap sends the sticker
/// and closes. Packs lists the account's own and the server's catalogue.
/// ponytail: pictures load straight from their https URLs (AsyncImage); through `file download` and its cache if a pack grows large.
struct StickerSheet: View {
    let model: ConversationModel
    @State private var shown: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.stickerPacks.isEmpty {
                    ContentUnavailableView {
                        Label { Text("No stickers yet", bundle: .module) } icon: { Image(systemName: "face.smiling") }
                    } description: {
                        Text("Add a pack from Packs.", bundle: .module)
                    }
                } else {
                    VStack(spacing: Space.small) {
                        Picker(selection: Binding(get: { shown ?? model.stickerPacks.first?.id }, set: { shown = $0 })) {
                            ForEach(model.stickerPacks) { Text(verbatim: $0.name).tag(String?.some($0.id)) }
                        } label: {
                            EmptyView()
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                        if let pack = model.stickerPacks.first(where: { $0.id == (shown ?? model.stickerPacks.first?.id) }) {
                            ScrollView { grid(pack) }
                        }
                    }
                }
            }
            .navigationTitle(Text("Stickers", bundle: .module))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(fallback: Text("Cancel", bundle: .module)) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { StickerPacksView(model: model) } label: { Text("Packs", bundle: .module) }
                        .accessibilityIdentifier("stickers.packs")
                }
            }
            .task { await model.loadStickers() }
        }
        .presentationDetents([.medium, .large])
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }

    private func grid(_ pack: StickerPack) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: Space.small)], spacing: Space.small) {
            ForEach(pack.stickers.filter { $0.url != nil }) { sticker in
                Button {
                    Task { await model.send(sticker, from: pack) }
                    dismiss()
                } label: {
                    AsyncImage(url: sticker.url) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        Text(verbatim: sticker.name).font(.largeTitle)
                    }
                    .frame(width: 72, height: 72)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: sticker.name))
            }
        }
        .padding()
    }
}

/// The account's packs (a swipe lets one go) and the server's public ones (Add).
private struct StickerPacksView: View {
    let model: ConversationModel

    var body: some View {
        List {
            Section {
                if model.stickerPacks.isEmpty {
                    Text("None yet", bundle: .module).foregroundStyle(.secondary)
                }
                ForEach(model.stickerPacks) { pack in
                    row(pack)
                        .swipeActions {
                            Button(role: .destructive) { Task { await model.setHeld(pack, false) } } label: { Text("Remove", bundle: .module) }
                                .tint(.negative)
                        }
                }
            } header: {
                Text("Yours", bundle: .module)
            }
            Section {
                if model.stickerCatalogue.filter({ !$0.held }).isEmpty {
                    Text("Your server offers no other packs.", bundle: .module).foregroundStyle(.secondary)
                }
                ForEach(model.stickerCatalogue.filter { !$0.held }) { pack in
                    HStack {
                        row(pack)
                        Spacer()
                        Button { Task { await model.setHeld(pack, true) } } label: { Text("Add", bundle: .module) }
                            .buttonStyle(.bordered)
                            .disabled(pack.uri.isEmpty)
                    }
                }
            } header: {
                Text("From Your Server", bundle: .module)
            }
        }
        .navigationTitle(Text("Packs", bundle: .module))
        .task { await model.loadCatalogue() }
    }

    private func row(_ pack: StickerPack) -> some View {
        HStack(spacing: Space.medium) {
            AsyncImage(url: pack.stickers.first?.url) { $0.resizable().scaledToFit() } placeholder: { Color.clear }
                .frame(width: 40, height: 40)
            VStack(alignment: .leading) {
                Text(verbatim: pack.name)
                Text("\(pack.stickers.count) stickers", bundle: .module).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
