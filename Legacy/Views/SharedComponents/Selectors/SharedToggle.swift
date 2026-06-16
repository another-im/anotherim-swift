import SwiftUI

struct SharedToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {}
            .labelsHidden()
            .toggleStyle(.switch)
    }
}
