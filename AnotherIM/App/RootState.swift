enum AccountAvailability: Equatable {
    case noAccounts
    case allDisabled
    case someEnabled
}

enum RootState: Equatable {
    case loading
    case setupPin
    case locked
    case welcome(AccountAvailability)
    case main
    case failed(String)
}
