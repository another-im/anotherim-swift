import Foundation

enum MUCInputValidationField: Sendable {
    /// Part of the roomJid
    case roomId
    /// User's nickname
    case nickname
    /// Human-readable name
    case roomName
}

enum MUCTextInputValidationError: Equatable, Sendable {
    case required
    case onlyWhitespaces
    case tooLong
    case forbiddenCharacters
    case multilineNotAllowed
}

enum MUCTextInputValidator: Sendable {
    // RFC 7622 3.3. Localpart, 3.4. Resourcepart
    static let jidPartMaxBytes = 1023
    
    static let roomNameMaxCharacters = 120

    // RFC 7622 3.3.1. Further Excluded Characters
    private static let forbiddenRoomIdCharacters = CharacterSet(charactersIn: "\"&'/:<>@")

    static func validateRoomId(_ input: String) -> MUCTextInputValidationError? {
        guard !input.isEmpty else {
            return .required
        }

        if input.utf8.count > jidPartMaxBytes {
            return .tooLong
        }

        let hasForbiddenCharacter = input.unicodeScalars.contains {
            forbiddenRoomIdCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0)
        }
        if hasForbiddenCharacter {
            return .forbiddenCharacters
        }

        return nil
    }

    static func validateNickname(_ input: String) -> MUCTextInputValidationError? {
        guard !input.isEmpty else {
            return .required
        }

        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .onlyWhitespaces
        }

        if input.unicodeScalars.contains(where: CharacterSet.newlines.contains) {
            return .multilineNotAllowed
        }

        if input.utf8.count > jidPartMaxBytes {
            return .tooLong
        }

        return nil
    }

    static func validateRoomName(_ input: String) -> MUCTextInputValidationError? {
        guard !input.isEmpty else {
            return .required
        }

        guard !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .onlyWhitespaces
        }

        if input.unicodeScalars.contains(where: CharacterSet.newlines.contains) {
            return .multilineNotAllowed
        }

        if input.count > roomNameMaxCharacters {
            return .tooLong
        }

        return nil
    }

    static func message(
        for error: MUCTextInputValidationError,
        field: MUCInputValidationField
    ) -> String {
        let fieldName = fieldDisplayName(field)

        switch error {
        case .required:
            return L10n.Group.Validation.Error.required(fieldName)

        case .onlyWhitespaces:
            return L10n.Group.Validation.Error.onlyWhitespaces(fieldName)

        case .tooLong:
            switch field {
            case .roomId, .nickname:
                return L10n.Group.Validation.Error.tooLongBytes(fieldName, jidPartMaxBytes)

            case .roomName:
                return L10n.Group.Validation.Error.tooLongCharacters(fieldName, roomNameMaxCharacters)
            }

        case .forbiddenCharacters:
            return L10n.Group.Validation.Error.forbiddenCharacters(fieldName)

        case .multilineNotAllowed:
            return L10n.Group.Validation.Error.multiline(fieldName)
        }
    }

    private static func fieldDisplayName(_ field: MUCInputValidationField) -> String {
        switch field {
        case .roomId:
            return L10n.Group.Validation.Field.roomId

        case .nickname:
            return L10n.Group.Validation.Field.nickname

        case .roomName:
            return L10n.Group.Validation.Field.roomName
        }
    }
}
