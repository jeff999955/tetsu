# Task TSK-409: clean up after task TSK-408

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `native-video/cleanup`, from `plan/cleanup` |
| Worktree | `../chiaki-ng-wsY` |
| Owns (edit only these) | `macos/Sources/Session/ConnectConfig.swift`, `macos/Sources/Session/VideoPath.swift`, `macos/Sources/Core/SettingsStore.swift`, `macos/Sources/Core/SettingsStore+Metal.swift`, `macos/Sources/Core/SettingsStore+Properties.swift`, `macos/Sources/SettingsUI/ConfigTab.swift`, `macos/Tests/**` except `macos/Tests/Fixtures/**`, `lib/config.h.in`, `lib/include/chiaki/config.h`, `lib/include/chiaki/videoframe.h`, `lib/include/chiaki/vtdecoder.h`, `lib/include/chiaki/video.h`, `lib/src/vtdecoder.c`, `scripts/build-macos.sh` |
| Must not edit | `macos/RenderMetal/**` (the libplacebo licence notes stay), `macos/Tests/Fixtures/**`, `docs/**`, `PLAN.md`, `AGENTS.md` |
| Runs in parallel with | Nothing |

## 1. Why: the problem

Task TSK-408 removed FFmpeg, libplacebo, Vulkan and MoltenVK. It could not edit some files, so
these leftovers stay:

1. `ConnectConfig.swift` still fills `Config.hardwareDecoder` and `Config.videoPipeline`.
   Nothing reads them. Shims keep them compiling: `SettingsStore.VideoPipeline` (one case),
   `Session.requestedVideoPipeline(settings:)`, `SettingsStore.availableDecoders`,
   `Session.hardwareDecoderName` and the `decoder` property (`settings.hw_decoder`).
2. Comments still name FFmpeg, Vulkan or the Qt app: `ConnectConfig.swift:69-82`,
   `videoframe.h:7` and `:51`, `vtdecoder.h:12`, `video.h:22`, `vtdecoder.c:12`, `:72`, `:575`.
3. `lib/config.h.in` keeps `CHIAKI_LIB_ENABLE_PI_DECODER` and
   `CHIAKI_LIB_ENABLE_FFMPEG_DECODER`. No code reads them. The stale tracked
   `lib/include/chiaki/config.h` keeps the Pi line.
4. `scripts/build-macos.sh:152` prints "expected: 113 of 113". The count is 121 now.

## 2. What to do

Make one commit per step.

1. **Remove the shims.**
   - Remove `Config.hardwareDecoder`, `Config.videoPipeline`, `Session.hardwareDecoderName`,
     `SettingsStore.availableDecoders`, `SettingsStore.VideoPipeline`,
     `Session.requestedVideoPipeline(settings:)` and the `decoder` property.
   - Keep the log line "Video pipeline: native" (`videoPipelineLogLine`) as a plain string.
   - Remove the `hw_decoder` line from `exportProfile` (`ConfigTab.swift`) and its comment.
   - Keep the key `"settings.hw_decoder"` in the key list of `SettingsStore+Properties.swift`,
     so the import still copies old values (DEC-409: keys stay in `UserDefaults`).
   - Update or delete the tests that use these names. List each changed or deleted test.
2. **Fix the comments.** Each comment in §1 item 2 describes the code as it is now. Do not
   change code in `lib/` in this step. Keep `CHIAKI_VIDEO_BUFFER_PADDING_SIZE` and its value;
   only its comment changes (say who needs the padding, if anyone does).
3. **Remove the decoder macros.** Delete the two lines from `lib/config.h.in` and the Pi line
   from `lib/include/chiaki/config.h`. Check first that no file reads them.
4. **Build script.** Print "==> Running tests" without a count. `AGENTS.md` §4 holds the
   counts (the coordinator updates it).

## 3. Expected result

- `scripts/build-macos.sh -b build-wsY` (fresh folder) builds with no new warning.
- Unit tests: `121 of 121 (100%) tests successful` (no `lib/` test changes).
- macOS tests: `N of N macOS tests passed`. N = 85 minus the tests you delete. State N and
  list the deleted tests.
- `grep -rn -i -E 'ffmpeg|placebo|vulkan|moltenvk|avcodec' CMakeLists.txt lib macos scripts cmake test | grep -v -E 'macos/RenderMetal|macos/Tests/Fixtures'`
  prints nothing.
- `grep -rn -E 'VideoPipeline|requestedVideoPipeline|availableDecoders|hardwareDecoder' macos`
  prints nothing.
- `grep -rn 'ENABLE_PI_DECODER\|ENABLE_FFMPEG_DECODER' lib macos CMakeLists.txt` prints nothing.
- `ctest -R render` passes.
- Start the app for 5 s with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-Y`. The log
  has no new error.

Not your check: a stream. The owner streams once after the merge.
