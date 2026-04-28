# Provenance Inventory

This file records sources used for local setup and must be kept current before
any preview emulator package is shared.

## Tooling

| Item | Source | Version | Verification | Redistribution |
| --- | --- | --- | --- | --- |
| MSYS2 installer | `winget` package `MSYS2.MSYS2` | `20260322` | Winget verified installer hash | Do not redistribute |
| MSYS2 CLANGARM64 QEMU | MSYS2 package `mingw-w64-clang-aarch64-qemu` | `11.0.0-1` | Pacman package signature/database | Do not redistribute as Android Emulator |
| MSYS2 CLANGARM64 clang/ninja/cmake/python | MSYS2 `clangarm64` repo | See local pacman db | Pacman package signature/database | Do not redistribute |
| Bazelisk | `winget` package `Bazel.Bazelisk` | `1.28.1` | Winget verified installer hash | Do not redistribute |
| Bazel | Bazelisk-managed download | `9.1.0` | Bazelisk release download | Do not redistribute |

## Android SDK

| Item | Source | Version | Verification | Redistribution |
| --- | --- | --- | --- | --- |
| Android SDK Platform | `sdkmanager "platforms;android-35"` | `35 rev 2` | Android SDK Manager | Do not redistribute |
| Android Build Tools | `sdkmanager "build-tools;35.0.0"` | `35.0.0` | Android SDK Manager | Do not redistribute |
| ARM64 default system image | `https://dl.google.com/android/repository/sys-img/android/arm64-v8a-35_r02.zip` | `android-35 default arm64-v8a rev 2` | SHA1 `2026a06409db630b56711afdbffb457c1dbaed49` from `sys-img2-3.xml`; local SHA256 `1e6ae4fca6449c07278a333311f0ef29c5101d1e3e18ba48fbe9bd2dc5006926` | Do not redistribute |
| Emulator bootstrap shim | Local source `src/emulator-bootstrap-shim/emulator-bootstrap-shim.c` | `0.1.0` / SDK revision `99.0.0` | Built locally with MSYS2 CLANGARM64 clang | Internal bootstrap only; do not redistribute as emulator |
| Emulator hardware properties | `https://android.googlesource.com/platform/external/qemu/+/a7c579bdcbe2543472535718d3b637cb864f6f36/android/avd/hardware-properties.ini` | commit `a7c579bdcbe2543472535718d3b637cb864f6f36` | Gitiles base64 payload from pinned commit | Internal bootstrap metadata only |

## Project Sources

| Item | Source | Version | Verification | Redistribution |
| --- | --- | --- | --- | --- |
| Android Emulator / QEMU fork | `https://android.googlesource.com/platform/external/qemu` | `emu-dev` commit `64c344e4a28bbe2e04c9f6c58966bbadc962645b` | Git commit SHA | Source license review required |
| Goldfish emulator launcher/devices | `https://android.googlesource.com/platform/hardware/generic/goldfish` | `emu-dev` commit `fa9fa135289860ecb70eba6fe0c138763675b83c` | Git commit SHA | Source license review required |
| Upstream QEMU reference | `https://gitlab.com/qemu-project/qemu` | `v11.0.0` commit `14f38a63b9adc02c0ebe3b5ada1f1208abaf21ea` | Git tag/commit SHA | Source license review required |
| Upstream QEMU 8.2 comparison | `https://gitlab.com/qemu-project/qemu` | `v8.2.0` commit `b89a29fd7e213d3587933e1a203a37655cd95de3` | Git tag/commit SHA | Source license review required |
| Local AOSP QEMU Windows ARM64 build | `C:\src\emu-dev\bazel-bin\external\qemu\qemu-system-aarch64_std.exe` | Built from AOSP QEMU commit `64c344e4a28bbe2e04c9f6c58966bbadc962645b` plus `patches\aosp` | SHA256 `26e37b3a675ffac8f806495d07d282e22c4ba02e380db4815052481315147172` | Do not redistribute until license/SBOM review |
| external/qemu `pc-bios/hppa-firmware.img` | AOSP `external/qemu` source checkout | `64c344e4a28bbe2e04c9f6c58966bbadc962645b` | SHA256 `c044347b1d5027a06814522ff552e141181a040ca669065121b046ebd47e6827` | Source tree input only; do not redistribute until license review |
| external/qemu `pc-bios/s390-ccw.img` | AOSP `external/qemu` source checkout | `64c344e4a28bbe2e04c9f6c58966bbadc962645b` | SHA256 `0985865e94e3a4f2a4db9c62a2cc2cf32075d4df8e7ddf641633e92840683b65` | Source tree input only; do not redistribute until license review |
| external/qemu `pc-bios/s390-netboot.img` | AOSP `external/qemu` source checkout | `64c344e4a28bbe2e04c9f6c58966bbadc962645b` | SHA256 `ef4ef1630a8111dfe132be467818f121537c7e86c94238273a2073b114ab256e` | Source tree input only; do not redistribute until license review |

## Diagnostic Guest Artifacts

These are local smoke-test inputs only. They are not committed and must not be
included in an emulator SDK package.

| Item | Source | Version | Verification | Redistribution |
| --- | --- | --- | --- | --- |
| Alpine ARM64 netboot kernel | Official Alpine Linux ARM64 netboot mirror | `vmlinuz-lts`, boot log reports Linux `6.18.22-0-lts` | Local SHA256 `51c99fd6997e68c45aadb1b55346eff8f257256199030eb39b1c53fca4fc9fd6` | Do not redistribute |
| Alpine ARM64 netboot initramfs | Official Alpine Linux ARM64 netboot mirror | `initramfs-lts` paired with the kernel above | Local SHA256 `f298990be3d1f3a01ebd120d12557a6aa156a5b37bfc0d5714ca54fbe57377e7` | Do not redistribute |

## Release Rule

No preview zip may be published until every runtime binary has:

- pinned source or package version,
- checksum or package-manager signature path,
- license/redistribution status,
- SBOM entry,
- and a matching smoke-test artifact in `artifacts/`.
