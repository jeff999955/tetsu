# Native macOS app in SwiftUI: plan index

Written 2026-12-04. Owner decisions: PLAN §4 "macOS frontend" and "Video", and
PLAN Step 4a. The fork gets a new macOS app in SwiftUI. The new app has full parity
with the Qt app. The Qt app stays until the owner accepts the parity check.

## Rules of this plan

1. **One task = one agent = one file.** Each task file is complete. An agent with no other
   context can do the whole task from its file, this README and `AGENTS.md`.
2. **Two waves.** Wave 0 makes the app skeleton and every shared file. Wave 1 tasks run in
   parallel. Each wave 1 task adds files only in its own folders.
3. **Every task file states why (the problem), what to do, and the expected result.**
4. **No task edits `gui/`, `lib/` or `test/`.** The Qt app and the 113 tests stay unchanged.

## What stays and what is new

| Part | Status |
|---|---|
| `lib/` (C protocol core) | Unchanged. The new app calls it from Swift. |
| FFmpeg decode (VideoToolbox through `lib/src/ffmpegdecoder.c`) | Unchanged. |
| libplacebo on Vulkan through MoltenVK | Kept. The renderer is **copied** out of `gui/src/qmlmainwindow.cpp` into a Qt-free C module. |
| SDL2 (controllers, audio, DualSense haptics), speexdsp (mic) | Kept (open decision 2). |
| `gui/` (Qt app) | Unchanged. It still builds. It is deleted in a later plan, after parity. |
| `macos/` | **New.** The SwiftUI app, its C renderer and its tests. |

## The tasks

| Wave | Task | File | Branch | Owns |
|---|---|---|---|---|
| 0 | **TSK-201: skeleton** | [TSK-201-skeleton.md](TSK-201-skeleton.md) | `native-ui/skeleton` | root `CMakeLists.txt`, `scripts/build-macos.sh`, `macos/CMakeLists.txt`, `macos/Info.plist.in`, `macos/Bridge/**`, `macos/Sources/App/**`, `macos/Sources/Core/**`, `macos/Tests/Core/**`, `macos/Tests/Runner/**`, `macos/Tests/Fixtures/**`, `macos/Render/CMakeLists.txt`, `macos/Render/include/chiaki_render.h`, `macos/Render/src/render_stub.c`, and the stub files in TSK-201 step 7 |
| 1 | **TSK-202: renderer** | [TSK-202-renderer.md](TSK-202-renderer.md) | `native-ui/renderer` | `macos/Render/**`, including its `CMakeLists.txt` |
| 1 | **TSK-203: session and stream** | [TSK-203-session.md](TSK-203-session.md) | `native-ui/session` | `macos/Sources/Session/**`, `macos/Tests/Session/**` |
| 1 | **TSK-204: input** | [TSK-204-input.md](TSK-204-input.md) | `native-ui/input` | `macos/Sources/Input/**`, `macos/Tests/Input/**` |
| 1 | **TSK-205: hosts and pairing** | [TSK-205-hosts.md](TSK-205-hosts.md) | `native-ui/hosts` | `macos/Sources/Hosts/**`, `macos/Tests/Hosts/**` |
| 1 | **TSK-206: settings screens** | [TSK-206-settings-ui.md](TSK-206-settings-ui.md) | `native-ui/settings-ui` | `macos/Sources/SettingsUI/**`, `macos/Tests/SettingsUI/**` |

TSK-201 creates a stub in each wave 1 folder. The wave 1 task then owns that folder, stubs
included. TSK-201 is merged before any wave 1 task starts, so no two parallel tasks share a file.

[PARITY.md](PARITY.md) is the parity checklist. It is the acceptance test for deleting `gui/`.

## Layout of `macos/`

