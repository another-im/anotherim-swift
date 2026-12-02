import SwiftUI

/// The dot that says a person's presence, by default in the colour of their show (`SharedStyle.Colors.Status.presence`);
/// with `ring`, cut out of what it stands on.
struct SharedPresenceDot: View {
    let color: Color
    var size: CGFloat = 10
    var ring: Color?

    init(color: Color, size: CGFloat = 10, ring: Color? = nil) {
        self.color = color
        self.size = size
        self.ring = ring
    }

    init(show: String, size: CGFloat = 10, ring: Color? = nil) {
        self.init(color: SharedStyle.Colors.Status.presence(show), size: size, ring: ring)
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay {
                if let ring {
                    Circle().stroke(ring, lineWidth: 2)
                }
            }
            .accessibilityHidden(true)
    }
}
