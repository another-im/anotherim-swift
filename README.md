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

The app holds two APNs tokens and registers each with the server's App
Server, apushd (`push.another.im`, XEP-0357 through libtacky's
`push set_target`), under its own apushd module name, `AppPushConfiguration`:

| token | `pushModule` (Debug / Release) | apushd module | wakes |
|---|---|---|---|
| APNs (`registerForRemoteNotifications`) | `anotherimIOSdev` / `anotherimIOSprod` | `pushType: alert`, topic `im.narayana.anotherim.ios` | the notification service extension, for a message |
| PushKit (`PKPushRegistry`, `.voIP`) | `anotherimIOSVoipdev` / `anotherimIOSVoipprod` | `pushType: voip`, topic `im.narayana.anotherim.ios.voip` | the app, for a call (CallKit) |

Two names because a module has one topic and one delivery class, so a
PushKit token can only be delivered through a `voip` module. The PushKit
registration carries `apushCalls: only`, which tells ejabberd's `mod_apush`
(anotherim-server) to push it calls and nothing else; the APNs one carries
none, which is messages only. Both carry the app's own X25519 key
(`apushEncryptionPublicKey`, TACKY-MIGRATION.md D7): `mod_apush` seals a
JSON summary to it (who, how many, a call's session and media; never a
message's text) under the label `apush-v2`, apushd passes it on unread as
`apushEncrypted`, and the extension or the app opens it here
(`AppPushEncryption`).

The four modules are in anotherim-server's `push/settings.sh`, which writes
apushd's `settings.json`: `anotherimIOSdev` and `anotherimIOSprod` with
`"pushType": "alert"` and the bundle id as `topic`, `anotherimIOSVoipdev`
and `anotherimIOSVoipprod` with `"pushType": "voip"` and the bundle id plus
`.voip`; the `dev` pair against the APNs sandbox, the `prod` pair against
production.

# License

Copyright (c) 2024 Narayana OÜ

Licensed under the Mozilla Public License 2.0 (`LICENSE`). The backend it
embeds, libtacky (the nested `tacky/`), is GPL-3.0, so an app build that links
it is distributed under the GPL-3.0 terms as a whole; MPL-2.0 is compatible
with that.
