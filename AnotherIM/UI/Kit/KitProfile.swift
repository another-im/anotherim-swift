import SwiftUI

/// A page's head in a form: the picture, the name (edited in place when it may be: a tap, then Save or the cross),
/// the address under it, copied by a tap, and a line or actions under them; centred, no card behind it.
struct KitProfileHead<Picture: View, Below: View>: View {
    let name: String
    var address: String?
    var editValue: String?
    var isWorking = false
    var onSave: ((String) -> Void)?
    var onCopyAddress: (() -> Void)?
    @ViewBuilder var picture: () -> Picture
    @ViewBuilder var below: () -> Below

    @State private var draft = ""
    @State private var isEditing = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: SharedStyle.Space.x8) {
            picture()
                .padding(.bottom, SharedStyle.Space.x4)
            nameLine
            if let address, !address.isEmpty {
                addressLine(address)
            }
            below()
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: SharedStyle.Space.x8, leading: SharedStyle.Space.x16, bottom: SharedStyle.Space.x8, trailing: SharedStyle.Space.x16))
    }

    @ViewBuilder
    private var nameLine: some View {
        if isEditing {
            HStack(spacing: SharedStyle.Space.x8) {
                TextField(name, text: $draft)
                    .font(SharedStyle.Fonts.title2.weight(.semibold))
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .focused($isFocused)
                    .onSubmit(save)
                    .padding(.horizontal, SharedStyle.Space.x12)
                    .padding(.vertical, SharedStyle.Space.x6)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
                if isWorking {
                    ProgressView()
                } else {
                    KitBarButton(systemImage: "xmark", label: String(localized: .globalCancel), tint: SharedStyle.Colors.Text.sub) {
                        isEditing = false
                    }
                    KitBarButton(systemImage: "checkmark", label: String(localized: .globalSave), action: save)
                        .disabled(!canSave)
                }
            }
            .onAppear { isFocused = true }
        } else if onSave != nil {
            Button {
                draft = editValue ?? name
                isEditing = true
            } label: {
                HStack(spacing: SharedStyle.Space.x6) {
                    nameText
                    Image(systemName: "pencil")
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .disabled(isWorking)
            .accessibilityHint(String(localized: "Kit.profile.editName", defaultValue: "Edit name"))
        } else {
            nameText
        }
    }

    private var nameText: some View {
        Text(name)
            .font(SharedStyle.Fonts.title2.weight(.semibold))
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func addressLine(_ address: String) -> some View {
        if let onCopyAddress {
            Button(action: onCopyAddress) {
                HStack(spacing: SharedStyle.Space.x4) {
                    Text(address)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                    Image(systemName: "document.on.document")
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .accessibilityHidden(true)
                }
                .font(SharedStyle.Fonts.subheadline)
                .frame(minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x12)
            }
            .buttonStyle(.plain)
            .accessibilityHint(String(localized: "Kit.profile.copyAddress", defaultValue: "Copies the address"))
        } else {
            Text(address)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .textSelection(.enabled)
        }
    }

    private var canSave: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines) != (editValue ?? name).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard canSave, !isWorking else { return }
        onSave?(draft)
        isEditing = false
    }
}

extension KitProfileHead where Below == EmptyView {
    init(name: String, address: String? = nil, onCopyAddress: (() -> Void)? = nil, @ViewBuilder picture: @escaping () -> Picture) {
        self.init(name: name, address: address, onCopyAddress: onCopyAddress, picture: picture, below: { EmptyView() })
    }
}
