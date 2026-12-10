import Foundation

/// An error in the words a screen shows: the backend's text without the request it answers.
enum ErrorText {
    nonisolated static func message(_ error: any Error) -> String {
        XMPPError.from(error).message
    }
}
