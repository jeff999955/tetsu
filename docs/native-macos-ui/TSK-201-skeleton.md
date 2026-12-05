# Task TSK-201: the app skeleton

One agent does this whole task. Read `AGENTS.md` (repo root) and [README.md](README.md)
(the plan index and the interface contract) first.

| | |
|---|---|
| Branch | `native-ui/skeleton`, from `apple-fork` |
| Worktree | `../chiaki-ng-ws0` |
| Owns (edit only these) | root `CMakeLists.txt`, `scripts/build-macos.sh`, `macos/CMakeLists.txt`, `macos/Info.plist.in`, `macos/Bridge/**`, `macos/Sources/App/**`, `macos/Sources/Core/**`, `macos/Tests/Runner/**`, `macos/Tests/Core/**`, `macos/Tests/Fixtures/**`, `macos/Render/CMakeLists.txt`, `macos/Render/include/chiaki_render.h`, `macos/Render/src/render_stub.c`, and the stub files in step TSK-201 step 7 |
| Must not edit | `lib/`, `gui/`, `test/`, `cmake/`, `third-party/`, `docs/`, `PLAN.md` |
| Runs in parallel with | Nothing. Wave 1 starts after this task is merged. |

## 1. Why: the problem

Five wave 1 tasks build the new app in parallel. A new app has files that every feature
touches: the build files, the settings schema, the module map and `Info.plist`. If these
files belong to no single task, every task edits them, and the merges conflict.

This task makes all shared files once. It also proves that the hard parts work before
five agents depend on them:
- CMake builds a SwiftUI app bundle.
- Swift calls `lib/` (C).
- The app reads the Qt app's settings.

## 2. What to do

One commit per step. Build after each step with `scripts/build-macos.sh -n -b build-ws0`.

**Step 1. Add the build option.**
1. In the root `CMakeLists.txt`, add `option(CHIAKI_ENABLE_MACOS_APP "Native macOS app" ON)`.
2. Enable it only on Apple. When it is on, call `enable_language(Swift)` and `add_subdirectory(macos)`.
3. Require the Ninja generator for it. Stop with a clear message for other generators.

**Step 2. Write `macos/CMakeLists.txt`.** Make the four targets of contract CON-201:
1. `CChiakiRender`: `add_subdirectory(Render)`. Write `macos/Render/CMakeLists.txt`: a static library from `src/*.c`, public include folder `include/`. TSK-202 owns this file after TSK-201.
2. `ChiakiMacCore`: glob `Sources/{Core,Session,Input,Hosts,SettingsUI}/**/*.swift` with `CONFIGURE_DEPENDS`.
3. `ChiakiMac`: `MACOSX_BUNDLE` from `Sources/App/**/*.swift`. Output name `ChiakiMac`.
4. `chiaki-macos-tests`: executable from `Tests/**/*.swift`. Link `ChiakiMacCore`. Add it to CTest.
5. Copy each `macos/Render/shaders/*.glsl` into `ChiakiMac.app/Contents/Resources/shaders/`. Use a glob, so TSK-202 can add files.
6. Set Swift language mode 6 and `-strict-concurrency=complete` on all Swift targets.
7. Link `chiaki-lib`, SDL2, speexdsp, FFmpeg (`avcodec`, `avutil`), libplacebo and Vulkan (MoltenVK). Use the same find calls as `gui/CMakeLists.txt`.

**Step 3. Write `macos/Info.plist.in`** with the keys of contract CON-202.
- `NSLocalNetworkUsageDescription`: "ChiakiMac finds and connects to your PlayStation on the local network."
- `NSMicrophoneUsageDescription`: copy the text from `gui/MacOSXBundleInfo.plist.in:33-34`.
- `CFBundleIdentifier` `com.chiaki.ChiakiMac`. `LSMinimumSystemVersion` `27.0`.

**Step 4. Make the `CChiaki` module (`macos/Bridge/`).**
1. Write `module.modulemap` with an umbrella header `CChiaki.h`.
2. Include the `lib/` headers that the app uses: `session.h`, `discoveryservice.h`, `regist.h`, `ffmpegdecoder.h`, `controller.h`, `log.h`, `random.h`, `opusdecoder.h`, `opusencoder.h`.
3. Include `SDL.h` and `speex/speex_echo.h`, `speex/speex_preprocess.h`.
4. Put the build folder's generated include folder first in the search path, so `chiaki/config.h` comes from the build. Add a CMake check that fails if the tracked `lib/include/chiaki/config.h` is found first.
5. Write the module map for `CChiakiRender` the same way, over `macos/Render/include/chiaki_render.h`.

**Step 5. Write the renderer header and the stub.**
1. Write `macos/Render/include/chiaki_render.h` exactly as contract CON-204.
2. Fill `ChiakiRenderParams`: one field for each `placebo*` and `display*` property in `gui/include/qmlsettings.h`. Use snake_case. Use the types and defaults of `gui/src/settings.cpp`.
3. Add `ChiakiRenderMode` with `CHIAKI_RENDER_MODE_NORMAL`, `_ZOOM`, `_STRETCH`.
4. Write `macos/Render/src/render_stub.c`. It returns a handle, frees each frame and returns zero stats.

