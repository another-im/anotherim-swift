import Foundation

struct PushConfig: Equatable {
    let serviceJid: String
    let pushModule: String
}

enum PushConfigFactory {
    static var current: PushConfig {
        #if DEBUG
            PushConfig(
                serviceJid: "push.another.im",
                pushModule: "anotherimIOSdev"
            )
        #else
            PushConfig(
                serviceJid: "push.another.im",
                pushModule: "anotherimIOSprod"
            )
        #endif
    }
}
