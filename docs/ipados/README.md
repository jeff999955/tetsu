# iPadOS app, plan index

Written 2026-12-04. Owner decisions: PLAN §4 ("Order", "iPadOS frontend", "iPad hardware",
"iPad input", "Input and audio framework") and PLAN Step 5.

Status: **reviewed** (2026-12-04). The owner said go.

The goal: the owner streams from the PS5 on an M-series iPad with a DualSense. The iPad app
reuses the SwiftUI app in `macos/`. New UI design is out of scope.

## Branches

- Plan branch: `plan/ipados`, from `apple-fork`. It is also the base branch of every task.
- Each task makes its own worktree and branch from it:
  ```sh
  git worktree add ../chiaki-ng-<ID> -b ipados/<task> plan/ipados
  cd ../chiaki-ng-<ID> && git submodule update --init --recursive
  ```
- The coordinator merges each task into `plan/ipados`. One PR goes to `apple-fork` at the end.

## 1. Rules of this plan

1. One task = one agent = one file. Read `AGENTS.md` and `docs/PROCESS.md` first.
2. **The macOS app must keep working after every merge.** Its tests keep their counts unless
   a task file says otherwise. The owner can stream on the Mac at any time.
3. `lib/` stays plain C. Change `lib/` only where a task file says so.
4. **No new UI design.** iPad screens reuse the existing SwiftUI views. Fix only what does not
   compile or cannot work on iPadOS (for example a hover-only control).
5. Agents never install on the iPad, never pair, wake or stream. The owner does these.
6. Agents build for the iOS Simulator and for the device without signing
   (`CODE_SIGNING_ALLOWED=NO`). The owner builds the signed app.

## 2. What stays, what is new

| Part | macOS today | iPadOS |
|---|---|---|
| `lib/` (protocol, Takion, FEC, Opus) | Built with Homebrew OpenSSL | Same code. OpenSSL built from source for iOS (CON-602). |
| VideoToolbox decoder | `lib/src/vtdecoder.c` | Same code. |
| Metal renderer | `macos/RenderMetal/` on an NSView | Same code on a UIView. The display HDR query gets an iOS branch. |
| App model, hosts, session, settings | `macos/Sources/{Core,Hosts,Session,SettingsUI}` | Shared. Platform code moves to `Platform/macOS` (CON-604). |
| Controllers | SDL2 | GameController (new, task TSK-604). macOS moves later (wave 3). |
| Sound out and microphone | SDL2 | AVAudioEngine and AVAudioSession (new, task TSK-605). macOS moves later (wave 3). |
| DualSense haptics | PS5 haptic audio to the controller's audio channels (SDL) | Core Haptics through `GCController.haptics`. An approximation (risk RSK-602). |
| Host discovery | UDP broadcast | Unicast to each manual host address (CON-606). Broadcast needs an Apple entitlement. |
| Keyboard and mouse | AppKit events | Not on the iPad (DualSense only). |

## 3. The tasks

| Wave | Task | File | Branch | Owns |
|---|---|---|---|---|
| 0 | **TSK-601: spike, frames on the iPad** | [TSK-601-spike.md](TSK-601-spike.md) | `ipados/spike` | see the task file |
| 1 | **TSK-602: skeleton and contract** | [TSK-602-skeleton.md](TSK-602-skeleton.md) | `ipados/skeleton` | see the task file |
| 2 | **TSK-603: Metal stream view on UIKit** | [TSK-603-stream-view.md](TSK-603-stream-view.md) | `ipados/stream-view` | `macos/Sources/Platform/iOS/Stream/**`, the iOS branch in `macos/RenderMetal/src/**` |
| 2 | **TSK-604: GameController input and feedback** | [TSK-604-gamecontroller.md](TSK-604-gamecontroller.md) | `ipados/gamecontroller` | `macos/Sources/Input/GameController/**`, its tests |
| 2 | **TSK-605: AVAudioEngine sound and microphone** | [TSK-605-avaudio.md](TSK-605-avaudio.md) | `ipados/avaudio` | `macos/Sources/Session/AVAudio/**`, its tests |
| 2 | **TSK-606: iPad app flows** | [TSK-606-app-flows.md](TSK-606-app-flows.md) | `ipados/app-flows` | `macos/Sources/AppPad/**`, `macos/Sources/Platform/iOS/Hosts/**` |
| 3 | **TSK-610: Mac controllers on GameController, DualSense output over raw HID** | [TSK-610-mac-controllers.md](TSK-610-mac-controllers.md) | `ipados/mac-controllers` | see the task file |
| 3 | **TSK-611: Mac sound and microphone on AVAudioEngine, with device choice** | [TSK-611-mac-audio.md](TSK-611-mac-audio.md) | `ipados/mac-audio` | see the task file |
| 3b | **TSK-612: the Mac switches over; SDL2 leaves** | [TSK-612-mac-switch.md](TSK-612-mac-switch.md) | `ipados/mac-switch` | per the task file |
| 3c | [**TSK-613: haptics fixes on both platforms**](TSK-613-haptics.md) | after TSK-612 (owner tested 2026-12-05) | `ipados/haptics-fix` | per the task file |

