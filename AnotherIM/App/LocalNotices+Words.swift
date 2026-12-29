import Foundation

extension LocalNotices {
    /// What a message's notice says. `file`: the message's file in the chat list's words, where its row came first.
    static func words(of event: TackyTypes.NotifyNotifyEvent, isTelegramSecret: Bool, file: String?) -> String {
        if event.unreadable == "key_changed" { return TackyMessage.keyChangedWords }
        if !(event.unreadable ?? "").isEmpty {
            // an OMEMO message this device has no key for or could not open (libtacky 1.5 tells of one, once a chat
            // until it is read): its body is libtacky's placeholder, in English
            return String(localized: "Notice.unreadable", defaultValue: "Encrypted message this device can't read")
        }
        // a Telegram secret chat's words stay on the device that owns it
        let text = isTelegramSecret ? "" : (event.body ?? "").withoutInvisibleControls
        if event.spoiler ?? false {
            // libtacky's body is a spoiler's hint, else the word "Spoiler", never its words (js notifications.ts)
            return ChatMessagePreview.spoilerWord(text == "Spoiler" ? "" : text)
        }
        if text == TackyMessage.tooLargeBody { return TackyMessage.tooLargeWords }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        guard !isTelegramSecret, let kind = event.fileKind else { return AppPushTitle.body(count: 1) }
        return file ?? ChatMessagePreview.fileNotice(kind: kind, milliseconds: event.fileDuration ?? 0) ?? AppPushTitle.body(count: 1)
    }
}
