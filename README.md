# Another.im XMPP iOS client

This is the source code for the another.im XMPP iOS app.

Generate project: 

xcodegen and swiftlint should be installed with:

```sh
brew install xcodegen swiftlint
```

and then:

```sh
xcodegen .
```

The app links the FFI crate (`another-tacky/another-xmpp-ffi`) as a Swift
package (`AnotherXMPPC`, found at `../another-tacky/another-xmpp-ffi`) and
its own SQLCipher database via
`swift-sqlcipher`. Branch `tacky-migration` carries the plan to move it onto
`another-tacky` (`TACKY-MIGRATION.md`); as of 2026-09-23 only the build glue
for the Tacky archive exists (the workspace's `ios.mk`, unexecuted, no Mac
having run it) and no Swift has changed.

# License

Copyright (c) 2024 Narayana OÜ

Licensed under GPL License Version 3.
