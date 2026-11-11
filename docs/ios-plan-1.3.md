# iOS plan: libtacky 1.3 and MatrixRTC calls in anotherim-swift

*Written 2026-11-11 on the Linux workspace, which has no Xcode, and revised
the same day with the user's answers (the last two: the Mac app is Mac
Catalyst, and the new strings are English only). This is a brief for a Claude agent
working on the user's Mac, with Xcode installed. Everything below was read from
the repositories as they stood that day. Nothing here was built or run. Where a
fact was not checked first-hand, it is marked **unverified**.*

Repositories (clone them from the forge; this brief assumes nothing else on the Mac):

- `ssh://git@dev.another.im:3022/another-im/anotherim-swift.git` is the app. It nests libtacky as the submodule `tacky/`.
- `ssh://git@dev.another.im:3022/another-im/libtacky.git` is the backend. **Read only from this work** (rule R1).

The app is one Swift codebase for the iPhone and the Mac. The Mac app is
**Mac Catalyst** (the user, 2026-11-11: "latest invention was the catalyst
app"), brought in by merging `origin/experimental/catalyst` in Phase 1. It is
covered in "The Mac" below, and every phase keeps both the iOS and the
Catalyst builds green.

---

## Rules (they apply to every phase)

| # | Rule |
|---|---|
| R1 | **Never edit libtacky from the Swift repo.** Do not edit the files under `tacky/`, and do not commit or push to libtacky. Every gap you find in libtacky goes into the report as an issue text (title + 3–6 lines) for the user to file. The one allowed change is the submodule pointer (re-pin). If `api.py gen` rewrites a file inside `tacky/`, run `git -C tacky checkout -- .` before committing. |
| R2 | Branches: `feat/libtacky-13` off **`origin/experimental/ann`** (see "Base branch"), with `origin/experimental/catalyst` merged into it (Phase 1), then `feat/matrixrtc-ios` off `feat/libtacky-13`. Never commit to `experimental/ann`, `experimental/catalyst` or `master`. Push only these two branches, and never force-push anything else. Open no PR unless the user asks. |
| R3 | Each phase ends **green and committable**: the app builds for the simulator **and as the Mac Catalyst app** (`gmake app-ios app-catalyst`), `gmake test` passes, and the phase is one commit (or a few). Do not start the next phase on red. The one exception is Phase 1's re-pin commit, made before the Catalyst merge exists (Phase 1, step 2). |
| R4 | Commit style follows the repo's history: **one prose paragraph** saying what changed, why, and what was tested ("Built and tested on the Mac: …", or what was not). No bullet lists and no Conventional-Commit prefixes. Use the Mac's configured git identity, and do not change git config. |
| R5 | No TestFlight upload, App Store archive, Mac `.dmg` or release tag unless the user says so. Local Debug builds, simulator runs, runs on the user's own device and unsigned local Mac runs are fine. |
| R6 | No unasked features. Build what this plan lists. Put ideas under "open questions" in the report. |
| R7 | UI copy is short: one short line at most (≤ 60 characters, never two lines), no explanatory subtitles. New strings go into `AnotherIM/Resources/Strings/Localizable.xcstrings` in **English only** (user decision, 2026-11-11). The Swift app gets its i18n separately, outside this plan, so add no other language, even if the catalogue has gained some by then. |
| R8 | Release builds must not log keys, SDP or ICE credentials. Log key indexes and participant ids only. |
| R9 | **No plaintext media in an encrypted call.** A frame that has no key to encrypt or decrypt it is dropped, never sent or shown in the clear. The UI shows "Waiting for keys" in its place (Phase 3b, Phase 4). |

---

## Where things stand (facts as of 2026-11-11)

### Base branch: `origin/experimental/ann`

The user named it: "the last active branch for ann". `feat/ui-redesign` no longer exists on the forge.

| | `origin/experimental/ann` (base) | `origin/master` |
|---|---|---|
| last commit | **6312b68** (2026-11-10), "Pinned chats as the other clients have them" | a4278945 (2026-11-03) |
| relation | 111 commits not in master, 107 of master's not in it | |
| libtacky pin (`tacky/`) | **49b4c635 = v1.2.7** | 276241b1 = v1.1.15 |
| WebRTC | `stasel/WebRTC`, `majorVersion: 140.0.0` (M140) | the same |
| calls code | `AnotherIM/App/Calls/` | the same paths |
| group-call UI | `AnotherIM/Screens/Rooms/GroupCallScreen.swift` (participant list, no video tiles) | |
| Mac | none of its own: `gmake app-macos` ("Designed for iPad") only. The Catalyst app is on `origin/experimental/catalyst` (see "The Mac") | |

Work on ann plus the one merge of `origin/experimental/catalyst` (Phase 1).
Do not merge master into it (it would be a merge of 107 commits nobody asked
for). If ann moves on the forge while you work, bring your two branches up to
its new tip before Phase 5 (rebase, or merge ann in if the rebase would have
to replay the Catalyst merge's resolutions) and say which in the report.

### The Swift app on ann

Layout:

- calls: `AnotherIM/App/Calls/` holds `CallsModel.swift` (+`+Logging`, `+Mapping`), `WebRTCWrapper.swift` (780 lines), `WebRTCPeerConnectionDelegate.swift`, `WebRTCRenderView.swift`, `VideoRendererRegistry.swift`, `CallKitController.swift` and `CallPermissions.swift`. The 1:1 screen is `AnotherIM/Screens/Call/CallScreen.swift`.
- group calls: `AnotherIM/XMPP/Rooms/RoomEvent.swift` (`enum GroupCallEvent`: `changed invited started startFailed joined left peerJoined peerLeft warning videoPreview`), `CallsModel.handleGroupCall` (the audio session follows `Joined`/`Left`), `RoomViewModel.startCall/joinCall/leaveCall`, and `GroupCallScreen` (opened from `ChatScreen.showGroupCall()`).
- the wire: `AnotherIM/Tacky/Generated/TackyWire.swift` (generated, never edited by hand), and the hand-written `TackyAPI*.swift`, `Wire.swift`, `Wire+Content.swift`, `TackyTransport.swift` and `TackyConfiguration.swift`.
- tests: `AnotherIMTests/` (about 60 files). There is **no** `WebRTCWrapperTests` and no `Packages/` tree, so there is no `gmake test-packages`.

How the app talks to libtacky:

- `tacky/` is a submodule. `gmake backend` runs `make -C tacky -f platforms/ios.mk libtacky-ios` with `IOS_SDKS = iphoneos iphonesimulator` (after the Catalyst merge, `iphoneos iphonesimulator maccatalyst`), and every output goes under `build/backend/`. The result is `build/backend/AnotherTacky/` (an xcframework and Package.swift, C module `CTacky`, `tacky.h`).
- C API used: `tacky_create`, `tacky_send` and `tacky_destroy` only (`TackyTransport.swift`).
- `TackyConfiguration.arguments(...)` passes `-media-backend host`, `-media-ice-restart 1`, `-transfer builtin` among others.
- The wire is regenerated by libtacky's `tools/api/api.py gen --swift FILE`.
- Media is the `host` backend (libtacky `tacky/media/media_host.tcl`). libtacky emits `media <HostCommand>` with `op`, `pc` and arguments. `CallsModel` forwards these to `WebRTCWrapper.handle(_:)`, an actor with one `RTCPeerConnection` per `pc`. The answers go back as `media host_event` (`api.mediaHostEvent(pc:type:fields:)`).

What `WebRTCWrapper` does today, and what matters for MatrixRTC:

- ops handled: `createPeer closePeer close addTrack setLocalDescription setRemoteDescription addRemoteCandidate attachAudio attachVideoSender attachVideoReceiver setVideoEnabled`. Every other op is ignored: `openPreview`, `closePreview`, the data-channel ops, and all frame E2EE ops.
- `createPeer` with a `room` argument (a Muji leg) is refused as fatal ("group calls are not supported"). A MatrixRTC pc carries **no** `room`, so it gets through. Keep the Muji refusal (R6).
- It keeps **one** local audio track, **one** local video track and **one** remote video track per peer, with a single `.remote` slot in `VideoRendererRegistry` (`enum Kind { local, remote }`).
- `setRemoteDescription` of an **offer** flips every transceiver to `sendRecv`. `setLocalDescription` always passes `OfferToReceiveAudio/Video` constraints.
- `attachAudio {track}` puts the **microphone** on that transceiver's sender and sets `sendRecv`, even when the handle is a remote `remote:<mid>` track.
- `CallsModel` (line ~453): on `createPeer` with no `room` it flips a live 1:1 `activeCall` to `.connecting`. A MatrixRTC pc would trip this too.
- `ICEServerSpec` (`XMPP/Types/Calls.swift`) parses `stun:`/`turn:user:pass@host?transport=` strings and percent-decodes the user and password. That matches what libtacky 1.3 now sends (G3 below).
- The audio session: `RTCAudioSession.sharedInstance()` with `useManualAudio = true`, set up in `WebRTCWrapper`.
- WebRTC symbols in use (outside the generated file): `RTCPeerConnection RTCPeerConnectionFactory RTCPeerConnectionDelegate RTCConfiguration RTCMediaConstraints RTCSessionDescription RTCIceCandidate RTCIceServer RTCRtpTransceiver RTCRtpTransceiverInit RTCRtpReceiver RTCMediaStream RTCDataChannel RTCAudioSession RTCAudioSessionConfiguration RTCAudioTrack RTCVideoTrack RTCCameraVideoCapturer RTCMTLVideoView RTCDefaultVideoEncoderFactory RTCDefaultVideoDecoderFactory`, the enums `RTCSdpType RTCRtpMediaType RTCRtpTransceiverDirection RTCPeerConnectionState RTCIceConnectionState RTCIceGatheringState RTCSignalingState`, the constants `kRTCMediaConstraintsValueTrue/False kRTCMediaConstraintsOfferToReceiveAudio/Video`, and `RTCInitializeSSL()`. Files: `WebRTCWrapper.swift`, `WebRTCPeerConnectionDelegate.swift`, `WebRTCRenderView.swift`, `VideoRendererRegistry.swift`, `CallsModel.swift`, `Screens/Call/CallScreen.swift`, `XMPP/Types/Calls.swift`, `Tacky/TackyConfiguration.swift` (a comment).
- The app's own `RTCVideoTrackBox`, `RTCReceiverBox` and `RTCTransceiverBox` are **not** WebRTC types. A blind `s/RTC/LKRTC/` would rename them too, so keep their names.

### The Mac

- **Decision (the user, 2026-11-11): the Mac app is Mac Catalyst**, not "Designed for iPad". ann has no Catalyst build of its own: its `gmake app-macos` builds the iOS app "Designed for iPad". That target may stay in the Makefile, but this plan neither runs nor fixes it. The Mac build here is **`gmake app-catalyst`**.
- **The Catalyst app is `origin/experimental/catalyst`** (7032da7). It forked from ann's line at f74f670e (2026-10-10) and its last commit is from 2026-10-10 too. It has **8 commits of its own** and is **162 behind** ann (6312b68). Its Mac pieces:
  - `Makefile`: `IOS_SDKS ?= iphoneos iphonesimulator maccatalyst`, `CATALYST_DESTINATION ?= platform=macOS,arch=arm64,variant=Mac Catalyst`, and the target `app-catalyst` (`$(XCB) -configuration $(CONFIG) -destination '$(CATALYST_DESTINATION)' $(BUILD_SIGNING) build`).
  - `project.yml`: `SUPPORTS_MACCATALYST: true` on the app and the notification service, `TARGETED_DEVICE_FAMILY: "1,2"`, `DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER: false` on both (the Mac keeps the iOS bundle id and so the APNs topic), `CODE_SIGN_ENTITLEMENTS[sdk=macosx*]` per configuration (see "Permissions and entitlements" below), iPad orientations, and `remote-notification` in `UIBackgroundModes`.
  - code: `MacWindowChrome`, `AppLayout` (desktop or mobile at run time) with `AnotherIM/Desktop/` and `AnotherIM/Mobile/`, `AppPushRegistrar` (push through the account's apushd, with `apushCalls: also` on the Mac), and `InAppCallController`, which stands in for CallKit on the Mac. The Mac has no PushKit, and CallKit does not work there.
  - The branch built warning-free there: a clean Catalyst build, the iOS build and the tests, `swiftlint` clean, 411 tests (commit 3dde956). Nobody has run it on a real Mac yet (its own words).
- **The libtacky slice.** The catalyst branch pinned libtacky `fc0bf407` on libtacky's `experimental/catalyst`, whose maccatalyst slice is d68972dc: `Makefile`, `platforms/ios.mk` and `tcl.mk`. The slice uses the macosx SDK, clang's `arm64-apple-ios<IOS_MIN>-macabi` target, Rust's `aarch64-apple-ios-macabi` and `.macCatalyst(.v18)` in the generated Package.swift. **libtacky 1.3 carries it:** it is being merged into `integ/1.3` on 2026-11-11, so the pin this plan asks for (`v1.3.0`, or the `integ/1.3` tip after that merge) builds the maccatalyst slice. Check the pin in Phase 1, step 1. **If the pin lacks the slice, stop and report.** Do not work around it, and do not pin libtacky's `experimental/catalyst` (R1).
- **LiveKitWebRTC: use its maccatalyst slice.** 150.7871.06 ships `ios-arm64`, `ios-arm64_x86_64-simulator`, **`ios-arm64_x86_64-maccatalyst`**, `macos-arm64_x86_64`, `tvos-*` and `xros-*` (read from the release zip's directory). Its Package.swift declares `.iOS(.v13)`, `.macOS(.v10_15)` and `.macCatalyst(.v14)`. The Catalyst build must link `ios-arm64_x86_64-maccatalyst`, not the `macos-*` slice. Confirm this once in Phase 2: `vtool -show-build` on the built app's LiveKitWebRTC binary (under `Debug-maccatalyst/AnotherIM.app/Contents/Frameworks/`) prints platform `MACCATALYST`.
- **Permissions and entitlements on the Mac (Catalyst):**
  - Usage strings: Catalyst reads the iOS `Info.plist` keys, which ann already has (`NSCameraUsageDescription`, `NSMicrophoneUsageDescription`, `NSLocalNetworkUsageDescription`). macOS asks for camera and microphone access on first use.
  - Entitlements: the Catalyst app's entitlement files must carry **`com.apple.security.device.camera`**, **`com.apple.security.device.audio-input`** and **`com.apple.security.network.client`** (outgoing connections: XMPP, the SFU, TURN). All three `true`, in both `AnotherIM/AnotherIM-Catalyst-Debug.entitlements` and `AnotherIM/AnotherIM-Catalyst-Release.entitlements`. They take effect under App Sandbox or the Hardened Runtime (a signed or notarized build). An unsigned Debug run works without them, so add them now, before a signed build silently loses camera, microphone or network.
  - **The files are not in git.** `project.yml` names them, but `.gitignore` has `*.entitlements`, and XcodeGen generates only the target's own `entitlements:` file (`AnotherIM/AnotherIM.entitlements`). The catalyst branch built with copies that lived only on that Mac. In a fresh clone, create them:
    - The app's two files: what the iOS `entitlements:` block in `project.yml` lists (app group, keychain groups), plus `com.apple.developer.aps-environment` and `aps-environment` (`development` in Debug, `production` in Release, as the catalyst branch's README, "Push", says), plus the three keys above.
    - The extension's `AnotherIMNotificationService/AnotherIMNotificationService-Catalyst.entitlements`: its iOS block plus `com.apple.security.app-sandbox` (a macOS app extension must be sandboxed to load), and `com.apple.security.network.client` if it opens a connection.
    - Commit all three with `git add -f`, so that the next clone builds.
  - Signing stays the user's: create no certificates or profiles, and change nothing else in the entitlements.
- **Calls on the Mac** go through the catalyst branch's `InAppCallController` (ringtone, Answer, Answer with video, Decline, the audio session activated by hand). iOS keeps CallKit and PushKit. Keep that split. With LiveKitWebRTC (Phase 2), re-check the controller's manual audio-session activation with `useManualAudio`.

### libtacky 1.3

- The line is the branch **`integ/1.3`**, **ce99a393** on the forge on 2026-11-11. It will be tagged **v1.3.0**. Pin v1.3.0 if the tag exists by then, else the forge's `integ/1.3` tip, which must be later than the maccatalyst merge (see "The Mac"). Write the hash in the commit.
- **Wire API delta v1.2.7 (ann's pin) → ce99a393: purely additive.** The schemas were diffed: nothing was removed, no method changed its arguments, their order or its reply, and the Swift generator (`tools/api/bindings.py`) is unchanged. Expect **no** hand-written Swift breakage.
  - added methods and events: `library version`, `message send_direct`, `message <EditRefused>`, `calls frame_state`, `calls <MediaKeyRingOpen> <MediaFrameKey> <MediaFrameKeyIndex> <MediaFrameRatchet> <MediaSifTrailer> <MediaKeyRingClose> <MediaFrameCryptor> <MediaFrameTransform>` (the page's, not iOS's).
  - added types: `LibraryVersion`, `GroupcallFocus`.
  - added fields: `kind` on `groupcall <Changed> <Invited> <Joined> <Left> <PeerJoined> <PeerLeft> <StartFailed> <Started> <State> <Warning>` and on `GroupcallCall`, `GroupcallState` and `GroupcallStatus`; `focus` on `<Joined> <Started> <State>`, `GroupcallCall` and `GroupcallState`; `code` on `groupcall <Warning>`; `encrypted` on `GroupcallStateParticipant`; `media <HostCommand>` gains `enabled failureTolerance index keyRingSize ratchetWindowSize sfu sharedKey`; `calls <MediaOpen>` gains `sfu`; `message <Status>` gains `direct`; `muc <Left>` gains `failed`.
- New for calls:
  - `kind` is `matrixrtc` for a Matrix chat's call, absent for Muji.
  - `focus {type url server_name}` names the call's SFU.
  - `Warning.code` is `no-focus`, `no-e2ee` or `focus-untrusted`.
  - `GroupcallStateParticipant.encrypted` is true once their frame key came over Olm. `stream` is their video's **host track id** (`remote:<mid>`), and `GroupcallState.preview` is our self-view.
  - `groupcall start` and `join` on a Matrix chat answer `{TACKY NOT_BUILT matrixrtc}` in a build without MatrixRTC.
- `library version` returns `{version, protocols[], known[]}`, and `tacky_protocols()` with `TACKY_PROTOCOL_*` bits is new in `embed/tacky.h`. The protocols are `omemo olm otr mtproto matrixrtc`, each a make knob `WITH_<P>` (`protocols.mk`), all on by default. `WITH_MATRIXRTC` follows `WITH_OLM`.
- iOS build (`platforms/ios.mk`), compared with v1.2.7:
  - Each slice now also builds the Rust crates `tacky-otr`, `tacky-mtproto` and `tacky-matrixrtc`.
  - The `maccatalyst` slice is built when `IOS_SDKS` names it, which the merged Makefile does. It needs a third rustup target, `aarch64-apple-ios-macabi`, next to `aarch64-apple-ios` and `aarch64-apple-ios-sim`.
  - The protocols are folded into each slice's `libtacky-<sdk>.a`, so no new linker flags are expected (**unverified** on a Mac).
  - LibreSSL is 4.4.0, as at v1.2.7. ann's Makefile passes no `WITH_*`, so all protocols are on, which is what we want.
- Client options the host app passes (`tacky/xmpp/client/client.tcl`, handed to the host backend's `open`):
  - **`-media-frame-e2ee cryptor`**: the host's stack has LiveKit's frame cryptor. Without it `capabilities.frameCryptor` is 0, and a MatrixRTC call fails with `groupcall <Warning code=no-e2ee>`.
  - **`-media-sfu-caps "multiReceive recvonlyOffer sendonly"`**: what the host's pcs do for an SFU call (one argv string, a Tcl list). Unsaid, all three are 0. matrixrtc does not refuse a call over them today, so this is an honest declaration, not a gate.
- Key ring parameters are fixed by libtacky to what Element Call reads: HKDF, salt `LKFrameEncryptionKey`, per-participant keys (`sharedKey 0`), key ring 256, ratchet window 8, failure tolerance 10, 128-bit keys, no magic bytes. The SIF trailer comes from the SFU's JoinResponse.

### What `matrixrtc.tcl` asks the host (at ce99a393)

Read in `tacky/xmpp/modules/matrixrtc.tcl` (`OnJoined`, `Publish`, `PlayTrack`, `OnVideoChannel`) and `tacky/media/media_host.tcl`.

- **pcs:** two per call, `…/sub` and `…/pub`. Each `createPeer` carries **`sfu subscriber`** or **`sfu publisher`**, and `iceServers` as a list of **URL strings** (`stun:host:port`, `turn:USER:PASS@host:port?transport=udp`, user and password percent-encoded, 64 at most), converted from LiveKit's JoinResponse. A 1:1 or Muji pc has no `sfu` key.
- **publisher**, in this order:
  1. `addTrack pub audio -kind audio -direction sendonly`, then **`attachAudio pub audio`** with the microphone options.
  2. For a video call, `addTrack pub video -kind video -direction sendonly`, then **`attachVideoSender pub video -deviceId …`**, then `setVideoEnabled pub -on 0` if the camera starts off.
  3. `setFrameCryptor pub audio … direction send` (and `video`).
  4. `setLocalDescription pub -type offer`.
- **subscriber:** SFU offers arrive as `setRemoteDescription sub offer` + `setLocalDescription sub answer`, renegotiated whenever someone publishes or unpublishes. For each `track` event the app reports, libtacky sends `setFrameCryptor … direction recv participant <identity>` and then `attachAudio sub remote:<mid>` or `attachVideoReceiver sub remote:<mid>`. A track whose participant is not yet known is held (up to 32, for 10 s).
- `setVideoEnabled pub -on 0|1` (camera), `closePeer` for both pcs at the end, and `setCodecPreference`, which never reaches the host (you choose your own codecs).
- The participant's video: `groupcall <State>` `participants[].stream` is the `remote:<mid>` handle of their video track, so the app maps track → participant directly.

**Coming next in integ/1.3** (lane L13: not on the forge on 2026-11-11, use it **if present at your pin**; check with `git -C tacky log --oneline | grep -i 'lane L13'` or the schema):
- `groupcall <AudioLevels> -jid -self -levels {nick jid level}`, at most four a second: a speaking indicator. In a MatrixRTC call it comes from LiveKit's SpeakersChanged, with nothing for the host to do. The host *may* report `audioLevel {local remote}` pc events through `media host_event` (used for Muji legs). That is optional, so skip it.
- `GroupcallStateParticipant.audio_muted` and `video_muted`: show a mute mark on the tile.
- The camera turned on mid-call in a call joined without video: the host backend does not renegotiate there, so libtacky answers with a warning. Show it as the existing warning notice, and do not build renegotiation for it (R6).

### LiveKitWebRTC (what replaces stasel)

- Package: `https://github.com/livekit/webrtc-xcframework`, product **`LiveKitWebRTC`**, MIT (packaging). The library is the webrtc-sdk fork, BSD-3 with Apache-2.0 on LiveKit's files. Latest **150.7871.06** (2026-11-10) = **M150**. The zip is about 687 MB (all platforms + dSYMs). Slices: see "The Mac".
- Prefixes, read from the 150.7871.06 headers (`RTCMacros.h`: `RTC_OBJC_TYPE_PREFIX LK`, `RTC_CONSTANT_TYPE_PREFIX kLK`):
  - classes and protocols: `LKRTCPeerConnectionFactory`, `LKRTCPeerConnection`, `LKRTCAudioSession`, `LKRTCMTLVideoView`, `LKRTCFrameCryptor`, …
  - **enums too**: `LKRTCSdpType`, `LKRTCFrameCryptorState`, `LKRTCKeyDerivationAlgorithm`, … Their Swift cases keep their short names (`.offer`, `.HKDF`, `.aesGcm`); let the compiler confirm.
  - **constants**: `kLKRTCMediaConstraintsValueTrue`, `kLKRTCMediaConstraintsOfferToReceiveAudio`, …
  - **C functions**: `LKRTCInitializeSSL()`, `LKRTCCleanupSSL()`.
- Frame E2EE API (headers `RTCFrameCryptor.h`, `RTCFrameCryptorKeyProvider.h` of 150.7871.06):
  - Cryptor initialisers: `initWithFactory:rtpSender:participantId:algorithm:keyProvider:` and the same with `rtpReceiver:`. Algorithm: `AesGcm` only. They are nullable.
  - Cryptor properties: `enabled`, `keyIndex` (int), `participantId` (readonly), `delegate` (weak). The delegate method is `frameCryptor:didStateChangeWithParticipantId:withState:`.
  - States: `New Ok EncryptionFailed DecryptionFailed MissingKey KeyRatcheted InternalError`.
  - Key provider initialisers: `initWithRatchetSalt:ratchetWindowSize:sharedKeyMode:uncryptedMagicBytes:`, plus longer ones adding `failureTolerance:keyRingSize:`, then `discardFrameWhenCryptorNotReady:`, then `keyDerivationAlgorithm:`, then `keySize:` (bits, default 128). **Use the one ending in `keyDerivationAlgorithm:`** (keys stay 128-bit).
  - Key provider methods: `setKey:withIndex:forParticipant:`, `ratchetKey:withIndex:`, `exportKey:withIndex:`, `setSifTrailer:` and the shared-key variants (not used).
- **Interop traps:**
  - The native defaults are PBKDF2 and key ring 16. With them, nothing decrypts against Element Call. Always pass **HKDF** and **keyRingSize 256**.
  - Pass the salt as UTF-8 bytes of `LKFrameEncryptionKey`, and `sharedKeyMode: false`.
  - Do not negotiate **AV1** with E2EE: LiveKit JS refuses it. VP8 should come first.
  - Leave the packet trailer off. It is JS-only.

---

## Phase 0: preconditions on the Mac

1. Tools, as in the app's README:
   - Xcode 16.1 or later with an iOS simulator runtime, and `xcode-select -p` pointing at it.
   - `brew install make cmake ninja xcodegen swiftlint`. GNU make is `gmake`, because macOS's own make 3.81 is too old.
   - rustup with `rustup target add aarch64-apple-ios aarch64-apple-ios-sim aarch64-apple-ios-macabi` (the last one for the Catalyst slice).
   - Network for the first build: Tcl, tcllib and LibreSSL tarballs, SwiftPM, and later the 687 MB LiveKitWebRTC zip.
   - No Tcl is needed. A `tclsh9.0` on PATH is used if present, otherwise built under `build/backend/host`.
2. `git clone --recurse-submodules ssh://git@dev.another.im:3022/another-im/anotherim-swift.git`,
   then `git fetch --all` and `git checkout -b feat/libtacky-13 origin/experimental/ann`.
   Check that the tip is 6312b68 or a descendant, and that `git ls-tree HEAD tacky` shows 49b4c635.
   If the forge has a branch `plan/matrixrtc-1.3`, it is ann plus this file only, and you may branch from it instead.
3. A baseline build on ann, **before changing anything**: `gmake backend app-ios test`.
   ann has no Catalyst build yet, so the iOS baseline is the whole baseline.
   If the baseline is already red, stop and report it. Do not fix unrelated breakage without asking.
4. Signing is the user's: `project.yml` has `DEVELOPMENT_TEAM: K78H7BT98L`.
   - Simulator and Catalyst builds run unsigned (`BUILD_SIGNING=CODE_SIGNING_ALLOWED=NO`), tests ad hoc (`TEST_SIGNING`).
   - For a physical device, `gmake run-device DEVICE_ID=<UDID>` (automatic signing, `-allowProvisioningUpdates`).
   - Ask the user to plug in a device and trust it. Do not create certificates or profiles.
   - Touch entitlements only as "Permissions and entitlements" in "The Mac" says.
5. Expect the backend build to take long: LibreSSL, Tcl, and seven Rust crates (core, crypto, omemo, olm, otr, mtproto, matrixrtc) × 3 slices once Catalyst is in.
   Use `JOBS=$(sysctl -n hw.ncpu)`.

---

## Phase 1: catch the app up to libtacky 1.3 (`feat/libtacky-13`)

1. Re-pin:
   - `git -C tacky fetch origin --tags`, then `git -C tacky checkout <v1.3.0 or the integ/1.3 hash>`.
   - `git -C tacky submodule update --init` for its own third-party pin. The iOS build does not read it, but keep the tree consistent.
   - `git add tacky`.
   - Check that the pin carries the maccatalyst slice: `grep -q aarch64-apple-ios-macabi tacky/platforms/ios.mk`. **If it does not, stop and report** (see "The Mac").
2. Regenerate the bindings from inside the submodule:
   `cd tacky && python3 tools/api/api.py gen --swift ../AnotherIM/Tacky/Generated/TackyWire.swift && cd ..`.
   `gen` also writes `tacky/core/methods.tcl`. If `git -C tacky status` shows anything, restore it (R1).
   The diff should be additions only (new types, fields and builders) plus doc comments.
3. Compile. The schema delta is additive, so **expect no hand-written breakage**. If something does break, fix the call site, never the generated file. Delete nothing the app does not call.
4. Behaviour to know about, but not to build features for (R6):
   - `file_never_plain` is on by default (since 1.2.9), so every upload is encrypted. A plain-only recipient path fails with words that libtacky gives.
   - `message <EditRefused>`, `muc <Left failed=…>` and `groupcall` events with `kind` arrive. Make sure unknown events and unknown fields are ignored, not fatal (`XMPPEvent` falls through today; `GroupCallEvent.from` returns nil for unknown names).
5. `TACKY_VERSION`, the About footer: the build step stamps `git describe` of `tacky/` and needs no change.
6. Green on iOS: `gmake backend app-ios test`, then commit the re-pin. Write one paragraph naming the libtacky hash, the regenerated wire, any fixes, and what ran. There is no Catalyst build to keep green yet (R3's exception).
7. **Merge the Catalyst app:** `git merge --no-ff origin/experimental/catalyst` into `feat/libtacky-13`. Do not rebase the catalyst branch, and do not cherry-pick it in pieces. See "Merging experimental/catalyst" below for how to settle the conflicts.
8. Green on both: `gmake backend app-ios app-catalyst test`, with all three slices in the xcframework. Then a manual smoke on the simulator **and on the Mac (Catalyst)**: log in, send, receive, and a 1:1 audio call against a second client. Do not package anything (R5).
9. Commit the merge. Write one paragraph that names the catalyst tip (7032da7), says how each conflict area was settled, lists what was dropped as a duplicate of ann's work, and says what ran.

### Merging `experimental/catalyst`

The survey (`git diff --name-status` from the merge base f74f670e, read on
2026-11-11):

- **catalyst's 8 commits touch 133 files**: 53 added, 79 modified and 1 renamed (`MainTabsScreen` → `Mobile/MobileTabsScreen`).
- **ann touches 229 files** since the same base.
- **71 files are touched by both.** Expect conflicts in most of them.
- The added files mostly merge cleanly: `AnotherIM/Desktop/` (8), `AnotherIM/Mobile/` (4), `Screens/Main/AppLayout.swift`, `App/MacWindowChrome.swift`, `App/AppPushRegistrar.swift`, `App/Calls/InAppCallController.swift`, the `desk*` colour sets, `logoMark`, and 14 test files.
- The files both sides changed most (ann's side, lines added/removed):
  - `Tacky/Generated/TackyWire.swift` (+11842/−3907)
  - `App/AppEnvironment.swift` (+781/−83)
  - `Screens/Chat/ChatViewModel.swift` (+584/−72)
  - `Screens/ChatsList/ChatsListViewModel.swift` (+530/−77)
  - `Screens/Chat/ScrollEngine.swift` (+440/−578)
  - `Screens/ChatsList/ChatListRow.swift`, `Screens/Contacts/ContactInfoScreen.swift`, `Screens/Chat/ChatScreen.swift`, `Screens/Rooms/RoomMembersScreen.swift`, `Tacky/TackyAPI.swift`
  - also `AppDelegate`, `AppPushConfiguration`, `CallsModel`, `SharedStyle`, `SharedTopBar`, `WelcomeScreen`, `RegistrationScreen`, the notification service, `Makefile`, `project.yml` and `README.md`.
- **Both branches built the same features, separately.** catalyst built a sign-in screen, pinned messages, pinned chats, a presence line, the composer's Return and paste, a Signal-like chat look and reply bubbles. ann rebuilt most of these a month later: aef4c2d sign-in, 445c309 pins and multi-select, 6312b68 pinned chats, 4d7a9a4 presence, 11c0ee8/8b96a49 composer, 05c4ba8 Signal measure.

How to settle the conflicts, area by area:

1. **`tacky`** (submodule): keep ours, the 1.3 pin from step 1. Never catalyst's fc0bf407.
2. **`TackyWire.swift`**: never hand-merge it. Take ours, re-run `api.py gen` against the pin, and restore `tacky/` (R1).
3. **`Makefile`**: ann's file, plus catalyst's three additions: `maccatalyst` in `IOS_SDKS`, `CATALYST_DESTINATION`, and the `app-catalyst` target with its `.PHONY` entry. Keep ann's other targets (`app-sim`, `run-sim`, `app-device`, `run-device`, `ui-test`) as they are. Leave `app-macos` alone, apart from its comment: ann's says the backend builds no Catalyst slice, which is no longer true.
4. **`project.yml`**: ann's file, plus catalyst's Catalyst settings as listed in "The Mac" (`SUPPORTS_MACCATALYST` on both targets, `TARGETED_DEVICE_FAMILY "1,2"`, `DERIVE_MACCATALYST_PRODUCT_BUNDLE_IDENTIFIER: false`, the `[sdk=macosx*]` entitlements, the iPad orientations, `remote-notification`). Keep ann's own changes, such as `ENABLE_USER_SCRIPT_SANDBOXING: NO`. Run `gmake project` afterwards. Create the Catalyst entitlement files as "The Mac" says.
5. **A feature both sides built: ann's version wins.** ann is the user's current line and a month newer. Drop catalyst's duplicate code and its tests when nothing calls them any more. Keep whatever the Mac needs to run ann's version, such as a `#if targetEnvironment(macCatalyst)` branch or `Platform.web` sizing.
6. **Mac-only pieces from catalyst come in**: `MacWindowChrome`, `AppLayout` with `Desktop/` and `Mobile/`, `InAppCallController`, and the Mac push path in `AppPushRegistrar` (`apushCalls: also`, no PushKit). Hook them into ann's screens wherever catalyst hooked them into its own. Where ann restyled a screen that a Desktop view hands over to (ChatHeader, ChatsListTopBar, ChatListRowStyle), ann's look stays on the phone and the Desktop view adapts to it.
7. **Push and calls** (`AppDelegate`, `AppPushConfiguration`, `AppEnvironment`, `CallsModel`, the notification service): on iOS, ann's behaviour stays exactly as it is. On the Mac, catalyst's path is added, behind `targetEnvironment(macCatalyst)` where the two differ.
8. **The fixes for Mac hangs** (472d2f1 and 3073364: the top bar's width, and the reveal-scroll feedback loop): keep them in ann's versions of those views if ann still has the same structure. If ann rewrote the view, check on the Mac that it does not hang.
9. **Tests**: both sides' tests stay and pass, except catalyst's tests of code dropped under rule 5.
10. **When the rules above do not decide a conflict** (two product behaviours, and neither branch's choice is clearly a duplicate), stop and ask the user, naming both sides. Do not pick one yourself (R6).
---

## Phase 2: replace stasel/WebRTC with LiveKitWebRTC (`feat/matrixrtc-ios`)

Branch `feat/matrixrtc-ios` off `feat/libtacky-13`.

1. `project.yml`: delete package `WebRTC` (stasel) and add
   ```yaml
   LiveKitWebRTC:
     url: https://github.com/livekit/webrtc-xcframework.git
     exactVersion: 150.7871.06   # or the newest 150.x/151.x on the day; pin exact
   ```
   In every target that listed `- package: WebRTC`, use `- package: LiveKitWebRTC` with
   `product: LiveKitWebRTC`. Then `gmake project`.
   **Do not ship both frameworks.** Two copies of libwebrtc would each drive the audio session.
   The Catalyst build must link the package's `ios-arm64_x86_64-maccatalyst` slice. Check it with
   `vtool -show-build` (see "The Mac").
2. Swift changes:
   - `@preconcurrency import WebRTC` becomes `@preconcurrency import LiveKitWebRTC`.
   - Rename every WebRTC symbol listed under "The Swift app on ann" with the `LK` prefix: classes, protocols, **enums** (`LKRTCSdpType` …), **constants** (`kLKRTCMediaConstraints…`) and `LKRTCInitializeSSL()`.
   - **Keep** the app's own `RTCVideoTrackBox`, `RTCReceiverBox` and `RTCTransceiverBox`. Rename them to `WebRTC…Box` only if a name now clashes.
   - `RTCPeerConnectionState` also appears in the generated `TackyWire.swift` as a **doc word**, not a type. Leave it.
3. M140 → M150 is an upgrade of ten milestones. Re-test what used to work:
   - CallKit activation through `audioSessionDidActivate` with `useManualAudio` (iOS)
   - on the Mac, `InAppCallController`'s manual activation of the audio session, with `useManualAudio`
   - the speaker override
   - camera capture and switch (on the Mac, the built-in camera)
   - renegotiation and the ICE restart (`restartIce`)
   - the `statistics` keys used for the ICE path log (`selectedCandidatePairId` …)
4. Licence: add LiveKitWebRTC (MIT) and the webrtc-sdk notices (BSD-3, Apache-2.0) wherever the
   README or COPYING lists third parties. Remove stasel's entry.
5. Green: `gmake app-ios app-catalyst test`. Then a manual 1:1 audio call and video call against anotherim-js or
   Conversations, both directions: on the iPhone with a CallKit answer from the lock screen, and on the Mac
   (Catalyst) with `InAppCallController`'s Answer.
   Make this a separate commit before Phase 3.

---

## Phase 3: SFU-ready host media + frame E2EE (cryptor mode)

### 3a. Make the wrapper carry an SFU call (needed before E2EE means anything)

**Telling an SFU pc from a 1:1 pc:** `createPeer`'s `sfu` argument (`publisher` or `subscriber`; absent on 1:1 and Muji pcs). Store it on the `Peer`. Every row below applies only to a pc with `sfu`, and 1:1 pcs keep today's behaviour exactly.

| Need | Change in `WebRTCWrapper` |
|---|---|
| publisher: our tracks are `sendonly` | Keep `addTrack`'s direction. Do **not** pass `OfferToReceiveAudio/Video` on an SFU publisher; in Unified Plan libwebrtc turns them into recv directions. Pass empty constraints there. `attachAudio pub audio` and `attachVideoSender pub video` put the mic and camera on our sendonly transceivers **without** changing their direction to `sendRecv`. |
| subscriber: N recvonly audio + N recvonly video m-lines, renegotiated | `setRemoteDescription(offer)` must not flip transceivers to `sendRecv` on a subscriber. Report **every** new remote transceiver as `track {track remote:<mid>, kind, mid}` exactly once, across renegotiations as well. |
| `attachAudio` on a **remote** handle (`remote:<mid>`) | This means "play this track": enable the receiver's `LKRTCAudioTrack`. Never put the microphone on it, and never change its direction. Only a handle that came from `addTrack` gets the mic. |
| many remote videos | Replace the single `.remote` slot with a renderer per `(pc, track)`, keyed by the track handle. Keep `.remote` for the 1:1 call so its UI is unchanged. Remove an entry on `closePeer` and on receiver removal. |
| codecs | On every SFU transceiver, `setCodecPreferences` with **VP8** first (then VP9, H.264), **no AV1**, and Opus first for audio. Leave 1:1 pcs alone unless the user answers Q2. |
| ICE | `iceServers` are URL strings already; `ICEServerSpec` parses them. Add a test with a percent-encoded TURN user and password from a LiveKit-like list. |

In `CallsModel`, the "createPeer → state connecting" shortcut must not fire for a pc with `sfu`
(add `args["sfu"].stringValue.isEmpty` to its condition).

At the end of 3a, `TackyConfiguration.arguments`: after `"-media-ice-restart", "1"`, add
`"-media-sfu-caps", "multiReceive recvonlyOffer sendonly"`. Declare only what the wrapper now does.

### 3b. The frame E2EE ops

1. `TackyConfiguration.arguments`: add `"-media-frame-e2ee", "cryptor"`.
   Do not announce `transform`: the LiveKit fork has no generic frame transformer.
2. `XMPP/Types/Calls.swift` `MediaHostCommand`: add accessors `sfu ring participant index key
   (base64) mid direction enabled trailer keyDerivation ratchetSalt ratchetWindowSize
   failureTolerance keyRingSize sharedKey`.
3. Wrap the LiveKitWebRTC crypto behind a small protocol, `FrameCryptoBackend`, so tests can fake it.
   `WebRTCWrapper.handle` gains these ops. All of them are fire and forget, and success sends nothing back.

| op | args | do |
|---|---|---|
| `openKeyRing` | `ring keyDerivation ratchetSalt ratchetWindowSize failureTolerance keyRingSize sharedKey` | `LKRTCFrameCryptorKeyProvider(ratchetSalt: Data(ratchetSalt.utf8), ratchetWindowSize: Int32, sharedKeyMode: false, uncryptedMagicBytes: nil, failureTolerance: Int32, keyRingSize: Int32, discardFrameWhenCryptorNotReady: **true**, keyDerivationAlgorithm: .HKDF)`. Store it as `rings[ring]`. Refuse anything but `HKDF` and `sharedKey 0` with `error op openKeyRing fatal 0`. |
| `setFrameKey` | `ring participant index key` | `provider.setKey(Data(base64Encoded: key)!, with: Int32(index), forParticipant: participant)`. The key is 32 bytes of material. |
| `setFrameKeyIndex` | `ring participant index` | Every **send** cryptor in `ring` whose participant is `participant` gets `keyIndex = Int32(index)`. Remember the index per (ring, participant), because a cryptor made later starts at it. |
| `ratchetFrameKey` | `ring participant index` | `provider.ratchetKey(participant, with: Int32(index))` (ignore the returned key). |
| `setSifTrailer` | `ring trailer` | `provider.setSifTrailer(Data(base64Encoded: trailer)!)` |
| `closeKeyRing` | `ring` | Set `enabled = false` on its cryptors, drop them, and drop the provider. The keys go with it. |
| `setFrameCryptor` | `pc track mid direction ring participant enabled` | `send`: the sender of `peer.transceivers[track]` (our `addTrack` handle). `recv`: the receiver of the transceiver whose `mid` is `mid` (the `remote:<mid>` we reported). Create `LKRTCFrameCryptor(factory:rtpSender:/rtpReceiver:participantId:algorithm: .aesGcm, keyProvider:)` **once per (pc, track)**. A second command for the same track replaces participant and enabled, recreating the cryptor if the participant changed. Set `keyIndex` from the remembered index, and `enabled = (enabled == 1)`. A nil cryptor or an unknown ring or track is `error op setFrameCryptor fatal 0`. Drop the cryptors on `closePeer` and `close`. |
| `setFrameTransform` | `pc fn ctx` | Unsupported: ignore it. It is never sent while we announce `cryptor` only. |

4. **Frames before a key are dropped (R9, decided).** No plaintext media leaves or is shown in an encrypted call:
   - `discardFrameWhenCryptorNotReady: true` on every key provider.
   - On an **SFU publisher**, keep the sender's track disabled (`isEnabled = false` on the mic and camera tracks) until that track's send cryptor exists **and** its ring holds a key for our participant at the cryptor's index. Only then honour mute and `setVideoEnabled`. The cryptor must exist before the first frame; a frame that would go out without one is never sent.
   - On the **subscriber**, a receiver whose cryptor reports `missingKey` or `decryptionFailed` renders nothing (no last frame, no plaintext). Its tile shows "Waiting for keys" until the state turns `ok`.
   - The contract's "enabled 0 passes frames through" applies to libtacky's `unbind` only. With discard on, a disabled cryptor may drop frames instead; that is the required side. Note in the report what you observed.
5. State back: the cryptor delegate (keep a map cryptor → (pc, track)) emits
   `Event.host(pc:, type: "frameCryptorState", fields: ["track": track, "participant": participantId, "state": s])`.
   `s` must be exactly one of `new ok encryptionFailed decryptionFailed missingKey keyRatcheted internalError`,
   because any other word is rejected by libtacky. Emit **on change only**, not per frame.
   The delegate fires on a WebRTC thread, so hop into the actor. Also publish the state per participant to `CallsModel` for the UI.
6. Lifetimes: the provider must outlive its cryptors, and the cryptors must be released before their pc closes.
   Order in `closePeer`: disable cryptors, nil them, then stop capture and close the pc.

What libtacky does with all this: it opens one ring per call (`e2ee:<chat jid>`), sets our key
and the members' keys as they arrive over Olm, moves our send index 5 s after
announcing a new key, ratchets, and closes the ring on leave. A participant going
`decryptionFailed` or `missingKey` makes libtacky resend our key to that device.
The app keeps no key policy of its own.

### 3c. Unit tests (AnotherIMTests)

- `FrameCryptoBackend` fake: each op produces the right provider and cryptor calls. Check the HKDF, ring-256 and
  **discard = true** arguments in particular, the per-participant index memory, replace-on-second
  `setFrameCryptor`, and the cleanup on `closePeer` and `closeKeyRing`.
- The state-mapping table: all seven states, no duplicates on repeat.
- **No frame before a key (R9):** with the fake, a publisher's tracks stay disabled after `attachAudio`/`attachVideoSender` until `setFrameCryptor send` and a `setFrameKey` for our participant at that index; mute and camera-off still win afterwards; `closeKeyRing` disables them again.
- SFU behaviour (3a), using `createPeer … sfu publisher|subscriber`:
  - `attachAudio remote:<mid>` never touches the mic.
  - a remote offer on the subscriber keeps recvonly lines.
  - a publisher offer with sendonly tracks has no recv lines (inspect the SDP).
  - N remote videos give N renderers.
  - a pc without `sfu` behaves as before (the existing 1:1 behaviour, unchanged).
- **Loopback E2EE.** ann has no wrapper loopback test, so write one: two `WebRTCWrapper` actors in one test,
  relaying each other's `localDescription` and `iceCandidate` events as host commands (host-only candidates
  suffice on one machine), with real LiveKitWebRTC.
  - Both sides open a ring and set keys for A and B. A sends video from a synthetic capturer that pushes frames
    into the video source, because the simulator has no camera.
  - Expect `ok` on B's receiver.
  - With a wrong key on B: `decryptionFailed`, and B renders no frame.
  - With no key for A on B: `missingKey` and no rendered frame, then `ok` once `setFrameKey` arrives.
  - With no key on A's side: A's sender sends no media (B's receiver sees no frames at all, not plain ones).
  - If the simulator cannot run this loopback, mark it device-only (skip on the simulator) and run it on the device or the Mac.

---

## Phase 4: MatrixRTC in the UI

The group-call UI is **reused**. A MatrixRTC call, 1:1 included, is a group call
to the app, as in Element X. ann's `GroupCallScreen` is a participant list without
video tiles; this phase gives it tiles for `kind == matrixrtc` only.

1. Events: `GroupCallEvent.from` reads `kind`, `focus` and `code`. Add `kind` to
   `.joined`, `.started`, `.changed` and `.invited`. Extend `.warning(room:reason:)` with `code`,
   and add `.state(…)` (the `State` snapshot, decoded through `TackyTypes.GroupcallStateEvent`).
   For MatrixRTC calls the screen takes participants, `encrypted`, `stream` and `preview` from `State`;
   for Muji it keeps what it reads today.
2. Call button on a Matrix chat (room **or** DM): show it when `ChatEntry.matrix` is
   present **and** `library version`'s `protocols` contains `matrixrtc`. Ask once per
   session and cache it.
   - The button calls `groupcall start -chat <jid> ?-video?`, the same API as a room's group call (`RoomViewModel.startCall`). `ChatViewModel.canCall` (1:1 Jingle) stays false for a Matrix DM; the header shows the group-call button instead.
   - A `{TACKY NOT_BUILT matrixrtc}` error shows the "not available" line.
3. Ringing: `groupcall <Invited kind=matrixrtc>` rings with the existing group-call ring path,
   and `join -jid … -chat …` answers it. CallKit is not used for group calls today, so keep that.
4. Call screen (`GroupCallScreen`) for `kind == matrixrtc`:
   - a participant grid: each tile's video is the per-track renderer (3a) of the participant's `stream` (`remote:<mid>`), and our own tile is the publisher's local track (`preview`).
   - a tile whose participant is not `encrypted`, or whose frame state is not `ok`, shows **"Waiting for keys"** instead of video (R9). `decryptionFailed` shows "Can't decrypt". `ok` with `encrypted` shows the shield "Encrypted".
   - if our own send cryptor is not `ok` yet, the status line says "Waiting for keys".
   - the call's server in the info area, from `focus.url` (host only).
   - no per-peer "connecting to" legs, which are mesh-only.
   - if your pin has L13: a mute mark from `audio_muted`/`video_muted`, and a speaking ring from `<AudioLevels>`.
5. Warnings by `code` show as the existing notice or toast.

Strings (R7). Add them to `AnotherIM/Resources/Strings/Localizable.xcstrings`, **in English only**.
The app's i18n is separate work, outside this plan:

| key idea | en |
|---|---|
| no-e2ee | This device can't encrypt this call. |
| no-focus | No call server for this chat. |
| focus-untrusted | The call's server isn't trusted. |
| not built | Calls aren't available in this build. |
| server line | Server: %@ |
| shield ok | Encrypted |
| waiting | Waiting for keys |
| failed | Can't decrypt |

Reuse the existing strings for Call, Join, Leave, mute, camera and the like. Do not add new ones for them.

Tests (AnotherIMTests): the Matrix call-button gating (matrix + protocol present / absent), the kind
routing in `GroupCallEvent.from`, the `State` → tile mapping (`stream` → renderer, `preview`), and
the tile states (not encrypted / missingKey → "Waiting for keys", decryptionFailed, ok).

---

## Phase 5: testing on the Mac, and the report

1. Automated: `gmake test`, `gmake app-ios app-catalyst`, and `swiftlint lint` clean. Both builds should print no warnings, as the catalyst branch left them.
2. **The test server is our own sandbox.** The coordinator runs it on the LAN, and its details come in a separate
   file, **`SANDBOX.md`**, handed to you with this plan (not in this repository). Before any manual test:
   - read `SANDBOX.md` in full;
   - install its CA and trust it: on the Mac in the System keychain, on the iPhone as a profile with full trust (Settings → General → About → Certificate Trust Settings), and in the simulator (`xcrun simctl keychain booted add-root-cert <ca.pem>`);
   - add its hosts entries on the Mac (`/etc/hosts`; the simulator uses the Mac's). An iPhone cannot take a hosts file: use what `SANDBOX.md` says for devices (its DNS or Wi-Fi), and if it says nothing, test the device rows on the simulator and the Mac only and report that;
   - use its accounts (XMPP accounts for the app, Matrix accounts for Element), and nothing else;
   - test against **Element Web and Element Call served by the sandbox**, at the URLs `SANDBOX.md` gives, in a browser on the Mac.
   If `SANDBOX.md` is missing, or the sandbox does not answer, stop before the manual matrix and ask.
3. Devices: the Mac app (Mac Catalyst, `Debug-maccatalyst/AnotherIM.app`), the simulator, and the user's iPhone if available. The simulator has no camera.

| Check | Expect |
|---|---|
| DM call app → Element Web/Call, then Element → app (ringing via `Invited`), on the iPhone (or simulator) **and** on the Mac (Catalyst) | Audio both ways, then video both ways. Your shield is Encrypted on both sides, and Element shows the call as encrypted. |
| Room call with 3 (app + 2 Element) | Every remote video renders on the right tile, and each participant's shield goes Encrypted. One leaves: the others keep media with no gap (key rotation). One joins late: they get keys and see us. |
| **No key, no media (R9)** | Join while a member's key is withheld (`SANDBOX.md` may give a way; otherwise block that Element device with `matrix trust … blocked`): their tile shows "Waiting for keys" and never a plain frame. Element shows us as undecryptable, not as plain video. |
| Late key | `missingKey`, then `ok` once their key arrives (watch the `frameCryptorState` log). |
| Plaintext leak check | With the debug log on, confirm that each send cryptor existed and had a key before its track was enabled. If the sandbox lets you inspect the SFU-side stream, frames must not be plain VP8. |
| Camera off/on, mute, speaker, lock the phone during a call, a network switch | No crash, media resumes, and the camera's frames are still encrypted after toggling. |
| Catalyst: build | `gmake app-catalyst` is warning-free, and the xcframework and LiveKitWebRTC slices linked are `maccatalyst` (`vtool -show-build`). |
| Catalyst: permissions | The camera and microphone prompts appear once and are honoured. The built-in camera works. The Catalyst entitlement files carry `com.apple.security.device.camera`, `com.apple.security.device.audio-input` and `com.apple.security.network.client` (check with `codesign -d --entitlements - ` on an ad-hoc signed build). |
| Catalyst: room call with 3 | As the room call row, with the app on the Mac: tiles, shields, the leave and the late join. |
| Catalyst: incoming calls | A 1:1 call and a MatrixRTC `Invited` ring in the running app (`InAppCallController`'s ringtone and Answer). Audio routes to the Mac's output, and nothing involves CallKit. |
| Catalyst: window | The desktop layout (`AppLayout`) at 720 pt and wider, the mobile layout below that. No hang and no 100% CPU while the call screen is open or the window is resized. |
| 1:1 Jingle call (regression) | As in Phase 2, on the iPhone and on the Mac (Catalyst). |

4. Report to the user (in chat, not as a file in the repo):
   - both branch names with their tip hashes, and whether they are pushed (feature branches only)
   - the libtacky hash pinned, and whether it had L13 (it carries the maccatalyst slice, or you stopped)
   - how the catalyst merge was settled: the conflict areas, what was dropped as a duplicate of ann's work, and any questions you stopped on
   - what ran: tests, the manual matrix above with pass/fail per row, and devices with OS versions (iOS, macOS)
   - issue texts for anything libtacky got wrong, ready to paste, and the open questions
   - nothing merged into ann, catalyst or master, nothing uploaded

---

## libtacky: what 1.3 now gives you (use these)

The gaps an earlier draft of this plan listed are fixed in integ/1.3 (ce99a393). Rely on them; do not work around their absence.

| # | Was | Now (ce99a393) | Use it |
|---|---|---|---|
| G1 | The publisher was never given mic or camera. | `Publish` sends `attachAudio pub audio` and, for video, `attachVideoSender pub video` (+ `setVideoEnabled -on 0` when the camera starts off), as 1:1 calls do. | Handle them on the sendonly transceivers without changing direction (3a). Do not auto-attach on `addTrack`. |
| G2 | `participants[].stream` was always empty. | `stream` is the participant's video **host track id** (`remote:<mid>`), and `GroupcallState.preview` is our self-view. | Map tiles by `stream` (Phase 4). |
| G3 | ICE servers arrived as LiveKit dicts. | `IceUrls` sends URL strings, TURN credentials percent-encoded in the URL, 64 at most. | `ICEServerSpec` already parses them; add a test (3a). |
| G4 | `createPeer` had no SFU hint. | `createPeer … sfu publisher|subscriber`; absent on 1:1 and Muji pcs. | Switch SFU behaviour on it (3a). No inference. |
| G5 | The host declared no SFU capabilities. | `-media-sfu-caps "multiReceive recvonlyOffer sendonly"` sets `multiReceive`, `recvonlyOffer` and `sendonly` in the host's capabilities. | Pass it once 3a is done (3a). |

If something in this table does not hold at your pin, write an issue text for it (R1).

---

## Risks

1. **ann moves.** It is an active branch. Rebase onto its tip before Phase 5 if it moved, and keep the rebase in the report.
2. **LiveKitWebRTC size and milestone.** The download is about 687 MB, and M150 is ten milestones above M140. Audio-session regressions with CallKit are the likeliest.
3. **The Catalyst merge and the Mac's call path.** The merge joins 8 old commits with 162 newer ones, and 71 files are touched by both. Nobody has run `InAppCallController` on a real Mac. Follow the conflict rules in Phase 1, and stop on what they do not decide. If the Mac's call path needs work this plan does not cover, report it instead of building it.
4. **Spec churn on Element's side** (MatrixRTC membership formats, `m.rtc.encryption_key` vs `io.element.call.encryption_keys`). These are libtacky's, but they show up here as "no key" in interop.
5. **SFU publish rights.** A SFU may grant `canPublish: false` to our users, which gives one-way media. That is not an app bug. Note it if it happens.
6. **Dropping frames before a key** (R9) makes a slow key exchange visible as a black tile. That is intended; report how long "Waiting for keys" lasted in the interop rows.
7. **No rig for iOS.** Interop is checked only by hand against the sandbox, before libtacky tags 1.3.0.

## Open questions (put the answers in the report, or ask the user)

- Q1: Closed (the user, 2026-11-11): the Mac app is Mac Catalyst. `experimental/catalyst` is merged in Phase 1, on libtacky 1.3's maccatalyst slice.
- Q2: Should the 1:1 Jingle pcs also get the VP8-first and no-AV1 codec order, or only SFU pcs?
- Q3: Push the feature branches to the forge for review? Default: push them, and leave them unmerged.
- Q4: Closed (the user, 2026-11-11): the MatrixRTC strings are English only. The Swift app adds its own i18n separately, outside this plan (R7).

---

## Summary (10 lines)

1. Base is origin/experimental/ann (6312b68, libtacky v1.2.7, stasel M140); branches feat/libtacky-13, then feat/matrixrtc-ios; never commit to ann, catalyst or master.
2. The Mac app is Mac Catalyst (gmake app-catalyst); every phase keeps app-ios and app-catalyst green; Catalyst entitlements carry camera, audio-input and network.client.
3. Phase 1: re-pin tacky/ to v1.3.0 or the forge integ/1.3 tip after its maccatalyst merge (stop if the slice is missing), regenerate TackyWire.swift (additive delta), then merge origin/experimental/catalyst: ann wins on duplicated features, catalyst brings the Mac pieces.
4. The iOS build adds the otr, mtproto and matrixrtc crates per slice, plus a maccatalyst slice (rustup aarch64-apple-ios-macabi); build with gmake backend app-ios app-catalyst test.
5. Phase 2: replace stasel/WebRTC with LiveKitWebRTC 150.x (LK prefix on classes, enums, constants and C functions; Catalyst links its maccatalyst slice), keep the app's own *Box types, re-test 1:1 calls on iPhone (CallKit) and Mac (InAppCallController).
6. Phase 3a: SFU pcs are named by createPeer's sfu argument: sendonly publisher with mic and camera attached, recvonly subscriber, attachAudio on remote = play, a renderer per track, VP8 first and no AV1, then pass -media-sfu-caps.
7. Phase 3b: openKeyRing … setFrameCryptor on LKRTCFrameCryptor with HKDF, ring 256 and discardFrameWhenCryptorNotReady true; pass -media-frame-e2ee cryptor; no plaintext media ever, tracks stay disabled until keyed.
8. Phase 4: the Matrix chat call button goes through groupcall start (gated on library version matrixrtc); GroupCallScreen gets tiles by participants[].stream, a shield, and "Waiting for keys".
9. Phase 5: unit tests plus a new two-wrapper loopback, then manual calls against Element Web and Element Call on the coordinator's sandbox (read SANDBOX.md, trust its CA, add its hosts, use its accounts), on iPhone and the Catalyst Mac app, with Catalyst rows of their own.
10. libtacky G1–G5 are fixed in integ/1.3 (use them); L13 (audio levels, mute state, camera on mid-call) only if present at your pin.
