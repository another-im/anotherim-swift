# Another.im XMPP iOS client

This is the source code for the another.im XMPP iOS app.

## Build

xcodegen and swiftlint should be installed with:

```sh
brew install xcodegen swiftlint
```

The app links the FFI crate (`another-tacky/another-xmpp-ffi`) as a Swift
package (`AnotherXMPPC`) and its own SQLCipher database via
`swift-sqlcipher`. The backend is its own repository, and where its checkout
is decides one line of `project.yml`, the package's `path`; xcodegen has no
fallback logic of its own, so the Makefile resolves it, in this order:
`TACKY=` (or `TACKY_ROOT`, the name the workspace's Makefiles use), else
`../another-tacky` when one is there, else the nested submodule
`./another-tacky`.

### From this clone

```sh
git clone --recursive ssh://git@dev.narayana.im/another-im/another-im-ios.git
cd another-im-ios
make deps       # fetches the nested another-tacky with its submodules
make project    # writes another-tacky/another-xmpp-ffi into project.yml, runs xcodegen
```

`another-tacky` is a submodule of this repository with `update = none`, so
the recursive clone does not fetch it; `make deps` does (another-tacky and
its own submodules, the crates the package builds from; not the a/v stack,
which the iOS archive is built without). `make project` then rewrites the
marked `path:` line of `project.yml` to the nested checkout and runs
`xcodegen .`; that rewrite is a local change to a committed file, so a
clone alone shows `project.yml` modified, and the line is not to be
committed with the nested path. `make help` lists the targets.

### From the another-im workspace

The workspace pins another-tacky beside this repository, so `xcodegen .` on
its own works as before (the committed path is `../another-tacky/another-xmpp-ffi`),
`make deps` fetches nothing, and `make project` leaves `project.yml` as
committed. The nested submodule stays empty there.

None of this has run on a Mac (this tree was written on Linux, where there
is no xcodegen and no Xcode): `make deps` is plain git and is what was
tried; `make project`'s rewrite and the xcodegen run, and whether the
Swift package builds from the nested path, are unverified. The user's rule
behind the layout (2026-09-24): a module's repository is cloned and built
with `make` from it, without the superproject's contents.

Branch `tacky-migration` carries the plan to move the app onto
`another-tacky` (`TACKY-MIGRATION.md`); as of 2026-09-23 only the build glue
for the Tacky archive exists (the workspace's `ios.mk`, unexecuted, no Mac
having run it) and no Swift has changed. When Phase 0 of that plan produces
`dist/ios`, the Makefile's `PACKAGE_DIR` moves with it and `make project`
keeps resolving the checkout the same way.

# License

Copyright (c) 2024 Narayana OÜ

Licensed under GPL License Version 3.