```
macos/
  CMakeLists.txt          TSK-201. Globs each folder below. Adding a file never edits CMake.
  Info.plist.in           TSK-201.
  Bridge/                 TSK-201. Clang module "CChiaki" over lib/ headers and SDL2.
  Render/                 R.  C module "CChiakiRender": libplacebo + Vulkan + MoltenVK.
    CMakeLists.txt            TSK-201 writes it; TSK-202 owns it after TSK-201.
    include/chiaki_render.h   The renderer API (contract below). TSK-201 writes it; TSK-202 implements it.
  Sources/
    App/                  TSK-201. @main, window scenes, root navigation, AppModel.
    Core/                 TSK-201. Contracts.swift, SettingsStore, Qt settings import, logging.
    Session/              S.  StreamSession, StreamView, audio, mic, stream menu, overlays.
    Input/                I.  Controllers, controller mapping, keyboard and mouse.
    Hosts/                H.  Discovery, host list, manual hosts, wake, pairing, PSN login.
    SettingsUI/           U.  All settings screens, including the placebo screens.
  Tests/
    Runner/               TSK-201. The test runner executable "chiaki-macos-tests".
    Fixtures/             TSK-201. Synthetic settings files. Never the owner's real data.
    Core/ Session/ Input/ Hosts/ SettingsUI/   One folder for each owner.
```

## Interface contract

Wave 1 tasks code against this contract only. If a task needs a change to it, the agent
stops and reports. It does not edit another task's files.

Task TSK-207 (DEC-206) updated CON-201–CON-208 to match the code after wave 1. The code is the reference.

### CON-201. Build

- CMake with the Ninja generator builds the Swift code (open decision 1). Ninja is the default
  build, and agents and tests use it.
- The CMake Xcode generator also works (DEC-210, task TSK-210). `scripts/build-macos.sh -x` makes
  `<build dir>-xcode/chiaki.xcodeproj` for lib/ and `macos/`, without Qt. No `.xcodeproj` is
  committed. With Xcode, the shaders go into the bundle through `MACOSX_PACKAGE_LOCATION`.
- New root option `CHIAKI_ENABLE_MACOS_APP`, default `ON` on Apple. It adds `macos/`.
- Targets:
  - `CChiakiRender`: a static C library from `macos/Render/`.
  - `ChiakiMacCore`: a static Swift library from `Sources/{Core,Session,Input,Hosts,SettingsUI}`.
  - `ChiakiMac`: the app bundle `ChiakiMac.app` from `Sources/App`.
  - `chiaki-macos-tests`: an executable from `Tests/**` that links `ChiakiMacCore`.
  - `chiaki-render-test`: TSK-202's offscreen renderer test. CTest runs it; the script does not.
- `macos/Bridge/module.modulemap` declares two Clang modules:
  - `CChiaki`: `CChiaki.h` (lib/ headers, SDL2, speexdsp) plus the listed `lib/` headers;
  - `CChiakiRender`: `../Render/include/chiaki_render.h`. Its `lib/` includes resolve to
    `CChiaki`, so Swift sees one `ChiakiLog` type.
- Swift code uses `import CChiaki` and `import CChiakiRender`. The Swift targets have
  `macos/Bridge` on their search path.
- Swift language mode 6, with strict concurrency.
- `scripts/build-macos.sh` builds `gui/` and `macos/` together. New flag `-m`: build only
  `lib/` and `macos/`, without Qt.
- The script runs `chiaki-unit` and then `chiaki-macos-tests`.
- The `CChiaki` module map uses the **build folder's** generated `chiaki/config.h`. It must
  never use the stale tracked `lib/include/chiaki/config.h` (AGENTS.md §5). `CChiaki.h`
  stops the build with `#error` if it finds the stale file first.

### CON-202. App identity and permissions

- Bundle ID `com.chiaki.ChiakiMac`. App name `ChiakiMac`. The Qt app keeps its own ID.
- `Info.plist.in` has these keys:
  - `NSLocalNetworkUsageDescription`: without it, discovery fails with "Host is down".
  - `NSMicrophoneUsageDescription`: copy the text from `gui/MacOSXBundleInfo.plist.in`.
  - `LSMinimumSystemVersion` 27.0.

