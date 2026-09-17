enum AppPushConfiguration {
    static let serviceJID = "push.another.im"

    static var module: String {
        #if DEBUG
            "anotherimIOSdev"
        #else
            "anotherimIOSprod"
        #endif
    }
}
