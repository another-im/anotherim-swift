import Foundation

struct PushConfig: Equatable {
    let serviceJid: String
    let pushModule: String
}

enum PushConfigFactory {
    static var current: PushConfig {
        #if DEBUG
            PushConfig(
                serviceJid: "TODO_FPUSH_COMPONENT_JID",
                pushModule: "TODO_SANDBOX_PUSH_MODULE"
            )
        #else
            PushConfig(
                serviceJid: "TODO_FPUSH_COMPONENT_JID",
                pushModule: "TODO_PRODUCTION_PUSH_MODULE"
            )
        #endif
    }
}
