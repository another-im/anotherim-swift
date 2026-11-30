# Moving anotherim-swift (another-im-ios until 2026-09-29) from the FFI crate to libtacky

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
  attachment cipher; the app owns HTTP (URLSession; Tacky's since 2026-09-30, D5), files on disk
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
`anotherim-web/src-tauri/src/lib.rs`), the browser worker (Tacky under
Emscripten) and the Android apk (`libtacky-android.a` behind JNI). The
closest existing analogue for the Swift side is the Tauri binding: a boxed
sink, frames copied out of the callback, no re-entry, panics caught.

The frames themselves are documented once, feature by feature, in
`anotherim-web/docs/porting-from-qt.md`; the request/notify split the Qt
client relies on is recorded in `another-tacky/tests/taco/qt_surface.tcl`.
Those two files are the specification this port codes against. Where they
and the Tcl disagree, the Tcl wins and the doc is fixed.

Three things Tacky already carries **for iOS specifically**, so they are
not new work:

- `lib/taco/modules/push.tcl`: XEP-0357 with `set_target`/`remove_target`
  that persist intent and re-send every target in one c2s session, written
  for exactly the APNs-token-then-PushKit-token race; `fpushEncryptionPublicKey`
  and `pushModule` cross as plain publish-options fields, so the app's own
  Keychain X25519 key can stay where it is.
- `lib/media/media_host.tcl`: the `host` media backend, where Tacky keeps
  Jingle, call state and SDP, and the app drives its own peer connection --
  the file names WebRTC.xcframework as the intended user. Every media verb
  leaves as a `media <HostCommand>` event and every answer returns through
  `media host_event`. Tested by `tests/taco/test_media_host.tcl`.
- `lib/taco/modules/storage.tcl`: a keyring with `passphrase`, `pin` and
  `device` slots over one DEK; `set_pin -pin -deviceKey` (32 host-held
  bytes, two-factor) and `unlock -key` (a raw 32-byte device slot) are what
  the PIN screen and a Keychain/Secure Enclave key map onto.

## 3. The plan

Order matters: nothing in Phases 1 to 4 can be verified until Phase 0 has
produced an archive that boots on a device or simulator.

### Phase 0 -- `libtacky` for iOS (Mac only)

**Written 2026-09-23, unexecuted; brought up to date 2026-09-29** (review
2026-09-29, L13; ROBOTS.md §10.47, §10.160). The build is libtacky's
own `platforms/ios.mk`; this repository's `make backend` calls it over the
nested `libtacky/` with every tree under `build/backend`, and the workspace's
`ios.mk` is a wrapper over the same file (`make -f ios.mk libtacky-ios`,
`make -f ios.mk another-im-swift`; from elsewhere `MAC_HOST=user@mac make
mac-libtacky-ios`). The result is `build/backend/AnotherTacky/AnotherTacky.xcframework`
with a `Package.swift` beside it (product `AnotherTacky`, module `CTacky`
for the header), which `project.yml` links. The first run on a Mac will
correct the recipes marked "CHECK ON THE MAC". What it does, per slice
(`iphoneos` arm64, `iphonesimulator` arm64):

1. **Tcl 9.0.3** cross-built by libtacky's `tcl.mk` (the interpreter
   is built there since another-zippy was dissolved): the unix configure
   with `--host=arm64-apple-darwin --disable-shared --enable-zipfs`, no Tk.
   `DEPS := tcllib`; thumbnails are the host's (tclwuffs left libtacky on
   2026-09-29). A host `tclsh9.0` is the `HOST_TCLSH` that bundles the
   script image and generates the SQLCipher amalgamation: one on PATH, or
   the backend's own Tcl 9.0 built under `build/backend/host` (Homebrew's
   `tcl-tk` is 9.1).
2. **Dependencies**, from the pinned sources the other targets use:
   LibreSSL 4.3.2; tacky-omemo, the OMEMO ratchet in Rust (libomemo-c
   and protobuf-c left the backend on 2026-10-07); SQLCipher, the sqlite3 Tcl package's source,
   over the LibreSSL provider (fetched and checked with `shasum`); the Rust
   archive `tacky-core` (the keyring and the session) for
   `aarch64-apple-ios` and `aarch64-apple-ios-sim`. No libcurl: HTTP is
   Tcl's own (`lib/tackyhttp` over tackytls), and since 2026-09-30 the
   attachments' HTTP and the broker's token POST are that client's too (D5).
