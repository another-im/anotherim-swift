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
- Homebrew: `brew install make cmake ninja tcl-tk xcodegen swiftlint`
  -- GNU make 4.3 or later is `gmake` (macOS's own `make` is 3.81, too old
  for the backend's `platforms/ios.mk`), `tcl-tk` provides the `tclsh9.0`
  that bundles the backend's script image;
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
| `backend` (`xcframework`) | `make -C tacky -f platforms/ios.mk libtacky-ios` with every tree under `build/backend`: per slice LibreSSL, libomemo-c, tacky-omemo, the Rust core (`ios/`), the interpreter, its Tcl sources and the merged archive (`tacky/ios-<sdk>`), the LibreSSL tarball (`dl/`), and the package `project.yml` links (`AnotherTacky/`) |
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

Nothing here has been compiled on a Mac, and none of the steps above has
been run (this tree was written on Linux, where there is no xcodegen, no
Xcode and no Swift): the Makefile, the backend's `platforms/ios.mk` it
drives and the destinations it names are unexecuted. What has run: the
nested checkout's completeness at its pin, `make -n backend` from a
scratch recursive clone (every path resolves), and the
backend side, in the workspace's Linux container -- `make check-ios-surface`
(every frame the Swift sends is recorded in
`another-tacky/tests/taco/ios_surface.tcl`) and
`another-tacky/tests/taco/test_ios_surface.tcl` (every request answered).
The Swift phases of TACKY-MIGRATION.md are written (§8 is the map), and the
first `xcodebuild` will find what a compiler finds. The user's rule behind
the layout (2026-09-24): a module's repository is cloned and built with
`make` from it, without the superproject's contents.

## Push

The app holds two APNs tokens and registers each with the server's push
service (`push.another.im`, XEP-0357 through libtacky's `push set_target`)
under its own fpush module name, `AppPushConfiguration`:

| token | `pushModule` (Debug / Release) | fpush module | wakes |
|---|---|---|---|
| APNs (`registerForRemoteNotifications`) | `anotherimIOSdev` / `anotherimIOSprod` | `pushType: alert`, topic `im.narayana.anotherim.ios` | the notification service extension, for a message |
| PushKit (`PKPushRegistry`, `.voIP`) | `anotherimIOSVoipdev` / `anotherimIOSVoipprod` | `pushType: voip`, topic `im.narayana.anotherim.ios.voip` | the app, for a call (CallKit) |

Two names because an fpush module has one topic and one delivery class, so
a PushKit token can only be delivered through a `voip` module, and because
ejabberd's `mod_fpush` routes a call to a registration by its module name:
the modules in `voip_push_modules` get calls only, those in
`shared_push_modules` both, and every other one messages only. The PushKit
registration also carries `call-push: exclusive` (urn:xmpp:call-push:0) for
a server that implements that; `mod_fpush` ignores it. Both registrations
carry the app's own X25519 key (`fpushEncryptionPublicKey`,
TACKY-MIGRATION.md D7), so the payloads of both are decrypted here.

Whoever deploys the server configures both halves, or calls never reach the
device and the PushKit token gets message pushes it cannot show:

- fpush (`another-fpush`, `settings.json` `pushModules`): four `apple`
  modules, `anotherimIOSdev` and `anotherimIOSprod` with `"pushType":
  "alert"` and the bundle id as `topic`, `anotherimIOSVoipdev` and
  `anotherimIOSVoipprod` with `"pushType": "voip"` and the bundle id plus
  `.voip` as `topic`; the `dev` pair against the APNs sandbox, the `prod`
  pair against production. One token-auth key covers all four.
- ejabberd (`another-xmpp-server`, `mod_fpush`'s `conf/mod_fpush.yml`):
  `voip_push_modules` lists `anotherimIOSVoipdev` and `anotherimIOSVoipprod`;
  the APNs modules go in neither list.

# License

Copyright (c) 2024 Narayana OÜ

Licensed under the Mozilla Public License 2.0 (`LICENSE`). The backend it
embeds, libtacky (the nested `tacky/`), is GPL-3.0, so an app build that links
it is distributed under the GPL-3.0 terms as a whole; MPL-2.0 is compatible
with that.
