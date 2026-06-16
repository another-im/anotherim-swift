enum RootState: Equatable {
    case loading
    case setupPin
    case locked
    case welcome
    case main
    case failed(String)
}