TSK-601 and TSK-602 run alone, in order. TSK-603, TSK-604, TSK-605 and TSK-606 run in parallel. The coordinator writes their task
files after TSK-602 is merged, from TSK-602's real contract. Wave 3 runs after the owner accepts the iPad.

[CHECKLIST.md](CHECKLIST.md) is the owner's acceptance test (written with the wave 2 files).

## 4. Layout after TSK-602

```
macos/
  CMakeLists.txt            builds ChiakiMac.app on macOS, ChiakiPad.app on iOS (TSK-602)
  RenderMetal/              shared C/Objective-C renderer (TSK-603 adds the iOS branch)
  Bridge/                   shared Clang modules (TSK-602)
  Sources/
    Core/ Hosts/ Session/ SettingsUI/ Input/   shared Swift (ChiakiMacCore)
    Input/GameController/   (TSK-604)
    Session/AVAudio/        (TSK-605)
    Platform/macOS/         macOS-only Swift: NSView stream view, AppKit, SDL backends (TSK-602 moves files here)
    Platform/iOS/           iOS-only Swift (TSK-602 stubs; TSK-603 and TSK-606 fill)
    App/                    @main of ChiakiMac.app
    AppPad/                 @main of ChiakiPad.app (TSK-602 stub; TSK-606 fills)
  Tests/                    shared tests; they run on macOS and in the iOS Simulator (TSK-602)
ipados/
  Info.plist.in             ChiakiPad.app (TSK-602)
scripts/
  build-openssl-ios.sh      (TSK-601)
  build-ipados.sh           (TSK-601 writes it, TSK-602 extends it)
```

The folder name `macos/` stays. A rename (for example to `apple/`) touches every task and
gives nothing now.

## 5. Interface contract

TSK-602 wrote the real names below (2026-12-04, branch `ipados/skeleton`). Wave 2 codes against
this version only. A change to a name here is a contract change: stop and report.

- **CON-601. Build.** `scripts/build-ipados.sh -b build-<name>` configures CMake with the Xcode
  generator, `CMAKE_SYSTEM_NAME=iOS`, `CMAKE_OSX_ARCHITECTURES=arm64`,
  `CMAKE_OSX_DEPLOYMENT_TARGET=27.0`. Option `-s` builds for the Simulator. Without a team it
  builds with `CODE_SIGNING_ALLOWED=NO`. With `CHIAKI_IOS_TEAM=<id>` it builds a signed app.
  `-u <device>` (with `-s`) runs `chiaki-unit` and `chiaki-macos-tests` in that Simulator.
  `scripts/build-macos.sh` is unchanged for the Mac.
  - Root option `CHIAKI_ENABLE_IPADOS_APP` (iOS only, ON) adds `macos/` to the iOS build.
    `CHIAKI_ENABLE_IPADOS_SPIKE` stays ON beside it.
  - `macos/CMakeLists.txt` builds, on both platforms: `CChiakiMetalRender`, `ChiakiMacCore`,
    `chiaki-macos-tests`. Only on macOS: `ChiakiMac` (ChiakiMac.app). Only on iOS: `ChiakiPad`
    (ChiakiPad.app). Every target globs its folders: a new file needs no CMake edit.
  - Outputs: `<dir>/macos/Release-iphoneos/ChiakiPad.app`,
    `<dir>/macos/Release-iphonesimulator/{ChiakiPad.app,chiaki-macos-tests}`.
  - Shaders on iOS: `macos/CMakeLists.txt` compiles `RenderMetal/shaders/*.metal` with the
    iOS SDK into `ChiakiPad.app/metal/chiaki_metal.metallib` (an iOS bundle is flat: no
    `Contents/Resources`).
  - **Renderer stub (TSK-603).** `RenderMetal/src/metal_render.m` does not build for iOS:
    `CAMetalLayer.displaySyncEnabled` is macOS only, and the Simulator SDK has no MetalFX.
    While `macos/Sources/Platform/iOS/Stream/RenderStub/chiaki_metal_render_stub.c` exists,
    `macos/CMakeLists.txt` builds it instead of `metal_render.m` on iOS. Its
    `chiaki_mtl_renderer_create` returns NULL. TSK-603 adds the iOS branch to `metal_render.m`
    (guard MetalFX with `__has_include(<MetalFX/MetalFX.h>)`) and deletes the stub. On the
    Simulator, `macos/CMakeLists.txt` always removes `-framework MetalFX` from the link.
    `chiaki-metal-render-test` is not built on iOS.
