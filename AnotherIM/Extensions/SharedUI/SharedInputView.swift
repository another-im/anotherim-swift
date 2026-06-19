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
        VStack(spacing: UIConstants.Input.padding) {
            HStack(spacing: 0) {
                Text(header)
                    .font(.body2semibold)
                    .foregroundStyle(Color.Material.Text.main)
                    .frame(alignment: .leading)

                Spacer()

                if let info {
                    Button {
                        showInfoPopover.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                            .resizable()
                            .scaledToFit()
                            .font(.head2semibold)
                            .foregroundStyle(Color.gray)
                            .frame(height: 20)
                            .popover(
                                isPresented: $showInfoPopover,
                                attachmentAnchor: .point(.topLeading),
                                arrowEdge: .bottom
                            ) {
                                Text(info)
                                    .font(.body3)
                                    .foregroundStyle(Color.Material.Text.main)
                                    .multilineTextAlignment(.center)
                                    .padding(UIConstants.Input.padding)
                                    .presentationCompactAdaptation(.none)
                            }
                    }
                    .padding(.trailing, 10)
                }
            }

            content
        }
    }
}
