# TSK-209 report: Xcode project spike

Task: [TSK-209-xcode-spike.md](TSK-209-xcode-spike.md). Decision: DEC-210. Branch: `native-ui/xcode-spike`.
Tools: CMake 4.4.4, Xcode 27.2 (27B48), Swift 6.4.2.

## 1. Result in short

- The CMake Xcode generator works. It builds `ChiakiMac` and `chiaki-macos-tests`.
- It needs a one-line change in the root `CMakeLists.txt`. This task does not own that file.
- So this branch commits no build change and no `-x` flag. The exact diffs are in §5.
- The full cost is about 30 changed lines in three files.

## 2. Step 1: the CMake Xcode generator

The root `CMakeLists.txt` stops the configure for every generator that is not Ninja:

```cmake
# CMake builds Swift only with the Ninja generators (and Xcode, which the fork does not use)
if(NOT CMAKE_GENERATOR MATCHES "^Ninja")
	message(FATAL_ERROR ...)
```

For the measurement, I changed this line in the worktree only. Then I reverted it
(`git checkout -- CMakeLists.txt`). `git status --short` was empty after the revert.

Configure command: the same arguments as `scripts/build-macos.sh`, with `-G Xcode`,
`-DCHIAKI_ENABLE_GUI=OFF`, `-DCHIAKI_ENABLE_STEAM_SHORTCUT=OFF` and
`-DCMAKE_XCODE_GENERATE_SCHEME=ON`.

| Check | Result |
|---|---|
| Configure into `build-wsF3-xcode` | Pass. 24 s. Makes `build-wsF3-xcode/chiaki.xcodeproj`. |
| Schemes | `ChiakiMac`, `ChiakiMacCore`, `chiaki-macos-tests`, `CChiakiRender`, `chiaki-lib`, `chiaki-unit` and others. |
| `xcodebuild -scheme ChiakiMac -configuration Release build` | Pass. `** BUILD SUCCEEDED **`. 20 s. |
| Same, Debug (the Xcode.app default) | Pass. `** BUILD SUCCEEDED **`. |
| Build without `CPATH` (Xcode.app does not get it) | Pass, also after `clean build`. |
| Signing | Xcode signs ad hoc by itself. `codesign -v` passes. No team, no `CODE_SIGNING_ALLOWED=NO` needed. |
| App output | `build-wsF3-xcode/macos/Release/ChiakiMac.app` (per configuration folder). |
| App runs with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-f3` | Pass. It ran 12 s, then I stopped it. I deleted the domain after the run. |
| `chiaki-macos-tests` from the Xcode build | Pass. `60 of 60 macOS tests passed` (Ninja baseline: 60 of 60). |
| SwiftUI previews in Xcode | Not run: needs the owner. Note: the sources have no `#Preview` blocks yet. |

App log of the 12 s run (no warnings, no errors):

```
[I] Input: 0 controller(s) connected
[chiaki] [I] Discovery Service detected new host with id 68286C564B5A
[ChiakiMac] Discovered PS5 (ready)
```

### Problems found

1. **Root guard.** The root `CMakeLists.txt` rejects Xcode. Fix: accept `Xcode` in the
   regex (one line, §5.1). The task does not own the file.
2. **Shaders went to the wrong bundle.** The shader copy writes to `macos/ChiakiMac.app`.
   Xcode builds the app in `macos/Release/ChiakiMac.app`. So the Xcode app had no
   shaders. A 12 s run does not load shaders, so the run alone does not show this.
   Fix: with Xcode, use `MACOSX_PACKAGE_LOCATION`. Xcode copies them in its Resources
   phase (§5.2). I tested the fix: Release and Debug bundles hold all three `.glsl` files,
   and `codesign -v` passes. The Ninja path stays the same.
3. **More compiler warnings.** Xcode adds its default flags, for example
   `-Wshorten-64-to-32`. The Release build printed 170 warnings, nearly all in
   `third-party/` and `lib/`. They do not stop the build.

## 3. Step 2: the other ways (on paper only)

