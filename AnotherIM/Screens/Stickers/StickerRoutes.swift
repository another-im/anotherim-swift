import SwiftUI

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
