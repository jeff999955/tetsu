# Task TSK-603: Metal stream view on UIKit

One agent does this whole task. Read `AGENTS.md` and [README.md](README.md) (§5 is the
contract) first.

| | |
|---|---|
| Branch | `ipados/stream-view`, from `plan/ipados` |
| Worktree | `../chiaki-ng-wsV` |
| Owns (edit only these) | `macos/RenderMetal/**`, `macos/Sources/Platform/iOS/Stream/**` (and deleting `RenderStub/`), `macos/CMakeLists.txt`, `macos/Tests/Stream/StreamViewTests.swift` |
| Must not edit | `macos/Sources/Platform/macOS/**`, shared Swift outside your set, `lib/**` |
| Runs in parallel with | TSK-604, TSK-605, TSK-606 |

## 1. Why: the problem

On iOS, `ChiakiPad.app` builds a stub instead of the Metal renderer (README CON-601, "Renderer
stub"), and the iOS `Session.MetalStreamView` shows black. The spike proved that frames reach
the VideoToolbox decoder on the iPad. They must now reach the screen.

## 2. What to do

Make one commit per step.

1. **Renderer builds for iOS.** In `RenderMetal/src/metal_render.m` (and the other files there):
   - guard `displaySyncEnabled` and every other macOS-only API with `TARGET_OS_OSX`;
   - guard MetalFX with `__has_include(<MetalFX/MetalFX.h>)`: without it (the Simulator),
     the MetalFX upscaler falls back to Lanczos and logs it once;
   - the display HDR query (EDR headroom, peak) gets an iOS branch: `UIScreen`
     (`currentEDRHeadroom`, `potentialEDRHeadroom`) instead of `NSScreen`.
   Delete `Platform/iOS/Stream/RenderStub/` and the stub switch in `macos/CMakeLists.txt`.
   Build `chiaki-metal-render-test` on the Mac as before (it must still pass).
2. **iOS stream view.** `Platform/iOS/Stream/MetalStreamView.swift`: a `UIViewRepresentable`
   around a `UIView` whose layer is a `CAMetalLayer`, with the same memberwise initializer as
   the Mac view (README CON-605). It creates the renderer on the layer, resizes it on layout
   (`contentScaleFactor`), sets the render mode, applies `metalParams` live, and destroys the
   renderer on dismantle. It shows the stream full screen and hides the home indicator and
   status bar while it shows.
   - No keyboard or mouse. No touch input: the owner uses a DualSense only (PLAN §4).
   - One touch gesture only: a two-finger tap calls `input.streamMenuRequested`, so the
     owner can open the stream menu without the controller.
3. **HDR on the iPad.** The PQ/HLG output with EDR, as on the Mac. The renderer reads the
   headroom on iOS from step 1. Log the output kind once per stream, as on the Mac.
4. **Tests.** In `StreamViewTests.swift`: the renderer starts on a `CAMetalLayer` in the
   Simulator (create, resize, set mode, destroy, no leak of the slot); the MetalFX fallback
   on the Simulator; the HDR output choice for a given headroom.

## 3. Expected result

- Mac: `scripts/build-macos.sh -b build-wsV`: `121 of 121`, `N of N macOS tests passed`
  (85 + your tests; state N). `ctest -R render` passes.
- Mac app with `CHIAKI_MAC_SETTINGS_SUITE=com.chiaki.ChiakiMac.test-V` for 5 s: no new error.
- Simulator: `scripts/build-ipados.sh -s -b build-wsV-sim -u <your simulator>`:
  `chiaki-unit` `116 of 116`, app tests `N of N iPadOS tests passed` (state N and skips).
- Device (unsigned): `scripts/build-ipados.sh -b build-wsV-ios` builds. `otool -L` of
  `ChiakiPad` lists MetalFX.
- `find macos/Sources/Platform/iOS/Stream/RenderStub` finds nothing.

Not your check: the picture on the iPad (the owner, after TSK-606 and TSK-604 are merged).
