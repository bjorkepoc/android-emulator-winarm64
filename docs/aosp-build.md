# AOSP Emulator Workspace and Windows ARM64 Build

Date: 2026-04-28

This project uses a separate full Android Emulator workspace for source builds.
Keep this repository as the investigation and patch staging area; do not run a
large `repo sync` inside it.

## Primary Sources

- AOSP manifest: https://android.googlesource.com/platform/manifest
- `emu-dev` manifest file: https://android.googlesource.com/platform/manifest/+/refs/heads/emu-dev/default.xml
- Android Emulator QEMU fork: https://android.googlesource.com/platform/external/qemu
- Goldfish emulator tree: https://android.googlesource.com/platform/hardware/generic/goldfish
- Repo command reference: https://source.android.com/docs/setup/reference/repo
- Repo tool source: https://gerrit.googlesource.com/git-repo

## Pinned Workspace

The repeatable default for this repository is `emu-dev`, because it includes
both `platform/external/qemu` and `platform/hardware/generic/goldfish` and
matches the local investigation checkouts.

Pinned revisions verified from `android.googlesource.com`:

| Item | Revision |
| --- | --- |
| `platform/manifest` branch `emu-dev` | `55bcc498d76d03f4c1850f7d34b6a69bfdb85eac` |
| `platform/external/qemu` branch `emu-dev` | `64c344e4a28bbe2e04c9f6c58966bbadc962645b` |
| `platform/hardware/generic/goldfish` branch `emu-dev` | `fa9fa135289860ecb70eba6fe0c138763675b83c` |

`emu-main-dev` also exists as a newer emulator manifest branch, but it does not
match this repository's current local Goldfish work. Use it only for a separate
comparison workspace.

## Safe Sync Gate

The sync helper is plan-only by default. It verifies the manifest branch has not
moved from the pinned commit and prints the exact `repo` commands. It does not
start a full sync unless `-RunSync` is provided.

From this repository:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\sync-aosp-emulator.ps1 -WorkspaceRoot C:\src\emu-dev
```

Initialize only, still without the large source sync:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\sync-aosp-emulator.ps1 -WorkspaceRoot C:\src\emu-dev -InitOnly
```

Run the gated full sync:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\sync-aosp-emulator.ps1 -WorkspaceRoot C:\src\emu-dev -RunSync
```

Budget tens of GB of network and disk for the first sync, even with
`--depth=1`, manifest `clone-depth=1` entries, and partial clone
`--clone-filter=blob:none`. The helper uses:

```text
repo init -u https://android.googlesource.com/platform/manifest -b emu-dev -m default.xml --repo-url=https://gerrit.googlesource.com/git-repo --repo-rev=baa281d99e59dbf1447524e6fd95b384cadbc06e --groups=default,platform-windows --current-branch --no-tags --depth=1 --partial-clone --clone-filter=blob:none --worktree
repo sync -c --no-tags --optimized-fetch --prune -j4
repo manifest -r -o pinned-manifest.xml
```

The Windows group is intentional: it includes Windows-only prebuilts from the
emulator manifest without pulling all Linux and Darwin-only prebuilts.
Depth is applied during `repo init`; the pinned `repo` launcher does not accept
`--depth` on `repo sync`.

The helper also pins the repo launcher revision by default and uses
`--worktree` on Windows so the manifest checkout does not require symlink
privileges. If the printed `repo init` command changes, keep the docs and
script pins together.

## Post-Sync Validation and Patchset

After a full sync, validate that the checkout is a real emulator workspace,
materialize Windows-host symlink placeholders that Bazel cannot consume in a
non-elevated Windows shell, check whether the Windows ARM64 port patchset is
already present, and print the next build commands:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\sync-aosp-emulator.ps1 -WorkspaceRoot C:\src\emu-dev -ValidateWorkspace -RepairWindowsLinks -CheckPortPatchset -ShowBuildCommands
```

Apply the staged patchset idempotently:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\sync-aosp-emulator.ps1 -WorkspaceRoot C:\src\emu-dev -RepairWindowsLinks -ApplyPortPatchset -ShowBuildCommands
```

Patch handling is intentionally conservative:

- `git apply --check` means the patch is not present and can be applied.
- `git apply --reverse --check` means the patch is already present.
- If neither check passes, stop and inspect local Goldfish changes or upstream
  drift before applying anything.

`-ValidateWorkspace` checks the pinned manifest, required `repo` projects,
Bazel workspace markers, `build/bazel` toolchain metadata, Goldfish/QEMU Bazel
files, `prebuilts/android-emulator-build/common`, Bazel/Bazelisk, the `repo`
tool, and Git long-path configuration. The port patchset currently covers:

- `build/bazel` Windows ARM64 host platform and toolchain wiring;
- `external/qemu` Windows ARM64 platform inputs, generated Bazel target, and
  the ARM64 WHPX backport;
- Goldfish Windows ARM64 launcher/package metadata;
- dependency fixes for `hardware/google/aemu`, `external/zlib`,
  `external/crashpad`, and `external/pixman`.

## Host Prerequisites

Run the existing toolchain checker first:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\bootstrap-toolchain.ps1
```

