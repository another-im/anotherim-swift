import PhotosUI
import SwiftUI

/// A group's picture: the one it has, a photo chosen for it (sent as a PNG of at most 512 pixels a side) and
/// the picture removed, for those who may change the group.
struct RoomPictureSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var room: RoomViewModel

    @State private var picked: PhotosPickerItem?
    @State private var showsPicker = false
    @State private var isWorking = false
    @State private var error: String?
    @State private var confirmsRemove = false

    var body: some View {
        List {
            Section {
                KitAvatar(avatars: env.avatars, jid: room.room, account: room.owner, size: .profile, name: room.title, isRoom: true)
                    .overlay { if isWorking { ProgressView() } }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
            Section {
                Button {
                    showsPicker = true
                } label: {
                    KitRow(String(localized: "Rooms.picture.choose", defaultValue: "Choose a photo…"), titleColor: SharedStyle.Colors.Elements.active)
                }
                .buttonStyle(KitRowButtonStyle())
                Button {
                    confirmsRemove = true
                } label: {
                    KitRow(String(localized: "Rooms.picture.remove", defaultValue: "Remove picture"), titleColor: SharedStyle.Colors.Status.red)
                }
                .buttonStyle(KitRowButtonStyle())
            }
            .disabled(isWorking)
            if let error {
                Section { KitFormError(text: error) }
            }
        }
        .listStyle(.insetGrouped)
        .tint(SharedStyle.Colors.Elements.active)
        .kitSheetBar(String(localized: "Rooms.picture.title", defaultValue: "Group picture"), close: { dismiss() })
        .photosPicker(isPresented: $showsPicker, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task { await send(item) }
        }
        .alert(String(localized: "Rooms.picture.remove.title", defaultValue: "Remove the group's picture?"), isPresented: $confirmsRemove) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "Rooms.picture.remove.confirm", defaultValue: "Remove"), role: .destructive) {
                Task { await set(nil) }
            }
        }
    }

    private func send(_ item: PhotosPickerItem) async {
        defer { picked = nil }
        guard let data = try? await item.loadTransferable(type: Data.self), let png = RoomPicture.png(from: data) else {
            error = String(localized: "Rooms.picture.unreadable", defaultValue: "That photo could not be read")
            return
        }
        await set(png)
    }

    private func set(_ png: Data?) async {
        isWorking = true
        error = nil
        room.lastError = nil
        await room.setRoomAvatar(png)
        isWorking = false
        if let why = room.lastError {
            error = why
            room.lastError = nil
        } else {
            dismiss()
        }
    }
}
