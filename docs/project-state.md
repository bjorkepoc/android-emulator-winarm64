# Project State

## 2026-04-26

Initial local facts:

- CPU: Snapdragon X Elite / Qualcomm Oryon, ARM64 host.
- OS: Windows 25H2 build 26200, ARM64 OS.
- Current PowerShell process architecture: x64 emulation.
- Flutter SDK: installed and working for Windows/web.
- Android SDK: installed, but no `emulator` package and no AVDs.
- WSL2 Ubuntu is ARM64 but `/dev/kvm` is absent, so WSL is not the MVP path.

Completed gates:

- MSYS2 CLANGARM64 QEMU `11.0.0` is installed at
  `C:\msys64\clangarm64\bin\qemu-system-aarch64.exe`.
- `qemu-smoke.ps1` proves `-accel whpx`, `-cpu host`, and a paused ARM64 `virt`
  VM work on this host.
- Visual Studio 2022 Build Tools ARM64, Bazelisk/Bazel, Android SDK platform
  tools, Android 35 platform, and build-tools 35.0.0 are installed.
- A default Android 35 `arm64-v8a` system image is installed locally for smoke
  testing only; it must not be redistributed.
- `winarm64_api35` AVD exists and is visible to `avdmanager`/Flutter through the
  temporary bootstrap shim.

Current blockers:

- The temporary bootstrap shim is not a boot-capable emulator.
- Direct upstream QEMU can boot Android 35 arm64 to `adbd`/`system_server`, but
  `surfaceflinger` and sensors need Android Emulator host services.
- The partial AOSP checkouts do not contain a top-level Bazel workspace, so
  Goldfish release targets cannot be queried or built until we either sync the
  full emulator manifest or assemble a local workspace.
- `external/qemu` still lacks a generated Windows ARM64 Bazel platform export.

Decision:

- `scripts/qemu-smoke.ps1` is the canonical host gate; `host-gate.ps1` is only a
  compatibility wrapper.
- Treat Android Emulator Windows ARM64 as a host/toolchain/platform port, not a
  new Android guest target.

## 2026-04-28

Progress:

- Initialized `C:\src\emu-dev` with the pinned `emu-dev` manifest commit
  `55bcc498d76d03f4c1850f7d34b6a69bfdb85eac` using `repo init --worktree`.
  `--worktree` is required in this non-elevated Windows shell because the
  default repo layout tries to create `.git` symlinks.
- Pinned the local `git-repo` launcher to
  `baa281d99e59dbf1447524e6fd95b384cadbc06e`.
- Added workspace validation and idempotent Goldfish patch checks to
  `scripts/sync-aosp-emulator.ps1`.
- Confirmed Bazelisk is installed through WinGet and is discoverable by the
  helper even though it is not on this PowerShell PATH.
- Re-tested direct-QEMU graphics variants:
  `virtio-gpu-pipe` with ANGLE, and `virtio-gpu-gl-pci` with `blob=on`,
  `venus=on`, and `egl-headless`.

Result:

- Both direct-QEMU variants still reach `adbd` but not `sys.boot_completed=1`.
- The failure moved to `MESA: vulkan: Failed to get host connection`,
  ANGLE `EGL_NOT_INITIALIZED`, and SurfaceFlinger `no suitable EGLConfig`.
- Direct upstream QEMU remains useful as a diagnostic gate only. The MVP path is
  now definitively the Android Emulator fork with Windows ARM64 host support.

Next blockers:

- Run the full `repo sync` in `C:\src\emu-dev`.
- Apply the staged Goldfish Windows ARM64 patch into the full workspace.
- Generate `external/qemu/platform/BUILD.windows-arm64`.
- Build and test the Android Emulator fork with WHPX/rutabaga/gfxstream host
  services.
