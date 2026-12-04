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
  git worktree add ../chiaki-ng-ws<ID> -b ipados/<task> plan/ipados
  cd ../chiaki-ng-ws<ID> && git submodule update --init --recursive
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
| `lib/` (protocol, Takion, FEC, Opus) | Built with Homebrew OpenSSL | Same code. OpenSSL built from source for iOS (C2). |
| VideoToolbox decoder | `lib/src/vtdecoder.c` | Same code. |
| Metal renderer | `macos/RenderMetal/` on an NSView | Same code on a UIView. The display HDR query gets an iOS branch. |
| App model, hosts, session, settings | `macos/Sources/{Core,Hosts,Session,SettingsUI}` | Shared. Platform code moves to `Platform/macOS` (C4). |
| Controllers | SDL2 | GameController (new, task G). macOS moves later (task W). |
| Sound out and microphone | SDL2 | AVAudioEngine and AVAudioSession (new, task A). macOS moves later (task W). |
| DualSense haptics | PS5 haptic audio to the controller's audio channels (SDL) | Core Haptics through `GCController.haptics`. An approximation (risk R2). |
| Host discovery | UDP broadcast | Unicast to each manual host address (C6). Broadcast needs an Apple entitlement. |
| Keyboard and mouse | AppKit events | Not on the iPad (DualSense only). |

## 3. The tasks

| Wave | Task | File | Branch | Owns |
|---|---|---|---|---|
| 0 | **S: spike, frames on the iPad** | [S-spike.md](S-spike.md) | `ipados/spike` | see the task file |
| 1 | **K: skeleton and contract** | [K-skeleton.md](K-skeleton.md) | `ipados/skeleton` | see the task file |
| 2 | **V: Metal stream view on UIKit** | written after K | `ipados/stream-view` | `macos/Sources/Platform/iOS/Stream/**`, the iOS branch in `macos/RenderMetal/src/**` |
| 2 | **G: GameController input and feedback** | written after K | `ipados/gamecontroller` | `macos/Sources/Input/GameController/**`, its tests |
| 2 | **A: AVAudioEngine sound and microphone** | written after K | `ipados/avaudio` | `macos/Sources/Session/AVAudio/**`, its tests |
| 2 | **H: iPad app flows** | written after K | `ipados/app-flows` | `macos/Sources/AppPad/**`, `macos/Sources/Platform/iOS/Hosts/**` |
| 3 | **W: macOS moves to GameController and AVAudioEngine; SDL2 leaves** | written after the owner's iPad test | `ipados/mac-switch` | per the task file |

S and K run alone, in order. V, G, A and H run in parallel. The coordinator writes their task
files after K is merged, from K's real contract. W runs after the owner accepts the iPad.

[CHECKLIST.md](CHECKLIST.md) is the owner's acceptance test (written with the wave 2 files).

## 4. Layout after K

```
macos/
  CMakeLists.txt            builds ChiakiMac.app on macOS, ChiakiPad.app on iOS (K)
  RenderMetal/              shared C/Objective-C renderer (V adds the iOS branch)
  Bridge/                   shared Clang modules (K)
  Sources/
    Core/ Hosts/ Session/ SettingsUI/ Input/   shared Swift (ChiakiMacCore)
    Input/GameController/   (G)
    Session/AVAudio/        (A)
    Platform/macOS/         macOS-only Swift: NSView stream view, AppKit, SDL backends (K moves files here)
    Platform/iOS/           iOS-only Swift (K stubs; V and H fill)
    App/                    @main of ChiakiMac.app
    AppPad/                 @main of ChiakiPad.app (K stub; H fills)
  Tests/                    shared tests; they run on macOS and in the iOS Simulator (K)
ipados/
  Info.plist.in             ChiakiPad.app (K)
scripts/
  build-openssl-ios.sh      (S)
  build-ipados.sh           (S writes it, K extends it)
```

The folder name `macos/` stays. A rename (for example to `apple/`) touches every task and
gives nothing now.

## 5. Interface contract

K writes the exact Swift and CMake names. Wave 2 codes against K's version only.

- **C1. Build.** `scripts/build-ipados.sh -b build-<name>` configures CMake with the Xcode
  generator, `CMAKE_SYSTEM_NAME=iOS`, `CMAKE_OSX_ARCHITECTURES=arm64`,
  `CMAKE_OSX_DEPLOYMENT_TARGET=27.0`. Option `-s` builds for the Simulator. Without a team it
  builds with `CODE_SIGNING_ALLOWED=NO`. With `CHIAKI_IOS_TEAM=<id>` it builds a signed app.
  `scripts/build-macos.sh` is unchanged for the Mac.
