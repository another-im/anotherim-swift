import UIKit

/// A picked picture as the PNG a group's vCard takes: at most 512 pixels a side, never times the
/// screen's scale, so a photo fits the 1 MB a room's avatar may take (`RoomAvatarEncoding` in the
/// legacy room page drew at the screen's scale).
enum RoomPicture {
    static let edge: CGFloat = 512

    @MainActor
    static func png(from data: Data, edge: CGFloat = edge) -> Data? {
        guard let image = AvatarService.sourceImage(data) else { return nil }
        let scale = min(1, edge / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, (image.size.width * scale).rounded()), height: max(1, (image.size.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).pngData { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

/// A room's OMEMO keys window hears every member's keys while it is open, not only those of the
/// members whose cards are on screen (`OMEMODevicesModel` per member, attached once).
@MainActor
final class RoomKeysListener {
    private(set) var models: [String: OMEMODevicesModel] = [:]
    private let make: @MainActor (BareJID) -> OMEMODevicesModel

    init(make: @escaping @MainActor (BareJID) -> OMEMODevicesModel) {
        self.make = make
    }

    convenience init(env: AppEnvironment, owner: BareJID) {
        self.init { peer in OMEMODevicesModel.shared(env: env, owner: owner, peer: peer) }
    }

    /// the members' keys, each heard from its first listen until `stop`
    func listen(to jids: [String]) {
        for jid in jids where models[jid] == nil {
            guard let peer = try? BareJID(jid) else { continue }
            let model = make(peer)
            models[jid] = model
            Task { await model.attach(asChat: false) }
        }
    }

    func model(for jid: String) -> OMEMODevicesModel? {
        models[jid]
    }

    func stop() {
        models.values.forEach { $0.detach() }
        models = [:]
    }
}