### CON-203. Settings

- `SettingsStore` (`Sources/Core/`) is the only code that reads or writes `UserDefaults`.
- It uses its own domain, `com.chiaki.ChiakiMac` (open decision 4).
- The domain is injectable: `SettingsStore(suiteName:)`. The app reads the environment
  variable `CHIAKI_MAC_SETTINGS_SUITE`; if it is set, the app uses that domain.
- If `CHIAKI_MAC_SETTINGS_SUITE` is set, `AppModel` skips the Qt import. A test domain never
  gets the owner's pairing keys or PSN account ID.
- **Agents never run the app on the real domain.** Use
  `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-<task>` and delete the domain after
  the check. Tests use their own throwaway domains.
- Keys keep the Qt names in the dot form that QSettings writes:
  - `settings.bitrate_local_ps5`;
  - `registered_hosts.N.rp_key` and `registered_hosts.size`;
  - `placebo_settings.deband`.
- **Qt import.** On the first start, `SettingsStore.importFromQt()` copies everything from
  `com.chiaki.Chiaki` and `com.chiaki.pl_render_params`. It sets `imported_from_qt = true`.
  It never writes to the Qt domains.
- The import keeps the QSettings encoding:
  - `/` in a key becomes `.`;
  - arrays are `name.N.key` plus `name.size`, with N from 1;
  - byte arrays (keys, MAC addresses) are `Data`.
- `SettingsStore` has one typed property for each setting in `gui/include/qmlsettings.h`,
  with the same default as `gui/src/settings.cpp`. Wave 1 tasks add no keys. A missing key
  is a contract change.
- TSK-201 also added the `settings.cpp` values that `qmlsettings.h` does not expose:
  `codecPS4`, `dpadTouchIncrement`, `discoveryEnabled`, `automaticConnect`,
  `vulkanStartupPending`, `keyMapping`, `controllerMappings`, `manualHosts`, `hiddenHosts`
  and `importedFromQt`.
- `SettingsStore` also has `renderParams()` (fills `ChiakiRenderParams`, CON-204) and
  `initializePlaceboDefaultsIfNeeded()`, which `AppModel` calls at each start.
- `SettingsStore` also has two static values that more than one area needs (DEC-205, task TSK-208):
  - `SettingsStore.logDirectory`: the log folder `~/Library/Application Support/ChiakiMac/log`.
    It is computed, not stored. TSK-206 shows it. A session log writer in TSK-203 must use it (TSK-203 has none yet).
  - `SettingsStore.availableDecoders`: the decoder choices of `QmlSettings::availableDecoders`
    ("none", the allowed FFmpeg device types, "auto"). TSK-206 shows them. TSK-203 chooses the decoder
    from them: a stored name that is not in the list means "auto".
- Some properties stay for the Qt import only. No screen shows them (DEC-204, DEC-214):
  `streamMenuEnabled`, `streamMenuShortcut1`…`4`, `windowType`, `customResolutionWidth`,
  `customResolutionHeight` and `rendererBackend`.
- Profiles: `SettingsStore.currentProfile` switches the active set. Each profile has its own
  key prefix, `profile_data.<name>.`. (`profiles.N.…` and `profiles.size` stay the profile
  list, as in the Qt plist.) This replaces Qt's separate `Chiaki-<name>` domains. The
  import copies the profile domains too.

### CON-204. Renderer API (`macos/Render/include/chiaki_render.h`)

