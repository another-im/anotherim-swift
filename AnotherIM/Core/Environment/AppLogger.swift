import OSLog

struct AppLogger {
    private let oslog = Logger(subsystem: "another.ios", category: "ios.app.log")

    func logAction(_ action: AppAction) {
        switch action {
        // case .someAction: // filter out some actions here
        //     break

        default:
            #if DEBUG
                let actionStr = "\(action)"
                oslog.debug("app action: \(actionStr)")
            #endif
        }
    }

    func logState(_: AppState) {
        // switch off for now
        // let stateStr = "\(state)"
        // oslog.debug("Client state: \(stateStr)")
    }
}
