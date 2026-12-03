# Baseline (HANDOVER Step 1)

Measured on 2026-12-03 against the **unchanged** upstream source.

This file is the only record of how the code behaved before the fork changed it (HANDOVER §7.2). Every later step compares against §6.

## Status

| Part | Status |
|---|---|
| Pin recorded | Done |
| Stock configure (C1) | Done. It fails, as expected (§4). |
| `lib/` and the tests built and run (C2) | **Done. All 61 test functions pass, 125 of 125 runs.** |
| CLI build | Done. It **fails on macOS at the pin** (§5). Upstream CI disables it too. |
| GUI app build (C3) | **Done. `chiaki.app` builds; the tests pass again, 125 of 125.** |
| GUI runtime (launch, render, connect) | Not part of Step 1. Step 4 covers it. |

**Step 1 acceptance: met.** This file holds the commit, the dependency versions and the pass/fail table.

## After removing remote play

The owner removed remote play over the internet (HANDOVER §4 "Network scope"). The plan is in
[remove-remote-play/README.md](remove-remote-play/README.md).

**Expected test result from then on: 49 test functions, 113 runs** (`113 of 113 (100%)`).
The numbers in the rest of this file (61 and 125) are the historical record. Do not change them.

The 12 tests of the `aia` suite were removed together with the AIA certificate code. That
code existed only for curl's connections to PSN. The removed tests are:

`pem_roundtrip`, `network_policy`, `exports_verified_chain`, `final_fetch`,
`preserves_ca_bundle`, `issuer_url`, `path_completes`, `recover_walks`,
`recover_rejects_forged`, `recover_noop_when_complete`, `blob_rejects_non_pem`,
`blob_accumulates`.

No other test changed. `regist/request_payload_ps4_pre10` keeps its expected bytes. Only one
argument (`holepunch_info`) was dropped from the call.

These libraries left the build:

- curl, and through it libidn2, nghttp2, libpsl and libssh2;
- json-c;
- libevent;
- miniupnpc.

## 1. Pin

| Item | Value |
|---|---|
| Upstream | `streetpea/chiaki-ng` |
| Commit | `43728af2e639fecb8a7af1cd68c29820a40de973` |
| Commit date | 2026-11-03 01:31:37 -0800 |
| Commit subject | Merge pull request #869 (dependabot GitHub Actions bump) |
| Version in `CMakeLists.txt` | 1.10.1 |

### Submodules (initialised with `git submodule update --init --recursive`)

| Path | Commit | Describe |
|---|---|---|
| `test/munit` | `cfc3717cc0cff59ea1e88d5ea13e93621157f3cb` | heads/master |
| `third-party/curl` | `75a2079d5c28debb2eaa848ca9430f1fe0d7844c` | `curl-8_11_1` |
| `third-party/nanopb` | `160d4f09e5fabb2b66aa2dea32d4f38ace2c4b3f` | `nanopb-0.4.9.2` |
| `third-party/jerasure` | `505ccb4bc69eee8d7ea40a6089a056b99671134f` | heads/main |
| `third-party/gf-complete` | `fa54a4670a5705c84abf6c24b92b0cd479625478` | heads/main |
| `third-party/cpp-steam-tools` | `94a31a3fe901b90805d81757028cb55af6c4ff44` | heads/main |
| `switch/borealis` | `93c5d3b3bf26c8dc45d8d88b03f1b4238aad13dd` | heads/main (removed in Step 2) |
| `android/app/src/main/cpp/oboe` | `0ab5b12a5bc3630a3d6c83b20eed2a669ebf7a24` | 1.1.0-454 (removed in Step 2) |

## 2. Build machine

| Item | Value |
|---|---|
| macOS | 27.2.1 (build 26B131), arm64 |
| Xcode | 27.2 (27B48) |
| Compiler | Apple clang 21.0.0 (clang-2100.3.34.1) |
| CMake | 4.4.4 (Homebrew) |
| Generator | Ninja (`/usr/local/bin/ninja`) |
| Python for the build | 3.12.13 in a uv venv (the scratchpad `venv/`), with `protobuf` 7.36.2 |
| Homebrew | 7.0.8 |