```c
typedef struct chiaki_renderer_t ChiakiRenderer;

typedef struct chiaki_render_params_t {
	/* One field for each placebo* and display* setting in gui/include/qmlsettings.h,
	   in snake_case, same type and default as gui/src/settings.cpp. TSK-201 writes the list. */
	...
} ChiakiRenderParams;

typedef struct chiaki_render_stats_t {
	double render_fps, present_latency_ms, decode_to_present_ms;
	int32_t frames_lost, frames_dropped;
} ChiakiRenderStats;

ChiakiRenderer *chiaki_renderer_create(void *ca_metal_layer, const char *shader_dir,
	const ChiakiRenderParams *params, ChiakiLog *log);
void chiaki_renderer_destroy(ChiakiRenderer *r);
void chiaki_renderer_resize(ChiakiRenderer *r, uint32_t width_px, uint32_t height_px);
void chiaki_renderer_set_params(ChiakiRenderer *r, const ChiakiRenderParams *params);
void chiaki_renderer_set_mode(ChiakiRenderer *r, ChiakiRenderMode mode); /* normal, zoom, stretch */
bool chiaki_renderer_present_frame(ChiakiRenderer *r, ChiakiFfmpegFrame frame, int32_t frames_lost);
void chiaki_renderer_get_stats(ChiakiRenderer *r, ChiakiRenderStats *out);
```

- `ChiakiRenderMode` is `CHIAKI_RENDER_MODE_NORMAL`, `_ZOOM` and `_STRETCH`.
- An enum setting in `ChiakiRenderParams` is an `int32_t` with the index of the C++ enum value.
- TSK-201 added five fields that are not `placebo*` or `display*`, because the Qt renderer reads
  them: `video_preset`, `vsync_enabled`, `direct_frame_mapping`, `vulkan_deferred_swap` and
  `zoom_factor` (below 0 means "not set").
- `chiaki_renderer_create` returns NULL on failure. `present_frame` returns true if it
  queued the frame. It frees the frame in all cases.
- A VideoToolbox frame is copied to a software frame before libplacebo, as in the Qt app
  (DEC-209). Only Vulkan frames are mapped without a copy.

- `shader_dir` is the bundle folder `Contents/Resources/shaders`. It holds the `.glsl` files
  from `macos/Render/shaders/`. TSK-201's CMake copies them into the bundle.
- `present_frame` takes ownership of `frame`. Any thread may call it. The renderer has its
  own render thread and its own lock.
- `resize`, `set_params` and `set_mode` are called from the main thread.
- TSK-201 wrote this header and a stub `render_stub.c`. TSK-202 replaced the stub with `macos/Render/src/`.

### CON-205. Swift protocols (`Sources/Core/Contracts.swift`, written by TSK-201)

```swift
@MainActor protocol StreamSessionControlling: AnyObject, Observable {
    var state: StreamState { get }              // idle, connecting, streaming, quit(reason)
    var stats: StreamStats { get }
    var muted: Bool { get set }
    func start(_ info: StreamConnectInfo) throws
    func stop(sleep: Bool)
    func goHome()
    func enterLoginPin(_ pin: String)
    func setControllerState(_ state: ChiakiControllerState)
}

protocol ControllerFeedbackSink: AnyObject, Sendable {    // Input implements it
    @MainActor func rumble(left: UInt8, right: UInt8)
    @MainActor func triggerEffects(_ effects: TriggerEffects)
    // Called on a lib/ thread at audio rate. Thread-safe. Copies the samples before return.
    nonisolated func haptics(_ samples: UnsafeBufferPointer<Int16>)
}

@MainActor protocol ControllerStateSource: AnyObject {    // Input implements it
    var onStateChanged: ((ChiakiControllerState) -> Void)? { get set }
    var feedback: ControllerFeedbackSink { get }
    var streamMenuRequested: (() -> Void)? { get set }   // key shortcut only (DEC-204)
    func handle(_ event: NSEvent, in viewSize: CGSize) -> Bool  // keys, mouse; true if used
    func setStreaming(_ streaming: Bool, isPS5: Bool)
}
```

- `StreamConnectInfo` and `RegisteredHost` are value types in `Contracts.swift`.
- `streamMenuRequested` fires only for Command+O or Control+O (DEC-204). No controller combo
  calls it.
- `KeyNames` (`Sources/Core/KeyNames.swift`, DEC-205, task TSK-208) is the only key-name table. It
  holds the Qt QKeySequence names of the macOS key codes, the modifier names, the capture
  name of an `NSEvent` and the default key of each button. TSK-206 writes these names, TSK-204 reads them.
