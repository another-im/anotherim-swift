import AnotherXMPPC
import SwiftfulRouting
import SwiftUI
import UIKit

struct ContactAttachmentsScreen: View {
    @Environment(\.router) private var router
    @StateObject private var viewModel: ContactAttachmentsViewModel
    @State private var selection: ContactAttachmentSection = .media
    @State private var previewPayload: ChatAttachmentPayload?
    @State private var sharePayload: ChatAttachmentPayload?

    init(viewModel: ContactAttachmentsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker(String(localized: .contactAttachmentsFilter), selection: $selection) {
                ForEach(ContactAttachmentSection.allCases) { section in
                    Text(section.title)
                        .tag(section)
                }
            }
            .pickerStyle(.segmented)
            .padding()

            content
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .contactAttachmentsTitle),
            subtitle: viewModel.peerJID.rawValue,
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
        }
        .onDisappear {
            viewModel.stop()
        }
        .fullScreenCover(item: $previewPayload) { payload in
            ChatAttachmentPreview(payload: payload)
        }
        .sheet(item: $sharePayload) { payload in
            ChatAttachmentActivityView(item: payload.itemProvider)
        }
        .alert(
            .globalError,
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
}

private extension ContactAttachmentsScreen {
    @ViewBuilder
    var content: some View {
        switch selection {
        case .media:
            mediaContent

        case .files:
            filesContent
        }
    }

