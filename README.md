# Another.im XMPP iOS client

This is the source code for the another.im XMPP iOS app.

## Building from a clean clone (on a Mac)

The app is the fifth host of Tacky's JSON protocol (TACKY-MIGRATION.md §2,
§8): it links the backend's iOS archive, `AnotherTacky.xcframework`, as a
Swift package (`AnotherTacky`, C module `CTacky`). The backend is the nested
submodule `tacky/` (libtacky, pinned by this repository; its
own submodules are third-party pins), so a clone of this repository alone
has everything the build reads, and the build writes only under `build/`.

What the Mac needs:

- Xcode 16.1 or later (the first with the iOS 18.1 SDK), simulator runtime included
  (`xcode-select -p` pointing at it; the project is Swift 6, the backend's
  `Package.swift` swift-tools 6.0);
- Homebrew: `brew install make cmake ninja xcodegen swiftlint`
  -- GNU make 4.3 or later is `gmake` (macOS's own `make` is 3.81, too old
  for the backend's `platforms/ios.mk`). No Tcl is needed: the `tclsh9.0`
  that bundles the backend's script image is one on PATH or, failing that,
  built by `gmake backend` from the backend's pinned Tcl 9.0 under
  `build/backend/host` (Homebrew's `tcl-tk` is 9.1);
- Rust through rustup, with the two iOS targets:
  `rustup target add aarch64-apple-ios aarch64-apple-ios-sim`;
- the network on the first build: the backend's make fetches the Tcl,
  tcllib and LibreSSL source tarballs (pinned by checksum), and xcodebuild
  resolves the app's other Swift packages.

```sh
git clone --recurse-submodules ssh://git@dev.another.im:3022/another-im/anotherim-swift.git
cd anotherim-swift
gmake deps        # only if the clone was not recursive: the nested backend
gmake backend     # build/backend/AnotherTacky: the xcframework + Package.swift
gmake app-ios     # xcodegen, then an unsigned simulator build
gmake test        # AnotherIMTests on a simulator
gmake archive     # a Release device archive, signed as project.yml says
```

`gmake help` lists every target. What they are:

| target | what it does |
|---|---|
| `backend` (`xcframework`) | `make -C tacky -f platforms/ios.mk libtacky-ios` with every tree under `build/backend`: per slice LibreSSL and the Rust archives -- tacky-core, tacky-crypto, tacky-omemo (`ios/`), the interpreter, its Tcl sources and the merged archive (`tacky/ios-<sdk>`), the LibreSSL tarball (`dl/`), and the package `project.yml` links (`AnotherTacky/`) |
| `project` | `xcodegen generate` from `project.yml` |
| `app-ios` | simulator build (`IOS_DESTINATION`, `BUILD_SIGNING=CODE_SIGNING_ALLOWED=NO`, `CONFIG=Debug`) |
| `app-macos` | the app on an Apple-silicon Mac, "Designed for iPad" (`MACOS_DESTINATION`); it runs the device slice, so it needs no macOS slice of the backend |
| `app` | both of the above |
| `archive` | `build/AnotherIM.xcarchive` (`ARCHIVE_DESTINATION=generic/platform=iOS`, `ARCHIVE_SIGNING`, e.g. `DEVELOPMENT_TEAM=…`) |
| `test` | `xcodebuild test` on `TEST_DESTINATION` (`platform=iOS Simulator,name=iPhone 16`), results in `build/AnotherIM.xcresult` |
| `clean`, `clean-backend`, `distclean` | the Xcode project and DerivedData; `build/backend`; both |

`XCODEBUILD_FLAGS` goes on every xcodebuild line (`-allowProvisioningUpdates`,
`-quiet`). `app-*`, `archive` and `test` build the backend first only when
`build/backend/AnotherTacky/Package.swift` is missing; `gmake backend`
rebuilds it on request.

The nested checkout is only read, with one exception the backend's make does
not yet let a caller move: its `ios-lib` copies each slice's archive to
`tacky/dist/libtacky-<sdk>.a` (ignored by the backend's `.gitignore`) before
`platforms/ios.mk` folds the two.

### From the another-im workspace

`TACKY=` names a backend checkout other than the nested one; the output
still lands in `build/backend`, so `project.yml` is the same:

```sh
gmake -C anotherim-swift app-ios TACKY=../another-tacky
```

or, with libtacky cloned beside this repository,
`gmake app-ios TACKY=../libtacky`.

From a Linux machine the workspace's `mac/run.sh` (`MAC_HOST=user@mac`)
syncs the tree to a Mac and runs a command there, e.g.
`mac/run.sh gmake -C anotherim-swift backend app-ios TACKY=../another-tacky`.

### What has run, and what has not

On 2026-10-10 the steps above ran on an Apple-silicon Mac with Xcode 27.0
(iOS 27.0 SDK and simulator), from a clean `build/` and with no Homebrew
Tcl: `gmake backend` (with its host tclsh9.0), `gmake app-ios`,
`gmake app-macos` (unsigned), and `gmake test` on
`TEST_DESTINATION='platform=iOS Simulator,name=iPhone 17'` (Xcode 27 has no
iPhone 16 simulator) -- 339 tests, no failure. The app was installed on that
simulator and opens on its PIN screen. Not run yet: `gmake archive` and a
signed `app-macos` (both need the team's signing identities), the app on a
device, and the app past its PIN screen. The user's rule behind the layout
(2026-09-24): a module's repository is cloned and built with `make` from
it, without the superproject's contents.

## Layouts: desktop and mobile

One app, two layouts, picked at run time by `AppLayout`
(`AnotherIM/Screens/Main/AppLayout.swift`) from the device and the window,
and passed down the SwiftUI environment (`\.appLayout`):

| Device | Layout |
| --- | --- |
| iPhone | mobile, always |
| iPad held upright, or a Split View share under 720 pt | mobile |
| iPad held sideways (720 pt or wider) | desktop |
| Mac (Catalyst) window 720 pt or wider | desktop, else mobile |

Where the code lives:

- `AnotherIM/Mobile/`: what only the phone layout draws. The tabs
  (`MobileTabsScreen`), the chat list's and the chat's headers, the chat row's
  measures.
- `AnotherIM/Desktop/`: what only the desktop layout draws, as anotherim-js's
  app shell has it. The list beside the open chat (`DesktopScreen`), the
  list's header with the account menu, the chat's header with the padlock,
  call and ⋯ tools, the header tool, the chat row's measures.
- `AnotherIM/Screens/`: everything both layouts share. Where a shared screen
  differs, it hands over to the layout's own piece and holds no layout
  code itself: `ChatHeader` → `MobileChatHeader`/`DesktopChatHeader`,
  `ChatsListScreen` → `MobileChatsListHeader`/`DesktopChatsListHeader`,
  `ChatListRowStyle.mobile`/`.desktop`. `Screens/Main` holds the switch
  (`MainScreen`) and the chat pane's routing (`ChatPane`, `showChat(in:)`).

The Mac platform differs from the iPad (not the layout): `SharedStyle.Platform`
sets SF Pro at anotherim-js's sizes instead of SF Rounded, and converts the web
client's CSS pixels for Catalyst's 77% scaling (`Platform.web(_:)`).
`MacWindowChrome` moves the window buttons.

The app icon's unread count (the Dock on the Mac, the Home Screen on iOS) is
set by `ChatsListViewModel.updateAppBadge`. It uses anotherim-js's rule:
muted chats are left out.

## Push

Each account registers this device's tokens with its own server's App
Server, apushd (XEP-0357 through libtacky's `push set_target`), under the
apushd module that delivers each token (`AppPushConfiguration`).

**Which service.** apushd answers disco#info as `pubsub/push` with
`urn:xmpp:push:0`; the app picks, from the account's `search services`,
the service with that feature (else that identity), `push.<domain>` first
among several, and falls back to `push.<account domain>` (the address
anotherim-server's `push/settings.sh` gives apushd) while the server's
disco walk has not answered. What each account was registered with is
remembered (`AppPushRegistrar`): when the service, a token or the platform's
targets change, the old targets are withdrawn (`push remove_target`) and
the new ones declared; a target left at the old fixed address
`push.another.im` goes too.

**Per platform.**

| platform | token | `pushModule` (Debug / Release) | `apushCalls` | gets |
|---|---|---|---|---|
| iOS | APNs | `anotherimIOSdev` / `anotherimIOSprod` (alert, topic `im.narayana.anotherim.ios`) | none | messages (the notification service extension), wakes (background push) |
| iOS | PushKit (`.voIP`) | `anotherimIOSVoipdev` / `anotherimIOSVoipprod` (voip, topic `….voip`) | `only` | calls (CallKit) |
| Mac Catalyst | APNs | `anotherimIOSdev` / `anotherimIOSprod` (same topic: the Catalyst build keeps the bundle id) | `also` | messages, calls as alert pushes, wakes |

The Mac has no PushKit and no working CallKit. A call that comes while the
app is closed or in the background is an alert push; the extension shows
"Incoming call from …" with Answer, Decline (and Answer with video for a
video call); Answer brings the app up, which connects and answers the
pending Jingle session by the push's session id, as the iOS PushKit path
does; Decline rejects it once the session is up (a locked store stays
locked, and the call rings out). While the app runs, `InAppCallController`
stands in for CallKit under the same interface: the app's call screen rings
with a looping ringtone, and the audio session is activated by hand. A call
notice is withdrawn when the call is answered, declined or over.

All targets carry the app's own X25519 key (`apushEncryptionPublicKey`,
TACKY-MIGRATION.md D7): `mod_apush` seals a JSON summary to it (who, how
many, a call's session and media; never a message's text) under the label
`apush-v2`, apushd passes it on unread as `apushEncrypted`, and the extension
or the app opens it (`AppPushEncryption`). A notice is threaded under
`<account>|<chat>`; a tap opens that chat.

**Wakes.** mod_apush's wake (a session the server holds with nothing
queued) comes as a background push (`remote-notification` in
`UIBackgroundModes`): with the store open the accounts connect for a few
seconds and are suspended again; a locked store is not opened for it.

**Re-registration.** On every token change, after the PIN unlock, when an
account is added and the first time each account comes online in a run;
tacky's push module re-sends declared targets on every later session itself.
Disabling or removing an account withdraws its targets.

**Entitlements.** iOS: `aps-environment` in `AnotherIM.entitlements`; the
provisioning profile's value wins at signing (development, or production
for a distribution profile). Mac Catalyst
(`CODE_SIGN_ENTITLEMENTS[sdk=macosx*]`): `AnotherIM-Catalyst-Debug.entitlements`
(development) and `-Release` (production) carry the macOS key
`com.apple.developer.aps-environment` and, as Xcode writes for Catalyst,
`aps-environment` too; the extension's Mac file adds the App Sandbox, which a
macOS app extension needs to be loaded. The Debug/Release split matches the
module choice (`anotherimIOSdev` in Debug, `…prod` in Release).

**Server side.** anotherim-server's `push/settings.sh` writes the four
modules into apushd's `settings.json` when `state/<domain>/apushd/apns.p8`
is there, with `APNS_KEY_ID`, `APNS_TEAM_ID` and `IOS_BUNDLE`
(`im.narayana.anotherim.ios`) in the environment.

**Push diagnostics** (Settings, Debug builds): the path (iOS or the Mac),
the tokens, the service each account registered with, the modules and
`apushCalls`, the key's fingerprint, and the last registration, extension
push and decrypt, VoIP push, CallKit report, JMI and background wake.

# License

Copyright (c) 2024 Narayana OÜ

Licensed under the Mozilla Public License 2.0 (`LICENSE`). The backend it
embeds, libtacky (the nested `tacky/`), is GPL-3.0, so an app build that links
it is distributed under the GPL-3.0 terms as a whole; MPL-2.0 is compatible
with that.