**Step 6. Write `Sources/Core/`.**
1. `Contracts.swift`: the protocols and value types of contract CON-205. Add `StreamState`, `StreamStats`, `StreamConnectInfo`, `RegisteredHost`, `TriggerEffects`, `HostEntry`.
2. `SettingsStore.swift`: an `@Observable @MainActor` class over `UserDefaults(suiteName: "com.chiaki.ChiakiMac")`.
   - Add one typed property for each property in `gui/include/qmlsettings.h`. Use the Qt key names and defaults.
   - Add the registered hosts, manual hosts, hidden hosts and controller mappings as typed arrays.
   - Add the profiles (contract CON-203).
   - Add `func renderParams() -> ChiakiRenderParams`.
3. `QtSettingsImport.swift`: `importFromQt()` as contract CON-203. Read `com.chiaki.Chiaki`, `com.chiaki.pl_render_params` and each `com.chiaki.Chiaki-<profile>`. Never write to them.
4. `Log.swift`: a `ChiakiLog` bridge that sends `lib/` log lines to `os.Logger` and to stderr.
5. `Unmanaged+Callback.swift`: helpers for the callback pattern of contract CON-206.
6. `SDLRuntime.swift`: contract CON-207.
7. `Namespaces.swift`: `enum Session {}`, `enum Input {}`, `enum Hosts {}`, `enum SettingsUI {}` (contract CON-208).
8. Make the settings domain injectable (`SettingsStore(suiteName:)`, `CHIAKI_MAC_SETTINGS_SUITE`), as contract CON-203 says.

**Step 7. Write the app shell and the stubs.**
1. `Sources/App/ChiakiMacApp.swift`: `@main`, one `WindowGroup`, and a `Settings` scene.
2. `Sources/App/AppModel.swift`: owns `SettingsStore`, the session and the input. It calls `importFromQt()` on the first start.
3. Root navigation: `HostsRootView` when idle, `StreamRootView` while streaming. The `Settings` scene shows `SettingsRootView`.
4. Write one stub for each wave 1 folder. Each stub compiles and shows the area name:
   - `Sources/Session/SessionStub.swift`: `StreamRootView` and `makeStreamSession()`, with a session that does nothing.
   - `Sources/Input/InputStub.swift`: `makeInput()`, with an input that does nothing. Also the views `ControllerMappingView` and `ConnectedControllersView` (contract CON-205).
   - `Sources/Hosts/HostsStub.swift`: `HostsRootView`.
   - `Sources/SettingsUI/SettingsUIStub.swift`: `SettingsRootView`.
   - `Tests/Session/SessionTests.swift`, `Tests/Input/InputTests.swift`, `Tests/Hosts/HostsTests.swift`, `Tests/SettingsUI/SettingsUITests.swift`: each one `static let all: [TestCase] = []`.
5. The idle stub view shows the `lib/` version (`CHIAKI_VERSION` or `chiaki_error_string(CHIAKI_ERR_SUCCESS)`). This proves that Swift links `lib/`.

**Step 8. Write the test runner and the Core tests.**
1. `Tests/Runner/main.swift`: runs `CoreTests.all`, `SessionTests.all`, `InputTests.all`, `HostsTests.all` and `SettingsUITests.all`.
2. The runner prints `N of N macOS tests passed`. It exits non-zero on a failure. Report your N: wave 1 tasks state their count as TSK-201's N plus their new tests.
3. `Tests/Fixtures/`: make a **synthetic** Qt settings plist and a synthetic placebo plist.
   - Copy the key layout and the value types from the real Qt plists. Read them with `plutil -p`, and look at the key names and the types only.
   - Use invented values for keys, MAC addresses and IDs. **Never copy a value from the owner's plist.** It holds pairing keys and the PSN account ID.
   - Look for values that QSettings writes as strings, such as `@ByteArray(` or `@Variant(`. Handle them in the import, and put one in the fixture.
4. `Tests/Core/`: test the import against the fixtures:
   - a registered host with `Data` keys;
   - `.size` arrays;
   - a profile;
   - a placebo value;
   - a second import that changes nothing.
5. Test that each `SettingsStore` default matches `gui/src/settings.cpp` for at least 10 named settings.

**Step 9. Update `scripts/build-macos.sh`.**
1. Add the flag `-m`: build `lib/` and `macos/` without Qt (`-DCHIAKI_ENABLE_GUI=OFF`).
2. After `chiaki-unit`, run `chiaki-macos-tests` when it exists.
3. Show the new flag in `-h`.

## 3. Expected result

Run each check yourself. Report the actual output lines.

1. `scripts/build-macos.sh -b build-ws0` succeeds. It prints `113 of 113 (100%) tests successful` and `N of N macOS tests passed`.
2. `scripts/build-macos.sh -m -b build-ws0-m` succeeds without Qt.
3. `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-w0 build-ws0/macos/ChiakiMac.app/Contents/MacOS/ChiakiMac` starts. It shows a window with the `lib/` version. Run it for 10 s. The log has no errors.
4. `build-ws0/gui/chiaki.app` still starts.
5. `plutil -p build-ws0/macos/ChiakiMac.app/Contents/Info.plist` shows `NSLocalNetworkUsageDescription` and `NSMicrophoneUsageDescription`.
6. Add an empty `.swift` file in `macos/Sources/Hosts/`. Configure again. The build picks it up without a CMake edit. Delete the file.
7. `git diff --stat apple-fork -- lib gui test cmake third-party docs PLAN.md` is empty.
8. `grep -rn "rp_regist_key\|psn_account_id" macos/Tests/Fixtures` shows only invented values.

After check 3, run `defaults delete com.chiaki.ChiakiMac.test-w0`. Never run the app without the variable.

Not your check: the owner's real settings import. The owner checks it in the integration step.
