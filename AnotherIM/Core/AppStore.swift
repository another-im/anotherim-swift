import another_tca_swift
import Foundation
import Observation
import OSLog

func makeStore() -> another_tca_swift.Store<AppState, AppAction, AppEnvironment> {
    let logger = AppLogger()
    let accountsReducer = AccountsReducer.self
    let clientsReducer = ClientsReducer()
    let rosterReducer = RosterReducer.self

    return .init(
        state: AppState(),
        reducers: [
            accountsReducer.reduce,
            rosterReducer.reduce
        ],
        middlewares: [
            accountsReducer.middleware,
            clientsReducer.middleware,
            rosterReducer.middleware
        ],
        env: AppEnvironment(),
        logger: (logger.logState, logger.logAction)
    )
}