- All controller input goes to the PlayStation, also while the stream menu is open (DEC-204).
  The controller never moves focus or presses a control in the app UI.
- `AppNavigating` lets the area views act on the app. `AppModel` implements it and puts it in
  the SwiftUI environment as `\.appNavigator`:
  ```swift
  @MainActor protocol AppNavigating: AnyObject {
      func startStream(_ info: StreamConnectInfo)   // Hosts calls it
      func endStream(sleep: Bool)                   // Session calls it
      func openSettings()
      var isStreaming: Bool { get }
      var settings: SettingsStore { get }
      var input: ControllerStateSource { get }
  }
  ```
- Session's stream view sends every key and mouse `NSEvent` to `ControllerStateSource.handle`.
  Input does all mapping. Session does no key mapping.
- `AppModel` (`Sources/App/`) owns one object of each protocol. It makes them through the
  factory functions that each area exports, in this order:
  ```swift
  @MainActor public func makeInput(settings: SettingsStore, sdl: SDLRuntime) -> any ControllerStateSource
  @MainActor public func makeStreamSession(settings: SettingsStore, input: any ControllerStateSource)
      -> any StreamSessionControlling
  ```
- `makeStreamSession` also sets `Session.current` (a `static weak var`). `StreamRootView`
  takes no arguments, and `AppNavigating` does not expose the session, so the stream view
  finds the session there.
- `setStreaming` calls:
  - `AppModel.startStream` calls `setStreaming(true, isPS5:)` after `session.start`;
  - `StreamSession.start` calls it too, for the wake path;
  - `AppModel.endStream` and the session teardown call `setStreaming(false, isPS5: false)`;
  - `AppModel.shutdown()` calls `setStreaming(false, isPS5: false)` before `sdl.stop()` (DEC-203).
- "Session has quit" is an `NSAlert` sheet on the app window (`Session.QuitAlert`). The
  root view replaces the stream view at `.quit`, so the dialog cannot be a SwiftUI alert
  in `StreamRootView`.
- Root views: `HostsRootView` (Hosts), `StreamRootView` (Session), `SettingsRootView`
  (SettingsUI). App shows them. TSK-201 writes each one as a stub.
- Input also exports `ControllerMappingView()` and `ConnectedControllersView()`. TSK-206 shows them
  in the "Controllers" tab. TSK-201 writes both as stubs, so TSK-206 builds before TSK-204 is merged.

### CON-206. Threads and C callbacks

- `lib/` calls its callbacks on its own threads. Use one pattern for every callback:
  1. Pass `Unmanaged.passUnretained(box).toOpaque()` as the `user` pointer.
  2. In the `@convention(c)` callback, copy the data into a `Sendable` value.
  3. Send the value to the main actor **in order**, with
     `DispatchQueue.main.async { MainActor.assumeIsolated { … } }`.
     Do not use `Task { @MainActor in … }`: separate tasks do not keep the order of events.
- **Exception: video frames, audio samples and haptics samples never go to the main actor.**
  The video callback calls `chiaki_renderer_present_frame` directly. Audio goes to the SDL
  audio queue directly. Haptics go to `ControllerFeedbackSink.haptics` directly.
- A class that holds a C pointer is `final`, marked `@unchecked Sendable`, and guards the
  pointer with a lock.

### CON-207. SDL

- `SDLRuntime` (`Sources/Core/`, written by TSK-201) is the only code that calls `SDL_Init` and
  `SDL_Quit`. It starts the `GAMECONTROLLER`, `JOYSTICK`, `AUDIO` and `SENSOR` subsystems once.
- `SDLRuntime.shared.start(allowJoystickBackgroundEvents:)` is called once by `AppModel`;
  `stop()` is called by `AppModel.shutdown()`.
- It runs the only SDL event pump, on the main actor. It sends controller events to the
  handler that Input registers (`controllerEventHandler`). Only Input reads them.
