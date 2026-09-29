# Moving another-im-swift (another-im-ios until 2026-09-29) from the FFI crate to another-tacky

Written 2026-09-23 against `fmodf-uifixes2` (develop plus three commits:
keyboard fix, wip, attachments fix). The repository now lives at
`dev.narayana.im/another-im/another-im-ios` with all three branches; the
Codeberg clone is the origin of record no longer.

This is a plan, not a report of work done. Nothing below has been executed on
an Apple toolchain yet; the workspace this was written in has no Xcode, no
Swift and no iOS SDK, so every step in §3 has to be run and corrected on the
Mac that builds the app. README.md's rule applies in full: assume anything
unexecuted is broken.

**Where it stands, 2026-09-23** (this checkout is branch `tacky-migration`):
the Tacky-side gaps of §4 are closed except G5; Phase 0 is written and
unexecuted; Phases 1 to 4 have not begun -- there is no `AnotherIM/Tacky/`,
32 Swift files still call `axc_*`, `project.yml` still names `AnotherXMPPC`
and `SQLiteDB`, and neither `ios_surface.tcl` nor `tools/ios-surface.py`
exists yet.

---

## 1. Where the app is

The iOS client is a Swift 6 / SwiftUI app (xcodegen, `project.yml`) with a
Notification Service Extension. It links **the FFI crate** (`another-tacky/another-xmpp-ffi`) as a Swift
package (`AnotherXMPPC`, found at `../another-tacky/another-xmpp-ffi`) and
speaks its C API directly.

What that dependency looks like from the app's side:

| | |
|---|---|
| Swift files that call `axc_*` | 31 |
| distinct `axc_*` symbols used | 215 functions and types, plus 231 `AXC_*` constants |
| the layer that owns them | `AnotherIM/XMPP/` (Runtime 2.7k lines, Events 0.8k, Types 1.4k, Attachments 2.7k, Avatar 0.4k) and `App/Calls/CallsModel.swift` (1.6k) |
| what leaks above that layer | the ViewModels call `XMPPRuntime` methods and switch on `XMPPEvent`; `AXC_*` enums reach a few screens (`ChatOMEMOSecuritySheet`, `ServerCapabilitiesScreen`, `CallsListViewModel`) |

The FFI crate's model, which the app is shaped around:

- one libuv runtime, one **client per account**, each with its own SQLCipher
  database keyed by a per-account key the app stores;
- **typed commands** (`axc_client_message_send(...)`), **typed events** pulled
  from a per-client mailbox by a blocking `wait_event` thread
  (`XMPPEventPump`), and **immutable snapshots** the app re-reads after an
  invalidation event;
- an `operation_id` per asynchronous command, correlated with a later
  `*_result` event (`XMPPRuntime.pendingOperations`);
- the FFI crate owns OMEMO, MAM, SM, push registration, Jingle/SDP for calls and the
  attachment cipher; the app owns HTTP (URLSession), files on disk
  (`AttachmentStore`), the vault/PIN, CallKit and WebRTC.

Beside the FFI crate the app also has its own SQLCipher database
(`accounts.sqlite3` via the `swift-sqlcipher` package) holding the account
list, passwords and the per-account FFI-crate database keys, unlocked by the PIN
vault (`AccountsVault`, PBKDF2 → Keychain device secret).

Features the app has, by screen: login, in-band registration (XEP-0077 and
XEP-0389 forms with CAPTCHA media), chat list, 1:1 chat (text, replies,
reactions, corrections, retractions, read markers, OMEMO with a per-chat
security sheet), attachments (HTTP upload with client-side encryption,
thumbnails, autofetch policy), contacts (roster, subscription requests, add
contact, block list), avatars and nicks, calls (audio/video over
WebRTC.xcframework with CallKit and PushKit), a call history list, push via
fpush (APNs and VoIP, X25519-encrypted payloads decrypted in the NSE),
settings (account, attachments, privacy, interface, security/PIN, server
capabilities), a certificate-approval sheet. **No MUC.**

## 2. Where it is going

Tacky is the client library behind every other another-im client, and the
seam is the one README.md §4.5 describes: a C library of three functions
(`another-tacky/embed/tacky.h`) running a Tcl 9 interpreter on its own
thread, exchanging JSON frames:

```
request  ["module","method",{args}]            (notify, no reply)
         ["module","method",{args},token]      (request, exactly one reply)
reply    ["result",token,data] | ["error",token,"message"]
event    ["event",module,"Name",{args}]
```

The iOS app becomes the **fifth host** of that protocol, beside anotherim-qt
(links `libtacky.a`), the Tauri shell (links it through
`another-im-web/src-tauri/src/lib.rs`), the browser worker (Tacky under
Emscripten) and the Android apk (`libtacky-android.a` behind JNI). The
closest existing analogue for the Swift side is the Tauri binding: a boxed
sink, frames copied out of the callback, no re-entry, panics caught.

The frames themselves are documented once, feature by feature, in
`another-im-web/docs/porting-from-qt.md`; the request/notify split the Qt
client relies on is recorded in `another-tacky/tests/taco/qt_surface.tcl`.
Those two files are the specification this port codes against. Where they
and the Tcl disagree, the Tcl wins and the doc is fixed.

Three things Tacky already carries **for iOS specifically**, so they are
not new work:

