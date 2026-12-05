# Task TSK-402: VideoToolbox decoder

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) first.

| | |
|---|---|
| Branch | `native-video/vt-decoder`, from `plan/qt-and-native-video` after TSK-401 |
| Worktree | `../chiaki-ng-wsD` |
| Owns (edit only these) | `lib/src/vtdecoder.c`, new `lib/src/vt_*.c` files, `test/vtdecoder.c`, `test/main.c`, `test/CMakeLists.txt` (DEC-415), and the comments (not the declarations) of `lib/include/chiaki/vtdecoder.h` |
| Must not edit | `lib/include/**` (the contract), `lib/CMakeLists.txt`, `macos/` |
| Runs in parallel with | TSK-403, TSK-404 |

New `lib/src/vt_*.c` files need a line in `lib/CMakeLists.txt`. TSK-401 adds a glob for
`lib/src/vt_*.c`, so TSK-402 does not edit it.

## 1. Why: the problem

FFmpeg is a large dependency. The app uses it only to call VideoToolbox. Without it, the
frames come straight from VideoToolbox as `CVPixelBuffer`, and iOS needs no FFmpeg build.

## 2. What to do

1. **Spike (DEC-405).** Put the notes in your report, not in a file: decode one H.264 and one HEVC
   Main10 stream that your test makes with `VTCompressionSession`. Measure the work left.
   Commit the test. **Stop and report.** Continue after the coordinator says so.
2. Parse Annex B. Find the SPS/PPS (and VPS for HEVC). Build the `CMVideoFormatDescription`.
   Rebuild the session when the parameter sets change. Commit.
3. Decode each sample into the callback (CON-402). Fill `ChiakiVideoColor` from the format
   description and the SEI (HDR10 metadata). Compute `pts` and `duration` as
   `chiaki_ffmpeg_decoder` does. Commit.
4. Packet loss (DEC-413, DEC-414 in README): decode every frame that lib/ delivers. After a
   VideoToolbox decode error, drop frames until the next IDR decodes, and return `false` for
   those samples. A late asynchronous error makes the next sample return `false`. Commit.

## 3. Expected result

- Tests in `test/vtdecoder.c`, each on a stream that the test encodes itself (no fixture
  files, no network):
  - H.264 8 bit, HEVC 8 bit, HEVC Main10: frame count, size, pixel format (NV12 or P010);
  - HEVC Main10 with HDR10 metadata: the metadata arrives in `ChiakiVideoColor`;
  - a lost packet: no crash, `false` returned, frames resume at the next IDR;
  - parameter set change in mid-stream (new resolution).
- Fresh build: `N of N (100%) tests successful`, N = 113 + your tests. Report N.
- `otool -L` on the test binary shows VideoToolbox. No new library.

Not your check: a real PS5 stream.
