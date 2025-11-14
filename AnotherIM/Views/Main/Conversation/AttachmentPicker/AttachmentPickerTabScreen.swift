import SwiftUI

struct AttachmentPickerTabScreen<Content: View>: View {
    @Binding var selectedTab: AttachmentTab

    let rootView: (AttachmentTab) -> Content

    init(
        selectedTab: Binding<AttachmentTab>,
        @ViewBuilder rootView: @escaping (AttachmentTab) -> Content,
    ) {
        self._selectedTab = selectedTab
        self.rootView = rootView
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            rootView(selectedTab)

            VStack {
                Spacer()

                TabBar(selectedTab: $selectedTab)
            }
        }
    }
}

// MARK: - Model

/// Represents tab in tab bar. To add new tab create new case, add all properties and place new case in desirable position in allCases array
enum AttachmentTab: TabBarItem {
    case media
    case file

    static let allCases: [AttachmentTab] = [.media, .file]

    var title: String {
        switch self {
        case .media:
            L10n.AttachmentPicker.Kind.media

        case .file:
            L10n.AttachmentPicker.Kind.file
        }
    }

    var icon: String {
        switch self {
        case .media:
            return "photo.on.rectangle"

        case .file:
            return "doc"
        }
    }

    @ViewBuilder
    func badge() -> some View {
        EmptyView()
    }
}