- `lib/taco/modules/push.tcl`: XEP-0357 with `setTarget`/`removeTarget`
  that persist intent and re-send every target in one c2s session, written
  for exactly the APNs-token-then-PushKit-token race; `fpushEncryptionPublicKey`
  and `pushModule` cross as plain publish-options fields, so the app's own
  Keychain X25519 key can stay where it is.
- `lib/media/media_host.tcl`: the `host` media backend, where Tacky keeps
  Jingle, call state and SDP, and the app drives its own peer connection --
  the file names WebRTC.xcframework as the intended user. Every media verb
  leaves as a `media <HostCommand>` event and every answer returns through
  `media hostEvent`. Tested by `tests/taco/test_media_host.tcl`.
- `lib/taco/modules/storage.tcl`: a keyring with `passphrase`, `pin` and
  `device` slots over one DEK; `setPin -pin -deviceKey` (32 host-held
  bytes, two-factor) and `unlock -key` (a raw 32-byte device slot) are what
  the PIN screen and a Keychain/Secure Enclave key map onto.

## 3. The plan

Order matters: nothing in Phases 1 to 4 can be verified until Phase 0 has
produced an archive that boots on a device or simulator.

### Phase 0 -- `libtacky` for iOS (Mac only)

**Written 2026-09-23, unexecuted** (ROBOTS.md §10.47): `ios.mk` at the
superproject root, another-zippy's `ios.mk` overlay, another-tacky's
`ios-lib`, and `mac/run.sh` behind the Makefile's `mac-*` targets. On the
Mac: `make -f ios.mk libtacky-ios` then `make -f ios.mk another-im-swift`; from
elsewhere: `MAC_HOST=user@mac make mac-libtacky-ios`. The result is
`another-tacky/dist/ios/AnotherTacky.xcframework` with a `Package.swift`
beside it (product `AnotherTacky`, module `CTacky` for the header). The
first run will correct the recipes marked "CHECK ON THE MAC"; the plan
below is what they implement.

Mirror `android.mk` + `another-tacky/Makefile`'s `android-lib` as `ios.mk`
at the superproject root plus an `ios-lib` target in another-tacky's
Makefile, one slice per SDK (`iphoneos` arm64, `iphonesimulator` arm64):

1. **Tcl 9.0.3 cross-built by another-zippy** with a new `TARGET_OS=ios`
   branch beside `windows`/`android`/`macos` in `zippy.mk`:
   `unix/configure --host=arm64-apple-darwin --disable-shared --enable-zipfs
   --disable-framework --with-system-libtommath=no`, `CC="xcrun -sdk
   iphoneos clang -arch arm64 -miphoneos-version-min=18.1"`. Expect
   configure's run-time probes to need cache variables under cross; the
   Windows and Android overlays show the shape. No Tk, no tkdnd, no Img.
   `DEPS := tcllib tclwuffs` as today. Homebrew's `tclsh9.x` is the
   `HOST_TCLSH` that bundles the script image.
2. **Dependencies**, each from the same pinned sources the other targets
   use, for both SDKs: LibreSSL 4.3.2; a static HTTP-only libcurl over it;
   libomemo-c + protobuf-c + another-omemo (CMake with an iOS toolchain
   file); the Rust FFI archive `cargo build --target aarch64-apple-ios` and
   `aarch64-apple-ios-sim` (`another-xmpp-ffi`, `panic=abort` not required
   here, `ring` builds for both).
3. **TLS roots trap.** `another-xmpp-session` gets its anchors from
   `rustls-native-certs`, which has **no iOS backend** (the Security
   framework call it uses is macOS-only). Done: the session crate's
   `bundled-roots` feature compiles Mozilla's store in (what the FFI crate did with
   its embedded CA set), and `ios.mk` builds the FFI archive with it; the
   desktop builds keep native roots. `-tls-ca` stays for private CAs. Also
   done: the runner's wakeup was an `eventfd`, which Apple lacks; it is a
   pipe on every Unix but Linux and Android now.
4. **Our extensions** compiled against the cross Tcl's headers exactly as
   `android-ext-libs` does: `aps`, `axs`, `aomemo`, `acurl`, `axcrypto`.
   `acurl` uses `Tcl_CreateFileHandler`, which exists on Darwin, so unlike
   Windows no port is needed.
5. **No a/v.** Build `embed/tacky.c` with `-DTACKY_WITHOUT_AV`; the media
   backend is `host`. That also removes the only C++ from the archive.
6. **Merge and package.** `libtool -static` per slice, then
   `xcodebuild -create-xcframework` with `tacky.h` and a `module.modulemap`
   → `another-tacky/dist/ios/AnotherTacky.xcframework`. Exposed as a Swift
   package (`Package.swift` generated beside it): `CTacky` is the
   `binaryTarget` with the header, `AnotherTacky` wraps it with the link
   settings (zlib, CoreFoundation) a binary target cannot name. In
   `project.yml`: `packages.AnotherTacky: {path: ../another-tacky/dist/ios}`
   and a `package: AnotherTacky` dependency, once Phase 1 begins.
