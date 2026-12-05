# Task TSK-206: the settings screens

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
(the plan index and the interface contract) first.

| | |
|---|---|
| Branch | `native-ui/settings-ui`, from `apple-fork` after TSK-201 is merged |
| Worktree | `../chiaki-ng-wsU` |
| Owns (edit only these) | `macos/Sources/SettingsUI/**`, `macos/Tests/SettingsUI/**` (includes TSK-201's stubs) |
| Must not edit | everything else; in particular `gui/`, `macos/Sources/Core/**` (the settings schema), `macos/Sources/Input/**` |
| Runs in parallel with | TSK-202, TSK-203, TSK-204, TSK-205 |

## 1. Why: the problem

The owner asked for full parity. The settings are the largest part of the Qt UI:
- `SettingsDialog.qml` (3,058 lines, 8 tabs);
- `PlaceboSettingsDialog.qml` (1,192 lines);
- `PlaceboColorMappingDialog.qml` (940 lines);
- `DisplaySettingsDialog.qml` (193 lines);
- `ProfileDialog.qml` (87 lines).

TSK-201's `SettingsStore` already holds every setting with its key, type and default. This
task writes only the screens. It adds no settings. A missing setting is a contract change:
stop and report.

## 2. What to do

One commit per step. Build after each step with `scripts/build-macos.sh -m -n -b build-wsU`.

**General rules for every screen:**
- Bind each control to its `SettingsStore` property. Do not keep a copy.
- Use the label and the choices of the Qt screen. Keep the same order.
- Use a SwiftUI `Form` with `.formStyle(.grouped)`.
- Show the Qt help text as `.help()` text or a footnote.

**Step 1. Settings window** (`SettingsRootView.swift`). Make a `TabView` with the 8 Qt tabs:
General, Video, Stream, Audio/Wifi, Consoles, Keys, Controllers, Config. Add a "Settings
for:" profile picker at the top, as the Qt screen has.

**Step 2. General tab.** Hide cursor, full screen on double-click, show stream stats, streamer
mode, action on disconnect, action on suspend, weak Wi-Fi notification, stream menu
shortcut and combo, buttons by position, background controller events, auto-connect.

**Step 3. Video tab.** Local and Remote, PS4 and PS5 groups: resolution, FPS, bitrate, codec.
Custom resolution width and height. Hardware decoder (from `availableDecoders`), zero-copy,
window type, renderer backend (open decision 5), vertical sync, Vulkan deferred swap,
render preset, frame mixer, frame delivery. Buttons that open the placebo and display screens.

**Step 4. Stream tab.** Packet loss reported max, request IDR frame on FEC failure,
audio/video enabled, D-pad touchpad emulation and increment, D-pad combo, mouse touchpad,
keyboard as controller, rumble haptics, true haptics intensity, haptic override.

**Step 5. Audio/Wifi tab.** Output and input devices (list them with SDL), audio buffer size,
audio volume, start mic unmuted, speech processing, noise and echo suppression levels.

**Step 6. Consoles tab.** Registered consoles with delete. Hidden consoles with unhide. Do not
port the "Register New" button: pairing starts from the host list (task TSK-205). PARITY.md lists
this change for the owner.

**Step 7. Keys tab.** The key-to-button map. "Press any key to configure button or click
close". Store the map in `SettingsStore`.

**Step 8. Controllers tab.** Show `ConnectedControllersView()` and `ControllerMappingView()`
(contract CON-205). Input builds them; TSK-201's stubs stand in until TSK-204 is merged.

**Step 9. Config tab.** Profiles ("Manage Profiles": add, rename, delete, switch; port
`ProfileDialog.qml`). Log directory with an "Open" button, verbose logging, sanitize logs.
Export and import settings to a file (`Settings::ExportSettings`, `ImportSettings`,
`gui/src/settings.cpp`). About.

**Step 10. Placebo screens** (`PlaceboSettingsView.swift`, `PlaceboColorMappingView.swift`).
Port `PlaceboSettingsDialog.qml` and `PlaceboColorMappingDialog.qml` group by group:
upscaler, plane upscaler, downscaler, plane downscaler, frame mixer, deinterlace,
anti-ringing, deband, sigmoid, colour adjustment, peak detection, colour mapping, gamut
mapping, tone mapping. Keep the preset pickers and their effect on the detail fields.
Keep the link to the libplacebo options page (`openPlaceboOptionsLink`).

**Step 11. Display screen** (`DisplaySettingsView.swift`). Port `DisplaySettingsDialog.qml`:
display target contrast, peak, primaries and transfer.

**Step 12. Steam shortcut.** Do not port `SteamShortcutDialog.qml`. It is open decision 5.

**Step 13. Tests** (`macos/Tests/SettingsUI/`). Fill `SettingsUITests.all`.
1. Each preset picker sets the same detail values as the Qt dialog. Test the deband, sigmoid, peak detection and colour mapping presets.
2. Export, then import into a new test store: all values are equal.
3. Profile add, switch and delete change the active values.

## 3. Expected result

Run each check yourself. Report the actual output lines.

1. `scripts/build-macos.sh -b build-wsU` succeeds. It prints `113 of 113 (100%) tests successful` and the macOS test line with TSK-201's count. State the count as TSK-201's count plus your new tests.
2. Run the app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-<task>` (contract CON-203). Delete that domain after the check. The app starts. Open Settings (⌘,). Each of the 8 tabs and the 3 sub-screens opens. The log has no errors.
3. Write the coverage list: for each `Q_PROPERTY` in `gui/include/qmlsettings.h`, name the screen that shows it, or "not shown" with the reason. Put the list in your report.
4. `git diff --stat apple-fork -- . ':!macos/Sources/SettingsUI' ':!macos/Tests/SettingsUI'` is empty.

Not your check: that a changed placebo value changes the picture. TSK-202 and the integration
step check it.