## 3. Dependency versions

| Dependency | Used in C2 | Version / source |
|---|---|---|
| OpenSSL | yes | 3.6.4 (`/opt/homebrew/opt/openssl@3`) |
| FFmpeg | yes | 9.0.1_1 (libavcodec 63.1.101 per pkg-config; CMake's `FindFFMPEG` prints "61.1.101", a version-detection quirk) |
| opus | yes | 1.6.1 |
| json-c | yes | 0.19 |
| libevent | yes | 2.1.13-stable |
| miniupnpc | yes | 2.2.8, fetched from source with `-DCHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT=ON` (Homebrew's is not installed) |
| curl | yes | 8.11.1, bundled submodule, built static with WebSockets |
| nanopb | yes | 0.4.9.2, bundled submodule (no system nanopb) |
| jerasure / gf-complete | yes | bundled submodules |
| protoc | yes | libprotoc 36.2 (`/opt/homebrew/bin/protoc`) |
| Python `protobuf` | yes | 7.36.2. **Must match protoc's major and minor version**; see §8. |
| speexdsp | C3 only | 1.2.1 (installed for C3; C2 ran without it, so echo cancelling was off there) |
| miniupnpc (system) | C3 only | 2.3.3 (Homebrew, installed for C3) |
| Qt | C3 | 6.11.2 (Homebrew), WebEngineQuick found and linked |
| SDL | C3 | SDL3 3.4.14 with sdl2-compat 2.32.70 (Homebrew; CI builds 3.4.18 and 2.32.74 itself) |
| little-cms2 | C3 | 2.19.1 |
| libplacebo ≥ 7.349.0 | C3 | 7.360.1 (Homebrew) |
| vulkan-loader, vulkan-headers | C3 (via libplacebo) | 1.4.363.0 |
| shaderc | C3 (via libplacebo) | 2026.4 |
| protobuf@29 | in `CMAKE_PREFIX_PATH`, per CI | 29.6_2, keg-only and **not linked**. `protoc` on PATH stays 36.2, so the venv's Python protobuf 7.36.2 was kept. |
| nasm | CI recipe | 3.02 |
| MoltenVK | GUI bundle | not installed. CI downloads v1.4.2 at deploy time. Needed only for the deploy step, which is Step 4. |
| HIDAPI, FFTW3 | — | not installed (Steam Deck support is off) |

## 4. Configure results

### C1: stock, no flags

```sh
cmake -S . -B build-stock
```

**FAILS** (exit 1). First error:

```
--   Package 'libplacebo' not found
CMake Error at /opt/homebrew/share/cmake/Modules/FindPkgConfig.cmake:1093 (message):
  The following required packages were not found:
```

With libplacebo installed, the next expected failure is `CHIAKI_ENABLE_STEAMDECK_NATIVE=ON` (the default) without HIDAPI and FFTW3. That one has not been observed yet.

### C2: lib, CLI and tests (no GUI)

```sh
cmake -S . -B build-lib -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCHIAKI_ENABLE_GUI=OFF \
  -DCHIAKI_ENABLE_STEAMDECK_NATIVE=OFF \
  -DCHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT=ON \
  -DOPENSSL_ROOT_DIR="$(brew --prefix)/opt/openssl@3" \
  -DCMAKE_PREFIX_PATH="$(brew --prefix)/opt/openssl@3" \
  -DPYTHON_EXECUTABLE="$VENV/bin/python" -DPython_EXECUTABLE="$VENV/bin/python" -DPython3_EXECUTABLE="$VENV/bin/python"
cmake --build build-lib -- -k 0
ctest --test-dir build-lib --output-on-failure
build-lib/test/chiaki-unit --no-fork
```

`$VENV` is a Python venv with protobuf: `python3 -m venv $VENV && $VENV/bin/pip install 'protobuf>=7.36,<7.37'`.
The baseline itself was measured with an equivalent uv-made venv (Python 3.12.13). A rebuild with a `python3 -m venv` venv (Python 3.14.7) gives the same result, 125 of 125.
`PYTHON_EXECUTABLE`, the legacy variable, is the one that matters. nanopb's generator runs through it. Setting only `Python_EXECUTABLE` leaves Homebrew's Python in use, and that Python has no protobuf.

**PASSES** (exit 0). Configure summary:

```
-- Speex DSP not found echo cancelling and noise suppression disabled
-- Steam shortcut enabled
-- FFMPEG Decoder enabled
-- Pi Decoder disabled
-- Steamdeck native gyro and hatpics disabled
-- Setsu disabled
```

`CMAKE_OSX_DEPLOYMENT_TARGET` resolved to **27.0**, the build machine's major version. `vtool -show-build chiaki-unit` reports `minos 27.0, sdk 27.2`.

### C3: GUI app, using upstream's macOS CI flags

Prerequisite: `brew install libplacebo speexdsp miniupnpc protobuf@29 nasm`.

```sh
P=$(brew --prefix)
cmake -S . -B build-gui -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCHIAKI_ENABLE_CLI=OFF -DCHIAKI_ENABLE_STEAMDECK_NATIVE=OFF \
  -DOPENSSL_ROOT_DIR="$P/opt/openssl@3" -DOPENSSL_INCLUDE_DIR="$P/opt/openssl@3/include" \
  -DOPENSSL_CRYPTO_LIBRARY="$P/opt/openssl@3/lib/libcrypto.dylib" \
  -DOPENSSL_SSL_LIBRARY="$P/opt/openssl@3/lib/libssl.dylib" \
  -DCMAKE_PREFIX_PATH="$P/opt/openssl@3;$P/opt/qt@6;$P/opt/protobuf@29" \
  -DPYTHON_EXECUTABLE="$VENV/bin/python" -DPython_EXECUTABLE="$VENV/bin/python" -DPython3_EXECUTABLE="$VENV/bin/python"
CPATH="$P/opt/ffmpeg/include" cmake --build build-gui -- -k 0
build-gui/test/chiaki-unit --no-fork
```

This differs from CI in one way: all targets are built, including `chiaki-unit` (CI builds only `--target chiaki`).

**PASSES** (configure exit 0, build exit 0). Configure summary:

```
--   Found libplacebo, version 7.360.1
-- Speex DSP found echo cancelling and noise suppression enabled
-- Steam shortcut enabled
-- FFMPEG Decoder enabled
-- Pi Decoder disabled
-- Steamdeck native gyro and hatpics disabled
-- Found SDL2: TRUE (found version "2.32.70")
-- SDL version 2.32.70 is >= 2.0.14, disabling Setsu
-- Setsu disabled
```

What the app links against (`otool -L`): all libraries come from Homebrew under `/opt/homebrew/opt/...`, with nothing bundled yet. That includes QtCore, QtQuick, QtWebEngineQuick and QtWebEngineCore, libplacebo.360, libavcodec.63, libSDL2-2.0.0 (sdl2-compat), libspeexdsp.1, libminiupnpc.21, and libssl and libcrypto 3.

`vtool`: `minos 27.0, sdk 27.2`. `Info.plist` has `LSMinimumSystemVersion` 27.0.

The `.app` is un-deployed: no `macdeployqt`, no MoltenVK, no signing. Thus it runs only on this machine. Deploying and running it is Step 4.

## 5. Build results

| Target | Config | Result | Notes |
|---|---|---|---|
| `chiaki-lib` (`libchiaki.a`) | C2, C3 | **OK** | 13 warnings; see below |
| `chiaki-unit` | C2, C3 | **OK** | |
| `chiaki-cli` / `chiaki-cli-lib` | C2 | **FAIL** | `cli/src/{main,wakeup,discover}.c`: `fatal error: 'argp.h' file not found`. argp is a glibc API and macOS lacks it. Upstream's macOS CI sets `CHIAKI_ENABLE_CLI=OFF`; the option `CHIAKI_CLI_ARGP_STANDALONE` exists for a standalone argp. **Upstream fault at the pin.** |
| `chiaki` (`chiaki.app`) | C3 | **OK** | 21 warnings in total across C3 |

Warnings in C3 outside `lib/`, all upstream:

- `gui/src/qmlmainwindow.cpp:4775, :4779`: `lock_queue` and `unlock_queue` are deprecated (libplacebo API).
- `gui/src/settings.cpp:297, :323`: a `nodiscard` return value is ignored.
- `gui/src/streamsession.cpp:1014`: enumeration value `Unknown` is not handled in a switch.
- `third-party/cpp-steam-tools/include/vdf_parser.hpp:127`: `std::wstring_convert` is deprecated.
- `third-party/curl/lib/request.c:319`: a variable is passed uninitialised as a const pointer.

Warnings in `lib/`, all upstream:

- `lib/src/ecdh.c`, 8 warnings: OpenSSL 3 deprecations (`EC_KEY_*` and `ECDH_compute_key`).
- `lib/src/takion.c:275, :364`: `Gestalt` and `gestaltSystemVersionMajor`, deprecated since macOS 10.8. **These are not available on iOS. Step 5 must replace them.**
- `lib/src/remote/rudp.c:261`: variable-length array folded to a constant array (`-Wgnu-folding-constant`).

## 6. Test results (C2 and C3)

| Config | Runner | Result |
|---|---|---|
| C2 | `ctest` | `1/1 Test #1: unit ... Passed 0.76 sec` (100%) |
| C2 | `chiaki-unit --no-fork` | **125 of 125 (100%) successful, 0 skipped** (seed `0xaf359f78`) |
| C3 | `chiaki-unit --no-fork` | **125 of 125 (100%) successful, 0 skipped** |

The per-test table below holds for both configurations. No test changed result between them, so speexdsp and the system miniupnpc do not affect the tests.

The binary declares **61 test functions in 13 suites**. Two take parameters: `fec/fec` runs 64 cases and `http/response_parse` runs 2. That makes 125 runs.

| Suite | Test | Runs | Result |
|---|---|---|---|
| seq_num | /seq_num_16 | 1 | PASS |
| seq_num | /seq_num_32 | 1 | PASS |
| key_state | /key_state | 1 | PASS |
| key_state | /key_state_nocommit | 1 | PASS |
| feedback | /touchpad_click_release_before_touch_up | 1 | PASS |
| feedback | /touchpad_touch_down_before_click_press | 1 | PASS |
| feedback | /simultaneous_l2_r2_one_packet_each | 1 | PASS |
| feedback | /no_change_no_packet | 1 | PASS |
| reorder_queue | /reorder_queue_16 | 1 | PASS |
| reorder_queue | /reorder_queue_drop | 1 | PASS |
| http | /response_parse | 2 (crlf, lf) | PASS |
| http | /recv_http_header_split | 1 | PASS |
| http | /recv_http_header_too_long | 1 | PASS |
| rpcrypt | /bright_ambassador_ps4_pre10 | 1 | PASS |
| rpcrypt | /bright_ambassador | 1 | PASS |
| rpcrypt | /iv_ps4_pre10 | 1 | PASS |
| rpcrypt | /iv_regist_ps4 | 1 | PASS |
| rpcrypt | /iv_regist_ps5 | 1 | PASS |
| rpcrypt | /bright_regist_ps4 | 1 | PASS |
| rpcrypt | /bright_regist_ps5 | 1 | PASS |
| rpcrypt | /encrypt_ps4_pre10 | 1 | PASS |
| rpcrypt | /decrypt_ps4_pre10 | 1 | PASS |
| gkcrypt | /ecdh | 1 | PASS |
| gkcrypt | /key_stream | 1 | PASS |
| gkcrypt | /en_decrypt | 1 | PASS |
| gkcrypt | /gmac | 1 | PASS |
| gkcrypt | /gen_gmac_key | 1 | PASS |
| gkcrypt | /gmac_split | 1 | PASS |
| gkcrypt | /gmac_multiple_of_key_refresh | 1 | PASS |
| takion | /av_packet_parse | 1 | PASS |
| takion | /av_packet_parse_real_video | 1 | PASS |
| takion | /send_buffer | 1 | PASS |
| takion | /send_after_receive_error | 1 | PASS |
| takion | /format_congestion | 1 | PASS |
| fec | /fec | 64 (test_case 0–63) | PASS |
| regist | /aeropause_ps4_pre10 | 1 | PASS |
| regist | /pin_bright_ps4_pre10 | 1 | PASS |
| regist | /request_payload_ps4_pre10 | 1 | PASS |
| aia | /pem_roundtrip | 1 | PASS |
| aia | /network_policy | 1 | PASS |
| aia | /exports_verified_chain | 1 | PASS |
| aia | /final_fetch | 1 | PASS |
| aia | /preserves_ca_bundle | 1 | PASS |
| aia | /issuer_url | 1 | PASS |
| aia | /path_completes | 1 | PASS |
| aia | /recover_walks | 1 | PASS |
| aia | /recover_rejects_forged | 1 | PASS |
| aia | /recover_noop_when_complete | 1 | PASS |
| aia | /blob_rejects_non_pem | 1 | PASS |
| aia | /blob_accumulates | 1 | PASS |
| bitstream | /bitstream_parse_h264 | 1 | PASS |
| bitstream | /bitstream_parse_h265 | 1 | PASS |
| bitstream | /bitstream_issue_213 | 1 | PASS |
| bitstream | /bitstream_set_ref_h265 | 1 | PASS |
| ffmpegdecoder | /pts_from_best_effort | 1 | PASS |
| ffmpegdecoder | /pts_fallback_to_pts | 1 | PASS |
| ffmpegdecoder | /pts_both_nopts | 1 | PASS |
| ffmpegdecoder | /timebase_fallback_to_ctx | 1 | PASS |
| ffmpegdecoder | /timebase_fallback_to_default | 1 | PASS |
| ffmpegdecoder | /duration_framerate_fallback | 1 | PASS |
| ffmpegdecoder | /duration_120fps | 1 | PASS |

The `aia` tests print `[I]` and `[W]` log lines about fetching from `aia.test.invalid`. That is expected: the fetches are stubbed, and the tests pass. No real network access was observed.

## 7. Tests that already fail at the pin

**None.** All 61 test functions (125 runs) pass on this machine in both C2 and C3.

Upstream faults found outside the tests:

1. The stock configure fails (§4 C1).
2. The CLI does not build on macOS: `argp.h` is missing (§5).

## 8. Known quirks at the pin

- **protoc and Python protobuf must match.** nanopb's generator runs `protoc` and imports the Python runtime. Homebrew's current `protoc` 36.2 emits gencode 7.36.2, which a 5.x runtime rejects with `VersionError: … gencode 7.36.2 runtime 5.29.6`. Upstream CI avoids this by pinning `protobuf@29` together with Python `protobuf>=5,<6`. Here the runtime was matched to the installed protoc instead. Step 3's pinned dependency set must pin the two together.
- **Deployment target.** `CMAKE_OSX_DEPLOYMENT_TARGET` is forced to the host's major version (27.0 here). Binaries from this machine need macOS 27 or newer.
- **Stale tracked header.** `lib/include/chiaki/config.h` is a stale generated header that git tracks. It lacks `CHIAKI_LIB_ENABLE_FFMPEG_DECODER`. Out-of-source builds shadow it: `lib/CMakeLists.txt:125` puts the build include directory first. The `ffmpegdecoder` suite ran, which confirms the generated header won. An in-source build would overwrite the tracked file.
- **Tracked build leftovers.** `gui/CMakeFiles/*_autogen.dir/*.json` are build leftovers tracked by git. They are ignored by the build.
- **Build location.** All builds for this file ran out of source, in the session scratchpad. The source tree's only changes are the submodule checkouts.
