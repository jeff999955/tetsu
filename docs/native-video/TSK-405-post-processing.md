# Task TSK-405: post-processing

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `native-video/post-processing`, from `plan/qt-and-native-video` after TSK-403 |
| Worktree | `../chiaki-ng-wsP` |
| Owns (edit only these) | `macos/RenderMetal/src/**`, `macos/RenderMetal/shaders/**`, `macos/RenderMetal/tests/**` |
| Must not edit | `macos/RenderMetal/include/**` |
| Runs in parallel with | TSK-406 (if TSK-406 owns other files) |

## 1. Why: the problem

The Qt app has deband on by default. Low-bitrate PS5 streams show banding without it. The
owner also uses the colour adjustment.

## 2. What to do

1. Deband pass: port libplacebo's deband algorithm (iterations, threshold, radius, grain).
   libplacebo is LGPL-2.1; note its copyright in the shader file. Commit.
2. Colour adjustment pass: brightness, contrast, saturation, hue, gamma, temperature. Commit.

## 3. Expected result

- `chiaki-metal-render-test`: a gradient test frame has fewer distinct steps with deband on.
  Each colour adjustment changes a known pixel in the right direction.
- Render time per 4K frame with all passes on, from the test log. Report it.

Not your check: the picture of a real stream.
