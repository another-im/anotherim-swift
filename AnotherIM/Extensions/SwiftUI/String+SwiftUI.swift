import SwiftUI

extension String {
    var firstLetterColor: Color {
        let firstLetter = self.firstLetter
        switch firstLetter {
        case "A", "M", "Y":
            return Color.Rainbow.tortoiseLight500

        case "B", "N", "Z":
            return Color.Rainbow.orangeLight500

        case "C", "O":
            return Color.Rainbow.yellowLight500

        case "D", "P":
            return Color.Rainbow.greenLight500

        case "E", "Q":
            return Color.Rainbow.blueLight500

        case "F", "R":
            return Color.Rainbow.magentaLight500

        case "G", "S":
            return Color.Rainbow.tortoiseDark500

        case "H", "T":
            return Color.Rainbow.orangeDark500

        case "I", "U":
            return Color.Rainbow.yellowDark500

        case "J", "V":
            return Color.Rainbow.greenDark500

        case "K", "W":
            return Color.Rainbow.blueDark500

        case "L", "X":
            return Color.Rainbow.magentaDark500

        default:
            return Color.Rainbow.tortoiseLight500
        }
    }

    var encryptionKeyString: AttributedString {
        let groups = self.split(whereSeparator: \.isWhitespace).map(String.init)
        var result = AttributedString()

        for index in groups.indices {
            var part = AttributedString(groups[index].uppercased())

            let color: Color = switch index {
            case 0: Color.Rainbow.red800
            case 1: Color.Rainbow.orangeLight800
            case 2: Color.Rainbow.yellowDark800
            case 3: Color.Rainbow.greenLight800
            case 4: Color.Rainbow.blueLight300
            case 5: Color.Rainbow.blueDark300
            case 6: Color.Rainbow.magentaDark500
            case 7: Color.Rainbow.pink300
            default: Color.Rainbow.brown800
            }

            part.foregroundColor = color
            part.font = .body2

            result.append(part)

            if index + 1 < groups.count {
                if !index.isMultiple(of: 2) {
                    result.append(AttributedString("\n"))
                } else {
                    result.append(AttributedString(" "))
                }
            }
        }

        return result
    }
}