- **C2. Libraries for iOS.**
  - OpenSSL 3.x, a pinned release with SHA-256, built by `scripts/build-openssl-ios.sh` into
    `~/.cache/chiaki-deps/openssl-<version>-<iphoneos|iphonesimulator>`.
  - speexdsp: pinned, through CPM (`cmake/Dependencies.cmake`), compiled from its sources.
  - opus: CPM, as today. jerasure, gf-complete, nanopb: `third-party/`, as today.
  - The Mac keeps Homebrew's OpenSSL and speexdsp. No vcpkg (PLAN §4).
- **C3. Identity.** `ChiakiPad.app`, bundle id `com.chiaki.ChiakiPad`, iPad only
  (`UIDeviceFamily` 2), landscape. Info.plist: `NSLocalNetworkUsageDescription`,
  `NSMicrophoneUsageDescription`, `UIFileSharingEnabled` (the owner copies files in with Finder).
- **C4. Platform split.** `Sources/Platform/macOS/**` and `Sources/App/` build only on macOS.
  `Sources/Platform/iOS/**` and `Sources/AppPad/` build only on iOS. Shared folders use
  `#if os(macOS)` only for a few lines; a whole file that differs goes to `Platform/`.
- **C5. Protocols.**
  - `ControllerStateSource`: the `handle(_ event: NSEvent, …)` member moves to a macOS-only
    protocol. The rest stays.
  - `ControllerFeedbackSink`: unchanged. G implements both for GameController.
  - New: an audio output protocol and a microphone protocol, with the shape of today's
    `AudioOutput` and `Microphone` (open, push or pull PCM, close, volume, mute). The SDL
    classes become the macOS implementation. A implements them with AVAudioEngine.
  - A backend is chosen at one place (K names it). Wave 3 flips it on the Mac.
- **C6. Discovery and registration on iPadOS.** No broadcast. Discovery sends a unicast probe
  to each manual host's address. Registration goes to the address the owner enters. On macOS,
  nothing changes.
- **C7. Settings.** The iPad uses `UserDefaults.standard` of `com.chiaki.ChiakiPad`, with the
  same key names as the Mac (AGENTS.md §5). No legacy import on iOS. The profile import
  (a `.plist` exported by the Mac app) works on iOS: it is how the owner moves a registered
  host to the iPad without a new PIN.
- **C8. Threads.** As C6 of `docs/native-macos-ui/README.md`: frames never go through the main
  actor.
- **C9. Tests.** `chiaki-macos-tests` keeps running on the Mac. K builds the same runner for
  the iOS Simulator and runs it with `xcrun simctl`. It prints `N of N iPadOS tests passed`.

## 6. Merge order and integration checks

1. S, then the owner installs it on the iPad and confirms frames (S §3).
2. K. Build both platforms. Record the counts.
3. V, G, A, H in any order. Build both platforms after each merge.
4. The owner streams on the iPad (CHECKLIST.md). Feedback tasks if needed.
5. W. The owner streams on the Mac once more.

## 7. Risks

- **R1. gf-complete on iOS.** It has hand-written SIMD code. S checks that it builds for
  arm64 iOS and that the FEC unit tests pass in the Simulator.
- **R2. Haptics.** iPadOS gives no access to the DualSense's audio channels. The PS5's haptic
  sound becomes Core Haptics events. It will feel close, not the same.
- **R3. Adaptive triggers.** The PS5 sends raw trigger effect bytes. `GCDualSenseAdaptiveTrigger`
  has a fixed set of modes. G maps the common effects. Unusual effects may be missing.
- **R4. Background.** iPadOS suspends the app in the background. The stream stops cleanly and
  the owner reconnects. No background streaming.
- **R5. Signing.** A free Apple ID gives a 7-day app. A paid account gives one year (PLAN §6).

## 7a. Owner decisions

- D1. Signing: **free Apple ID for now** (2026-12-04). The app runs 7 days per install. A paid
  account can come later; nothing in the plan depends on it.

## 8. Later waves

W and the feedback tasks. Written after the owner's iPad test.

## 9. Checks that only the owner can do

- Install a signed build on the iPad (Xcode, or `xcrun devicectl device install app`).
- Export the Mac's profile (Settings > Config > Export) and copy it to the iPad with Finder.
- Stream: picture, HDR, sound, microphone, DualSense buttons, touchpad, motion, haptics,
  adaptive triggers, light bar, reconnect after the app returns from the background.
