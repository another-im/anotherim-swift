import AnotherModels
import Foundation

extension MediaClient {
    /// A chat's gallery through `message media`, and the bytes through the
    /// conversation's own `context`, which keeps the wire rows behind the
    /// items (the files are found by their address there).
    @MainActor
    static func live(_ env: AppEnvironment, context: LiveConversations, conversation: ConversationClient) -> MediaClient {
        MediaClient(
            page: { chat, kind, before in
                let rows: [TackyMessage]
                do {
                    rows = try await env.api().messageMedia(chat.account, chat: context.wire(chat), kind: kind.wire, before: before)
                } catch {
                    throw XMPPError.from(error)
                }
                return context.items(rows, chat: chat)
            },
            counts: { chat in
                let counts = (try? await env.api().messageMediaCounts(chat.account, chat: context.wire(chat))) ?? [:]
                return Dictionary(uniqueKeysWithValues: MediaKind.allCases.map { ($0, counts[$0.wire] ?? 0) })
            },
            media: conversation.media,
            mediaChanges: conversation.mediaChanges,
            fetchMedia: conversation.fetchMedia
        )
    }
}