7. **Exit test**, on the simulator: a throwaway app calls `tacky_create`
   with `--transient 0 --config-dir <app group container> --media-backend
   host -client-name "another.im (iOS)" -client-form phone -app-name another-im-ios` (`tablet` on
   an iPad: the XMPP resource and the XEP-0030 client identity type the
   caps advertise, another-tacky/README.md), sends `["account","list",{},"1"]` and receives
   `["result","1",[]]`. Then `["storage","status",{},"2"]`.

Traps carried over from the other hosts (`libtacky-host-traps`,
`libtacky-shared-archive-trap` in the workspace notes): `-transient`
**defaults to 1** and then nothing is persisted; a config dir shared by two
processes means a shared XMPP resource; remove a stale `libtacky.a` when
switching targets, the merge rule cannot see the library list change. Two
Darwin-specific notes: the executable's static symbols do not interpose on
system libraries (two-level namespace), so the expat/OpenSSL export problem
the Tauri shell hits on Linux does not arise; and App Store rule 2.5.2
forbids *downloaded* executable code, not an interpreter running scripts
shipped in the bundle, which is what the zipfs image is.

### Phase 1 -- the Swift host layer

New directory `AnotherIM/Tacky/`, no UI changes yet:

- `TackyBackend`: an actor over the three C functions. The emit callback
  copies the bytes and hands the frame to an `AsyncStream` continuation, on
  the backend thread, never re-entering. Requests get a token, a
  continuation and a timeout; events fan out to subscribers by module. This
  is `src-tauri/src/lib.rs` plus the token bookkeeping of
  `ui/src/protocol/backend.ts`.
- `Frames.swift`: `Codable` request/reply/event envelopes; args as
  `[String: JSONValue]`.
- `TackyAPI.swift`: one typed method per frame the app sends, named after
  `ui/src/protocol/api.ts`. The account key is `acc`, never `jid`. Timestamps
  are microseconds.
