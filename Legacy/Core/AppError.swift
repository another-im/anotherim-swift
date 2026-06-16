import Foundation

enum AppError: Error {
    enum RegistrationError {
        case notAvailable
    }

    enum AccountsError {
        case accountNotFound
    }

    enum ClientsError {
        case clientNotFound
    }

    case registrationError(RegistrationError)
    case accountsError(AccountsError)
    case clientsError(ClientsError)
}
