enum AppPushConfiguration {
    static let serviceJID = "push.another.im"

    static var regularModule: String {
        #if DEBUG
            "anotherimIOSdev"
        #else
            "anotherimIOSprod"
        #endif
    }

    static var voIPModule: String {
        #if DEBUG
            "anotherimIOSVoipdev"
        #else
            "anotherimIOSVoipprod"
        #endif
    }
}
