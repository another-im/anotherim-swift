import another_xmpp_swift

struct FileContainerWrapper: Sendable {
    let container: FileContainer
    let keys: FileContainer.Keys?
    var isEncrypted: Bool {
        return container.isEncrypted
    }
}
