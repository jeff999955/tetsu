# Task TSK-203: session, stream view and audio

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
(the plan index and the interface contract) first.

| | |
|---|---|
| Branch | `native-ui/session`, from `apple-fork` after TSK-201 is merged |
| Worktree | `../chiaki-ng-wsS` |
| Owns (edit only these) | `macos/Sources/Session/**`, `macos/Tests/Session/**` (includes TSK-201's stubs) |
| Must not edit | everything else; in particular `gui/`, `lib/`, `macos/Render/**`, `macos/Sources/Core/**` |
| Runs in parallel with | TSK-202, TSK-204, TSK-205, TSK-206 |

## 1. Why: the problem

The new app must stream. In the Qt app, `StreamSession` (`gui/src/streamsession.cpp`,
2,180 lines) owns one `ChiakiSession`. It also plays audio, runs the mic and shows the
stream screen (`StreamView.qml`, `StreamMenuWindow.qml`).

This task writes the Swift `StreamSession` and the stream screen. It uses the renderer
API (contract CON-204) for video and the input protocols (contract CON-205) for the controller. TSK-202 and
TSK-204 build those in parallel, so code against the contract and TSK-201's stubs only.

## 2. What to do

One commit per step. Build after each step with `scripts/build-macos.sh -m -n -b build-wsS`.

**Step 1. Session core** (`StreamSession.swift`). Implement `StreamSessionControlling`.
1. Build `ChiakiConnectInfo` from `StreamConnectInfo` and `SettingsStore`, as the constructor does (`streamsession.cpp:68-330`).
2. Choose the local video profile for local addresses and the remote profile for others (`:87-90`).
3. Call `chiaki_session_init`, `chiaki_session_start`, `chiaki_session_stop`, `chiaki_session_join`, `chiaki_session_fini`.
4. Handle every event of `StreamSession::Event` (`:1932`): connected, quit, login PIN request, rumble, trigger effects, haptics, motion reset.
5. Keep the quick retry on an early error quit (`:1941-1945`).
6. Implement `goHome`, `stop(sleep:)` (`GoToBed`, `:518`) and `enterLoginPin` (`:569`).
7. Use the callback pattern of contract CON-206 for every `lib/` callback.

**Step 2. Video path.**
1. Create the FFmpeg decoder with `chiaki_ffmpeg_decoder_init`. Use the `hw_decoder` setting. `auto` means `videotoolbox`.
2. In the frame-available callback, pull the frame and call `chiaki_renderer_present_frame`. Do not go through the main actor (contract CON-206).
3. Request an IDR frame as `RequestIDR` does (`:2102`).
4. Show the "can't display" message (`CantDisplayMessage`, `:2086`).

**Step 3. Stream view** (`StreamRootView.swift`, `MetalStreamView.swift`).
1. Make an `NSViewRepresentable` with a layer-backed `NSView` and a `CAMetalLayer`.
2. Create the renderer on the layer with `chiaki_renderer_create`. Pass the bundle's `Resources/shaders` folder.
3. Call `chiaki_renderer_resize` on each size or backing-scale change.
4. Send every key and mouse `NSEvent` to `ControllerStateSource.handle` (contract CON-205).
5. Implement full screen, double-click full screen (`fullscreenDoubleClick`), zoom, stretch and the zoom factor (`sZoomFactor`).
6. Hide the cursor while streaming when `hideCursor` is on.

**Step 4. Audio out** (`AudioOutput.swift`). Port `InitAudio`, `PushAudioFrame`, the ring buffer
and the drain thread (`:1036-1100`, `:1548-1770`). Use SDL2 audio (open decision 2). Get the devices from `SDLRuntime` (contract CON-207). Do not init or pump SDL. Use
`audioOutDevice`, `audioBufferSize` and `audioVolume`. Keep the opus decoder from `lib/`.

**Step 5. Microphone** (`Microphone.swift`). Port `InitMic` to `ReadMic` (`:1102-1426`): SDL2
capture, speexdsp noise and echo suppression, the opus encoder. Ask for permission with
`AVCaptureDevice.requestAccess(for: .audio)`, as `macMicPermission.m` does. Use
`startMicUnmuted`, `speechProcessing`, `noiseSuppressLevel` and `echoSuppressLevel`.

**Step 6. Controller link.** Send each state from `ControllerStateSource.onStateChanged` to
`chiaki_session_set_controller_state`. Send rumble, trigger and haptics events to
`ControllerStateSource.feedback`. Copy the haptics samples before you return (contract CON-205).

**Step 7. Stream overlays and menu.**
1. Port the stream menu (`StreamMenuWindow.qml`): volume, mic, display mode (Normal, Zoom, Stretch), video preset (Default, High Quality, HQ + Spatial, HQ + Adv Spatial, Custom), Placebo settings link, disconnect, sleep.
2. Open it from `ControllerStateSource.streamMenuRequested` when `streamMenuEnabled` is on.
3. Port the stats overlay (`showStreamStats`): bitrate, packet loss, dropped frames, and `chiaki_renderer_get_stats`.
4. Keep the packet-loss average over 10 samples every 200 ms (`streamsession.cpp:373-397`).
5. Port the login PIN prompt, the "connecting" and "connected" banners, and the quit error dialog from `StreamView.qml`.
6. Hide host names when `streamerMode` is on.

**Step 8. Sleep and wake.** Port `MacWakeSleep`: stop the session (sleep) when the Mac sleeps,
and start it again on wake. Use `NSWorkspace.willSleepNotification` and `didWakeNotification`.

**Step 9. Tests** (`macos/Tests/Session/`). Fill `SessionTests.all`.
1. The connect info: local and remote profiles, codec, bitrate, resolution, from a test `SettingsStore`.
2. The audio ring buffer: no loss, correct order, overflow handling.
3. The packet-loss average.
4. The quit-retry decision.

## 3. Expected result

Run each check yourself. Report the actual output lines.

1. `scripts/build-macos.sh -b build-wsS` succeeds. It prints `113 of 113 (100%) tests successful` and the macOS test line with TSK-201's count. State the count as TSK-201's count plus your new tests.
2. Run the app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-<task>` (contract CON-203). Delete that domain after the check. The app starts. The stub host view shows. The log has no errors for 10 s.
3. `grep -rn "Task { @MainActor" macos/Sources/Session` finds nothing (contract CON-206). The video, audio and haptics callbacks do not use `DispatchQueue.main`.
4. `git diff --stat apple-fork -- . ':!macos/Sources/Session' ':!macos/Tests/Session'` is empty.

Not your checks: a real stream, audio and mic. They need TSK-202, TSK-204, TSK-205, the owner and the PS5.
The integration step does them.
