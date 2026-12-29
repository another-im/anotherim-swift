import SwiftUI

extension EnvironmentValues {
    /// the text size asked for where `kitTextCap` holds it down; nil outside
    @Entry var kitFullTypeSize: DynamicTypeSize?
}

extension View {
    /// no language: an address or a link broken over the line gets no hyphen, which would read as part of it
    func kitNoHyphens() -> some View {
        typesettingLanguage(Locale.Language(identifier: "zxx"))
    }

    /// Controls that stop growing at the largest plain text size, so the words beside them keep their room.
    func kitTextCap(isOn: Bool = true) -> some View {
        modifier(KitTextCap(isOn: isOn))
    }

    /// Under the cap, at the accessibility sizes: what a hold shows large, as the system's own bars do.
    func kitLargeContent(isOn: Bool = true, @ViewBuilder _ content: @escaping () -> some View) -> some View {
        modifier(KitLargeContent(isOn: isOn, large: content))
    }
}

private struct KitTextCap: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size
    let isOn: Bool

    func body(content: Content) -> some View {
        content
            .dynamicTypeSize(...(isOn ? DynamicTypeSize.xxxLarge : .accessibility5))
            .transformEnvironment(\.kitFullTypeSize) { if isOn { $0 = $0 ?? size } }
    }
}

private struct KitLargeContent<Large: View>: ViewModifier {
    @Environment(\.kitFullTypeSize) private var full
    let isOn: Bool
    @ViewBuilder let large: () -> Large

    func body(content: Content) -> some View {
        if isOn, full?.isAccessibilitySize == true {
            content.accessibilityShowsLargeContentViewer(large)
        } else {
            content
        }
    }
}
