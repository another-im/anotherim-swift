# Another.im XMPP iOS client

This is the source code for the another.im XMPP iOS app.

## Build

xcodegen and swiftlint should be installed with:

```sh
brew install xcodegen swiftlint
```

The app is the fifth host of Tacky's JSON protocol (TACKY-MIGRATION.md §2,
§8): it links `another-tacky/dist/ios/AnotherTacky.xcframework` as a Swift
package (`AnotherTacky`, C module `CTacky`), produced by the workspace's
`ios.mk` on a Mac (`make -f ios.mk libtacky-ios`, or `make mac-libtacky-ios`
from elsewhere over ssh). The backend is its own repository, and where its
checkout is decides one line of `project.yml`, the package's `path`;
xcodegen has no fallback logic of its own, so the Makefile resolves it, in
this order: `TACKY=` (or `TACKY_ROOT`), else `../another-tacky` when one is
there, else the nested submodule `./another-tacky`.

### From this clone

```sh
git clone --recursive ssh://git@dev.narayana.im/another-im/another-im-swift.git
cd another-im-swift
make deps       # fetches the nested another-tacky with its submodules
make -C another-tacky -f ../ios.mk libtacky-ios   # CHECK: ios.mk lives in the workspace root today
make project    # writes another-tacky/dist/ios into project.yml, runs xcodegen
```

`another-tacky` is a submodule of this repository with `update = none`, so
the recursive clone does not fetch it; `make deps` does. `make project`
rewrites the marked `path:` line of `project.yml` to the nested checkout and
runs `xcodegen .`; that rewrite is a local change to a committed file and
is not to be committed with the nested path. `make help` lists the targets.

### From the another-im workspace

The workspace pins another-tacky beside this repository, so `xcodegen .` on
its own works (the committed path is `../another-tacky/dist/ios`), `make
deps` fetches nothing, and `make project` leaves `project.yml` as committed.

### What has run, and what has not

Nothing here has been compiled on a Mac (this tree was written on Linux,
where there is no xcodegen, no Xcode and no Swift). What has run: the
backend side, in the workspace's Linux container -- `make check-ios-surface`
(every frame the Swift sends is recorded in
`another-tacky/tests/taco/ios_surface.tcl`) and
`another-tacky/tests/taco/test_ios_surface.tcl` (every request answered).
The Swift phases of TACKY-MIGRATION.md are written (§8 is the map), and the
first `xcodebuild` will find what a compiler finds. The user's rule behind
the layout (2026-09-24): a module's repository is cloned and built with
`make` from it, without the superproject's contents.

# License

Copyright (c) 2024 Narayana OÜ

Licensed under GPL License Version 3.
