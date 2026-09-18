enum AppPushConfiguration {
    static let serviceJID = "push.another.im"

    static var pushModule: String {
        #if DEBUG
            "anotherimIOSdev"
        #else
            "anotherimIOSprod"
        #endif
    }
}