- Configuration: `--transient 0`, `-app-name another-im-ios` (since 0.14 every
  host keeps its profile under `<base>/tacky/<product>`, ONE-CLIENT.md §0.8;
  the explicit `--config-dir/--data-dir/--cache-dir`
  under the app-group container so files get the same
  `completeUntilFirstUserAuthentication` protection the app sets today,
  `--media-backend host`.
- A `FakeTransport` for XCTest, the Swift twin of
  `another-im-web/test/fake-transport.ts`: frames out, events in.

### Phase 2 -- replace `XMPPRuntime` seam by seam

Keep the ViewModels' entry points and the `XMPPEvent` enum where the
shapes survive; change what is behind them. Mapping, the FFI crate → Tacky:

| Area | the FFI crate today | Tacky frames |
|---|---|---|
| runtime and client lifecycle | `axc_runtime_*`, `axc_client_create/start/destroy`, lifecycle snapshots | `account add {acc,password}` + `enable` / `disable` / `remove` (notifies); `conn pull {acc,event:"State"}`; events `conn State`, `conn AuthError`, `conn ConnError`, `account Added/Enabled/...` |
| login probe (`XMPPClientPurpose.login`) | a throwaway client that must reach `ready` | `account add` + `enable`, wait for `conn State connected` or `AuthError`; on failure `account remove` |
| registration | `registration_select/submit_fields/cancel`, flows and challenge events | `register connect {token,host,port?}`, events `Form`/`MediaReady`, requests `form`/`media`, `submit`, `cancel`, events `Success`/`Error` (porting guide A4) |
| change password / unregister | `registration_change_password`, `registration_unregister` | `account changePassword {acc, password}`; `account unregister {acc}` (gap G6, done) |
| roster, presence, subscriptions | roster/presence snapshots, `presence_subscribe/approve/deny/unsubscribe` | `chatlist get {acc}` rows carry `subscription`/`ask`; `roster add/item/remove`, `roster approve/deny`; event `roster Subscribe {acc,jid,type,...}`, `chatlist Item/Remove/Changed`; presence show per contact: `presence get {acc, jid}`, `presence resources`, event `presence Changed` (gap G8 was already covered) |
| chats and messages | chat snapshot, `message_page`, `message_send*`, `edit`, `retract`, `reply`, `set_reactions`, `mark_read`, `archive_fetch_older`, `message_changed` events | `chatlist get`; `message history {acc,chat,limit,tag,before?/after?}`, `goto`, `search`, `cancel`; `message send {acc,chat,body,reply_to_ts?}`, `edit`, `retract`, `react`/`reactClear`, `markOwnRead`, `markDisplayed`, `resend {plaintext}`; events `message New/Edited/Status/Reactions/Retracted/OwnRead/Tail/CatchupStarted/CatchupDone` (porting guide C1-C12) |
| chat states (typing) | `message_send_chat_state`, `message_chat_state` event | `message chatState {acc, chat, state}`; event `message ChatState` (gap G9, done) |
| OMEMO | `omemo_snapshot`, `set_trust`, `sync_peer`, `reset_peer`, `resume_encrypted`, `confirm_plaintext`, `fallback_to_plaintext` | `omemo trustList/trust/blindTrust/setBlindTrust/own_fingerprint/device_id/isEnabled/setEnabled/prepareChat`; events `TrustList`, `Enabled`, `BlindTrust`, `FingerprintChanged`, `DecryptFailed` (F1, F2). The plaintext-fallback dialogue becomes `resend {plaintext:1}` |
| avatars, nick, vCard | `avatar_snapshot/publish/clear/refresh`, `avatar_http_request` events, `nick_get/set`, `vcard_get/set` | `avatar visible/data/publish/disable/refresh`, event `avatar Update {acc,jid,hash}`; `nick get/set`; `vcard fetch/setName/clearName` (A2, D2, D6, I1). Tacky fetches avatars itself, the HTTP-request event goes away |
| blocking | `blocking_snapshot`, `block/unblock/unblock_all` | `blocking list`, `blocking supported`, `blocking block/unblock/unblockAll {acc, jid}` (confirmed in blocking.tcl, gap G7) |
| bookmarks | `bookmarks_snapshot`, `bookmark_set/remove` | `bookmarks request/item/remove` -- the app has no MUC UI, so this may simply be dropped |
| server capabilities screen, software version | `server_capabilities_snapshot`, `software_version_request` | `caps serverFeatures {acc}`, `caps serverIdentities {acc}` (gap G4, done); `caps softwareVersion {acc, to}` existed |
| certificate approval sheet | `certificate_untrusted` event, `approve/reject_certificate_challenge` | **none**; rustls decides, `-tls-ca` adds anchors. Drop the sheet (decision D3) |
| push | `push_enable/disable` with options | `push setTarget {acc,serviceJid,node,options}` / `removeTarget`, one per token (APNs, PushKit); `pushModule` and `fpushEncryptionPublicKey` in `options`; `push supported`. `AppPushEncryption`, PushKit handling and the NSE stay in Swift unchanged |
| background, network | `client_suspend/resume`, `set_activity` (CSI), `network_changed` | `conn suspend` / `conn resume` / `conn setActive {active}` / `conn networkChanged`, with or without `-acc` (gap G1, done) |
| calls | `call_start/respond/end`, `set_local_description`, `add_ice_candidate`, `report_media_state`, `call` events; Jingle↔SDP inside the FFI crate | `calls start {acc,to,video}`, `accept/reject/hangup {acc,sid}`, `setVideo`; events `calls Outgoing/Incoming/Ringing/Active/Ended/Failed/Warning`; **media**: events `media <HostCommand> {op,pc,...}` → `WebRTCWrapper` → `media hostEvent {pc,type,...}` (`localDescription`, `iceCandidate`, `gatheringState`, `connectionState`, `track`, `error`). `CallsModel` shrinks: state, ringing and SDP negotiation are Tacky's |
| call history list | `call_history_page`, `mark_seen`, `hide` | `calls history {acc, limit?, before?}` (gap G3, done); no seen flag: the chat's unread tally covers the missed-call badge |
| attachments | `attachment_encrypt/decrypt`, `upload_request_slot`, `set_remote_uri`, `discard`; app does HTTP and disk | keep URLSession and `AttachmentStore`; follow the browser: `message uploadSlot {acc,filename,size,mime}` → PUT → `message sendFile {acc,chat,url,...}`; downloads by the app from the URL in the row's attachment; `file Update` events for Tacky-side transfers are unused. XEP-0447/0448 are read and sent since gap G2 closed; an encrypted share's row carries the `aesgcm://` url, so the app decrypts as for XEP-0454 |
| clear history | `message_clear_history` | `message clearHistory {acc, chat?}` (gap G7, done); `blocking block/unblock/unblockAll {acc, jid}` exist |
| storage and vault | the FFI crate's DB per account + the app's `accounts.sqlite3` + `AccountsVault` | Tacky's store owns accounts and history. `storage status/lockInfo/unlock/lock/setPin/clearPin/setDeviceKey/touch`, `storage encrypt/requestEncrypt`; events `storage Unlocked/Locked`. The PIN screen drives `setPin -pin -deviceKey` with a 32-byte Keychain key, `unlock -pin -deviceKey`; biometrics can unlock through the `device` slot alone. `swift-sqlcipher` and `AccountsStore` go |

Do the seams in this order, each ending with the app building and the
affected screens working against a real server: **lifecycle and login →
storage/vault → chat list and messages → OMEMO → contacts and avatars →
attachments → push → calls → registration and settings**. Every request the
Swift side sends is recorded in `another-tacky/tests/taco/ios_surface.tcl`
the way `qt_surface.tcl` is, derived from the Swift sources by a
`tools/ios-surface.py`, and `test_ios_surface.tcl` dispatches each one
against a taco with no connection and demands a `result` or an `error`. An
unanswered request hangs the UI with nothing logged; that suite exists so
none goes quiet.

### Phase 3 -- remove the FFI crate

Delete `AnotherIM/XMPP/Runtime`, `Events/XMPPEventPump.swift`, the
`AXC_*`-shaped enums in `Types/`, `AttachmentCryptoBridge.swift`; drop the
`AnotherXMPPC` and `SQLiteDB` packages from `project.yml`; point
`packages.AnotherTacky.path` at the xcframework package. `grep -rn 'axc_\|AXC_\|AnotherXMPPC' AnotherIM*` is empty.

### Phase 4 -- verification

- Tacky: `test_ios_surface.tcl` green in the linux container, `make
  check-ios-surface` at the root.
- App: XCTest over `FakeTransport` for the backend actor and each seam's
  frame mapping (the Swift twin of the JS controller tests).
- On device, against the user's sanctioned rig when they ask for it
  (`make test-tacky-prosody` / `-ejabberd` are the only servers ever
  started): login, SM resume after backgrounding, OMEMO both directions
  with the Qt client, a call with the Qt client, a push after force-quit.

## 4. Gaps in Tacky this port needs (work in another-tacky, not here)

**Status 2026-09-23: every gap but G5 is closed and tested** (README.md
§10.45). The frames as they landed:

| Need | Frame |
|---|---|
| going to the background | `conn suspend {acc?}` (no footer; the server keeps the session), then `conn setActive {active:0}` a moment before |
| coming back | `conn resume {acc?}`, `conn setActive {active:1}` |
| a network change | `conn networkChanged {acc?}` (waiting → dial now; live → `<r/>` probe, 5 s, then a resume) |
| what the stream offers | event `conn Features {acc, features}`; `conn setActive` is silent on a server without `urn:xmpp:csi:0` |
| the call history screen | `calls history {acc, limit?, before?}` → message rows with `content.type == "call"` |
| the server capabilities screen | `caps serverFeatures {acc}`, `caps serverIdentities {acc}`, event `caps ServerFeatures` |
| delete account at the server | `account unregister {acc}`, then `account remove {acc}` |
| clear history | `message clearHistory {acc, chat?}`; events `message Cleared`, `chatlist Changed` |
| typing indicators | `message chatState {acc, chat, state}`; event `message ChatState {acc, jid, state}` |
| SFS | read and sent (plain beside OOB/SIMS; encrypted inside the OMEMO 2 envelope); attachment rows unchanged |
| displayed sync | XEP-0490 published from `markDisplayed`, siblings' items applied; no new frame |

All `conn` lifecycle methods take `-acc` for one account or none for every
live one, and reply with how many they reached.

| # | Gap | Size | Notes |
|---|---|---|---|
| G1 | **Background lifecycle**: `conn suspend {acc}` (drop the socket, keep the SM state so the server hibernates the session and pushes), `conn resume {acc}` (reconnect and XEP-0198 resume now), `conn networkChanged` (nudge the runner off a dead socket), and XEP-0352 CSI `active`/`inactive` after `Ready` when the stream advertised it | L | **done**: the runner exposes `axs_suspend`, `axs_network_changed`, `axs_set_active`, `ready` carries `features` and `status` reports `csi`/`active`; connection.tcl's `suspend`/`resume`/`networkChanged`/`setActive` sit on them. (Before this the `Ready` event carried only `jid` and `resumed`, and the destructor path's stream footer *ended* the session.) |
| G2 | **XEP-0447/0448 SFS** send and receive beside `aesgcm://` | M | **done** (message.tcl); without it the app would regress to XEP-0454 with every other client |
| G3 | `calls history {acc, limit, before?}` over the storage `call` column, plus `markSeen` | S | **done** without `markSeen`: the chat's unread tally covers the badge |
| G4 | `client features {acc}` (the negotiated and disco'd server features) for the Server Capabilities screen; a `jabber:iq:version` *request* | S | **done** as `caps serverFeatures` / `caps serverIdentities`; `caps softwareVersion` existed. The screen stays (D4 moot) |
| G5 | XEP-0389 extensible registration | M | **not done, deliberately**: register.tcl does XEP-0077 with the XEP-0158 hashcash the servers here use, and neither Prosody nor ejabberd deploys XEP-0389, so there is nothing to test a reader against. The Swift registration screen keeps only its XEP-0077 path |
| G6 | `account unregister {acc}` (XEP-0077 `<remove/>`) | S | **done** (account.tcl, beside `changePassword`) |
| G7 | Confirm frames for `blocking block/unblock`, `message clearHistory`; add what is missing | S | **done**: `blocking block/unblock/unblockAll` were there, `message clearHistory` added |
| G8 | Presence `show`/status per contact resource on the chat row or a `presence get {acc,jid}` | S | already covered: `presence get`, `presence resources` (presencemod.tcl) |
| G9 | Chat states (XEP-0085) | S | **done** (`message chatState`); the Qt client has none |
| G10 | XEP-0490 displayed-sync | S | **done**: published from `markDisplayed`, no new frame |

G1 was the one that decided whether the port is usable at all on a phone; it
was built first, in the container, with the fake peer, before any Swift is
written against it.

## 5. Decisions to take (defaults chosen here, change them by saying so)

- **D1 Nothing of the old app is migrated** (the user, 2026-09-28): not the
  FFI crate's stores, not `accounts.sqlite3`; the storage generation marker
  wipes them once and the user signs in again. What is required instead is
  that the Tacky store keeps accounts and history across restarts:
  `prepareCurrentStorage` never wipes around a backend profile that holds
  data (`StorageGenerationTests`).
- **D2 TLS anchors** come from `webpki-roots` on iOS (matches the FFI crate's
  embedded set), native roots elsewhere. Done: the session crate's
  `bundled-roots` feature, which `ios.mk` turns on.
- **D3 The certificate-approval sheet comes back, later** (the user,
  2026-09-28: parity with the FFI app, deferred past the first working
  build). Until then an untrusted certificate is a login error. The shape it
  will take is §9.3.
- **D4 The Server Capabilities screen is dropped** unless G4 is wanted.
  Superseded: G4 landed, the screen stays.
- **D5 Attachments HTTP stays in Swift** (URLSession, background-capable),
  Tacky's `acurl` path is unused on iOS. The upload slot comes from Tacky.
- **D6 The NSE never runs Tacky.** It has a 24 MB budget and only decrypts
  fpush envelopes with the Keychain key, as today; the excluded
  `NotificationExtensionSync*` files stay excluded.
- **D7 Push key stays app-side.** The app's X25519 key (`AppPushEncryption`)
  goes into `push setTarget`'s options; Tacky's own
  `encryptionPublicKeyBase64` is not used, so the NSE can keep decrypting
  without the store.

## 6. Layout and build glue

- The clone sits at `another-im-swift` in the superproject, like
  `another-im-desktop` and `another-im-web`, and is in its `.gitmodules`
  (`ssh://git@dev.narayana.im/another-im/another-im-swift.git`; the
  repository was `another-im-ios` until 2026-09-29).
- `ios.mk` runs only on macOS; the Linux containers cannot produce Apple
  objects. The superproject's `mac-*` targets run it on a Mac over ssh
  (`mac/run.sh`, `MAC_HOST=user@mac`). It should refuse loudly off Darwin
  the way `android-lib` refuses without an NDK; today it has no such guard.
- Do not vendor another-tacky here (ROBOTS.md §10.20), but a clone alone
  must build (the user's rule of 2026-09-24, ROBOTS.md §10.103): since
  2026-09-24 another-tacky is the nested submodule `./another-tacky` with
  `update = none`, which `make deps` fetches, and the package path in
  `project.yml` is written by `make project` in the order every client
  uses -- `TACKY_ROOT` (or `TACKY=`), else `../another-tacky`, else the
  nested one (README.md). Today that path ends in `another-xmpp-ffi`; when
  Phase 0 produces the archive it ends in `dist/ios` (the Makefile's
  `PACKAGE_DIR`), resolved the same way.

## 7. Sizes

Rough, in the porting guide's scale (S: a day, M: several, L: a week or
more), before anything has been executed:

| Phase | Size |
|---|---|
| 0 toolchain and xcframework | L |
| 1 Swift host layer and fake transport | M |
| 2 seams: lifecycle+login M, storage/vault M, chat list+messages L, OMEMO M, contacts+avatars M, attachments M, push S, calls L, registration+settings M | |
| 3 remove the FFI crate | S |
| 4 verification suites | M |
| G1 in another-tacky and the session crate | L |

---

## 8. The port as written (2026-09-25, blind: no Mac has compiled a line of it)

Phases 1 to 3 were written in one day on Linux, on branch `tacky-migration`,
with the priorities the user set that day: **the PEP sync of drafts and
mutes first** (NOTIFY.md), then SSO and the QR sign-in (device linking),
WebXDC, and the rest of what the Qt client has. Nothing here has been
compiled; the first `xcodebuild` on a Mac will find the type errors, and
this section is the map for whoever fixes them. README.md's rule stands:
assume anything unexecuted is broken.

### 8.1 The layer (`AnotherIM/Tacky/`)

| file | what |
|---|---|
| `JSONValue.swift` | one JSON value, the three spellings of a boolean (`true`, `1`, `"1"`), a compact serialiser with sorted keys; `TackyArgs` = `[String: JSONValue]` |
| `TackyTransport.swift` | the `TackyTransport` protocol; `LibraryTransport` over the three functions of `tacky.h` (module `CTacky`, the `AnotherTacky` package `ios.mk` generates; the emit callback copies and yields, never re-enters); `FakeTransport` for XCTest (frames out, `answer`/`fail`/`emit` in) |
| `TackyBackend.swift` | the actor: integer tokens, one reply per request or `TackyError.backend(message)`, a 120 s timeout that names the frame, events fanned out in emitted order, `backend Dead` failing every pending request |
| `TackyAPI.swift` | one typed method per frame, named as `another-im-web/ui/src/protocol/api.ts`; `acc` for the account, `chat` under `message`; notifies return nothing |
| `Wire.swift` | the rows: `ChatEntry`, `TackyMessage`, `TackyAttachment`, `RosterItem`, `TackyPresence`, `OmemoTrustRow`, `CallRow`, `UploadSlot`, `DataForm`, `DeviceLink`, `StorageStatus`, `StorageLockInfo`, `WebxdcUpdate`, … -- microsecond stamps, `dateFromMicroseconds` |
| `TackyConfiguration.swift` | the argument list (`-transient 0 -app-name another-im-ios -config-dir … -media-backend host -client-name "another.im (iOS)" -client-form phone|tablet`) and the profile under `<app group>/tacky/another-im-ios/{config,data,cache}` |

`AnotherIM/XMPP/` keeps its name and three files: `Runtime/XMPPRuntime.swift`
(the actor over `TackyBackend`: `start/stop`, `events() -> AsyncStream<XMPPEvent>`,
`state(for:)` from `conn State`, `accounts()`, `login(_:password:)` = add +
enable + wait for `ready` / `AuthError` / `ConnError` with the account removed on
failure, `loginFromUri`, `suspendAccounts/resumeAccounts/setApplicationActive/networkChanged`;
`runtime.api` is the typed API every screen sends through), `Events/XMPPEvent.swift`
(every backend event folded into `XMPPEventKind`, `.raw` always carried) and
`Events/XMPPError.swift` (a kind and the backend's words). `Types/Core.swift`
has `BareJID` (no stringprep: the backend normalises), `XMPPConnectionState`
and the roster/presence snapshots built from wire rows.

Gone: `XMPPEventPump`, the operation ids, the per-client handles, the snapshot
re-reads, `AccountsStore`/`AccountsVault` and their SQLCipher database, the
certificate-approval sheet (D3), the FFI crate's registration flows (G5).

### 8.2 The store and the PIN

The backend's keyring is the vault (storage.tcl). A fresh install shows the
PIN screen (`RootState.setupPin`): `storage encrypt -pin`, then `setPin -pin
-deviceKey` binds the slot to `AppDeviceKey` (32 bytes in the Keychain,
`AfterFirstUnlockThisDeviceOnly`, shared with the extension's access group),
then `setDeviceKey -key` adds the `device` slot a biometric prompt
(`AppEnvironment.unlockWithBiometrics`) and a VoIP wake in the background
(`unlockInBackground`) open the store with. `storage status` decides the
root screen; `storage lock` is "lock now"; `storage touch` on every
foreground. The old app's files are wiped once by the storage generation
marker (`AppSharedPaths.prepareCurrentStorage`, `tacky-v1`); nothing of the
FFI crate's store is read (D1).

### 8.3 Notifications, mute, drafts, blocking (NOTIFY.md)

- **Mute**: the row's `muted`/`muted_until` with the expiry re-applied on the
  client (`ChatEntry.isMuted(at:)`); *Mute* (1 hour, 8 hours, 1 day,
  forever) and *Unmute* on the chat row's context menu and the chat's
  header menu (`chats mute {acc, jid, until}` / `chats unmute`); a crossed
  bell beside a dimmed badge. The app writes every mute it sees to the
  **mute mirror** (`AppSharedPaths.muteMirrorURL`, `AppMuteMirror`) in the
  app-group container, and the Notification Service Extension -- which
  never runs the backend (D6) -- reads it and delivers a muted chat's push
  **silent** (no sound, no banner interruption), never dropped, as the JS
  client's worker does with its `mutes` store.
- **Drafts**: `DraftSync` (`AnotherIM/Screens/Chat/DraftSync.swift`) is the
  JS `state/draft-sync.ts` rule for rule: publish after `DRAFT_SYNC_MS` (3 s)
  without a keystroke, at once when the chat is left, the app resigns
  active or goes to the background, never more often than 3 s per chat,
  only when the text changed since the last publish, the retraction the
  same way; an incoming `chats Draft` (or the row's `draft`) is applied
  when the chat is not open or its last local edit is older than 3 s and
  the stamp is newer than that edit; a send resets what is remembered as
  published (the backend retracts). The chat list shows *Draft:* and the
  first line, dimmed, in place of the last message.
- **Blocking**: `blocking supported` hides the surface; Block/Unblock on
  the row menu and the contact page (confirm), the Blocked contacts list
  under Settings → Privacy, a blocked chat's composer replaced by an Unblock
  button; `blocking Changed` keeps the list live.

### 8.4 Features beyond the FFI app

- **SSO** (`AnotherIM/Features/SSO/`): `SsoLogin` is `SsoLogin.cpp` --
  PKCE S256, the authorize URL in Qt's parameter order with
  `client_id=another-im-qt`, the broker's page in a `WKWebView` sheet, the
  redirect `http://127.0.0.1:<port>/callback` answered by a loopback
  `NWListener` (the embedded path of docs/sso-broker.md), the token POST by
  URLSession, a non-`password` credential refused, `error_description`
  shown verbatim; the account is added with the secret as its password and
  the profile sheet (D6: `vcard setName`, `nick publish`, `avatar publish`)
  follows. The broker address is the `sso_broker_url` setting over the
  build's default (`SSO_BROKER_URL` in Info.plist, `https://sso.gosplan.ee`),
  https only.
- **Device linking** (`AnotherIM/Features/DeviceLink/`): *Link a device* on
  the account page asks `account linkDevice` and draws the `uri` as a QR
  code (CoreImage); the welcome screen's *Link this device* scans one
  (`AVCaptureMetadataOutput`) or pastes it and signs in with
  `account addFromUri` + `enable`.
- **WebXDC** (`AnotherIM/Features/Webxdc/`): a `.xdc` attachment is a card
  (icon, name, `document · summary`, Start); Start asks `webxdc extract`
  into the cache and runs the app in a `WKWebView` behind a
  `WKURLSchemeHandler` on `webxdc-<instance>://app/`, one origin per
  instance, every response with the Qt client's CSP; `webxdc.js` talks to
  the host over `WKScriptMessageHandler` (`sendUpdate` → `webxdc send`,
  `setUpdateListener` → `webxdc updates` then `webxdc Update` events,
  `sendToChat` fills the composer, a link out is asked about). The
  composer sends a picked `.xdc` with `webxdc: 1`.
- **Stickers**: there is no sticker picker in any client of the tree (the
  `stickers` module gates nothing, ROBOTS.md §10.115); what exists is the
  attachment `kind == "sticker"` a Telegram chat delivers, drawn as a
  picture without a frame. Reactions, forwarding, voice notes, replies,
  edits, retractions, the read markers and the OMEMO switch follow the
  porting guide's C-section frames.

### 8.5 Verification that can run without a Mac

- `another-tacky/tests/taco/ios_surface.tcl`, derived from `TackyAPI.swift`
  by `tools/ios-surface.py`, and `test_ios_surface.tcl` (the twin of the Qt
  one: every request answered, no Tcl internals in an error, every notify
  reaches a method); `make check-ios-surface` at the workspace root.
- `AnotherIMTests/`: XCTest over `FakeTransport` for the backend actor and
  the two NOTIFY rules (the draft debounce with a fake clock, the mute
  expiry), to be run on the Mac.

### 8.6 What the Mac will have to do first

1. `make -f ios.mk libtacky-ios` (Phase 0), then `make project` here (the
   package path now ends in `dist/ios`), then build and read the errors.
2. The Swift 6 strict-concurrency verdicts: the actors, the `@MainActor`
   view models and the `Sendable` wire rows were written to pass, but
   nothing checked them.
3. The `CTacky` module name in `TackyTransport.swift` must match the
   modulemap `ios.mk` writes (it does: `module CTacky`, re-exported by the
   package's `AnotherTacky` target).

## 9. Towards parity with the FFI app (2026-09-28)

The target, set by the user: the app starts, keeps its history across
restarts, and does everything `master` (the FFI app) did. The plan in
steps: 0-1 build glue, 2 Phase 0 on the Mac, 3 the first compile, 4 the
frame mismatches, 5 persistence, 6 the features the port lost (Swift),
7 the ones that needed Tacky, 8 the device matrix, 9 this section.

### 9.1 Done on Linux, not yet on a Mac

Checked here: the Tacky layer, the events, the runtime, the wire types and
all of `AnotherIMTests` build under Swift 6.4 in strict mode and pass (103
tests) in a throwaway SwiftPM package with a C stub behind `tacky.h`. The
screens (SwiftUI/UIKit) and the Tcl suites have not run; the latter want a
Linux tclsh this workspace did not have.

- Build: `ios.mk` refuses off macOS and on empty submodules (so does
  `mac/run.sh`), `Package.swift` is tools 6.0, cargo gets
  `LIBSQLITE3_FLAGS` itself, both Rust triples are checked, the package
  re-exports `CTacky`, the simulator is arm64 only (`EXCLUDED_ARCHS`).
- `LibraryTransport`: no silent `canImport` fallback, the lock held across
  `tacky_send` (a `stop` freed the handle under it), invalid UTF-8 repaired
  rather than dropped, no force unwraps.
- Frames: `storage info` (was `lockInfo`, whose dict arrived as a string --
  PIN unlock), `lockedBy`, a reply schema for `chats drafts`, `omemo pull`
  with its `event`, `vcard get` only for the own card (it has no `-jid`;
  chats were being named after their owner), `setting get/set -acc` scoped
  to the account in Tacky, `conn setActive -active` read by name, a
  cancelled history page no longer waits out the timeout, secrets masked in
  the trace log, a stamp of 0 is no date, a group call's peer refused.
  `test_ios_surface.tcl` now demands a reply schema for every structured
  request and reaches per-account notifies.
- Restored from `master`: attachment autofetch, the uploads strip (progress,
  Retry, Remove), the delivery receipts switch (`send_chat_markers`), the
  account's status text (`presence own/set`), Cancel request / Stop
  receiving (`roster unsubscribe`), the chat's security line (off, no
  devices, keys to review), blocking errors shown (`blocking` requests; the
  callback now carries a result), OMEMO Reset sessions (`omemo
  resetSessions`), deleting a call from the history (`calls hide`).

Kept different from `master`, on purpose: the chat list's padlock is the
last message's; reactions toggle one at a time; the missed-call "seen" mark
is per device; an upload cut off by the app's death does not come back.

### 9.2 Still to do

- On a Mac: Phase 0, the first `xcodebuild`, then the matrix of step 8.
- XEP-0389 registration and the server form for a password change (G5
  reopened by the user), in `register.tcl` and the registration screen.

### 9.3 Deferred: the certificate-approval sheet

The FFI app asked before trusting a certificate the system did not, and
remembered the answer (`CertifiacteApprovalSheet.swift` on `master`: domain,
port, subject, issuer, problems, fingerprint). Tacky has no such path; it
comes back after the first working build, in this shape:

1. `another-xmpp-session/src/transport.rs`: a `ServerCertVerifier` that
   runs the webpki check first and, when it fails, accepts a leaf whose
   SHA-256 is pinned for the account, else fails with the chain, the
   domain, the port and the reasons.
2. `aps`/`axs`: the pins in, that failure out.
3. Tacky: event `conn CertUntrusted {acc, domain, port, fingerprint,
   subject, issuer, notAfter, problems}`; `account trustCert {acc,
   fingerprint}` (kept in the account's settings, reconnects at once) and
   `account rejectCert {acc}`.
4. Swift: the sheet from `master`, shown from the root and from the login
   screen, whose wait for `ready` also ends on `CertUntrusted`.

It needs the session crate at its pinned commit, which the workspace this
was written in could not fetch.
