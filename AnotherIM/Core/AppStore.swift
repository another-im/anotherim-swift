import another_logger_swift
import another_tca_swift
import Foundation
import Observation
import OSLog

func makeStore() -> another_tca_swift.Store<AppState, AppAction, AppEnvironment> {
    let registrationReducer = RegistrationReducer.self
    let accountsReducer = AccountsReducer.self
    let clientsReducer = ClientsReducer()
    let rosterReducer = RosterReducer.self

    let logger = makeLogger()
    let env = AppEnvironment(logger: logger)

    let tcaLogger = logger.scoped("tca", nil)

    return another_tca_swift.Store(
        state: AppState(),
        reducers: [
            registrationReducer.reduce,
            accountsReducer.reduce,
            rosterReducer.reduce
        ],
        middlewares: [
            registrationReducer.middleware,
            accountsReducer.middleware,
            clientsReducer.middleware,
            rosterReducer.middleware
        ],
        env: env,
        logger: (
            { state in
                tcaLogger.log("state", .debug, "\(state)", nil, nil)
            },
            { action in
                tcaLogger.log("action.\(action.logString.key)", .debug, action.logString.payload, nil, nil)
            }
        )
    )
}

private func makeLogger() -> another_logger_swift.LogSink {
    #if DEBUG
        let config = another_logger_swift.LoggerConfig(
            levelMap: ["*": .debug],
            allow: [],
            deny: [
                "app.tca.state",
                "app.xmpp.tca.state"

                // "app.db.account.trace",
                // "app.xmpp.db.trace",
                // "app.xmpp.omemo.db.trace",
                //
                // "app.xmpp.tca.action.xml",
                // "app.xmpp.tca.action.socket",
                //
                // "app.xmpp.tca.action.presence",
                // "app.xmpp.tca.action.caps"
            ],
            trim: [],
            untrim: ["*"]
        )
    #else
        let config = another_logger_swift.LoggerConfig(levelMap: [:], allow: [], deny: [], trim: [], untrim: [])
    #endif

    return another_logger_swift.makeLogger(prefix: "app", config: config)
}
