import AnotherXMPPC
import SwiftfulRouting
import SwiftUI
import UIKit

struct ContactInfoScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @StateObject private var viewModel: ContactInfoViewModel
    @State private var showsRemoveAlert = false

    init(viewModel: ContactInfoViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Form {
            profileSection
            statusSection
            resourcesSection
            attachmentsSection
            encryptionSection
            if viewModel.rosterItem != nil {
                removeSection
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .contactInfoTitle),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .task {
            await viewModel.activate()
            await avatars.request(viewModel.peerJID, account: viewModel.owner)
        }
        .onDisappear {
            viewModel.stop()
        }
        .onChange(of: viewModel.didRemoveContact) { _, didRemove in
            guard didRemove else { return }
            router.dismissScreen()
        }
        .alert(
            String(localized: .globalError),
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .alert(String(localized: .contactInfoTitle), isPresented: $showsRemoveAlert) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: .contactInfoRemoveTitle), role: .destructive) {
                Task {
                    await viewModel.removeContact()
                }
            }
        } message: {
            Text(.contactInfoRemoveMessage)
        }
    }
}

private extension ContactInfoScreen {
    var profileSection: some View {
        Section {
            VStack(spacing: SharedStyle.Spacing.default) {
                SharedAvatarView(
                    iconType: avatars.iconType(for: viewModel.peerJID, account: viewModel.owner),
                    iconSize: .large,
                    letterSource: viewModel.displayName
                )

                Text(viewModel.displayName)
                    .font(SharedStyle.Fonts.head2semibold)
                    .foregroundStyle(SharedStyle.Colors.Text.main)

                Button {
                    UIPasteboard.general.string = viewModel.peerJID.rawValue
                    router.showStatusToast(.normal(
                        iconName: "document.on.document",
                        title: String(localized: .contactInfoCopyJidConfirmation)
                    ))
                } label: {
                    HStack(spacing: SharedStyle.Spacing.small) {
                        Text(viewModel.peerJID.rawValue)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        Image(systemName: "document.on.document")
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }
                    .font(SharedStyle.Fonts.body3)
                }

                if let calls = env.calls {
                    callActions(calls)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
    }

    var statusSection: some View {
        Section {
            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "person")
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: "Bare JID"),
                role: .normal,
                trailingItem: {
                    Text(viewModel.rosterItem?.jid.rawValue ?? String(localized: "Unknown"))
                        .foregroundColor(SharedStyle.Colors.Text.sub)
                }
            )

            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "network")
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: .contactInfoPresenceStatus),
                role: .normal,
                trailingItem: {
                    Text(viewModel.presenceTitle)
                        .foregroundColor(SharedStyle.Colors.Text.sub)
                }
            )

            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "person.2")
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: "ContactInfo.account"),
                role: .normal,
                trailingItem: {
                    Text(viewModel.owner.rawValue)
                        .foregroundColor(SharedStyle.Colors.Text.sub)
                }
            )
        }
    }

    var resourcesSection: some View {
        Section(String(localized: .contactInfoResourcesSection)) {
            if viewModel.resources.isEmpty {
                HStack {
                    Image(systemName: "iphone.slash.circle")
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .font(SharedStyle.Fonts.head2semibold)
                    Text(.contactInfoResourcesEmpty)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            } else {
                ForEach(viewModel.resources) { resource in
                    HStack {
                        Image(systemName: "iphone")
                            .font(SharedStyle.Fonts.head2semibold)
                        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                            Text(resource.resource)
                                .font(SharedStyle.Fonts.body2)
                            HStack {
                                Text(viewModel.presenceTitle(resource.show))
                                Spacer()
                                Text("\(String(localized: .contactInfoResourcesPriority)) : \(resource.priority)")
                            }
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                }
            }
        }
    }

    var attachmentsSection: some View {
        Section {
            SharedListAttributedRow(
                iconName: "photo.on.rectangle.angled",
                title: String(localized: .contactInfoAttachmentsTitle),
                actionIconType: .app,
                action: {
                    router.showScreen(.push) { _ in
                        ContactAttachmentsScreen(viewModel: .init(
                            appEnv: env,
                            owner: viewModel.owner,
                            peerJID: viewModel.peerJID
                        ))
                    }
                }
            )
        }
    }

    @ViewBuilder
    var encryptionSection: some View {
        if viewModel.supportsOMEMO {
            Section(String(localized: .contactInfoEncryptionSection)) {
                SharedListAttributedRow(
                    iconName: "key.viewfinder",
                    title: String(localized: .omemoSecurityTitle),
                    actionIconType: .app,
                    action: showEncryptionDetails
                )

                if let snapshot = viewModel.omemoDialog {
                    SharedListAttributedRow(
                        leadingItem: {
                            Image(
                                systemName: viewModel.isOMEMOReady
                                    ? "lock.fill"
                                    : "lock.open"
                            )
                            .font(SharedStyle.Fonts.head2semibold)
                        },
                        title: String(localized: .omemoSecurityStatusState),
                        role: .normal,
                        trailingItem: {
                            Text(snapshot.status.title)
                                .foregroundColor(SharedStyle.Colors.Text.sub)
                        }
                    )
                }
            }
        }
    }

    func showEncryptionDetails() {
        router.showScreen(.fullScreenCover) { _ in
            OMEMOSecuritySheet(
                appEnv: env,
                owner: viewModel.owner,
                peerJID: viewModel.peerJID
            )
        }
    }

    var removeSection: some View {
        Section {
            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "person.slash")
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: .contactInfoRemoveTitle),
                role: .destructive,
                trailingItem: {
                    EmptyView()
                },
                action: {
                    showsRemoveAlert = true
                }
            )
            .disabled(!viewModel.canEditRoster || viewModel.isWorking)
        }
    }

    func callActions(_ calls: CallsModel) -> some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            SharedTopBarButton(
                image: Image(systemName: "phone.fill"),
                isEnabled: viewModel.canCall && !calls.hasLiveCall
            ) {
                calls.startOutgoing(
                    owner: viewModel.owner,
                    peer: viewModel.peerJID,
                    name: viewModel.displayName,
                    media: .audio
                )
            }

            SharedTopBarButton(
                image: Image(systemName: "video.fill"),
                isEnabled: viewModel.canCall && !calls.hasLiveCall
            ) {
                calls.startOutgoing(
                    owner: viewModel.owner,
                    peer: viewModel.peerJID,
                    name: viewModel.displayName,
                    media: .video
                )
            }
        }
    }
}
