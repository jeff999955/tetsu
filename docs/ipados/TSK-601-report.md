# Task TSK-601 report: spike, video frames on the iPad

Branch `ipados/spike`, from `plan/ipados` (920f450c). Written 2026-12-04.

## 1. Result

| Check | Result |
|---|---|
| Mac build (`scripts/build-macos.sh -b build-wsS`) | `121 of 121 (100%) tests successful`, `85 of 85 macOS tests passed`. Same as the base. |
| `scripts/build-openssl-ios.sh` | Both SDKs build. `lipo -info` shows `arm64` for each. |
| `scripts/build-ipados.sh -s -b build-wsS-sim` | Builds. `chiaki-unit` in the Simulator: **`116 of 121 (96%)`**. See §4. |
| `scripts/build-ipados.sh -b build-wsS-ios` | Builds `ChiakiSpike.app` (unsigned). `otool -L` lists only `/System/Library/…` and `/usr/lib/…`. |
| Spike app in the Simulator | Shows "Status: no profile" with no crash. |
| Risk RSK-601 (gf-complete) | **Closed.** gf-complete and jerasure build for arm64 iOS. All FEC tests pass in the Simulator. |

## 2. Versions

| Part | Version | Source |
|---|---|---|
| Xcode | 27.2 (27B48), SDKs iphoneos27.2 and iphonesimulator27.2 | this Mac |
| Minimum iPadOS | 27.0 | root `CMakeLists.txt`, the same number as macOS |
| OpenSSL | 3.6.4, SHA-256 `9bffaa1a…7333ef` | `scripts/build-openssl-ios.sh` (the same version as Homebrew's `openssl@3` on the Mac) |
| speexdsp | 1.2.1, SHA-256 `8c777343…aeb54d3d` | CPM, `cmake/Dependencies.cmake`, iOS only |
| opus | 1.6.1 | CPM, as on the Mac |
| jerasure, gf-complete, nanopb | submodules | `third-party/`, as on the Mac |
| CMake | 4.4.4 | Homebrew |

## 3. Build commands

```sh
scripts/build-openssl-ios.sh                    # both SDKs; does nothing if they exist
scripts/build-ipados.sh -s -b build-wsS-sim     # Simulator: lib, tests, spike app
scripts/build-ipados.sh -s -b build-wsS-sim -u <device>   # also runs chiaki-unit in that Simulator
scripts/build-ipados.sh -b build-wsS-ios        # device, unsigned
CHIAKI_IOS_TEAM=<team id> scripts/build-ipados.sh -b build-ipados   # device, signed
CHIAKI_IOS_TEAM=<team id> scripts/build-ipados.sh -x -b build-ipados  # Xcode project only
```

`build-ipados.sh` calls `build-openssl-ios.sh` for its SDK. It uses the same `.venv` rule as
`build-macos.sh`.

Outputs (Release):
- `<dir>/ipados/spike/Release-iphoneos/ChiakiSpike.app`
- `<dir>/ipados/spike/Release-iphonesimulator/ChiakiSpike.app`
- `<dir>/test/Release-iphonesimulator/chiaki-unit`

## 4. Problem: 5 VideoToolbox tests fail in the Simulator

`chiaki-unit` in the iOS 27.2 Simulator (iPad Pro 11-inch M5) prints `116 of 121 (96%)`. The 5 failures are all in
`test/vtdecoder.c`:

| Test | Assertion |
|---|---|
| `hdr10_metadata` | `mastering == 1 (3 == 1)`: after the injection the first frame has 3 mastering SEI messages, not 1 |
| `loss_h264` | `s.result.frames == 23 (13 == 23)` |
| `loss_hevc10` | `s.result.frames == 23 (22 == 23)` |
| `lost_frame_hevc10` | `s.false_returns >= 1 (0 >= 1)` |
| `pps_change` | `s.result.frames == 20 (10 == 20)` |

All the other tests pass: FEC, Takion, crypto, regist, and the plain VideoToolbox decode tests
(`decode_h264`, `decode_hevc8`, `decode_hevc_main10`, `resolution_change`, `frames_lost`).

What I found:
- These tests encode a stream with the VideoToolbox *encoder*, damage it, and check exactly how
  the *decoder* recovers. In the Simulator both are software codecs (`decode_hevc8` takes 3.6 s
  and 15 s of CPU). The log shows errors that the Mac does not give: `unrecognised property key`,
  `Error starting decode`, status -8969 and -12909.
- In `loss_h264` and `pps_change`, the Simulator's decoder does not decode the frames after the
  next IDR frame. On the Mac it does.
- I did not change `test/vtdecoder.c` or `lib/src/vtdecoder.c`: they are outside my file set.

What I think: the Simulator's software VideoToolbox behaves differently. The iPad has the same
hardware decoder family as the Mac, so I expect the device to behave like the Mac. **I could not
check that: it needs a device.** The owner's spike test (§6) is the first real check of the
decoder on the iPad.

What TSK-602 must decide (it needs `test/vtdecoder.c` or `test/main.c`): skip these 5 tests in the
Simulator (`TARGET_OS_SIMULATOR`), or accept 116 as the Simulator count. Until then, the
Simulator count is 116 of 121, not 121.

## 5. What TSK-602 must know

1. **How CMake finds OpenSSL on iOS.** `cmake/ios/ChiakiIOS.cmake` reads `OPENSSL_VERSION` from
   `scripts/build-openssl-ios.sh`. It sets `OPENSSL_INCLUDE_DIR`, `OPENSSL_CRYPTO_LIBRARY` and
   `OPENSSL_SSL_LIBRARY` to `~/.cache/chiaki-deps/openssl-<version>-<sdk>` before
   `find_package(OpenSSL)`. Exact paths are needed: the iOS find root path hides other folders.
   `CHIAKI_DEPS_DIR` changes `~/.cache/chiaki-deps`.
2. **One build folder is for one SDK.** The OpenSSL path depends on `CMAKE_OSX_SYSROOT`. Do not
   switch Xcode between a device and a Simulator in one folder. The script uses separate folders.
3. **protoc** runs on the Mac. `ChiakiIOS.cmake` finds it with `NO_CMAKE_FIND_ROOT_PATH` and
   caches it as `PROTOC` and `nanopb_PROTOC_PATH`.
4. **speexdsp on iOS** is the target `SpeexDSP::SpeexDSP`. The Mac app links
   `PkgConfig::SpeexDSP`. TSK-602 must link the right one per platform in `macos/CMakeLists.txt`.
5. **Executables are bundles on iOS.** CMake makes every iOS executable an app bundle.
   `test/CMakeLists.txt` sets `MACOSX_BUNDLE OFF` on `chiaki-unit`, so
   `xcrun simctl spawn <device> <path> --no-fork` runs it. Use the same for the iPadOS test runner (CON-609).
6. **Swift version in the Xcode generator.** `Swift_LANGUAGE_VERSION 6` puts `-swift-version 6`
   in `OTHER_SWIFT_FLAGS` next to `SWIFT_VERSION = 4.0`. Xcode then warns "language mode was
   overridden". Set `XCODE_ATTRIBUTE_SWIFT_VERSION 6.0` instead (as `ipados/spike/CMakeLists.txt`
   does). `scripts/build-macos.sh -x` probably has the same warning.
