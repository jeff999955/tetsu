# Parity checklist: ChiakiMac.app against the Qt app

The owner uses this list after the integration step. It is the acceptance test for
deleting `gui/`. Mark each line: **OK**, **Different (accepted)**, or **Missing**.
Each "Missing" line becomes a new task.

Test with the same profile in both apps. Use the owner's main profile, not a new one.

## 1. Start and settings

| # | Check | Task | Result |
|---|---|---|---|
| 1.1 | The app starts from the terminal: `build-<name>/macos/ChiakiMac.app/Contents/MacOS/ChiakiMac`. | W0 | v |
| 1.2 | The first start imports the Qt settings: registered PS5, manual hosts, video settings, placebo settings, profiles. | W0 | v |
| 1.3 | The Qt app still starts and keeps its own settings. | W0 | v |
| 1.4 | macOS asks for local network access one time. Discovery works after that. | W0, H | v |

## 2. Hosts and pairing

| # | Check | Task | Result |
|---|---|---|---|
| 2.1 | The PS5 shows in the list with its state (ready or standby). | H | v |
| 2.2 | Add a manual host by IP address. It stays after a restart. | H | v |
| 2.3 | Wake the PS5 from standby. | H | v |
| 2.4 | Hide a host. Unhide it from Settings → Consoles. | H, U | v |
| 2.5 | Delete a registration. | H, U | v |
| 2.6 | PSN login in the web view fills the account ID. | H | v |
| 2.7 | PSN login with a pasted redirect URL fills the account ID. | H | v |
| 2.8 | Pair a PS5 with the PIN. | H | v |
| 2.9 | Set a console PIN. The stream starts without the login PIN prompt. | H, S | v |
| 2.10 | Auto-connect starts the stream when the PS5 appears. | H | v |
| 2.11 | Keyboard navigation in the host list. The controller never moves the app UI (D4). | H | v |

## 3. Stream

| # | Check | Task | Result |
|---|---|---|---|
| 3.1 | The stream starts. The picture equals the Qt app at the same settings (1080p, 100 Mbps, H.265). | S, R | v |
| 3.2 | The unstable-connection indicator shows no more often than in the Qt app. | S, R | v |
| 3.3 | HDR: the picture is correct on an HDR display. | R | v |
| 3.4 | The stream starts in a normal window (D14). Double-click full screen. Zoom, stretch and zoom factor from the stream menu. | S | v |
| 3.5 | Each render preset (Default, High Quality, HQ + Spatial, HQ + Adv Spatial, Custom) changes the picture as in the Qt app. | R | v |
| 3.6 | The frame mixer and the upscaler setting have the same effect as in the Qt app. | R | v |
| 3.7 | The stats overlay shows bitrate, packet loss and dropped frames. It has no queue depth and no pending frame age (D8). | S | v |
| 3.8 | The stream menu opens with Command+O or Control+O only. No controller combo opens it (D4). The controller still controls the PS5 while the menu is open. Volume, mute, display mode and disconnect work. Mute is in the stream menu only: no mic button on the controller (D2). | S, I | v |
| 3.9 | Disconnect, and disconnect with sleep, as `disconnectAction` says. | S | v |
| 3.10 | Mac sleep stops the stream. Wake starts it again. | S | v |
| 3.11 | The cursor hides while streaming. | S | v |
| 3.12 | Streamer mode hides the host information. | S, H | v |

## 4. Audio

| # | Check | Task | Result |
|---|---|---|---|
| 4.1 | Game audio plays on the chosen output device. | S | v |
| 4.2 | The volume setting works. | S | v |
| 4.3 | The mic works, with noise and echo suppression. (The owner does not use the mic. Owner decides if this line counts.) | S | Not tested: the owner does not use the mic. |

## 5. Controller and keyboard

| # | Check | Task | Result |
|---|---|---|---|
| 5.1 | A DualSense works: buttons, sticks, triggers, touchpad, motion. No LED colour, no player index and no motion reset (D1). | I | v |
| 5.2 | Rumble works, with the intensity setting. The DualSense intensity byte is not sent (D1). | I | v |
| 5.3 | Adaptive trigger effects work. | I | v |
| 5.4 | DualSense haptics over USB work. | I | v |
| 5.5 | Controller mapping: change a button, reset, apply. It stays after a restart. | I | v |
| 5.6 | Keyboard as controller, with the key map from Settings → Keys. | I, U | v |
| 5.7 | Mouse as touchpad. | I | v |
| 5.8 | D-pad touchpad emulation. | I | v |
| 5.9 | Background controller events. | I | v |

## 6. Settings screens

| # | Check | Task | Result |
|---|---|---|---|
| 6.1 | Each of the 8 tabs shows the same settings as the Qt app. Use U's coverage list. | U | v |
| 6.2 | The placebo screen and the colour mapping screen show every group. | U | v |
| 6.3 | The display screen works. | U | v |
| 6.4 | Profiles: add, rename, switch, delete. | U | v |
| 6.5 | Export settings to a plist file. Import it again. No Qt `.ini` import (D7). | U | v |
| 6.6 | Log directory, verbose logging, sanitized logs. | U | v |

## 7. Changes that the owner must accept or reject

| # | Item | In the Qt app | Plan |
|---|---|---|---|
| 7.1 | Steam shortcut dialog | `SteamShortcutDialog.qml` | Dropped (D14). |
| 7.2 | OpenGL fallback renderer | `rendererBackend`, `handleVulkanRendererFallback` | Dropped (D14). Vulkan only. |
| 7.3 | `windowType` | Several window modes | Dropped (D14). The stream starts in a normal window. |
| 7.4 | Command-line options | `--profile`, stream on start, exit on stream end | Dropped (D14). |
| 7.5 | "Register New" in Settings → Consoles | In the settings | Pairing starts from the host list only. |
| 7.6 | PSN login view | WebEngine view, external browser by default | `WKWebView` plus paste field. |
| 7.7 | Settings storage | `com.chiaki.Chiaki` | `com.chiaki.ChiakiMac`, imported one time. |
| 7.8 | VideoToolbox frame copy | Copies each VideoToolbox frame to a software frame (`qmlmainwindow.cpp`) | Same copy, in `macos/Render/src/frames.c`. Accepted for now (D9). |
