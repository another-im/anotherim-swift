import SwiftUI

struct SharedInputView<Content: View>: View {
    let header: String
    let info: String?
    var content: Content

    @State private var showInfoPopover: Bool = false

    init(
        header: String,
        info: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.header = header
        self.info = info
        self.content = content()
    }

    var body: some View {
        VStack(spacing: SharedStyle.Input.padding) {
            HStack(spacing: 0) {
                Text(header)
                    .font(SharedStyle.Fonts.callout.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .frame(alignment: .leading)

                Spacer()

                if let info {
                    Button {
                        showInfoPopover.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                            .resizable()
                            .scaledToFit()
                            .font(SharedStyle.Fonts.title3.weight(.semibold))
                            .foregroundStyle(Color.gray)
                            .frame(height: 20)
                            .popover(
                                isPresented: $showInfoPopover,
                                attachmentAnchor: .point(.topLeading),
                                arrowEdge: .bottom
                            ) {
                                Text(info)
                                    .font(SharedStyle.Fonts.subheadline)
                                    .foregroundStyle(SharedStyle.Colors.Text.main)
                                    .multilineTextAlignment(.center)
                                    .padding(SharedStyle.Input.padding)
                                    .presentationCompactAdaptation(.none)
                            }
                    }
                    .accessibilityLabel(String(localized: "Input.info", defaultValue: "More information"))
                    .padding(.trailing, SharedStyle.Space.x12)
                }
            }

            content
        }
    }
}
