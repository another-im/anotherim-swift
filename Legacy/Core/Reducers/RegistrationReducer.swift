import another_tca_swift
import Foundation

enum RegistrationReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .registration(.setError(let field, let error)):
            newState.registration.registrationStep = .error(field: field, message: error)
            if field != .captcha {
                newState.registration.preparedAccount = nil
            }

        case .registration(.setCaptcha(let imageUrl)):
            newState.registration.registrationStep = .captchaRequired(imageUrl: imageUrl)

        case .registration(.registrationDone):
            newState.registration.registrationStep = .done
            newState.accounts.accountsAvailability = .someEnabled
            newState.accounts.list = state.accounts.list + [state.registration.preparedAccount].compactMap { $0 }
            newState.registration.preparedAccount = nil

        case .registration(.submit(let form)):
            newState.registration.preparedAccount = Account(bareJidStr: form.username + "@" + form.server, password: form.password, isActive: true, isSelected: true)
            newState.registration.registrationStep = .inProgress

        case .registration(.validateCaptcha):
            newState.registration.registrationStep = .inProgress

        case .registration(.registrationFailed(let error)):
            newState.registration.registrationStep = .failure(message: error)

        case .clients(.detachClient(let bareJid)):
            if state.registration.preparedAccount?.bareJidStr == bareJid {
                newState.registration.registrationStep = .idle
                newState.registration.preparedAccount = nil
            }

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .registration(.validate(let field, let value)):
            return await validate(field: field, value: value)

        case .registration(.validatePassword(let password, let confirmation)):
            return .just(
                .registration(
                    .setError(
                        field: .confirmPassword,
                        error: LocalValidators.confirm(password, confirmation)
                    )
                )
            )

        case .registration(.submit):
            guard let acc = state.registration.preparedAccount else {
                return .just(.registration(.registrationFailed(error: L10n.Registration.Error.notAvailable)))
            }
            return .just(.clients(.attachClient(bareJid: acc.bareJidStr)))

        case .registration(.validateCaptcha(let code)):
            guard let acc = state.registration.preparedAccount else {
                return .just(.registration(.registrationFailed(error: L10n.Registration.Error.notAvailable)))
            }
            return .just(.clients(.clientSend(bareJid: acc.bareJidStr, action: .registration(.validate(pass: acc.password, captcha: code)))))

        case .registration(.reloadCaptcha):
            return .just(.clients(.clientSend(bareJid: state.registration.preparedAccount?.bareJidStr ?? "", action: .registration(.refreshCaptcha))))

        case .clients(.clientEventReceived(let bareJid, let event)):
            // ensure the event is for the account being registered
            guard let preparedAccount = state.registration.preparedAccount, preparedAccount.bareJidStr == bareJid else {
                return .none
            }

            switch event {
            case .registration(.captcha(let imageUrl)):
                guard let url = URL(string: imageUrl) else {
                    return .just(.registration(.registrationFailed(error: L10n.Registration.Error.notAvailable)))
                }
                return .just(.registration(.setCaptcha(imageUrl: url)))

            case .registration(.error(let error)):
                switch error {
                case .noSupport:
                    return .just(.registration(.registrationFailed(error: L10n.Registration.Error.notAvailable)))

                case .wrongCaptcha:
                    return .seq(
                        [
                            .registration(.reloadCaptcha),
                            .registration(.setError(field: .captcha, error: L10n.Registration.Captcha.error))
                        ]
                    )

                case .userExists:
                    return .just(.registration(.registrationFailed(error: L10n.Registration.Username.Error.inUse)))

                case .tooManyRequests:
                    return .just(.registration(.registrationFailed(error: L10n.Registration.Error.tooManyRequests)))
                }

            case .registration(.registered):
                return .just(.registration(.registrationDone(jid: state.registration.preparedAccount?.bareJidStr ?? "")))

            default:
                return .none
            }

        case .registration(.registrationFailed):
            // detach client on registration failure to clean up
            if let jid = state.registration.preparedAccount?.bareJidStr {
                return .just(.clients(.detachClient(bareJid: jid)))
            }
            return .none

        default:
            return .none
        }
    }

    private static func validate(field: RegistrationScreen.Field, value: String) async -> AsyncStream<AppAction> {
        let errorMessage: String? = switch field {
        case .customServer:
            LocalValidators.customServer(value)

        case .username:
            LocalValidators.username(value)

        case .password:
            LocalValidators.password(value)

        default:
            nil
        }

        return .just(.registration(.setError(field: field, error: errorMessage)))
    }
}

private enum LocalValidators {
    static func customServer(_ server: String) -> String? {
        let string = server.trimmingCharacters(in: .whitespacesAndNewlines)

        let pattern = #"^(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}(?::\d{1,5})?$"#
        guard string.range(of: pattern, options: .regularExpression) != nil else {
            return L10n.Registration.ManualServer.Error.invalid
        }

        return nil
    }

    static func username(_ username: String) -> String? {
        let string = username.trimmingCharacters(in: .whitespacesAndNewlines)

        guard string.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil
        else {
            return L10n.Registration.Username.Error.symbols
        }

        return nil
    }

    enum PasswordValidationError {
        case count
        case number
        case uppercase
        case lowercase
        case specialCharacter

        var errorMessage: String {
            switch self {
            case .count: L10n.Registration.Password.Error.Validation.characters
            case .number: L10n.Registration.Password.Error.Validation.number
            case .uppercase: L10n.Registration.Password.Error.Validation.uppercase
            case .lowercase: L10n.Registration.Password.Error.Validation.lowercase
            case .specialCharacter: L10n.Registration.Password.Error.Validation.specialChar
            }
        }
    }

    static func password(_ password: String) -> String? {
        var errors: [String] = []

        if password.count < 8 {
            errors.append(PasswordValidationError.count.errorMessage)
        }

        if password.range(of: #"\d"#, options: .regularExpression) == nil {
            errors.append(PasswordValidationError.number.errorMessage)
        }

        if password.range(of: #"[A-Z]"#, options: .regularExpression) == nil {
            errors.append(PasswordValidationError.uppercase.errorMessage)
        }

        if password.range(of: #"[a-z]"#, options: .regularExpression) == nil {
            errors.append(PasswordValidationError.lowercase.errorMessage)
        }

        if password.range(of: #"[^\w\s]"#, options: .regularExpression) == nil {
            errors.append(PasswordValidationError.specialCharacter.errorMessage)
        }

        if errors.isEmpty {
            return nil
        } else {
            errors.insert(L10n.Registration.Password.Error.Validation.title, at: 0)
            return errors.joined()
        }
    }

    static func confirm(_ password: String, _ confirm: String) -> String? {
        (password == confirm) ? nil : L10n.Registration.ConfirmPassword.error
    }
}
