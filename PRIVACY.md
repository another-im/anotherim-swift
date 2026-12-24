# another.im for iOS: Privacy Policy

Last updated: 21 December 2026

another.im is an XMPP messenger published by Narayana OÜ ("we"). This policy explains what the iOS app does with your data. In short: we run no accounts, no analytics and no ads, and we cannot read your messages.

## Who holds your data

another.im is a client for XMPP, an open and federated chat standard. You sign in to an XMPP server of your choice, which may be run by anyone (a provider, your organisation or yourself). **That server, not us, stores your account, contact list, and the messages and files it relays or archives**, under its own privacy policy. Please read your provider's policy.

We do not run a central account system. We do not receive your password, contact list or messages.

## What stays on your device

The app keeps your accounts, messages, contacts, keys and downloaded files in an encrypted store on your iPhone. The store opens with your device passcode or Face ID / Touch ID. Uninstalling the app deletes it.

A backup you export from the app is first written to the app's own temporary folder on your iPhone, readable only while the device is unlocked. It is removed from there when you close the backup screen or, if the app was closed before that, the next time the app starts, and it leaves the device only where you choose to share it. You can protect it with a passphrase; a portable (.xml) backup is not encrypted and contains your account passwords unless you leave them out.

## End-to-end encryption

One-to-one chats and groups that allow it are encrypted end to end with OMEMO. Their content can be read only on the devices of the people in the conversation, not by servers along the way and not by us. Messages you choose to send without encryption, and data your server needs to deliver messages (addresses, times, sizes), are visible to the servers involved.

A file sent to a device that has only the older version of OMEMO arrives unnamed by default. You can turn on Settings → Privacy ("Keep metadata for legacy clients") so it carries its name, size and type unencrypted beside it; the servers involved can then read them.

## What your contacts see

By default your contacts see when you last used the app: while it is in the background, your presence tells them since when (XEP-0319). You can turn this off for each account in Settings → Privacy → Account privacy, or on the account's own page under Privacy ("Share when I was last active"). This choice, the others on that page and those about unknown users belong to the account: they are kept on your server, sealed so the server cannot read them, and apply on the account's other devices too, unless you turn off "Synced on this iPhone" there.

## Push notifications

To wake the app when a message or call arrives, the app registers with our push service, push.another.im, which forwards a signal to Apple's Push Notification service (APNs).

- **What we receive:** your account's address (JID), the device's APNs tokens, and a public key generated on your device.
- **What a notification carries:** a short summary sealed to that key, which only your device can open. We cannot read it.
- **Not received:** we do not receive your messages, contacts or password.
- **Retention:** we keep the registration while push is on for your account. Turning notifications off for an account, signing out or removing the app ends it.

If your account is on a server that does not work with our push service directly, the app registers it with push.another.im in a simpler way. We then receive your account's address and the device's APNs token for messages, but no key and no token for calls. Your server receives a secret that lets it ask us to wake your device, and a random mark the app made for that account. Such a notification carries that mark and no summary: it says "New message" without a sender, and we see your server's domain with each one. A server that says it can do more receives more from the app: one that can seal notifications itself receives the device's public key for them, the wish to hear of calls and of a chat read on another device, and the chats you muted, so its notifications say who wrote or who is calling, in a summary we cannot read, and none come for a muted chat; one that only filters muted chats receives the chats you muted for good. Calls to such an account do not ring while the app is closed. The registration ends the same way.

Apple handles delivery under its own policy.

## Calls

Voice and video calls connect directly between devices where possible, using your server's relay (TURN) where available. When your server offers none, the app falls back to public STUN servers run by Google (stun.l.google.com) and Cloudflare (stun.cloudflare.com). Those servers see your IP address and nothing of the call's content. Call media is encrypted (DTLS-SRTP).

## Optional features that contact other services

- **Link previews:** by default the app shows the previews others attach to their messages and fetches nothing. When you choose All in Settings → Privacy → Link previews, it also fetches the title and image of a link you send, from the website you linked, and the website sees your IP address. Off shows none. Nothing is fetched for a link you receive.
- **Sign-in via SSO:** this is used only if you choose it. The app then opens the sign-in broker (by default sso.gosplan.ee) in a system browser sheet, to create or sign in to an account at a provider.
- **Files you send:** attachments go to your XMPP server's upload service and are encrypted when the chat is.

## Permissions

The app asks for the camera, the microphone, photos and local network only when you use the feature that needs them: sending photos and videos, calls, scanning a sign-in code, or a direct call on your Wi-Fi. It never asks for your location. What it takes is sent only to the people you choose.

## Analytics, tracking and ads

There are none. The app contains no analytics, crash-reporting or advertising SDKs and does not track you across apps or websites. The app keeps a diagnostic log only while you turn on Settings → Debug → Collect logs, which is off by default. The log holds your address and those of the people and groups you talk to, and the times of what the app did, never the text of messages, passwords or keys. It stays on your device, out of its backups, unless you share it yourself, and turning the switch off deletes it.

## Children

The app is not directed at children under 13, and we do not knowingly collect their data.

## Your rights

Your account data lives with your XMPP provider. Ask them to access or delete it, or delete the account from the app where your server allows it. For the push registration described above, or any question about this policy, contact us at https://dev.another.im/another-im/anotherim-swift/issues. Under the GDPR you may also complain to the Estonian Data Protection Inspectorate (aki.ee).

## Changes

We will publish changes to this policy here and update the date above.
