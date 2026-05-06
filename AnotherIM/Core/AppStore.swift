import another_logger_swift
import another_tca_swift
import Foundation
import Observation
import OSLog

private let rootLogger = makeLogger()
let uiLogger = rootLogger.scoped("ui", nil)

func makeStore() -> another_tca_swift.Store<AppState, AppAction, AppEnvironment> {
    let env = AppEnvironment(logger: rootLogger)

    let tcaLogger = rootLogger.scoped("tca", nil)

    let store = another_tca_swift.Store(
        state: AppState(),
        reducers: [
            RegistrationReducer.reduce,
            LoginReducer.reduce,
            AccountsReducer.reduce,
            RosterReducer.reduce,
            ConversationsListReducer.reduce,
            ConversationReducer.reduce,
            AttachmentReducer.reduce,
            KeysReducer.reduce,
            MUCReducer.reduce,
            CallReducer.reduce,
            PushReducer.reduce
        ],
        middlewares: [
            RegistrationReducer.middleware,
            LoginReducer.middleware,
            AccountsReducer.middleware,
            ClientsReducer.middleware,
            RosterReducer.middleware,
            ConversationsListReducer.middleware,
            ConversationReducer.middleware,
            AttachmentReducer.middleware,
            KeysReducer.middleware,
            MUCReducer.middleware,
            CallReducer.middleware,
            PushReducer.middleware
        ],
        env: env,
        logger: (
            { state in
                tcaLogger.log("state", .debug, "\(state)", nil, nil)
            },
            { action in
                let pair = action.logPair
                tcaLogger.log("action.\(pair.key)", .debug, "", pair.payload, nil)
            }
        )
    )

    Task {
        await store.send(.call(.wrappers(.initSystem)))
        await store.send(.call(.wrappers(.initWebRtc)))
    }
    return store
}

private func makeLogger() -> another_logger_swift.LogSink {
    #if DEBUG
        let config = another_logger_swift.LoggerConfig(
            levelMap: ["*": .debug],
            allow: [
                // "app.xmpp.tca"
            ],
            deny: [
                "app.tca.state",
                "app.xmpp.tca.state",

                "app.db.account.trace",
                "app.xmpp.db.trace",
                "app.xmpp.omemo.db.trace",
                //
                "app.xmpp.tca.action.xml",
                "app.xmpp.tca.action.socket",
                "app.xmpp.tca.action.stanza",
                //
                "app.xmpp.tca.action.presence",
                "app.xmpp.tca.action.caps",
                // "app.xmpp.tca.action.disco",

                // for easying debug
//                "app.xmpp.omemo.db.trace",
//                "app.db.accounts",

                // "app.xmpp.tca.action.messagesPages.pageFetched",
                // "app.tca.action.clients.clientEventReceived.messages.pageFetched",
                // "app.tca.action.clients.clientSend.messages.setVisibleRange",
                // "app.xmpp.tca.action.messagesPages.setVisibleRange"
                "app.tca.action.conversationsList.fetched"
            ],
            trim: ["*"],
            untrim: [],
            enabledBackends: [.os]
        )
    #else
        let config = another_logger_swift.LoggerConfig(
            levelMap: ["*": .debug],
            allow: [],
            deny: [
                "app.db.account.trace",
                "app.tca.action.clients.clientEventReceived.messages.pageFetched",
                "app.tca.action.clients.clientSend.messages.setVisibleRange",
                "app.tca.state",
                "app.xmpp.tca.state",
                "app.xmpp.db.trace",
//                "app.xmpp.omemo.db.trace",
                "app.xmpp.tca.action.xml",
                "app.xmpp.tca.action.socket",
                "app.xmpp.tca.action.presence",
                "app.xmpp.tca.action.caps",
                "app.xmpp.tca.action.messagesPages.pageFetched",
                "app.xmpp.tca.action.messagesPages.setVisibleRange"
            ],
            trim: ["*"],
            untrim: [],
            enabledBackends: [.file]
        )
    #endif

    return another_logger_swift.makeLogger(prefix: "app", config: config)
}
