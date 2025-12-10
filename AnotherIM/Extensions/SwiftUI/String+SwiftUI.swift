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
}
