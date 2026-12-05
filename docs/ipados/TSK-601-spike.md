# Task TSK-601: spike, video frames on the iPad

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `ipados/spike`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsS` |
| Owns (edit only these) | `scripts/build-openssl-ios.sh` (new), `scripts/build-ipados.sh` (new), `cmake/Dependencies.cmake`, `cmake/ios/**` (new), root `CMakeLists.txt`, `lib/CMakeLists.txt`, `third-party/CMakeLists.txt`, `test/CMakeLists.txt`, `ipados/spike/**` (new), `docs/ipados/TSK-601-report.md` (new) |
| Must not edit | `macos/**`, `lib/src/**`, `lib/include/**` (report a needed change instead) |
| Runs in parallel with | Nothing |

## 1. Why: the problem

Nothing in the fork builds for iOS yet. Before the app work starts, the owner needs proof
that `lib/`, its libraries and the VideoToolbox decoder run on the iPad and receive frames.

## 2. What to do

Make one commit per step.

1. **OpenSSL for iOS.** Write `scripts/build-openssl-ios.sh`. It downloads one pinned OpenSSL
   3.x release, checks its SHA-256, and builds static `libcrypto` and `libssl` for
   `iphoneos` (arm64) and `iphonesimulator` (arm64), minimum 27.0. Output:
   `~/.cache/chiaki-deps/openssl-<version>-<sdk>/{include,lib}`. It does nothing if the output
   exists.
2. **speexdsp through CPM.** Add a pinned speexdsp archive (SHA-256) to
   `cmake/Dependencies.cmake`, compiled from its sources, used only for iOS builds. The Mac
   keeps Homebrew's speexdsp.
3. **CMake for iOS.** Make the root build configure with `CMAKE_SYSTEM_NAME=iOS`:
   `lib/`, `third-party/` (jerasure, gf-complete, nanopb) and opus build for arm64 iOS.
   `nanopb`'s generator and `protoc` run on the Mac. The macOS app and the CLI stay off on iOS.
   Write `scripts/build-ipados.sh -b <dir> [-s]` (CON-601 of the README: Xcode generator; `-s` for
   the Simulator; unsigned unless `CHIAKI_IOS_TEAM` is set).
4. **Unit tests in the Simulator.** Build `chiaki-unit` for the Simulator and run it with
   `xcrun simctl spawn`. Expect the same count as on the Mac. This answers risk RSK-601
   (gf-complete).
5. **Spike app** `ipados/spike/` (`ChiakiSpike.app`, bundle id `com.chiaki.ChiakiSpike`). No
   UI design: one SwiftUI text view with a log. It:
   - reads a profile `.plist` exported by the Mac app (Settings > Config > Export) from its
     Documents folder (`UIFileSharingEnabled`); it takes the first registered PS5 host and its
     address;
   - starts a session to that address with `chiaki_session_*` and the VT decoder
     (`chiaki_vt_decoder_*`);
   - shows and logs: connected, frames decoded, frames per second, resolution, codec;
   - stops after 60 s or on a button.

   Info.plist: `NSLocalNetworkUsageDescription`. No discovery, no registration, no input,
   no sound. Never commit a profile file.
6. **Report.** Write `docs/ipados/TSK-601-report.md`: the versions, the build commands, the
   problems met, and what TSK-602 must know (for example how CMake finds OpenSSL on iOS).

## 3. Expected result

- `scripts/build-macos.sh -b build-wsS` (Mac): `121 of 121 (100%) tests successful`,
  `85 of 85 macOS tests passed`. The Mac build does not change.
- `scripts/build-openssl-ios.sh` builds both SDKs. `lipo -info` of `libcrypto.a` shows arm64
  for each.
- `scripts/build-ipados.sh -s -b build-wsS-sim` builds; `chiaki-unit` in the Simulator prints
  `121 of 121 (100%) tests successful`.
- `scripts/build-ipados.sh -b build-wsS-ios` builds `ChiakiSpike.app` for the device
  (unsigned). `otool -L` on its binary shows only system frameworks and libraries.
- The spike app starts in the Simulator and shows "no profile" without a crash.

Not your check: the owner signs, installs, copies the exported profile and starts a stream.
The acceptance: the iPad shows "frames decoded" counting up at about 60 per second.