- It lists the audio devices in `audioOutputDevices` and `audioInputDevices` (observable),
  and calls `audioDevicesChanged`.
- TSK-203 and TSK-204 open their own audio devices and controllers with `SDL_OpenAudioDevice` and
  `SDL_GameControllerOpen`. They never init, quit or pump SDL.

### CON-208. Names in the shared Swift module

- `ChiakiMacCore` is one Swift module. Five tasks add code to it in parallel.
- In a wave 1 folder, each top-level type is `private` or `fileprivate`, or is nested in the
  area's namespace: `enum Session {}`, `enum Input {}`, `enum Hosts {}`, `enum SettingsUI {}`.
  TSK-201 declares the four namespaces in Core.
- Exceptions: the names that this contract lists (root views, factory functions, the two
  controller views).
- A helper that two areas need goes in Core. That is a contract change: stop and report.
- After each wave 1 merge, build `apple-fork` again.

## Merge order and integration

1. Merge **TSK-201**. Start wave 1 only after this merge.
2. Merge **TSK-202**, **TSK-203**, **TSK-204**, **TSK-205** and **TSK-206** in any order. None of them shares a file.
3. **Integration check** on `apple-fork` after all wave 1 merges:
   - a fresh full build: `scripts/build-macos.sh -b build-integration`;
   - `113 of 113 (100%) tests successful`, and `chiaki-macos-tests` passes with TSK-201's count plus
     the new tests that each wave 1 report states;
   - the Qt app still starts;
   - run `defaults delete com.chiaki.ChiakiMac` first; then `ChiakiMac.app` starts, imports
     the Qt settings and shows the PS5;
   - the owner streams with `ChiakiMac.app`: video, controller, audio.
4. The owner works through [PARITY.md](PARITY.md). Each open line becomes a new task.
5. A later plan deletes `gui/` and Qt, after the owner accepts PARITY.md.

## Owner decisions (2026-12-04, after wave 1)

These are settled. Do not reopen them. Wave 2 carries them out.

| # | Decision | Owner's choice |
|---|---|---|
| DEC-201 | Controller feedback (LED, player index, motion reset, mic LED, intensity) | Keep the contract as it is. These are accepted differences from the Qt app. |
| DEC-202 | Mic button on the controller | No callback. Mute from the stream menu only. |
| DEC-203 | Controller output when the app quits | Fix: `AppModel.shutdown()` calls `input.setStreaming(false, isPS5: false)`. (Task TSK-207) |
| DEC-204 | Controller and the app UI | The controller never controls the app UI. All controller input goes to the PlayStation, also while the stream menu is open. No controller combo opens the stream menu; only the keyboard shortcut does. (Task TSK-207) |
| DEC-205 | Key-name table, log folder, decoder list | Move them into Core, in a separate refactor PR. (Task TSK-208) |
| DEC-206 | This README's contract | Update it to match the code. (Task TSK-207) |
| DEC-207 | Profile export format | Plist only. No Qt `.ini` import. |
| DEC-208 | Renderer stats "queue depth" and "pending frame age" | Leave them out. |
| DEC-209 | VideoToolbox frame copy | Accept the copy for now. |
| DEC-210 | Build system | The owner prefers an Xcode project. Postpone it if it is too much work. (Task TSK-209: a spike that reports the cost first) |
| DEC-211 | Controllers and audio | Keep SDL2. |
| DEC-212 | PSN login | Keep `WKWebView` plus the paste-URL field. |
| DEC-213 | Settings domain | Own domain `com.chiaki.ChiakiMac`, one-time import from Qt. |
| DEC-214 | Steam shortcut, OpenGL fallback, `windowType`, command-line options | Drop all of them. (Task TSK-207) |
| DEC-215 | iOS frontend | Still deferred. Focus on macOS first. |
| DEC-216 | Stream menu × button | × closes the menu. A separate "Disconnect" button disconnects. This differs from the Qt app. (Task TSK-211) |
| DEC-217 | Cursor in a stream | Show the cursor while the stream menu is open, also if `hideCursor` is on. (Task TSK-211) |

