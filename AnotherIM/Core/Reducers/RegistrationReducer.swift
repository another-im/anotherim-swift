import another_tca_swift
import Foundation

enum RegistrationReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .registration(.setError(let field, let error)):
            newState.registration.registrationStep = .error(field: field, message: error)

        case .registration(.setCaptcha(let imageUrl)):
            newState.registration.registrationStep = .captchaRequired(imageUrl: imageUrl)

        case .registration(.registrationDone):
            newState.registration.registrationStep = .done
            newState.accounts.accountsAvailability = .someEnabled

        case .registration(.submit), .registration(.validateCaptcha):
            newState.registration.registrationStep = .inProgress

        case .registration(.registrationFailed(let error)):
            newState.registration.registrationStep = .failure(message: error)

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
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
            return .just(.registration(.registrationFailed(error: L10n.Registration.Error.notAvailable)))

        case .registration(.validateCaptcha(let code)):
            if code == "12345" {
                return .just(.registration(.registrationDone))
            } else {
                return .seq(
                    [
                        .registration(.reloadCaptcha),
                        .registration(.setError(field: .captcha, error: L10n.Registration.Captcha.error))
                    ]
                )
            }

        case .registration(.reloadCaptcha):
            return .just(.registration(.setCaptcha(imageUrl: URL(string: "https://miro.medium.com/v2/resize:fit:720/format:webp/0*obnHri9w__4Cmhbj.jpg") ?? URL.applicationDirectory)))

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

    static func password(_ password: String) -> String? {
        let isValid = password.count >= 8 &&
            password.range(of: #"\d"#, options: .regularExpression) != nil &&
            password.range(of: #"[A-Z]"#, options: .regularExpression) != nil &&
            password.range(of: #"[a-z]"#, options: .regularExpression) != nil &&
            password.range(of: #"[^\w\s]"#, options: .regularExpression) != nil
        return isValid ? nil : L10n.Registration.Password.Error.notMet
    }

    static func confirm(_ password: String, _ confirm: String) -> String? {
        (password == confirm) ? nil : L10n.Registration.ConfirmPassword.error
    }
}