- **CON-602. Libraries for iOS.**
  - OpenSSL 3.x, a pinned release with SHA-256, built by `scripts/build-openssl-ios.sh` into
    `~/.cache/chiaki-deps/openssl-<version>-<iphoneos|iphonesimulator>`.
  - speexdsp: pinned, through CPM (`cmake/Dependencies.cmake`), compiled from its sources.
    `ChiakiMacCore` links `SpeexDSP::SpeexDSP` on iOS and `PkgConfig::SpeexDSP` on macOS.
  - opus: CPM, as today. jerasure, gf-complete, nanopb: `third-party/`, as today.
  - SDL2: gone (task TSK-612). `Bridge/CChiaki.h` includes no SDL header; `macos/CMakeLists.txt`
    links no SDL. Open: the root `CMakeLists.txt` still calls `find_package(SDL2 MODULE
    REQUIRED)` for the macOS app (outside TSK-612's files; see TSK-612-report.md).
  - The Mac keeps Homebrew's OpenSSL and speexdsp. No vcpkg (PLAN §4).
- **CON-603. Identity.** `ChiakiPad.app`, bundle id `com.chiaki.ChiakiPad` (CMake cache variable
  `CHIAKI_PAD_BUNDLE_ID`), iPad only (`XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY 2`; no
  `UIDeviceFamily` key in the plist), landscape. `ipados/Info.plist.in`:
  `NSLocalNetworkUsageDescription`, `NSMicrophoneUsageDescription`, `UIFileSharingEnabled`,
  `LSSupportsOpeningDocumentsInPlace` (the owner copies files in with Finder or Files).
- **CON-604. Platform split.** `Sources/Platform/macOS/**` and `Sources/App/` build only on macOS.
  `Sources/Platform/iOS/**` and `Sources/AppPad/` build only on iOS. `Input/GameController/`
  and `Session/AVAudio/` are shared folders: they build on both (wave 3 uses them on the Mac).
  Shared folders use `#if os(macOS)` only for a few lines; a whole file that differs goes to
  `Platform/`.
  - Moved to `Platform/macOS/`: `Input/{InputManager,KeyboardMouseEvents,
    ConnectedControllersView}.swift`; `Session/{MetalStreamView,SleepWake}.swift`;
    `Hosts/PSNLoginView.swift`; `SettingsUI/{KeysTab,ControllersTab}.swift`. Task TSK-612 deleted
    the SDL files `Core/SDLRuntime.swift`, `Input/{ControllerManager,ControllerFeedback,
    ControllerMappingModel,ControllerMappingView}.swift` and
    `Session/{SDLAudioOutput,SDLMicrophoneCapture}.swift`.
  - Shared parts that stayed: `Input.Log`, `Input.merge`, `Input.idleState`,
    `Input.controllerTouchpadMaxX/Y` (`Input/Input.swift`); `Input.KeyMap`,
    `KeyboardMouseState`, `TouchScreenState`, `DpadTouch` (`Input/KeyboardMouse.swift`);
    `Session.ByteRing` (`Session/AudioOutput.swift`); `Session.DisplayMode` and
    `Session.hidesCursor` (`Session/StreamDisplayMode.swift`).
  - On iOS, `#if` branches log instead of acting (TSK-606 replaces them): the quit alert
    (`Session.QuitAlert.show`), the settings export and import panels (`ConfigTab`), the
    PSN login button (`RegistView`). The Keys and Controllers tabs show "Not available on
    iPadOS". The Audio/Wifi device pickers show only "Auto".
- **CON-605. Protocols** (`Sources/Core/Contracts.swift`).
  - `ControllerStateSource` (both): `onStateChanged`, `feedback`, `streamMenuRequested`,
    `setStreaming(_:isPS5:)`. macOS: `Input.Manager(settings:controllers:)` wraps
    `Input.makeMacControllerSource(settings:runsDpadTouch: false)` (task TSK-610's
    `Input.GameControllerSource` with `Input.MacControllerFeedback`) and adds the keyboard,
    mouse and trackpad. The Manager runs the D-pad touch mode once, after the merge; the
    source's own filter (`runsDpadTouch`) stays on for other callers. The source uses one
    controller: the first DualSense, else the first gamepad.
  - `KeyboardMouseEventHandling` (macOS only): `handle(_ event: NSEvent, in viewSize: CGSize)
    -> Bool`. `Input.Manager` conforms. The macOS stream view casts `input` to
    `Input.Manager` (not `as? KeyboardMouseEventHandling`: that run-time cast failed in the
    app, so keys and mouse were dead from TSK-602 to `287b5347`; cause not found). Command+O and
    Control+O go through an app-level key monitor of the stream view.
  - `ControllerFeedbackSink`: unchanged. TSK-604 implements both protocols in
    `Input/GameController/`: `Input.GameControllerSource` (`init(settings:)`) and
    `Input.GameControllerFeedback` (`init()`). TSK-602's stubs log "not implemented".
  - **Haptic sound on iOS (task TSK-613).** Off unless `CHIAKI_HAPTIC_AUDIO=1` (not felt on
    iPadOS 27.2, owner 2026-12-05). When it is on and the route out is the DualSense on USB (port name
    contains "Wireless Controller", 4 or more channels, 48 kHz), `Session.AVAudioOutput`
    opens 4 channels: the stream sound on 1 and 2, the haptics on 3 and 4. It marks
    `Input.HapticAudioBus.shared` active, and inactive on close or on a route change.
    Writer: `Input.GameControllerFeedback.haptics(_:)` (lib/ thread) converts with
    `Input.HapticAudioConverter` (now in `Input/`) and writes the bus; its `rumble` writes a
    capped tone level. Reader: the output's render block (audio thread). The haptic
    override scales the haptics; the volume does not. While the bus is active, no Core
    Haptics engine runs. On every other route, Core Haptics; a channel that fails to start
    logs once and stays off until the next `attach` or `streamStarted`. The Mac does not
    use the bus.
  - `AudioOutputBackend: AnyObject, Sendable`: `isOpen`, `setVolume(_ volume: Int)` (0 to
    128), `open(channels: UInt32, rate: UInt32, deviceName: String) -> String?`,
    `push(_ samples: UnsafePointer<Int16>, frames: Int, echo: (UnsafeRawBufferPointer) ->
    Void)` (on the opus thread; call `echo` with the volume-adjusted bytes), `close()`.
    Both platforms: `Session.AVAudioOutput(bufferSize:volume:)` in `Session/AVAudio/` (TSK-605; TSK-611
    adds the Mac device choice through `AudioDevices`).
  - `MicrophoneCaptureBackend: AnyObject, Sendable`: `isOpen`, `open(rate: UInt32, channels:
    Int, bufferSize: Int, deviceName: String, capture: @escaping @Sendable
    (UnsafeRawBufferPointer) -> Void) -> Bool` (starts paused; S16 interleaved PCM on the
    backend's thread), `setMuted(_:)`, `close()` (drops `capture`). It only captures:
    `Session.Microphone` keeps speex and opus on both platforms. Both platforms:
    `Session.AVAudioMicrophoneCapture()` in `Session/AVAudio/` (TSK-605; TSK-611 adds the Mac device
    choice). Both deliver blocks of `bufferSize/4` frames (as SDL).
    `AVAudioOutput` writes nothing and calls no `echo` at volume 0 (as SDL).
  - TSK-606's iOS helpers `PadLifecycle.swift`, `ProfileFiles.swift`, `UnicastDiscovery.swift` are in
    `Platform/iOS/Hosts/`. ChiakiPad keeps landscape with `UIRequiresFullScreen` (deprecated,
    handover OPN-607).
  - **The one place that picks a backend: `enum Backends`** in `Contracts.swift`:
    `Backends.makeInput(settings:)` (`@MainActor`), `Backends.makeAudioOutput(bufferSize:
    volume:)`, `Backends.makeMicrophoneCapture()`. Only `makeInput` has a `#if os(macOS)`
    branch (the `Input.Manager` wrapper). ChiakiMac.app's `AppModel` calls
    `Backends.makeInput(settings:)` and touches `AudioDevices.shared` at start. No SDL (TSK-612).
  - Stream view: `Session.MetalStreamView` with the same memberwise initializer on both
    platforms (`slot`, `input`, `metalParams`, `mode`, `hideCursor`, `fullscreenDoubleClick`,
    `startFullscreen`). macOS: `Platform/macOS/Session/MetalStreamView.swift`. iOS:
    `Platform/iOS/Stream/MetalStreamView.swift` (TSK-603; TSK-602's stub shows black). The shared
    `StreamRootView` uses it on both.
  - iPad app: `Sources/AppPad/`: `ChiakiPadApp` (`@main`), `PadAppModel` (implements
    `AppNavigating`; `openSettings()` is a stub), `PadRootView` (`HostsRootView` when idle,
    `StreamRootView` while streaming). TSK-606 fills them.
- **CON-606. Discovery and registration on iPadOS.** No broadcast. Discovery sends a unicast probe
  to each manual host's address. Registration goes to the address the owner enters. On macOS,
  nothing changes. (TSK-602 changed nothing here: TSK-606 owns it, in `Platform/iOS/Hosts/`. In the
  Simulator, broadcast discovery still works, because the Simulator uses the Mac's network.)
- **CON-607. Settings.** The iPad uses `UserDefaults.standard` of `com.chiaki.ChiakiPad`
  (`SettingsStore(suiteName: Bundle.main.bundleIdentifier)` gives `.standard`), with the
  same key names as the Mac (AGENTS.md §5). No legacy import on iOS. The profile import
  (a `.plist` exported by the Mac app) works on iOS: it is how the owner moves a registered
  host to the iPad without a new PIN. `SettingsUI.SettingsTransfer.read` and
  `importProfile(_:into:)` are shared; TSK-606 adds the iOS file picker.
- **CON-608. Threads.** As CON-206 of `docs/native-macos-ui/README.md`: frames never go through the main
  actor.
- **CON-609. Tests.** `chiaki-macos-tests` keeps running on the Mac (`N of N macOS tests passed`).
  On iOS it is a plain executable (`MACOSX_BUNDLE OFF`):
  `xcrun simctl spawn <device> <dir>/macos/Release-iphonesimulator/chiaki-macos-tests
  <repo>/macos/Tests/Fixtures`. It prints `N of N iPadOS tests passed`. A test that cannot
  run on iOS throws `TestSkipped(reason:)` under `#if os(macOS) … #else … #endif`; the runner
  lists it as `skip` and prints `M tests skipped on iPadOS`. TSK-602's counts: Mac 85 of 85;
  iPadOS 75 of 75, 10 skipped. `chiaki-unit` in the Simulator: 116 of 116, 5 skipped
  (`test/vtdecoder.c`, `TARGET_OS_SIMULATOR`).

## 6. Merge order and integration checks

Spike accepted (2026-12-04): `ChiakiSpike.app` on the owner's iPad Pro 11-inch M4 decoded
1920x1080 HEVC at 59.5 to 60.2 fps, lost 0. A free team must register a new iPad once with a
device build (`-destination id=…`); TSK-606 adds `-d` to the build script for this.
Wave 2 test suites exist empty (`7d002cd8`): each task fills its own file, nobody edits the runner.

1. TSK-601, then the owner installs it on the iPad and confirms frames (TSK-601 §3).
2. K. Build both platforms. Record the counts.
3. TSK-603, TSK-604, TSK-605, TSK-606 in any order. Build both platforms after each merge.
4. The owner streams on the iPad (CHECKLIST.md). Feedback tasks if needed.
5. Wave 3. The owner streams on the Mac once more.

## 7. Risks

- **RSK-601. gf-complete on iOS.** It has hand-written SIMD code. TSK-601 checks that it builds for
  arm64 iOS and that the FEC unit tests pass in the Simulator.
- **RSK-602. Haptics.** iPadOS gives no access to the DualSense's audio channels. The PS5's haptic
  sound becomes Core Haptics events. It will feel close, not the same.
- **RSK-603. Adaptive triggers.** The PS5 sends raw trigger effect bytes. `GCDualSenseAdaptiveTrigger`
  has a fixed set of modes. TSK-604 maps the common effects. Unusual effects may be missing.
- **RSK-604. Background.** iPadOS suspends the app in the background. The stream stops cleanly and
  the owner reconnects. No background streaming.
- **RSK-605. Signing.** A free Apple ID gives a 7-day app. A paid account gives one year (PLAN §6).

## 7a. Owner decisions

- DEC-601. Signing: **free Apple ID for now** (2026-12-04). The app runs 7 days per install. A paid
  account can come later; nothing in the plan depends on it.
- DEC-602. The controller has **no interaction with the stream menu** (2026-12-05). No button
  combination opens it. On the iPad the two-finger tap opens it. CHECKLIST 3.6 is dropped.
- DEC-603. Light bar (`CHIAKI_EVENT_LED_COLOR` dropped by `StreamSession`): **low priority**
  (2026-12-05). A later task, after wave 3.
- DEC-604. Settings with no effect on iPadOS (Toggle Fullscreen on Double-click, Hide Cursor during
  Stream, Vertical Sync): **hide them on the iPad** (2026-12-05). Task TSK-609.
- DEC-605. Haptics (CHECKLIST 3.4): blocked by iPadOS 27. Task TSK-608 stays **archived** on branch
  `ipados/haptics`, not merged (2026-12-05). Task TSK-613 tried the haptic sound on USB and failed
  (owner, 2026-12-05): **iPad haptics are given up** until an iPadOS update. Record:
  [TSK-613-report.md](TSK-613-report.md) "Result on the iPad".
- DEC-606. Wave 3: the Mac **controller mapping screen goes** (2026-12-05). GameController has no
  custom mapping in apps; remap in macOS System Settings > Game Controllers. The stored
  mapping keys stay unread (no key is renamed or deleted).
- DEC-607. Wave 3: if GameController's rumble, triggers or haptics are worse than today's on the
  Mac, the Mac sends the DualSense reports through **IOKit HID** and plays the haptic audio
  through **Core Audio**. No SDL (2026-12-05). TSK-610's probe decides.
- DEC-608. **No iOS Simulator tests** (2026-12-05). After each merge: the Mac build and tests, and
  the unsigned iPad device build. Device behaviour is the owner's check on the iPad. Task
  files that still list a Simulator check: skip it.
- DEC-609. OPN-609 (Mac Command+O fails after a window switch) is **probably a Bluetooth keyboard
  glitch**, not an app bug (2026-12-05). No task.
- DEC-610. OPN-610 (a changed key is lost after a restart, CHECKLIST 5.5) is **deferred** (2026-12-05).
  It does not block the merge.
- DEC-611. **Step 5 is accepted; merge `plan/ipados` into `apple-fork`** (2026-12-05). Open:
  CHECKLIST 3.4 (DEC-605), 5.5 (DEC-610); 5.3 and 5.7 were skipped by the owner.
- Haptics fixes (task TSK-613) come after wave 3, on both platforms; TSK-613 starts from the current code,
  not from TSK-608 (TSK-608 commits only with the owner's yes).

## 8. Later waves

Wave 3 and the feedback tasks. Written after the owner's iPad test.

## 9. Checks that only the owner can do

- Install a signed build on the iPad (Xcode, or `xcrun devicectl device install app`).
- Export the Mac's profile (Settings > Config > Export) and copy it to the iPad with Finder.
- Stream: picture, HDR, sound, microphone, DualSense buttons, touchpad, motion, haptics,
  adaptive triggers, light bar, reconnect after the app returns from the background.

## IDs

The items of this plan have `XXX-NNN` IDs (`docs/PROCESS.md` §2a). Commits up to `1e58dbe4`
use the old IDs.

| ID | Old ID | Meaning |
|---|---|---|
| TSK-601 | S | spike, video frames on the iPad |
| TSK-602 | K | skeleton and contract |
| TSK-603 | V | Metal stream view on UIKit |
| TSK-604 | G | GameController input and feedback |
| TSK-605 | A | AVAudioEngine sound and microphone |
| TSK-606 | H | iPad app flows |
| TSK-607 | F1 | Game Mode and controller keys in the iPad plist |
| TSK-608 | F2 | DualSense rumble and haptics do not work on the iPad |
| TSK-609 | F3 | hide the settings that do nothing on the iPad |
| TSK-610 | WI | Mac controllers on GameController, DualSense output over raw HID |
| TSK-611 | WA | Mac sound and microphone on AVAudioEngine, with device choice |
| TSK-612 | WZ | the Mac switches to GameController and AVAudioEngine; SDL2 leaves |
| TSK-613 | HP | haptics fixes (stop the iPad error flood; iPad haptics as sound on USB) |
| TSK-614 | FI | Mac frame interpolation |
| DEC-609 | — | OPN-609 is probably a Bluetooth keyboard glitch |
| DEC-610 | — | OPN-610 deferred |
| DEC-611 | — | Step 5 accepted; merge into `apple-fork` |
| — | W | wave 3, split into TSK-610, TSK-611 and TSK-612 |
| CON-601 | C1 | Build. |
| CON-602 | C2 | Libraries for iOS. |
| CON-603 | C3 | Identity. |
| CON-604 | C4 | Platform split. |
| CON-605 | C5 | Protocols |
| CON-606 | C6 | Discovery and registration on iPadOS. |
| CON-607 | C7 | Settings. |
| CON-608 | C8 | Threads. |
| CON-609 | C9 | Tests. |
| DEC-601 | D1 | Signing: free Apple ID for now (2026-12-04). The app runs 7 days … |
| DEC-602 | D2 | The controller has no interaction with the stream menu (2026-12-05). No button |
| DEC-603 | D3 | Light bar (`CHIAKI_EVENT_LED_COLOR` dropped by `StreamSession`): low priority |
| DEC-604 | D4 | Settings with no effect on iPadOS (Toggle Fullscreen on Double-click, Hide Cursor … |
| DEC-605 | D5 | Haptics (CHECKLIST 3.4): blocked by iPadOS 27. Task TSK-608 stays archived on … |
| DEC-606 | D6 | Wave 3: the Mac controller mapping screen goes (2026-12-05). GameController has no |
| DEC-607 | D7 | Wave 3: if GameController's rumble, triggers or haptics are worse than today's … |
| DEC-608 | D8 | No iOS Simulator tests (2026-12-05). After each merge: the Mac build and … |
| RSK-601 | R1 | gf-complete on iOS. |
| RSK-602 | R2 | Haptics. |
| RSK-603 | R3 | Adaptive triggers. |
| RSK-604 | R4 | Background. |
| RSK-605 | R5 | Signing. |
| OPN-601 | O1 | CHECKLIST 3.6 expects a controller combination for the stream menu. The Mac … |
| OPN-602 | O2 | Light bar: the PS5 sends `CHIAKI_EVENT_LED_COLOR`; `StreamSession` drops it, because |
| OPN-603 | O3 | HDR on iOS (TSK-603): the output kind stays frame-only, as on the … |
| OPN-604 | O4 | No effect on iOS: vsync, hide cursor, double-click full screen, start full … |
| OPN-605 | O5 | Done (2026-12-05, README §5 CON-605 updated). Was: contract drift to record in … |
| OPN-606 | O6 | The two Mac takion tests are flaky on this Mac now. The … |
| OPN-607 | O7 | iPadOS logs a UIKit fault at start: "`UIRequiresFullScreen` will soon be ignored. … |
| OPN-608 | O8 | Done (2026-12-05): the ChiakiSpike target and `ipados/spike/` are removed; only the |
| OPN-609 | O9 | Mac, after TSK-612 (owner, 2026-12-05): Command+O does not open the stream menu … |
| OPN-610 | O10 | Mac, after TSK-612 (owner, 2026-12-05, CHECKLIST 5.5): a key changed in Settings … |
| OPN-611 | O11 | iPad, sound (owner log, 2026-12-05, DualSense on USB, route out = DualSense): … |