    var mediaContent: some View {
        ScrollView {
            if viewModel.mediaItems.isEmpty {
                emptyState
            } else {
                LazyVStack(alignment: .leading, spacing: SharedStyle.Spacing.default) {
                    ForEach(monthSections(viewModel.mediaItems)) { section in
                        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                            Text(monthTitle(section.month))
                                .font(SharedStyle.Fonts.body3semibold)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                .textCase(.uppercase)
                                .padding(.horizontal, SharedStyle.Padding.default)

                            LazyVGrid(columns: mediaColumns, spacing: 1) {
                                ForEach(section.items) { item in
                                    Button {
                                        open(item.attachment)
                                    } label: {
                                        mediaPreview(item)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(viewModel.busyAttachmentIDs.contains(item.attachment.attachmentID))
                                    .contextMenu {
                                        attachmentMenu(item.attachment)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            loadMoreButton
        }
    }

    var filesContent: some View {
        List {
            if viewModel.fileItems.isEmpty {
                emptyState
                    .listRowBackground(Color.clear)
            } else {
                ForEach(monthSections(viewModel.fileItems)) { section in
                    Section {
                        ForEach(section.items) { item in
                            fileRow(item)
                        }
                    } header: {
                        Text(monthTitle(section.month))
                            .textCase(.uppercase)
                    }
                }
            }

            loadMoreButton
                .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    func fileRow(_ item: ContactAttachmentItem) -> some View {
        let state = viewModel.state(for: item.attachment)
        return Button {
            open(item.attachment)
        } label: {
            HStack(spacing: SharedStyle.Spacing.default) {
                Image(systemName: fileIconName(state.mediaType))
                    .font(.title2)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .frame(width: 44, height: 44)
                    .background(
                        SharedStyle.Colors.Elements.inactive.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.medium)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(state.name)
                        .font(SharedStyle.Fonts.body2semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: SharedStyle.Spacing.small) {
                        Text(byteCountText(state))
                        Text("·")
                        Text(item.timestamp.formatted(date: .abbreviated, time: .omitted))
                    }
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                }

                Spacer()

                if viewModel.busyAttachmentIDs.contains(item.attachment.attachmentID) || state.phase == .downloading {
                    ProgressView()
                        .controlSize(.small)
                } else if state.phase == .remote {
                    Image(systemName: "arrow.down.circle")
                        .foregroundStyle(SharedStyle.Colors.Elements.inactive)
                } else {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(SharedStyle.Colors.Elements.inactive)
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
        .disabled(viewModel.busyAttachmentIDs.contains(item.attachment.attachmentID))
        .contextMenu {
            attachmentMenu(item.attachment)
        }
    }

    var emptyState: some View {
        ContentUnavailableView(
            String(localized: .contactAttachmentsEmpty),
            systemImage: selection == .media ? "photo.on.rectangle.angled" : "folder"
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    @ViewBuilder
    var loadMoreButton: some View {
        if viewModel.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding()
        } else if viewModel.hasMore {
            Button(String(localized: .contactAttachmentsLoadOlder)) {
                Task {
                    await viewModel.loadMore()
                }
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
    }

    var mediaColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 1), count: 3)
    }

    func mediaPreview(_ item: ContactAttachmentItem) -> some View {
        let state = viewModel.state(for: item.attachment)
        return SharedStyle.Colors.Shape.separator
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                ZStack {
                    if let data = state.thumbnailData, let image = UIImage(data: data) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Image(
                            systemName: state.mediaType?.hasPrefix("video/") == true
                                ? "video.fill"
                                : "photo.fill"
                        )
                        .font(.title)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }

                    if viewModel.busyAttachmentIDs.contains(item.attachment.attachmentID) || state.phase == .downloading {
                        ProgressView()
                            .controlSize(.regular)
                    }
                }
            }
            .clipped()
    }

    @ViewBuilder
    func attachmentMenu(_ attachment: AttachmentSnapshot) -> some View {
        if viewModel.state(for: attachment).phase == .available {
            Button(.chatAttachmentsOpen, systemImage: "eye") {
                open(attachment)
            }
            Button(.chatAttachmentsShare, systemImage: "square.and.arrow.up") {
                share(attachment)
            }
        }
    }

    func open(_ attachment: AttachmentSnapshot) {
        Task {
            guard let content = await viewModel.content(for: attachment) else { return }
            previewPayload = ChatAttachmentPayload(content: content)
        }
    }

    func share(_ attachment: AttachmentSnapshot) {
        Task {
            guard let content = await viewModel.content(for: attachment) else { return }
            sharePayload = ChatAttachmentPayload(content: content)
        }
    }

    func byteCountText(_ state: AttachmentPresentationState) -> String {
        guard state.byteCount >= 0 else { return state.mediaType ?? "" }
        return ByteCountFormatter.string(fromByteCount: state.byteCount, countStyle: .file)
    }

    func fileIconName(_ mediaType: String?) -> String {
        guard let mediaType = mediaType?.lowercased() else { return "doc.fill" }
        if mediaType.hasPrefix("audio/") { return "waveform" }
        if mediaType == "application/pdf" { return "doc.richtext.fill" }
        return "doc.fill"
    }

    func monthSections(_ items: [ContactAttachmentItem]) -> [ContactAttachmentMonthSection] {
        let calendar = Calendar.autoupdatingCurrent
        let grouped = Dictionary(grouping: items) { item in
            let components = calendar.dateComponents([.year, .month], from: item.timestamp)
            return calendar.date(from: components) ?? item.timestamp
        }
        return grouped.map { month, items in
            ContactAttachmentMonthSection(
                month: month,
                items: items.sorted { $0.timestamp > $1.timestamp }
            )
        }
        .sorted { $0.month > $1.month }
    }

    func monthTitle(_ month: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDate(month, equalTo: Date.now, toGranularity: .month) {
            return String(localized: "This Month")
        }
        if let previousMonth = calendar.date(byAdding: .month, value: -1, to: Date.now),
           calendar.isDate(month, equalTo: previousMonth, toGranularity: .month)
        {
            return String(localized: "Last Month")
        }
        return month.formatted(.dateTime.month(.wide).year())
    }
}

private enum ContactAttachmentSection: String, CaseIterable, Identifiable {
    case media
    case files

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .media:
            String(localized: .contactAttachmentsMedia)

        case .files:
            String(localized: .contactAttachmentsFiles)
        }
    }
}

private struct ContactAttachmentMonthSection: Identifiable {
    let month: Date
    let items: [ContactAttachmentItem]

    var id: Date {
        month
    }
}

struct ContactAttachmentItem: Equatable, Identifiable {
    let localID: String
    let timestamp: Date
    let attachment: AttachmentSnapshot

    var id: String {
        "\(localID):\(attachment.attachmentID)"
    }

    var isMedia: Bool {
        let mediaType = AttachmentMetadata.mediaType(for: attachment)
        return mediaType?.hasPrefix("image/") == true
            || mediaType?.hasPrefix("video/") == true
    }
}

@MainActor
final class ContactAttachmentsViewModel: ObservableObject {
    @Published private(set) var items: [ContactAttachmentItem] = []
    @Published private(set) var attachmentStates: [String: AttachmentPresentationState] = [:]
    @Published private(set) var busyAttachmentIDs: Set<String> = []
    @Published private(set) var hasMore = true
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    let peerJID: BareJID

    private let owner: BareJID
    private let appEnv: AppEnvironment
    private let attachmentService: AttachmentService?
    private var before: MessageCursor?
    private var eventsTask: Task<Void, Never>?
    private var hasLoadedPage = false

    init(appEnv: AppEnvironment, owner: BareJID, peerJID: BareJID) {
        self.appEnv = appEnv
        self.owner = owner
        self.peerJID = peerJID
        attachmentService = try? appEnv.attachmentService()
    }

    deinit {
        eventsTask?.cancel()
    }

    var mediaItems: [ContactAttachmentItem] {
        items.filter(\.isMedia)
    }

    var fileItems: [ContactAttachmentItem] {
        items.filter { !$0.isMedia }
    }

    func activate() async {
        startAttachmentEvents()
        guard !hasLoadedPage else { return }
        await loadMore()
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    func loadMore() async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            let page = try await runtime.messagePageSnapshot(
                for: peerJID,
                before: before,
                limit: 100,
                account: owner
            )
            hasLoadedPage = true
            before = page.before
            hasMore = page.hasMore && page.before != nil

            let incoming = page.items.flatMap { message in
                message.attachments.map { attachment in
                    ContactAttachmentItem(
                        localID: message.localID,
                        timestamp: message.timestamp,
                        attachment: attachment
                    )
                }
            }
            let existingIDs = Set(items.map(\.id))
            let unique = incoming.filter { !existingIDs.contains($0.id) }
            items.append(contentsOf: unique)
            await refreshPresentationStates(for: unique)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func state(for attachment: AttachmentSnapshot) -> AttachmentPresentationState {
        attachmentStates[attachment.attachmentID] ?? .remote(attachment)
    }

    func content(for attachment: AttachmentSnapshot) async -> AttachmentContent? {
        guard let attachmentService else {
            errorMessage = XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED).localizedDescription
            return nil
        }
        guard busyAttachmentIDs.insert(attachment.attachmentID).inserted else { return nil }
        defer {
            busyAttachmentIDs.remove(attachment.attachmentID)
        }

        do {
            return try await attachmentService.content(for: attachment, account: owner)
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}

private extension ContactAttachmentsViewModel {
    func startAttachmentEvents() {
        guard eventsTask == nil, let attachmentService else { return }
        eventsTask = Task { [weak self] in
            let events = await attachmentService.events()
            for await event in events {
                guard !Task.isCancelled else { return }
                guard let self, event.account == owner else { continue }
                guard items.contains(where: { $0.attachment.attachmentID == event.attachmentID }) else {
                    continue
                }
                attachmentStates[event.attachmentID] = event.state
            }
        }
    }

    func refreshPresentationStates(for items: [ContactAttachmentItem]) async {
        guard let attachmentService else { return }
        for item in items {
            let state = await attachmentService.presentation(for: item.attachment, account: owner)
            attachmentStates[item.attachment.attachmentID] = state
        }
    }
}
