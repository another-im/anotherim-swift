import another_xmpp_swift

struct FileContainerWrapper: Equatable {
    var container: FileContainer
    let keys: FileContainer.Keys?
    var isEncrypted: Bool {
        container.isEncrypted
    }
}