| | A. CMake Xcode generator (tested) | B. XcodeGen or Tuist | C. Hand-made `.xcodeproj` |
|---|---|---|---|
| Setup work | 3 files, about 30 lines (§5). | Install XcodeGen or Tuist (Homebrew or Mise: needs the owner's approval). Write `project.yml` or `Project.swift`. Add a CMake prebuild for `chiaki-lib`, `CChiakiRender` and the pinned libraries. Copy into Xcode settings: the `config.h` include order, the `Bridge/` module map path, the Swift flags, the Homebrew library paths. | Same CMake prebuild as B. Make the project in Xcode by hand. Copy the same settings by hand. |
| Merge-conflict risk | None. The project is made in the build folder and is not committed. | Low. The spec file globs folders, so a new `.swift` file does not change it. Settings changes can conflict. | High. `project.pbxproj` lists every file. Each new `.swift` file changes it. Parallel tasks conflict on it. |
| Effect on the agent workflow | None. Ninja stays the default. Agents keep `scripts/build-macos.sh`. | Agents need the tool installed, or the owner runs it. Two build descriptions (CMake and the spec) can drift apart. | Breaks contract CON-201 ("adding a file never edits this file"). Agents must edit `project.pbxproj`, which is hard to edit without Xcode. Two build descriptions drift apart. |
| Fit with the libraries | CMake already finds or builds all of them. | Needs a prebuild step and fixed paths to its output. | Same as B. |

### Limits of way A

- Do not add files with Xcode's "New File" menu. Xcode puts them in the generated project
  only. The next CMake run removes them. Make the file on disk in the right folder.
  Then build: the `ZERO_CHECK` target runs CMake again and finds the file (`CONFIGURE_DEPENDS`).
- Changes made in Xcode's build settings are lost too. Put settings in `macos/CMakeLists.txt`.
- Previews are not checked (see the table in §2).

## 4. Step 3 and step 4: what I did

- Step 1 works, but needs a file outside my set (root `CMakeLists.txt`).
- The task and the coordinator say: then stop and commit no build change.
- So I did not add `-x` to `scripts/build-macos.sh`. I did not commit the
  `macos/CMakeLists.txt` change. Both are ready in §5.
- After the revert, `scripts/build-macos.sh -b build-wsF3` still gives 113 of 113 and
  60 of 60.

## 5. The changes for a follow-up task

### 5.1 Root `CMakeLists.txt` (not owned by TSK-209)

```diff
 if(CHIAKI_ENABLE_MACOS_APP)
 	# CMake builds Swift only with the Ninja generators (and Xcode, which the fork does not use)
-	if(NOT CMAKE_GENERATOR MATCHES "^Ninja")
+	if(NOT CMAKE_GENERATOR MATCHES "^(Ninja|Xcode)")
```

Also update the comment and the error text to name Xcode.

### 5.2 `macos/CMakeLists.txt` (tested, not committed)

```cmake
file(GLOB CHIAKI_MAC_SHADERS CONFIGURE_DEPENDS
	"${CMAKE_CURRENT_SOURCE_DIR}/Render/shaders/*.glsl")
if(CMAKE_GENERATOR STREQUAL "Xcode")
	# Xcode puts the bundle in a per-configuration folder, such as Release/ChiakiMac.app.
	# Its own Resources phase copies the shaders there.
	target_sources(ChiakiMac PRIVATE ${CHIAKI_MAC_SHADERS})
	set_source_files_properties(${CHIAKI_MAC_SHADERS} PROPERTIES
		MACOSX_PACKAGE_LOCATION "Resources/shaders")
else()
	# (the current Ninja copy rules, unchanged, indented one level)
endif()
```

### 5.3 `scripts/build-macos.sh` (not written)

Add `-x`. It sets `xcode=1`, `gui=OFF` and `macos_app=ON`. It configures with
`-G Xcode -DCMAKE_XCODE_GENERATE_SCHEME=ON` into `${build_dir}-xcode`. It skips the Ninja
check and the Ninja build. It prints:

```
open build-<name>-xcode/chiaki.xcodeproj    # then pick the ChiakiMac scheme
xcodebuild -project build-<name>-xcode/chiaki.xcodeproj -scheme ChiakiMac build
```

About 15 lines. Ninja stays the default.

### 5.4 Checks for the follow-up task

1. `scripts/build-macos.sh -b build-<name>` prints 113 of 113 and 60 of 60.
2. `scripts/build-macos.sh -x -b build-<name>` makes `build-<name>-xcode/chiaki.xcodeproj`.
3. `xcodebuild ... -scheme ChiakiMac build` prints `** BUILD SUCCEEDED **`.
4. `ls build-<name>-xcode/macos/Release/ChiakiMac.app/Contents/Resources/shaders` lists 3 files.
5. The owner opens the project in Xcode and checks a SwiftUI preview.

## 6. Recommendation

The cost is low: about 30 lines in three files, no new tools, no committed project file.
One file is outside TSK-209, so a small follow-up task must own the root `CMakeLists.txt`,
`macos/CMakeLists.txt` and `scripts/build-macos.sh`.

Recommendation: do it now, with the CMake Xcode generator (way A), in a small follow-up task that also owns the root `CMakeLists.txt`.