7. **Info.plist.** Do not put `UIDeviceFamily` in the plist. Set `XCODE_ATTRIBUTE_TARGETED_DEVICE_FAMILY "2"`.
   `UIRequiresFullScreen` is deprecated since iOS 26: leave it out.
8. **The root options.** On iOS, `CHIAKI_ENABLE_MACOS_APP` and `CHIAKI_ENABLE_CLI` are forced OFF.
   `CHIAKI_ENABLE_IPADOS_SPIKE` is ON. TSK-602 will add the `ChiakiPad` app beside it or replace it.
9. **Harmless build lines.** The Xcode build prints the following lines. They do not stop the build:
   - `ld: warning: search path '…/usr/lib/swift/Release-iphonesimulator' not found` (from CMake's Xcode generator);
   - with `-quiet`, one line `error: the following command failed with exit code 0 but produced no further output`. The build succeeds. A verbose build shows only the `appintentsmetadataprocessor` "Metadata extraction skipped" warning at that step.
10. **lib/ warnings.** The iOS SDK adds `-Wshorten-64-to-32` warnings in `lib/src/utils.h` and
    `streamconnection.c`. They are not errors. I did not change `lib/`.
11. **The spike session.** `ipados/spike/Shim/spike_session.c` is a minimal session: 1080p, 60 fps,
    H.265 8 bit on a PS5, no audio sink, no haptics sink. lib/ accepts the missing sinks. A
    synthetic profile with fake keys and the address 127.0.0.1 ran in the Simulator. Init, start,
    the connection error, quit, stop and join all worked with no crash. The synthetic file was
    deleted and never committed.

## 6. Steps for the owner: install the spike on the iPad

You need: the Mac, the iPad (M-series, iPadOS 27), a USB cable, your Apple ID, the PS5 on the
same network. The PS5 must be registered in the Mac app.

### 6.1 Prepare Xcode and the iPad (once)

1. On the Mac, open Xcode > Settings > Accounts.
2. Click + and sign in with your Apple ID. A "Personal Team" appears.
3. Select the team. Click Manage Certificates, then + > Apple Development.
4. In Terminal, show your team ID:
   ```sh
   security find-certificate -c "Apple Development" -p | openssl x509 -noout -subject
   ```
   The team ID is the `OU=` value (10 characters).
5. Connect the iPad to the Mac with the cable. On the iPad, tap Trust.
6. On the iPad, open Settings > Privacy & Security > Developer Mode. Turn it on. Restart the iPad.

### 6.2 Build and install (Terminal)

1. In the repository, build the signed app:
   ```sh
   CHIAKI_IOS_TEAM=<team id> scripts/build-ipados.sh -b build-ipados
   ```
2. Find the iPad's identifier:
   ```sh
   xcrun devicectl list devices
   ```
3. Install the app:
   ```sh
   xcrun devicectl device install app --device <identifier> \
     build-ipados/ipados/spike/Release-iphoneos/ChiakiSpike.app
   ```

### 6.2b Build and install with Xcode (instead of 6.2)

1. Make the project:
   ```sh
   CHIAKI_IOS_TEAM=<team id> scripts/build-ipados.sh -x -b build-ipados
   open build-ipados/chiaki.xcodeproj
   ```
2. Select the scheme `ChiakiSpike` and your iPad as the destination.
3. Click Run.

If Xcode says the bundle ID `com.chiaki.ChiakiSpike` is not available, add
`-DCHIAKI_SPIKE_BUNDLE_ID=com.<yourname>.ChiakiSpike` to the cmake call, or change it in the
target's Signing & Capabilities tab.

### 6.3 Trust the app (once per Apple ID)

1. On the iPad, open Settings > General > VPN & Device Management.
2. Tap your Apple ID under Developer App. Tap Trust.

A free Apple ID gives 7 days. After that, install again (6.2).

### 6.4 Copy the profile

1. On the Mac, open ChiakiMac.app with your normal settings.
2. Open Settings > Config > Export settings to file. Save `chiaki-ng-<profile>.plist`.
3. Open Finder. Select the iPad in the sidebar. Open the Files tab.
4. Drag the `.plist` onto ChiakiSpike.
5. If the profile has no manual host for the PS5 (the Mac found it by discovery), also drag a
   text file `host.txt`. Its first line is the PS5's IP address, for example `192.168.1.20`.
6. After the test, delete the `.plist` from the iPad in the same Files tab. It holds the
   PS5 keys.

### 6.5 Run it

1. Wake the PS5 (it must be on, not in rest mode: the spike cannot wake it).
2. Open ChiakiSpike on the iPad. Allow Local Network access when iPadOS asks.
3. If you allowed access after the first attempt failed, tap Start.

What the app should show:
- The log: `profile chiaki-ng-….plist: <PS5 name>, MAC …` and `address … (manual host in the profile)` or `(host.txt)`.
- `Status: connected`.
- `Frames decoded` counts up at about 60 per second. `Frames per second` is near 60.
- `Resolution: 1920x1080`. `Codec: H265 (420v)`.
- A log line every 5 s, for example `600 frames decoded, 59.9 fps, 1920x1080, H265 (420v), lost 0`.
- After 60 s, or when you tap Stop: `stopped: … ; N frames decoded`.

The screen shows no picture, and there is no sound. This is correct: the spike only counts frames.

If it fails, read the log lines in the app. `Status: no profile` means that no `.plist` is in
Documents. `quit: …` gives lib/'s reason. If the PS5 asks for a login PIN, the spike cannot
enter it: turn off the PIN on the PS5 for this test.

Acceptance (TSK-601-spike.md §3): "Frames decoded" counts up at about 60 per second.
