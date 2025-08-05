import another_tca_swift
import Foundation
import Observation
import OSLog

func makeStore() -> another_tca_swift.Store<AppState, AppAction, AppEnvironment> {
    let logger = AppLogger()
    let accountsReducer = AccountsReducer.self
    let clientsReducer = ClientsReducer()
    let addAccountReducer = AddAccountReducer.self
    let rosterReducer = RosterReducer.self

    return .init(
        state: AppState(),
        reducers: [
            accountsReducer.reduce,
            addAccountReducer.reduce,
            rosterReducer.reduce
        ],
        middlewares: [
            accountsReducer.middleware,
            clientsReducer.middleware,
            addAccountReducer.middleware,
            rosterReducer.middleware
        ],
        env: AppEnvironment(),
        logger: (logger.logState, logger.logAction)
    )
}
