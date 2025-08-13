import Foundation

enum AppError: Error {
    enum AccountsError {
        case accountNotFound
    }

    enum ClientsError {
        case clientNotFound
    }

    case accountsError(AccountsError)
    case clientsError(ClientsError)
}
