import PhotosUI
import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

public extension Image {
    /// A picture from its bytes (PNG, JPEG, HEIC…); nil when they are not one.
    init?(data: Data) {
        #if canImport(UIKit)
        guard let image = UIImage(data: data) else { return nil }
        self.init(uiImage: image)
        #else
        guard let image = NSImage(data: data) else { return nil }
        self.init(nsImage: image)
        #endif
    }
}

/// The system pasteboard, for a Copy of our own.
public enum PlatformPasteboard {
    @MainActor
    public static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

/// An avatar the person can change: a menu to pick a photo or remove the
/// one there is. Used for one's own account, a new group and a group's
/// settings.
public struct EditableAvatar: View {
    let avatar: Avatar
    let size: CGFloat
    let onPick: (Data) -> Void
    let onRemove: (() -> Void)?
    @State private var item: PhotosPickerItem?

    /// `onRemove` nil: there is no picture to remove.
    public init(_ avatar: Avatar, size: CGFloat, onPick: @escaping (Data) -> Void, onRemove: (() -> Void)?) {
        (self.avatar, self.size, self.onPick, self.onRemove) = (avatar, size, onPick, onRemove)
    }

    public var body: some View {
        Menu {
            PhotosPicker(selection: $item, matching: .images) {
                Label { Text("Choose Photo", bundle: .module) } icon: { Image(systemName: "photo") }
            }
            if let onRemove {
                Button(role: .destructive, action: onRemove) {
                    Label { Text("Remove Photo", bundle: .module) } icon: { Image(systemName: "trash") }
                }
            }
        } label: {
            AvatarView(avatar, size: size)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "camera.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .accent)
                        .font(.system(size: max(18, size * 0.28)))
                }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Change Photo", bundle: .module))
        .onChange(of: item) { _, picked in
            guard let picked else { return }
            Task {
                if let data = try? await picked.loadTransferable(type: Data.self) {
                    onPick(data)
                }
                item = nil
            }
        }
    }
}
