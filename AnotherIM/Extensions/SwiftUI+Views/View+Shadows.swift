import SwiftUI

extension View {
    func shadow(_ shadow: SharedStyle.Shadow) -> some View {
        self.shadow(color: .black.opacity(shadow.opacity), radius: shadow.radius, y: shadow.y)
    }
}