3. **TLS roots.** `rustls-native-certs` has no iOS backend, so the session
   is built with the `bundled-roots` feature (Mozilla's store compiled in);
   `-tls-ca` adds private CAs.
4. **Our extensions** compiled against the cross Tcl's headers, as the
   Android build does.
5. **No a/v.** `embed/tacky.c` with `-DTACKY_WITHOUT_AV`; the media backend
   is `host`, so the archive carries no C++.
6. **Merge and package.** `libtool -static` per slice, then
   `xcodebuild -create-xcframework` with `tacky.h` and a `module.modulemap`,
   and the generated `Package.swift`: `CTacky` is the `binaryTarget` with
   the header, `AnotherTacky` wraps it with the link settings (zlib,
   CoreFoundation) a binary target cannot name.
7. **Exit test**, on the simulator: a throwaway app calls `tacky_create`
   with `--transient 0 --config-dir <Application Support>/libtacky/another-im-ios/config --media-backend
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
- `Wire.swift`, `JSONValue.swift` and the generated
  `Generated/TackyWire.swift` (one typed frame per schema method, from
  libtacky's `api/tacky.schema.json`): the request/reply/event
  envelopes; args as `[String: JSONValue]`.
- `TackyAPI.swift`: one typed method per frame the app sends, named after
  `ui/src/protocol/api.ts`. The account key is `acc`, never `jid`. Timestamps
  are microseconds.
- Configuration: `--transient 0`, `-app-name another-im-ios` (every host
  keeps its profile under `<base>/libtacky/<product>`, ONE-CLIENT.md §0.8
  and libtacky's appdirs); the explicit
  `--config-dir/--data-dir/--cache-dir` under the app's **own** Application
  Support, with the `completeUntilFirstUserAuthentication` protection the
  app sets and excluded from backups -- not the app-group container, where
  taco's profile lock and SQLite's WAL locks got the app killed on every
  suspend (0xdead10cc; review 2026-09-29, H1), and not in a backup, whose
  copy no PIN could open on another phone (M3). An older build's
  `<app group>/tacky/another-im-ios` is moved across once
  (`AppSharedPaths.moveLegacyProfile`); `--media-backend host`.
- A `FakeTransport` for XCTest, the Swift twin of
  `anotherim-web/test/fake-transport.ts`: frames out, events in.

### Phase 2 -- replace `XMPPRuntime` seam by seam

Keep the ViewModels' entry points and the `XMPPEvent` enum where the
shapes survive; change what is behind them. Mapping, the FFI crate → Tacky:

| Area | the FFI crate today | Tacky frames |
|---|---|---|
| runtime and client lifecycle | `axc_runtime_*`, `axc_client_create/start/destroy`, lifecycle snapshots | `account add {acc,password}` + `enable` / `disable` / `remove` (notifies); `conn pull {acc,event:"State"}`; events `conn State`, `conn AuthError`, `conn ConnError`, `account Added/Enabled/...` |
| login probe (`XMPPClientPurpose.login`) | a throwaway client that must reach `ready` | `account add` + `enable`, wait for `conn State connected` or `AuthError`; on failure `account remove` |
| registration | `registration_select/submit_fields/cancel`, flows and challenge events | `register connect {token,host,port?}`, events `Form`/`MediaReady`, requests `form`/`media`, `submit`, `cancel`, events `Success`/`Error` (porting guide A4) |
| change password / unregister | `registration_change_password`, `registration_unregister` | `account change_password {acc, password}`; `account unregister {acc}` (gap G6, done) |
| roster, presence, subscriptions | roster/presence snapshots, `presence_subscribe/approve/deny/unsubscribe` | `chatlist get {acc}` rows carry `subscription`/`ask`; `roster add/item/remove`, `roster approve/deny`; event `roster Subscribe {acc,jid,type,...}`, `chatlist Item/Remove/Changed`; presence show per contact: `presence get {acc, jid}`, `presence resources`, event `presence Changed` (gap G8 was already covered) |
| chats and messages | chat snapshot, `message_page`, `message_send*`, `edit`, `retract`, `reply`, `set_reactions`, `mark_read`, `archive_fetch_older`, `message_changed` events | `chatlist get`; `message history {acc,chat,limit,tag,before?/after?}`, `goto`, `search`, `cancel`; `message send {acc,chat,body,reply_to_ts?}`, `edit`, `retract`, `react`/`clear_reactions`, `mark_own_read`, `mark_displayed`, `resend {plaintext}`; events `message New/Edited/Status/Reactions/Retracted/OwnRead/Tail/CatchupStarted/CatchupDone` (porting guide C1-C12) |
| chat states (typing) | `message_send_chat_state`, `message_chat_state` event | `message chat_state {acc, chat, state}`; event `message ChatState` (gap G9, done) |
| OMEMO | `omemo_snapshot`, `set_trust`, `sync_peer`, `reset_peer`, `resume_encrypted`, `confirm_plaintext`, `fallback_to_plaintext` | `omemo trust_list/trust/blind_trust/set_blind_trust/own_fingerprint/device_id/is_enabled/set_enabled/prepare_chat`; events `TrustList`, `Enabled`, `BlindTrust`, `FingerprintChanged`, `DecryptFailed` (F1, F2). The plaintext-fallback dialogue becomes `resend {plaintext:1}` |
| avatars, nick, vCard | `avatar_snapshot/publish/clear/refresh`, `avatar_http_request` events, `nick_get/set`, `vcard_get/set` | `avatar visible/data/publish/disable/refresh`, event `avatar Update {acc,jid,hash}`; `nick get/set`; `vcard fetch/set_name/clear_name` (A2, D2, D6, I1). Tacky fetches avatars itself, the HTTP-request event goes away |
| blocking | `blocking_snapshot`, `block/unblock/unblock_all` | `blocking list`, `blocking supported`, `blocking block/unblock/unblock_all {acc, jid}` (confirmed in blocking.tcl, gap G7) |
| bookmarks | `bookmarks_snapshot`, `bookmark_set/remove` | `bookmarks request/item/remove` -- the app has no MUC UI, so this may simply be dropped |
| server capabilities screen, software version | `server_capabilities_snapshot`, `software_version_request` | `caps server_features {acc}`, `caps server_identities {acc}` (gap G4, done); `caps software_version {acc, to}` existed |
| certificate approval sheet | `certificate_untrusted` event, `approve/reject_certificate_challenge` | **none**; rustls decides, `-tls-ca` adds anchors. Drop the sheet (decision D3) |
| push | `push_enable/disable` with options | `push set_target {acc,serviceJid,node,options}` / `remove_target`, one per token (APNs, PushKit); `pushModule` (one fpush module per token: `anotherimIOS{dev,prod}` for the APNs token, `anotherimIOSVoip{dev,prod}` for the PushKit one, README "Push") and `fpushEncryptionPublicKey` in `options`; `push supported`. `AppPushEncryption`, PushKit handling and the NSE stay in Swift unchanged |
| background, network | `client_suspend/resume`, `set_activity` (CSI), `network_changed` | `conn suspend` / `conn resume` / `conn set_active {active}` / `conn network_changed`, with or without `-acc` (gap G1, done) |
| calls | `call_start/respond/end`, `set_local_description`, `add_ice_candidate`, `report_media_state`, `call` events; Jingle↔SDP inside the FFI crate | `calls start {acc,to,video}`, `accept/reject/hangup {acc,sid}`, `set_video`; events `calls Outgoing/Incoming/Ringing/Active/Ended/Failed/Warning`; **media**: events `media <HostCommand> {op,pc,...}` → `WebRTCWrapper` → `media host_event {pc,type,...}` (`localDescription`, `iceCandidate`, `gatheringState`, `connectionState`, `track`, `error`). `CallsModel` shrinks: state, ringing and SDP negotiation are Tacky's |
| call history list | `call_history_page`, `mark_seen`, `hide` | `calls history {acc, limit?, before?}` (gap G3, done); no seen flag: the chat's unread tally covers the missed-call badge |
| attachments | `attachment_encrypt/decrypt`, `upload_request_slot`, `set_remote_uri`, `discard`; app does HTTP and disk | keep `AttachmentStore`; follow the browser: `message upload_slot {acc,filename,size,mime}` → PUT → `message send_file {acc,chat,url,...}`, the PUT and the GET made by the backend (`http upload` / `http download` with `http <Progress>` and `http cancel`, `Tacky/TackyTransfers.swift`; D5); `file Update` events for Tacky-side transfers are unused. XEP-0447/0448 are read and sent since gap G2 closed; an encrypted share's row carries the `aesgcm://` url, so the app decrypts as for XEP-0454 |
| clear history | `message_clear_history` | `message clear_history {acc, chat?}` (gap G7, done); `blocking block/unblock/unblock_all {acc, jid}` exist |
| storage and vault | the FFI crate's DB per account + the app's `accounts.sqlite3` + `AccountsVault` | Tacky's store owns accounts and history. `storage status/lock_info/unlock/lock/set_pin/clear_pin/set_device_key/touch`, `storage encrypt/request_encrypt`; events `storage Unlocked/Locked`. The PIN screen drives `set_pin -pin -deviceKey` with a 32-byte Keychain key, `unlock -pin -deviceKey`; biometrics can unlock through the `device` slot alone. `swift-sqlcipher` and `AccountsStore` go |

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

## 4. Gaps in Tacky this port needs (work in libtacky, not here)

**Status 2026-09-23: every gap but G5 is closed and tested** (README.md
§10.45). The frames as they landed:

| Need | Frame |
|---|---|
| going to the background | `conn suspend {acc?}` (no footer; the server keeps the session), then `conn set_active {active:0}` a moment before |
| coming back | `conn resume {acc?}`, `conn set_active {active:1}` |
| a network change | `conn network_changed {acc?}` (waiting → dial now; live → `<r/>` probe, 5 s, then a resume) |
| what the stream offers | event `conn Features {acc, features}`; `conn set_active` is silent on a server without `urn:xmpp:csi:0` |
| the call history screen | `calls history {acc, limit?, before?}` → message rows with `content.type == "call"` |
| the server capabilities screen | `caps server_features {acc}`, `caps server_identities {acc}`, event `caps ServerFeatures` |
| delete account at the server | `account unregister {acc}`, then `account remove {acc}` |
| clear history | `message clear_history {acc, chat?}`; events `message Cleared`, `chatlist Changed` |
| typing indicators | `message chat_state {acc, chat, state}`; event `message ChatState {acc, jid, state}` |
| SFS | read and sent (plain beside OOB/SIMS; encrypted inside the OMEMO 2 envelope); attachment rows unchanged |
| displayed sync | XEP-0490 published from `mark_displayed`, siblings' items applied; no new frame |

All `conn` lifecycle methods take `-acc` for one account or none for every
live one, and reply with how many they reached.

| # | Gap | Size | Notes |
|---|---|---|---|
| G1 | **Background lifecycle**: `conn suspend {acc}` (drop the socket, keep the SM state so the server hibernates the session and pushes), `conn resume {acc}` (reconnect and XEP-0198 resume now), `conn network_changed` (nudge the runner off a dead socket), and XEP-0352 CSI `active`/`inactive` after `Ready` when the stream advertised it | L | **done**: the runner exposes `axs_suspend`, `axs_network_changed`, `axs_set_active`, `ready` carries `features` and `status` reports `csi`/`active`; connection.tcl's `suspend`/`resume`/`network_changed`/`set_active` sit on them. (Before this the `Ready` event carried only `jid` and `resumed`, and the destructor path's stream footer *ended* the session.) |
| G2 | **XEP-0447/0448 SFS** send and receive beside `aesgcm://` | M | **done** (message.tcl); without it the app would regress to XEP-0454 with every other client |
| G3 | `calls history {acc, limit, before?}` over the storage `call` column, plus `markSeen` | S | **done** without `markSeen`: the chat's unread tally covers the badge |
| G4 | `client features {acc}` (the negotiated and disco'd server features) for the Server Capabilities screen; a `jabber:iq:version` *request* | S | **done** as `caps server_features` / `caps server_identities`; `caps software_version` existed. The screen stays (D4 moot) |
| G5 | XEP-0389 extensible registration | M | **not done, deliberately**: register.tcl does XEP-0077 with the XEP-0158 hashcash the servers here use, and neither Prosody nor ejabberd deploys XEP-0389, so there is nothing to test a reader against. The Swift registration screen keeps only its XEP-0077 path |
| G6 | `account unregister {acc}` (XEP-0077 `<remove/>`) | S | **done** (account.tcl, beside `change_password`) |
| G7 | Confirm frames for `blocking block/unblock`, `message clear_history`; add what is missing | S | **done**: `blocking block/unblock/unblock_all` were there, `message clear_history` added |
| G8 | Presence `show`/status per contact resource on the chat row or a `presence get {acc,jid}` | S | already covered: `presence get`, `presence resources` (presencemod.tcl) |
| G9 | Chat states (XEP-0085) | S | **done** (`message chat_state`); the Qt client has none |
| G10 | XEP-0490 displayed-sync | S | **done**: published from `mark_displayed`, no new frame |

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
  Tacky's own HTTP (`lib/tackyhttp`) is unused on iOS. The upload slot comes from Tacky.
  Superseded 2026-09-30 (the user: "route all http downloads/uploads through
  libtacky"): the PUT and the GET are `http upload` / `http download` and the
  broker's token POST `http request`, all Tacky's client over rustls with the
  account's (or the app's) certificate answers and its redirect rules, under
  the default `builtin` transfer backend; `AttachmentHTTPClient` and
  `SsoLogin`'s `URLSession` are gone. The session they replaced was an
  ephemeral one, not a background session, so a suspended app loses no
  transfer it would have kept before.
- **D6 The NSE never runs Tacky.** It has a 24 MB budget and only decrypts
  push envelopes with the Keychain key (mod_apush's `apushEncrypted` since
  2026-10-10, fpush's before); the excluded
  `NotificationExtensionSync*` files stay excluded.
- **D7 Push key stays app-side.** The app's X25519 key (`AppPushEncryption`)
  goes into `push set_target`'s options; Tacky's own
  `encryption_public_key_base64` is not used, so the NSE can keep decrypting
  without the store.

## 6. Layout and build glue

- The clone sits at `anotherim-swift` in the superproject, like
  `anotherim-desktop` and `anotherim-web`, and is in its `.gitmodules`
  (`ssh://git@dev.another.im:3022/another-im/anotherim-swift.git`; the
  repository was `another-im-ios` until 2026-09-29).
- `ios.mk` runs only on macOS; the Linux containers cannot produce Apple
  objects. The superproject's `mac-*` targets run it on a Mac over ssh
  (`mac/run.sh`, `MAC_HOST=user@mac`). It should refuse loudly off Darwin
  the way `android-lib` refuses without an NDK; today it has no such guard.
- A clone alone builds (the user's rule of 2026-09-24, ROBOTS.md §10.103;
  the superproject's ARCHITECTURE.md §9, 2026-09-29): the backend is the
  nested submodule `./tacky` (libtacky,
  `ssh://git@dev.another.im:3022/another-im/libtacky.git`), and the
  Makefile's `backend` drives its `platforms/ios.mk libtacky-ios` with every build tree under
  `build/backend`. `project.yml` links the package at
  `build/backend/AnotherTacky` whichever checkout built it (`TACKY=` names
  another); README.md, "Building from a clean clone", has the targets.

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
| G1 in libtacky and the session crate | L |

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
| `TackyAPI.swift` | one typed method per frame, named as `anotherim-web/ui/src/protocol/api.ts`; `acc` for the account, `chat` under `message`; notifies return nothing |
| `Wire.swift` | the rows: `ChatEntry`, `TackyMessage`, `TackyAttachment`, `RosterItem`, `TackyPresence`, `OmemoTrustRow`, `CallRow`, `UploadSlot`, `DataForm`, `DeviceLink`, `StorageStatus`, `StorageLockInfo`, … -- microsecond stamps, `dateFromMicroseconds` |
| `TackyConfiguration.swift` | the argument list (`-transient 0 -app-name another-im-ios -config-dir … -media-backend host -client-name "another.im (iOS)" -client-form phone|tablet`) and the profile under `<Application Support>/libtacky/another-im-ios/{config,data,cache}` (out of the app group, out of backups) |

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
then `set_device_key -key` adds the `device` slot a biometric prompt
(`AppEnvironment.unlockWithBiometrics`) and a VoIP wake in the background
(`unlockInBackground`) open the store with. `storage status` decides the
root screen; `storage lock` is "lock now"; `storage touch` on every
foreground. The old app's files are wiped once by the storage generation
marker (`AppSharedPaths.prepareCurrentStorage`, `tacky-v1`); nothing of the
FFI crate's store is read (D1).

Since libtacky 1.0.4 (2026-10-20) the store is split in two tiers (`storage
split`), so that the device slot no longer opens the messages without the
person. The call tier is accounts.db (credentials, settings) under
`accounts.db.keys`, opened as before with `AppDeviceKey` (K1: `pin` bound to
it, `device` = it), which needs nobody: a call answered on the lock screen
(`unlockToAnswer` → `unlockInBackground`, `unlock -key K1`) leaves the store
in `call`, where the accounts sign in with the calls' modules only and the
root stays `.locked`. The main tier is every `<jid>.aps` (history, roster,
OMEMO, the attachments' keys) under `data.keys`, whose slots take
`AppPresenceKey` (K2: 32 bytes ECIES-sealed under a Secure Enclave key with
`.privateKeyUsage` + `.userPresence`, `WhenUnlockedThisDeviceOnly`): `pin`
bound to K2 and `device` = K2. The PIN screen evaluates one `LAContext`
(`.deviceOwnerAuthentication`: Face ID or Touch ID, the passcode as
fallback) and the enclave takes that context for K2, so the person sees one
sheet; `unlock {pin, deviceKey: K1, mainDeviceKey: K2, mainKey: K2}` opens
both tiers from `locked`, and the main tier beside a running call from
`call` (libtacky keeps that account on its call session until the call
ends; "A call is on" is said only for an unsplit store a wake opened).
The biometric button sends `unlock {key: K1, mainKey: K2}`. The setup is
`encrypt -pin`, `split {pin, mainKey, mainDeviceKey}`, `set_pin {pin,
deviceKey, mainDeviceKey}`, `set_device_key {key, mainKey}`. An install from
before is split on the person's first unlock after the update (never on a
wake), `info.split` false being the sign; a biometric one splits with K2
alone and its main PIN slot is added at the next PIN unlock. A phone with
no passcode cannot ask for the person and keeps one tier until one is set;
Settings → Security says so, and says when the key is a software one.
`.storageUnlocked` acts only on `tier` `main`.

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
  client's worker does with its `mutes` store. The mirror also lists the
  rooms on Mentions only (`notify` `mentions`), and the extension reads
  mod_apush's `mention`, `silent` and `quiet` flags (`AppPushSound`): a
  mention rings there and in a chat on Quiet; Off, Mute all, Quiet and a
  message sent quietly are silent. A mention inside an encrypted room is
  not seen: the push has no text, and the extension never decrypts one (D6).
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
  the backend (`http request`; URLSession until 2026-09-30), a non-`password` credential refused, `error_description`
  shown verbatim; the account is added with the secret as its password and
  the profile sheet (D6: `vcard set_name`, `nick publish`, `avatar publish`)
  follows. The broker address is the `sso_broker_url` setting over the
  build's default (`SSO_BROKER_URL` in Info.plist, `https://sso.gosplan.ee`),
  https only.
- **Device linking** (`AnotherIM/Features/DeviceLink/`): *Link a device* on
  the account page asks `account link_device` and draws the `uri` as a QR
  code (CoreImage); the welcome screen's *Link this device* scans one
  (`AVCaptureMetadataOutput`) or pastes it and signs in with
  `account add_from_uri` + `enable`.
- **WebXDC** is not on this branch: it left with the other
  experimental modules (the superproject's docs/STABILIZE.md) and lives on
  the branch `experimental`.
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

1. `gmake backend` here (Phase 0, the backend's `platforms/ios.mk` into
   `build/backend`), then `gmake app-ios`, and read the errors.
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
  to the account in Tacky, `conn set_active -active` read by name, a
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
2. tacky-core's session binding (the `tacky-xmpp` crate under Tcl): the pins in, that failure out.
3. Tacky: event `conn CertUntrusted {acc, domain, port, fingerprint,
   subject, issuer, notAfter, problems}`; `account trustCert {acc,
   fingerprint}` (kept in the account's settings, reconnects at once) and
   `account rejectCert {acc}`.
4. Swift: the sheet from `master`, shown from the root and from the login
   screen, whose wait for `ready` also ends on `CertUntrusted`.

It needs the session crate at its pinned commit, which the workspace this
was written in could not fetch.

## 10. libtacky 1.3 + MUC2 (blind, 2026-11-23)

Branch `feat/libtacky-1.3-muc2`, written on Linux with no Mac, a WIP for the
Mac to finish. README.md's rule applies: assume anything unexecuted is broken.

### 10.1 What changed

- **The pin**: the nested backend moves from v1.2.25 (420aac60) to libtacky
  develop **c54c55c7** (2026-11-22), past v1.3.0-beta5 (fa9484e3): beta5 has
  `muc2` but not `muc2voice` (voice channels) nor `groupcall watch_stream`
  (the screen watch), both on develop for 1.3.0-beta6. Re-pin to the beta6
  (or later) tag when it is out. `.gitmodules` still says `branch = master`:
  1.3 is on develop until its release.
- **Namespaces**: `feat/ns-another-im` (urn:tacky:* → https://ns.another.im/*,
  libtacky 1.3.0-beta4) is merged first; every name left in the tree is in
  /data/another-im/ns-rename-2026-11-21.tsv's right column.
- **The wire**: `Generated/TackyWire.swift` regenerated from c54c55c7's
  schema (`tools/api/api.py gen --swift`, in libtacky's container). No field
  of an existing type was removed or retyped; what broke is 1.3's one
  breaking host change: **`-timestamp` is gone from every method** (32 of
  them), `-id` (the row's `Message.id`) names the row, `-message_id` for
  `groupcall join` and `message select_action`. Every TackyAPI call that took
  a stamp takes the row id now (`message.rowID`): edit, caption, revisions,
  react, retract, resend, retry_upload, forward, mark_own_read,
  mark_displayed, moderate, raw_xml, thread_id, uploaded, calls hide, muc
  accept/decline_invite, groupcall join/decline, chats pin/unpin_message.
  The read point is marked by the newest row's id at or under the stamp the
  window reads; a pin of a row with no id is refused before it goes out
  (`TackyAPI.wireID`). Events still carry `timestamp` beside `id`, so the
  windows keep their stamp keys. `schedule` keeps `-timestamp` (its own key).
- **The version line**: About says "libtacky version: <LibraryVersion>
  (<hash>)" as the other hosts do, the build reading LibraryVersion from the
  pinned tree's `tacky/xmpp/modules/disco.tcl` (project.yml's git-info phase).
- **New rows' fields**: ChatEntry `muc2_room`/`muc2_kind` (`isMuc2`,
  `isMuc2Lobby`), a call invite's `voice`.
- **New events**: `XMPPEventKind.muc2(Muc2Event)` for every `muc2` event and
  `muc2voice <Moved>`; `GroupCallEvent` gains `state` (`<State>`, the whole
  call per change), `streamWatch` and `screenShare`.

### 10.2 MUC2 in the app (after anotherim-js `state/muc2*.ts`, `views/muc2*.ts`)

| file | what |
|---|---|
| `Tacky/TackyAPI+Muc2.swift` | the `muc2`, `muc2voice` calls, groupcall set_mute / set_screen_share / watch_stream, library version |
| `XMPP/Rooms/Muc2Event.swift` | the events, typed |
| `XMPP/Rooms/Muc2Rules.swift` | channel order and headings, the chat list's grouping (heads, channels under them, ghosts for channels not joined), invite link token, slug, knock, voice occupants of a `<State>`, voice warnings |
| `Screens/Muc2/Muc2Store.swift` | one per app (`AppEnvironment.muc2`): services, rooms, channels, permissions, membership, knocks; join, leave, destroy, create, channels, invites, preview |
| `Screens/Muc2/Muc2VoiceStore.swift` | one per app (`AppEnvironment.muc2Voice`): #info forms, occupancy (watch/unwatch, counted), our own call, deafen, hand, camera, mute, moderate, the screen watch |
| `Screens/Muc2/Muc2RoomScreen.swift` | the room page: name, description, counts, Join / Ask to join, channels by heading (text opens its chat, voice shows who is in and joins), new channel, invite link, leave or delete |
| `Screens/Muc2/Muc2VoiceViews.swift` | a voice channel's row and occupants with marks (mic off, deafened, camera, LIVE, hand), the moderator's menu, the voice call screen (Watch on a sharer, mute, deafen, speaker, camera, hand, leave, "Not end-to-end encrypted") |
| `Screens/Muc2/Muc2ListRows.swift` | the chat list's room heads and ghost rows |
| `Screens/Muc2/Muc2JoinSheet.swift` | "Room with channels…": join by invite link (preview card, then the native join with the token) or create one from a template |

Wired in: the chat list groups a room's channels under its head (outside a
search; folding kept per device in UserDefaults), the new-chat menu has
"Room with channels…", a MUC2 channel's group info has "Room page", the
existing Join a group sheet redeems a MUC2 link's token natively, and a
voice channel's call invite opens the voice call screen.

### 10.3 Unverified, and left for later

- **Nothing here has been compiled for iOS.** On Linux (swift:6.0 image,
  `-swift-version 6`) the Tacky layer, the events, the rooms layer,
  `Muc2Rules`, both stores and `Muc2Tests` were type-checked in a throwaway
  package with stubs for the Apple-only parts (`String(localized:)`, Combine,
  CF, ImageIO), and the 19 `Muc2Tests` plus the edited
  `RoomServiceTests.testMucFrames…` ran green there. The SwiftUI files
  were only parsed (`swiftc -parse`) and linted (no new warnings but TODOs).
- The voice call's **media**: libtacky runs the LiveKit session
  (livekit.tcl), and with `-media-backend host` its publisher and subscriber
  peer connections reach the app through the same `media HostCommand`s a
  Muji call's legs use (create, descriptions, candidates). Whether
  `WebRTCWrapper` answers every op the LiveKit engine sends (its SFU
  options, the held-back screen tracks, unsubscribed transceivers) is not
  known; the new `calls <Media*>` events (`MediaAddScreen`, the frame
  cryptor and key ring, HANDBOOK §calls) are the remote (page) backend's,
  not the host's. The audio session opens on groupcall `Joined` as for a
  Muji call. This is the first thing to try on a device.
- **The watched screen is not drawn**: Watch subscribes it and the row says
  so, but the voice screen has no video tiles (VideoRendererRegistry holds
  one remote track, a 1:1 call's). TODO HANDBOOK §groupcall watch_stream.
- No screens yet for: room settings and hats, a channel's presets
  (overwrites), invite lists and revoking, a moderator's move/disconnect, feed
  channels (HANDBOOK §muc2, §muc2voice); and for 1.3's other modules and
  settings, whose types are in TackyWire.swift but which no screen calls:
  trusted senders for auto-download (§file trust_sender,
  `<TrustedSenders>`), upload ahead of send (§message upload_file), chat
  styles (§chats set_style), history transfer and relay (§historytransfer,
  §historyrelay), Matrix key backup (§matrix backup_*), MLS (§mls, needs
  WITH_MLS), Delta Chat and OpenPGP (§chatmail, §ox), MIX (§mix), spaces
  (§spaces), stories and microblog paging (§stories, §microblog), meetings'
  providers, the settings `room_presence_status`, `mail_enabled`,
  `matrix_rtc_private_focus`.

### 10.4 What the Mac must do first

1. `git submodule update --init libtacky` (now c54c55c7), then `gmake
   backend` for the 1.3 xcframework: ios.mk now links tacky-otr,
   tacky-mtproto and tacky-livekit beside the others (protocols.mk decides
   which; WITH_LIVEKIT is on by default and voice channels need it).
2. `xcodegen generate` (new files under Screens/Muc2 and Tacky/), then
   `gmake app-ios` and read the errors: the SwiftUI views and the call sites
   of the id change are the likeliest.
3. Run AnotherIMTests: `Muc2Tests` first, then the suites whose rows now
   carry ids (ChatForward, ChatSelection, ChatListFolders, MentionJump,
   NewMessagesLine, ChatScreenLifecycle, ChatPins, RoomService,
   MessageExtras, TackyAPI).
4. Against a MUC2 service (anotherim-server's muc2 component): create a
   room, see its channels group in the list, join by link from another
   account, join a voice channel, watch a shared screen.

## 11. MLS channels (blind, 2026-11-23, DRAFT on top of §10)

Branch `feat/mls-channels` off `feat/libtacky-1.3-muc2` (PR 85), a WIP for
the Mac: MLS in MUC2 text channels (https://ns.another.im/mls/1, libtacky
1.3.0-beta7's `mls channel_*`; the round's MLS-API.md). Nothing here was
built with Xcode: there is no Mac on this side.

### 11.1 What changed

- **The pin**: the nested backend moves to libtacky `feat/muc2-mls`
  (af5c53ac, not yet on develop; re-pin to v1.3.0-beta7 once tagged). That
  branch turns `WITH_MLS=1` on by default and gives `platforms/ios.mk` the
  tacky-mls cargo rule and `IOS_MLS_A`: the xcframework links OpenMLS
  (pure Rust over RustCrypto, getrandom on `SecRandomCopyBytes` as the other
  crates; about 2 MB of code a slice). `Generated/TackyWire.swift`
  regenerated from that schema.
- **Rows**: ChatEntry `muc2_mls` and `requires` (`isMlsChannel`).
- **Events**: `XMPPEventKind.mlsChannel(MlsChannelEvent)` for `mls <ChannelStatus>`.
- **An MLS channel has no XEP-0045 face**: Muc2Store never joins one through
  its bookmark (`isRequiring`); opening it runs `mls channel_join` when the
  device is out of its group; libtacky joins the room's MLS channels by
  itself on the room's native join. `createChannel(encrypted:)` sends
  `-requires [https://ns.another.im/mls/1]` (no UI toggle yet).

### 11.2 Files

| file | what |
|---|---|
| `Tacky/TackyAPI+Mls.swift` | `mls available`, `channel_join/leave/status/members/enable/remove/set/invite`, `voice_keys`, `muc2 create_channel -requires` |
| `XMPP/Rooms/MlsChannelEvent.swift` | `<ChannelStatus>`, typed |
| `XMPP/Rooms/MlsChannelRules.swift` | the gate (plain, waiting, ready, compromised, out), `missing_features`/`no_muc_face` refusals, devices by person |
| `Screens/Muc2/MlsChannelStore.swift` | one per app (`AppEnvironment.mlsChannels`): status and devices per channel, join (three tries on top of libtacky's), leave, remove a device, enable, history setting |
| `Screens/Muc2/MlsChannelViews.swift` | the composer slot (the composer while ready, else one line: setting up, sending paused + Review, out + Join again) and the channel's sheet (state, counts, history since joining, devices by person with Not vouched + Remove, Join again / Leave encryption) |
| `Screens/Chat/ChatScreen.swift` | the composer wrapped in the slot for a group chat |
| `AnotherIMTests/MlsChannelTests.swift` | 8 tests: the event, the row, the gate, the refusal words, the grouping, the frames, the store |

### 11.3 Verified here, and not

- Type-checked and run on Linux (swift:6.0, `-swift-version 6`) in the same
  throwaway package as §10.3 with the Tacky layer, the events, the rooms
  layer, Muc2Store, MlsChannelStore and the tests: `MlsChannelTests` 8/8 and
  `Muc2Tests` 19/19 pass. The SwiftUI files (MlsChannelViews, ChatScreen,
  Muc2RoomScreen, ChatsListScreen, AppEnvironment) were only parsed.
- Nobody is added to an MLS channel by others (the user's ruling): bringing someone in is
  `channelInvite` (an invitation they accept with the ordinary invite row); there is no add.
- Not done: a UI for `channelInvite` and for `voice_keys` on the voice call screen; a UI toggle for a new encrypted channel; the lock in the chat
  header and the chat list; notices `mls_channel` drawn as service rows;
  "filled in from" for history from members; strings beyond English.

### 11.4 What the Mac must do first

1. `git submodule update --init libtacky` (feat/muc2-mls), `gmake backend`:
   ios.mk now builds tacky-mls per slice (`aarch64-apple-ios[-sim]`).
2. `xcodegen generate`, `gmake app-ios`; the composer slot's generic
   `@ViewBuilder` closure and the sheet are the likeliest errors.
3. `MlsChannelTests`, then against the MUC2 component with its Delivery
   Service: create a channel with `encrypted: true` from a debug button, join
   it from a second account, send both ways, remove a device.

## 12. Room membership notices (blind, 2026-11-24)

libtacky 1.3.0 writes `muc_membership` notices into a members-only room's
chat ("Anna joined", left, removed, banned, renamed), with no sender. The app
did not know the type, so it drew each as a bubble from nobody with
libtacky's English body ("glados@another.im joined"). After anotherim-js
f78d735ef:

- `muc_membership` is a notice (`TackyMessage.isNotice`), drawn as the
  centred line `ChatScreenRowViewNotice` already draws. The line is the app's
  (`Chat.notice.membership.*`) and names the person as libtacky does: its
  `name` (since libtacky 1.3.0-rc4: roster name, else nick, else XEP-0172 or
  vCard), else the room's nick, else the JID's local part; a `renamed` line
  reads by the nicks ("carol is now Caz"), as libtacky's body does. A kind the app
  does not know falls back to libtacky's `body`. One row each: the js app's
  joining of several rows of one kind into one line is not ported.
- A notice of any type the app does not know (`isUnknownNotice`: content
  drawn as `.other`, `from_jid` empty, not ours, not `poll` or `service`)
  is a centred line with libtacky's `body`, never a bubble. Today that
  covers `mtproto_ttl`, `ephemeral_timer`, `mls_channel` and `mls_stranger`
  too, which had been bubbles.
- Checked on Linux only (swift:6.0): Wire.swift, Wire+Content.swift,
  ChatScreenItem.swift and ChatScreenLayout.swift built with
  `-swift-version 6` in a throwaway package with stubs for the Apple-only
  parts; `RoomNoticeTests` 5/5 and the subscription notice test pass there.
  ChatScreenViewNotice.swift (a comment changed) was only parsed. Nothing was
  built with Xcode.

### 12.1 The pin moves to libtacky v1.3.0-rc4 (blind, 2026-11-24)

- **The pin**: v1.3.0-rc1 (2f0c62ef) → **v1.3.0-rc4 (3bcae7cc)**, so
  membership rows carry `name`, and a MUX room's joins, leaves and nick
  changes arrive as `muc_membership` notices too (drawn by the same line).
- **The wire**: `Generated/TackyWire.swift` regenerated from rc4's schema
  (`tools/api/api.py gen --swift`, in libtacky's container). Additive only,
  nothing removed or retyped: module `cover` (rc2: `CoverMeta`,
  `<Update>`), `bookmarks set_listed` and Bookmark `listed` (rc2), `mux
  default_subscriptions` / `set_default_subscriptions` / `subscriptions`,
  `MuxDefaultRule`/`MuxDefaultSubscriptions`, MuxSubscription `origin` and
  `hat`, `mux <SubscriptionsChanged>`, TagFilter `room_categories`
  (`TagCategoryRule`), ChatEntry `mux_category`, MucPerson `name`, `message
  own_read -count`. No screen uses the new methods yet.
- **Behaviour the app inherits**: a call another device declined is a call
  record `declined` (was `other_device`); calls made or taken on the
  account's other devices become rows here (rc2).
- Checked on Linux only (swift:6.0, the same throwaway package):
  `-swift-version 6` build clean; RoomNoticeTests 5/5 (one nick-change assert more), the copied notice
  tests, JSONValueTests, JSONValueRangeTests and RoomAddressTests pass (41
  tests). Nothing was built with Xcode.

## 13. libtacky develop past 1.3.0-rc8: the rc9 line (blind, 2026-11-30)

Branch `wip/libtacky-1.3-rc9` off `chore/libtacky-1.3.0-rc6` (PR 90, the
rc8 pin), a WIP for the Mac. The nested backend is pinned to libtacky
develop b8883f2d (v1.3.0-rc8 plus history/0, Muji `allow_clear`, MUX voice
fixes and the voice channel's chat, simulcast, megolm/0), and
`Generated/TackyWire.swift` is generated again from its schema. Nothing
here was built with Xcode: there is no Mac on this side. PR 90's list
(comment 3831: the modules rc8 removed, the sync store, mtproto/1) still
stands; this section is only what came after rc8.

### 13.1 Adapted

- **A Muji call never goes unencrypted without a yes** (the owner's ruling
  of 2026-11-30). `groupcall start` and `join` refuse a call that could not
  be encrypted ({TACKY GROUPCALL ENCRYPTED}, "the contact's client cannot
  encrypt a call"); `GroupCallClear.isRefusal` tells that refusal, and the
  app asks "Call without encryption?" / "Call anyway" (anotherim-js's
  words) before it calls again with `allow_clear`: the room's header phone
  and banner (`ChatScreen.callInRoom`), the info page's call button, and a
  `call_invite` row's Join (`ChatViewModel.joinCall` now awaits the join
  and answers `.joined`, `.notEncrypted` or `.failed`; the call screen
  opens after the join went out, no longer before).
- Mid-call, a `<Warning>` code `unsealed` (a participant's leg failed
  closed) asks the same on the group call screen in a call of three or
  more (`RoomViewModel.clearLegAsk`); a yes is `join -jid <call>
  -allow_clear 1` (`TackyAPI.groupcallAllowClear`). In a call of two the
  warning's toast says it, as in anotherim-js.
- `<State>`'s `unencrypted` folds into `RoomCallState.unencrypted`; the
  group call screen says "Not end-to-end encrypted" under its status line
  for the rest of the call.
- `<StartFailed>` on a refused Muji join needs nothing: RoomState already
  turns it into the "The call could not start" notice.
- **A voice channel's chat** (mux-voice-0 §12): a voice channel whose
  `muxvoice channel` says `chat` gets a "Chat" line under its row on the
  room page, which opens its JID as a room (`Muc2Store.openChannel`, the
  text channels' way in). Nothing joins it by itself.
- A raised hand was already offered on a stage channel only
  (`MuxVoiceInfo.stage`), which is what libtacky now enforces.
- New strings, English only: `Rooms.call.clear.title/message/confirm`,
  `Rooms.call.notEncrypted`, `Muc2.voice.chat`, `Muc2.voice.chat.hint`.
- `AnotherIMTests/GroupCallClearTests.swift` (4 tests).

### 13.2 Not adapted (TODO)

- **history/0** (module `history`, in place of historytransfer and
  historyrelay, which the app never called). The asking side needs no app
  code: libtacky asks the account's verified devices by itself. The
  answering side does: on `history <Asked>` the app should ask "Allow this
  device to fetch encrypted history?" after the device's own unlock
  (`AppEnvironment.askForThePerson`), then `history allow` or `deny`; until
  then this phone answers nobody unless the setting `history_sync` is
  `auto`. Also missing: the account page's switch (`history_sync`), its
  status line (`history status`, `devices`, `<Progress>`, `<Pulled>`), and
  the handed-over mark on rows with `transferred_from`.
- **megolm/0** (module `matrix`): the app has no Matrix or Megolm screen
  at all, so nothing to follow and nothing built: `matrix set_encrypted`
  and `state` (`can_encrypt`, `reason`) for a chat's switch, `own_keys`'
  `cross_signing` (`ready`, `waiting`, `unavailable`) with `<CrossSigning>`,
  and the "Reset cross-signing" row (`matrix reset_cross_signing`, offered
  only on `unavailable`, never run unasked), `<DeviceTrust>`, Megolm rows'
  `megolm+https://` files, a Megolm MUX channel and its voice calls.
- **Voice channel options** on `mux create_channel` and `update_channel`
  (`-voice_max`, `-voice_video`, `-voice_screen`, `-voice_stage`,
  `-voice_e2ee`, `-voice_chat`): the new channel sheet sends none, so a
  voice channel takes the service's defaults and the app cannot make a
  stage channel yet.
- `groupcall decline -allow_clear` and `invite -allow_clear`: the app
  sends no group-call invite of its own, and a decline that cannot be
  sealed is withheld with a toast.
- The Muji calls' screen share, `call-large` and "the call is full"
  (`<Left>` reason) need nothing new: the warning and the reason come as
  text. Simulcast (media ABI 1.8) is the native webrtc backend's; the
  app's `host` backend sends one layer.

### 13.3 Verified here, and not

- The wire parses with swift:6.0 (`swiftc -parse`); every changed file
  parses.
- In a throwaway SwiftPM package (swift:6.0, `-swift-version 6`) with the
  Tacky layer, the events and the rooms layer (stubs for CF, ImageIO,
  CTacky, `String(localized:)`): `TackyAPI+Rooms`, `GroupCallClear`,
  `RoomEvent` and `RoomState` type-check, and `GroupCallClearTests` 4/4
  and `RoomStateTests` 27/27 pass there. Two things of PR 90's rc7/rc8
  pins were patched in the copy only: `TackyAPI.swift` does not compile on
  this pin (the rc8 list), and `RoomStateTests`'s `status(...)` helper
  lacks the `channel:` argument `OmemoRoomStatus` has had since rc7.
- Only parsed: RoomViewModel, ChatViewModel, ChatScreen, RoomInfoScreen,
  GroupCallScreen, Muc2RoomScreen, Muc2VoiceViews.

### 13.4 What the Mac must do first

1. Finish PR 90's rc8 list (the removed modules), or the app does not build.
2. `git submodule update --init libtacky`, `gmake backend`, `xcodegen
   generate`, `gmake app-ios`; then `GroupCallClearTests`, `RoomStateTests`,
   `RoomEventTests`.
3. On a device: call a contact whose client has no OMEMO (Movim, or Dino
   before any OMEMO session) from a room or an invite: "Call without
   encryption?" comes first, Call anyway joins, and the call screen says
   "Not end-to-end encrypted". In a call of three with such a participant,
   the question comes up mid-call.
4. A MUX voice channel with a chat (a service from source with
   MUX_VOICE_CHAT): "Chat" under it opens the channel's chat, in the call
   or not, and messages go both ways under OMEMO.
5. History sync: verify the phone and the desktop with each other (QR link
   or fingerprints), allow the phone on the desktop: the phone fills in
   what it cannot read. The other way round waits for the TODO above.
