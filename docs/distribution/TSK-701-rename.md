# TSK-701: rename to Tetsu

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `distribution/rename`, from `plan/distribution` |
| Worktree | `../chiaki-ng-TSK-701` |
| Owns (edit only these) | `macos/**`, `ipados/**`, `scripts/build-macos.sh`, `scripts/build-ipados.sh` |
| Must not edit | `lib/**`, `CMakeLists.txt` (root), `cmake/**`, `README.md`, `AGENTS.md`, `PLAN.md`, `docs/**` |
| Runs in parallel with | Nothing (wave 1) |
| Base test counts | `121 of 121 (100%) tests successful`, `131 of 131 macOS tests passed` |

Before you start, read README §7. Use the decisions DEC-705 to DEC-709 as the owner gave them.

## 1. Why: the problem

The app ships to other people as **Tetsu** (DEC-703, DEC-705). Today users see "ChiakiMac",
"ChiakiPad" and "chiaki-ng" in the app name, the bundle ID, the permission prompts, the About
screen and the logs. The app has no icon. Its version is upstream's 1.10.1.

## 2. What to do

One commit per step.

**Step 1. Identity (CON-701).** In `macos/CMakeLists.txt`, `macos/Info.plist.in` and
`ipados/Info.plist.in`: set `OUTPUT_NAME` to `Tetsu`, the bundle ID to `com.yangchetseng.tetsu`
(the Mac `MACOSX_BUNDLE_GUI_IDENTIFIER`, the iPad default of `CHIAKI_PAD_BUNDLE_ID`),
`CFBundleName` and `CFBundleDisplayName` to `Tetsu`. Keep the CMake target names (CON-702).
Update the paths that `scripts/build-macos.sh` and `scripts/build-ipados.sh` print or use.

**Step 2. Version (CON-703).** Add `TETSU_VERSION` (DEC-707) in `macos/CMakeLists.txt`. Use it for
both bundle version keys. Expose it to Swift as `LibInfo.appVersion`, the same way as `CHIAKI_VERSION`.

**Step 3. Visible strings.** Replace "ChiakiMac", "ChiakiPad" and "chiaki-ng" in text that users
see: window titles, the Local Network and Microphone usage strings, error and hint texts, the
exported profile file name (`Tetsu-<profile>.plist`), the log prefix `[ChiakiMac]` and
`[ChiakiPad]` → `[Tetsu]`, the log subsystem → `com.yangchetseng.tetsu`, the Application Support
folder name → `Tetsu`. Leave the `[chiaki]` prefix of `lib/` log lines. Leave CON-702 names.
List every replaced string in the report.

**Step 4. Mac settings domain (CON-705, DEC-706).**
- If DEC-706 is "keep": change nothing in the domain; add a code comment that says why.
- If DEC-706 is "copy": `SettingsStore.defaultSuiteName` becomes `com.yangchetseng.tetsu`. On the
  first start, if the new domain is empty and `com.chiaki.ChiakiMac` has data, copy every key once.
  Never delete or change the old domain. Follow the pattern of `LegacySettingsImport.swift`.
  Add tests with test domains only: copy happens once, keys and values are equal, an existing
  new domain is not overwritten, the old domain is unchanged.
- `CHIAKI_MAC_SETTINGS_SUITE` still overrides the domain.

**Step 5. About screen (CON-704).** Rewrite `AboutView` in `macos/Sources/SettingsUI/ConfigTab.swift`.
Show, in this order: "Tetsu", `LibInfo.appVersion`, "Copyright © 2026 Yang-Che Tseng",
"Based on chiaki-ng (Street Pea, version `LibInfo.version`) and Chiaki (Florian Märkl)", the
AGPL-3.0 notice, the no-warranty text (keep the present wording, fix "GNU General Public License"
to "GNU Affero General Public License"), and the source URL (DEC-709) as a link. Make the same
screen reachable on the iPad. The button label "About chiaki-ng" becomes "About Tetsu".

**Step 6. Icon (DEC-708).** Draw a metal ingot that people see as metal at once: a trapezoid
bar of polished iron or steel, seen from slightly above, with a bright edge light, a darker
side face and a soft shadow, on a dark rounded-square ground. No text, no Sony shapes. Write it
as a script in `macos/Resources/AppIcon/` (Swift with Core Graphics, or an SVG plus a converter
that exists on this Mac) that writes `AppIcon-1024.png`. Commit the script and the PNG. Make
the Mac `.icns` (`sips`, `iconutil`, `CFBundleIconFile`) and the iOS app icon from that PNG.
Add the CMake lines that copy them into each bundle. The owner may replace the PNG later: the
build must use only that one source file. Add the PNG path to the report so the owner can look at it.

## 3. Expected result

Run each check. Paste the output in the report.

1. `scripts/build-macos.sh -b build-TSK-701` ends with `121 of 121 (100%) tests successful` and
   `N of N macOS tests passed`, N = 131 + the tests you added. State N.
2. `scripts/build-ipados.sh -b build-TSK-701-ios` builds with no error.
3. `ls build-TSK-701/macos/Tetsu.app/Contents/MacOS/` shows `Tetsu`.
4. `plutil -p build-TSK-701/macos/Tetsu.app/Contents/Info.plist | grep -E "Identifier|Name|Version|Icon"`
   shows `com.yangchetseng.tetsu`, `Tetsu`, the DEC-707 version, the icon file.
5. Same for `build-TSK-701-ios/macos/Release-iphoneos/Tetsu.app/Info.plist`.
6. `git grep -n -E '"[^"]*(ChiakiMac|ChiakiPad|chiaki-ng)[^"]*"' -- macos/Sources ipados` shows
   only lines you can name as internal (CON-702). List them.
7. Start the app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-tsk-701` for 10 seconds.
   The log has no error and uses `[Tetsu]`. Delete the test domain after.
8. `git diff --name-only plan/distribution...HEAD` lists only paths in the Owns row.

## 4. Not your check

- The About screen, the icon and the permission prompts on screen (owner, CHECKLIST 1).
- The copy of the owner's real settings domain (owner, CHECKLIST 1.3). Never read or write
  `com.chiaki.ChiakiMac` or `com.chiaki.ChiakiPad` yourself.