Expected host setup:

- Windows 11 ARM64 with Developer Mode or equivalent symlink permission.
- Git for Windows with `core.longpaths=true`.
- Python 3 and the Android `repo` tool on `PATH`.
- Visual Studio 2022 Build Tools with ARM64 C++ tooling and Windows 11 SDK.
- Bazelisk on `PATH`; prefer Bazelisk over an unpinned `bazel.exe`.

## Local Findings To Preserve

The local `third_party\aosp` checkouts are useful reference points, not a full
Bazel workspace. The synced `C:\src\emu-dev` workspace and `patches\aosp` are
now the authoritative build path.

`third_party\aosp\external-qemu` is clean at the `emu-dev` QEMU pin above. It
currently has generated platform inputs for:

- `platform\BUILD.windows-amd64`
- `platform\BUILD.darwin-arm64`
- `platform\BUILD.linux-x86_64`

It does not have `platform\BUILD.windows-arm64`. The generated top-level
`BUILD.bazel` still uses Windows selections that point at `windows-amd64`, and
the local `google\toolchain\src\aemu\toolchains\windows_generator.py` hardcodes
`x86_64`, `vcvars64.bat`, x64 MinGW paths, and x86_64 Rust/Windows targets.
`google\scripts\fetch_bazel\src\aemu\main.py` also fetches and merges only the
`windows-amd64` build-bot artifact.

`third_party\aosp\goldfish` is at the `emu-dev` Goldfish pin with local
uncommitted Windows ARM64 work. Preserve or intentionally port these changes
into the synced workspace before expecting a Windows ARM64 release package:

- CPU-aware `windows_aarch64` and `windows_x86_64` Bazel config groups.
- Release package name `sdk-repo-windows_aarch64-...`.
- Windows ARM64 package includes `qemu-system-aarch64.exe`.
- Launcher is renamed to `emulator.exe` in the Windows package.
- SDK metadata files `package.xml` and `source.properties`.
- `lib\hardware-properties.ini` package entry.
- MSVC host architecture detection through `_M_ARM64` and `_M_X64`.

## Build Steps

After the gated sync finishes:

```powershell
cd C:\src\emu-dev
git -C .repo\manifests rev-parse HEAD
repo manifest -r -o pinned-manifest.xml
```

Use the helper to perform the repeatable readiness pass:

```powershell
powershell -ExecutionPolicy Bypass -File C:\Users\bjork\dev\android-emulator-winarm64\scripts\sync-aosp-emulator.ps1 -WorkspaceRoot C:\src\emu-dev -ValidateWorkspace -RepairWindowsLinks -CheckPortPatchset -ShowBuildCommands
```

Build the native Windows ARM64 AOSP QEMU fork first:

```powershell
.\prebuilts\bazel\windows-x86_64\bazelisk.exe --nowindows_enable_symlinks build `
  --nobuild_runfile_links `
  --enable_runfiles=no `
  --config=release `
  --platforms=//build/bazel/platforms:windows_aarch64 `
  --//hardware/generic/goldfish/emulator:build_id=winarm64-mvp `
  //external/qemu:qemu-system-aarch64 `
  --verbose_failures
```

Expected artifact:

```text
bazel-bin\external\qemu\qemu-system-aarch64_std.exe
```

The current local artifact is verified as `COFF-ARM64` /
`IMAGE_FILE_MACHINE_ARM64`, lists both `whpx` and `tcg` from `-accel help`,
lists `host` from `-machine virt -cpu help`, and boots an ARM64 Linux netboot
kernel with WHPX.

Then build the release package:

```powershell
.\prebuilts\bazel\windows-x86_64\bazelisk.exe --nowindows_enable_symlinks build `
  --nobuild_runfile_links `
  --enable_runfiles=no `
  --config=release `
  --platforms=//build/bazel/platforms:windows_aarch64 `
  --//hardware/generic/goldfish/emulator:build_id=winarm64-mvp `
  //hardware/generic/goldfish/emulator:release `
  --verbose_failures
```

Expected successful artifact after the full emulator/Goldfish release path is
ported:

```text
bazel-bin\hardware\generic\goldfish\emulator\sdk-repo-windows_aarch64-emulator-winarm64-mvp.zip
```

For a development run against an existing AVD:

```powershell
bazelisk run --config debug //hardware/generic/goldfish/emulator/launcher:goldfish -- --avd winarm64_api35 --vnc :8
```

## Current Risk

The synced workspace now has a native Windows ARM64 QEMU/WHPX/Linux boot gate,
but upstream `emu-dev` plus the current patchset is not yet a complete Android
Emulator release path. The next expected failing area is Goldfish release
packaging and launcher integration around Windows ARM64 host tools, Android
Emulator services, and SDK metadata.
