import Foundation
import SwiftUI

extension Font {
    static let head1l = Font.system(size: 34, weight: .light, design: .rounded)
    static let head1r = Font.system(size: 34, weight: .regular, design: .rounded)
    static let head1semibold = Font.system(size: 34, weight: .semibold, design: .rounded)
    static let head2 = Font.system(size: 20, weight: .regular, design: .rounded)
    static let head2semibold = Font.system(size: 20, weight: .semibold, design: .rounded)
    static let title1 = Font.system(size: 18, weight: .semibold, design: .default)
    static let title2semibold = Font.system(size: 16, weight: .semibold, design: .rounded)
    static let body1 = Font.system(size: 18, weight: .regular, design: .rounded)
    static let body1semibold = Font.system(size: 18, weight: .semibold, design: .rounded)
    static let body2 = Font.system(size: 16, weight: .regular, design: .rounded)
    static let body2semibold = Font.system(size: 16, weight: .semibold, design: .rounded)
    static let body3 = Font.system(size: 14, weight: .regular, design: .rounded)
    static let body3semibold = Font.system(size: 14, weight: .semibold, design: .rounded)
    static let body4 = Font.system(size: 12, weight: .regular, design: .rounded)
    static let sub1 = Font.system(size: 11, weight: .regular, design: .rounded)
    static let sub2 = Font.system(size: 8, weight: .regular, design: .rounded)
    static let icon = Font.system(size: 20, weight: .regular, design: .rounded)
}

extension UIFont {
    static let sub1: UIFont = {
        let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .footnote).withDesign(.rounded) ?? UIFontDescriptor.preferredFontDescriptor(withTextStyle: .footnote)
        return UIFont(descriptor: descriptor.withSize(10), size: 0)
    }()
}
