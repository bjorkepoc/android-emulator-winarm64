# AOSP Windows ARM64 Inventory

Date: 2026-04-26

## Locked Sources

- `external/qemu`: `emu-dev` at `64c344e4a28bbe2e04c9f6c58966bbadc962645b`
- `hardware/generic/goldfish`: `emu-dev` at `fa9fa135289860ecb70eba6fe0c138763675b83c`

## First Structural Blockers

The current emulator source tree treats Windows as an x64-only host in both the
QEMU Bazel export and Goldfish release package. Windows ARM64 support has to be
introduced as a host platform, not just selected at runtime.

### Goldfish Release Package

- `hardware/generic/goldfish/emulator/BUILD.bazel` names the Windows package as
  `windows`, so the release zip cannot become `windows_aarch64`.
- The launcher target is `goldfish`, while SDK tools expect an `emulator.exe`
  binary at the package root.
- Windows packages include `qemu-system-x86_64` but omit
  `qemu-system-aarch64`; ARM64 AVDs require the latter.
- SDK metadata (`source.properties`, `package.xml`) is absent from the Bazel
  package even though SDK tools use those files for local package discovery.
- `hardware-properties.ini` is used to generate headers, but is not currently
  included as `lib/hardware-properties.ini` for `avdmanager`.

### Goldfish Runtime

- `cpu_device.cpp` only checks `__arm64__` and `__x86_64__`.
- MSVC/clang-cl on Windows commonly exposes `_M_ARM64` and `_M_X64`, so the
  launcher can mis-detect the host architecture and force TCG.

### external/qemu

- `external/qemu/BUILD.bazel` is generated from `platform/BUILD.windows-amd64`
  whenever `@platforms//os:windows` matches.
- `platform/BUILD.windows-amd64` includes `host/include/x86_64` and
  `platform/windows-amd64/config-host.h`; it must not be reused for ARM64.
- `google/toolchain/src/aemu/toolchains/windows_generator.py` hardcodes
  `x86_64`, `vcvars64.bat`, x64 Windows SDK paths, x64 MinGW, and x64 Rust
  targets.
- `google/scripts/fetch_bazel/src/aemu/main.py` maps only
  `emulator-windows_x64` to `windows-amd64`.

## Patch Order

1. Make Goldfish release packaging CPU-aware and SDK-shaped.
2. Fix runtime host architecture detection for Windows ARM64.
3. Generate `external/qemu/platform/BUILD.windows-arm64` from a native Windows
   ARM64 Meson/Bazel export.
4. Merge `BUILD.windows-arm64` into `external/qemu/BUILD.bazel` using CPU-aware
   selects.
5. Defer full `fetch_bazel`/toolchain generator generalization until the
   one-platform MVP build proves useful; those files are tied to Google's
   internal build/release flow and should not block the first local package.