## Wave 2: carry out the decisions

| Task | File | Branch | Runs |
|---|---|---|---|
| **TSK-207: decision fixes** | [TSK-207-decision-fixes.md](TSK-207-decision-fixes.md) | `native-ui/decision-fixes` | First. |
| **TSK-208: Core helpers refactor** | [TSK-208-core-helpers.md](TSK-208-core-helpers.md) | `native-ui/core-helpers` | After TSK-207 is merged. Its own PR. |
| **TSK-209: Xcode spike** | [TSK-209-xcode-spike.md](TSK-209-xcode-spike.md) | `native-ui/xcode-spike` | In parallel with TSK-207 and TSK-208. It edits build files only. Done: [TSK-209-REPORT.md](TSK-209-REPORT.md). |
| **TSK-210: Xcode project** | [TSK-210-xcode-project.md](TSK-210-xcode-project.md) | `native-ui/xcode-project` | After TSK-209. In parallel with TSK-208. The owner approved it after TSK-209-REPORT. |
| **TSK-211: owner feedback** | [TSK-211-owner-feedback.md](TSK-211-owner-feedback.md) | `native-ui/owner-feedback` | After the owner's first test. Fixes the manual address, the menu size, the cursor and the × button. |

## Checks that only the owner can do

- Pair a PS5 with the PIN and the PSN login.
- Stream: video quality against the Qt app, controller, audio, DualSense rumble and triggers.
- Work through PARITY.md.

## IDs

The items of this plan have `XXX-NNN` IDs (`docs/PROCESS.md` §2a). Commits before 2026-12-05
use the old IDs.

| ID | Old ID | Meaning |
|---|---|---|
| TSK-201 | W0 | the app skeleton |
| TSK-202 | R | the libplacebo renderer as a Qt-free C module |
| TSK-203 | S | session, stream view and audio |
| TSK-204 | I | controllers, keyboard and mouse |
| TSK-205 | H | hosts, discovery and pairing |
| TSK-206 | U | the settings screens |
| TSK-207 | F1 | carry out the owner's decisions |
| TSK-208 | F2 | move the shared helpers into Core (refactor PR) |
| TSK-209 | F3 | Xcode project spike |
| TSK-210 | F4 | make an Xcode project with `-x` |
| TSK-211 | F5 | fix the owner's first test findings |
| CON-201 | C1 | Build |
| CON-202 | C2 | App identity and permissions |
| CON-203 | C3 | Settings |
| CON-204 | C4 | Renderer API (`macos/Render/include/chiaki_render.h`) |
| CON-205 | C5 | Swift protocols (`Sources/Core/Contracts.swift`, written by TSK-201) |
| CON-206 | C6 | Threads and C callbacks |
| CON-207 | C7 | SDL |
| CON-208 | C8 | Names in the shared Swift module |
| DEC-201 | D1 | Controller feedback (LED, player index, motion reset, mic LED, intensity) |
| DEC-202 | D2 | Mic button on the controller |
| DEC-203 | D3 | Controller output when the app quits |
| DEC-204 | D4 | Controller and the app UI |
| DEC-205 | D5 | Key-name table, log folder, decoder list |
| DEC-206 | D6 | This README's contract |
| DEC-207 | D7 | Profile export format |
| DEC-208 | D8 | Renderer stats "queue depth" and "pending frame age" |
| DEC-209 | D9 | VideoToolbox frame copy |
| DEC-210 | D10 | Build system |
| DEC-211 | D11 | Controllers and audio |
| DEC-212 | D12 | PSN login |
| DEC-213 | D13 | Settings domain |
| DEC-214 | D14 | Steam shortcut, OpenGL fallback, `windowType`, command-line options |
| DEC-215 | D15 | iOS frontend |
| DEC-216 | D16 | Stream menu × button |
| DEC-217 | D17 | Cursor in a stream |
