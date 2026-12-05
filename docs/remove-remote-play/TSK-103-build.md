# Task TSK-103: remove remote-play build configuration

One agent does this whole task. Read `AGENTS.md` (repo root) and
[README.md](README.md) (the plan index) first.

| | |
|---|---|
| Branch | `remove-remote/build`, from `apple-fork` |
| Worktree | `../chiaki-ng-wsC` |
| Owns (edit only these) | the root `CMakeLists.txt`, `cmake/**`, `scripts/build-macos.sh` |
| Must not edit | `lib/` (including `lib/CMakeLists.txt`), `gui/`, `test/`, `third-party/`, `.gitmodules`, `docs/`, `PLAN.md` |
| Runs in parallel with | TSK-101 (GUI), TSK-102 (lib), TSK-104 (docs) |

## 1. Why: the problem

The owner dropped remote play over the internet (PLAN §4 "Network scope"). Task TSK-102
removes the code and its linking inside `lib/`.

What is left over is configuration that only existed to supply remote play's libraries:
- CMake options that choose how to get curl, json-c and miniupnpc;
- an option for remote play that nothing reads;
- find and fetch modules for those libraries;
- a libevent fetch rule in `cmake/Dependencies.cmake`;
- a build script that still asks for the removed libraries.

Left in, this is dead configuration. It also keeps telling developers to install packages
nobody uses.

This task must leave its branch **buildable on its own**: it removes only things that
`lib/` (unchanged on this branch) no longer needs, or can do without through its existing
fallbacks.

## 2. What to do

One commit per step, in this order. After each step: `scripts/build-macos.sh -n -b build-wsC`.

**Step 1. Remove the remote-only options from the root `CMakeLists.txt`.**
Remove:
- `CHIAKI_ENABLE_RUDP` (`:22`): declared and never read;
- `CHIAKI_USE_SYSTEM_CURL` (`:37`) and its `find_package(CURL …)` block (`:73-79`);
- `CHIAKI_LIB_JSONC_EXTERNAL_PROJECT` and `CHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT`
  (`:38-39`), and their `include(JsoncExternalProject)` and
  `include(MiniupnpcExternalProject)` blocks (`:158-163`).

This is safe on this branch alone:
- `lib/CMakeLists.txt` and `third-party/CMakeLists.txt` read these variables in `if()`s, and
  an undefined variable is false. So `lib/` takes its pkg-config path for json-c and
  miniupnpc.
- The bundled curl still builds, because `if(NOT CHIAKI_USE_SYSTEM_CURL)` is true.

**Step 2. Delete the unused CMake modules.**
Delete `cmake/FindCURL.cmake`, `cmake/JsoncExternalProject.cmake` and
`cmake/MiniupnpcExternalProject.cmake`. After TSK-103 step 1 nothing includes them. The bundled curl
builds through `add_subdirectory` and does not use `FindCURL.cmake`; confirm this with a
clean configure.

**Step 3. Stop fetching libevent in `cmake/Dependencies.cmake`.**
- Remove the `CPMAddPackage(NAME libevent …)` block, the comment above it and the
  `set(CMAKE_POLICY_VERSION_MINIMUM 3.5)` line.
- Keep opus, `BUILD_SHARED_LIBS OFF` and the `CMAKE_REQUIRED_FLAGS` availability check.
- On this branch alone, `lib/` then links Homebrew's libevent through its pkg-config
  fallback, until task TSK-102 removes the link.

**Step 4. Update `scripts/build-macos.sh`.**
- Remove the branch that adds `-DCHIAKI_LIB_MINIUPNPC_EXTERNAL_PROJECT=ON` for `-l` builds.
- Remove `json-c`, `libevent` and `miniupnpc` from the `brew install` prerequisite comment.
  Keep the rest.

Line numbers are from `apple-fork` at the time of writing; use the names to find the code
if they have drifted.

## 3. Expected result

All of these hold on branch `remove-remote/build`:

1. `scripts/build-macos.sh -b build-wsC` (fresh folder) configures and builds the full app,
   and the tests report **125 of 125** passing. `lib/` is unchanged on this branch, so the
   count does not change.
2. The configure output contains `CPM: Adding package opus@1.6.1` and no libevent package.
3. This finds nothing:
   ```sh
   grep -nE "CHIAKI_ENABLE_RUDP|CHIAKI_USE_SYSTEM_CURL|JSONC_EXTERNAL|MINIUPNPC_EXTERNAL|libevent|FindCURL" \
     CMakeLists.txt cmake/*.cmake scripts/build-macos.sh
   ```
4. `scripts/build-macos.sh -h` no longer lists json-c, libevent or miniupnpc.
5. Four commits, TSK-103 steps 1 to 4, on `remove-remote/build`. Nothing outside the owned files
   changed: `git diff --stat apple-fork -- lib gui test third-party .gitmodules docs PLAN.md`
   is empty.

## 4. Report back

Report:
- the commit list;
- the test line (`125 of 125`);
- the grep result;
- the CPM lines from the configure output;
- any place where removing an option broke the build on this branch alone. That would mean
  `lib/` still depends on it: stop and report instead of editing `lib/`.
