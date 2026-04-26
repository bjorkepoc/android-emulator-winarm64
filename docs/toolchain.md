# Toolchain bootstrap for Windows ARM64

This project expects a trusted, explicit Windows ARM64 toolchain. The bootstrap
flow is intentionally conservative: it checks installed tools, reports versions,
and prints install or repair suggestions. It does not install packages, elevate
privileges, or modify global machine state.

Run the local checker from a normal PowerShell session:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\bootstrap-toolchain.ps1
```

To point the checker at a non-default Android SDK:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\bootstrap-toolchain.ps1 -AndroidSdkRoot C:\Android\Sdk
```

## Required host

- Windows 11 on ARM64 is the intended host.
- PowerShell 5.1 or newer is enough for the bootstrap checker.
- Developer Mode is recommended for long path and symlink-heavy source trees.

The checker warns when it is not running on ARM64 because this repository targets
Windows ARM64 emulator work.

## MSYS2 CLANGARM64

Install MSYS2 from the official source:

- https://www.msys2.org/

Use the `CLANGARM64` environment, not `MINGW64`, `UCRT64`, or `MSYS`. The default
location is:

```text
C:\msys64
```

Required packages inside an elevated or normal MSYS2 shell, depending on how
MSYS2 was installed:

```bash
pacman -Syu
pacman -S --needed \
  base-devel \
  git \
  mingw-w64-clang-aarch64-clang \
  mingw-w64-clang-aarch64-cmake \
  mingw-w64-clang-aarch64-make \
  mingw-w64-clang-aarch64-ninja \
  mingw-w64-clang-aarch64-pkgconf \
  mingw-w64-clang-aarch64-python \
  mingw-w64-clang-aarch64-qemu
```

Expected paths after install:

```text
C:\msys64\clangarm64\bin\clang.exe
C:\msys64\clangarm64\bin\ninja.exe
C:\msys64\clangarm64\bin\qemu-system-aarch64.exe
```

QEMU must be version 11 or newer. If MSYS2 does not yet ship QEMU 11 for
CLANGARM64, install a trusted QEMU 11+ Windows ARM64 build and put that directory
before older QEMU paths in `PATH`.

## Visual Studio 2022 Build Tools

Install Visual Studio 2022 Build Tools from Microsoft:

- https://visualstudio.microsoft.com/downloads/#build-tools-for-visual-studio-2022

Required workloads/components:

- `Microsoft.VisualStudio.Workload.VCTools`
- MSVC v143 C++ ARM64/ARM64EC build tools
- Windows 11 SDK
- C++ CMake tools for Windows
- MSBuild

The checker looks for `vswhere.exe` and asks Visual Studio Installer for a Build
Tools or Visual Studio 2022 instance with C++ tooling.

## Bazelisk and Bazel

Use Bazelisk as the pinned Bazel launcher. Prefer a checked-in `.bazelversion`
when present; otherwise Bazelisk resolves its default version.

Recommended install sources:

- winget package: `Bazel.Bazelisk`
- GitHub releases: https://github.com/bazelbuild/bazelisk/releases

The checker accepts either `bazelisk.exe` or `bazel.exe` on `PATH`, but Bazelisk
is preferred so the project can pin and upgrade Bazel predictably.

## Android SDK command-line tools

Install Android SDK command-line tools from Google:

- https://developer.android.com/tools

Set one of:

```powershell
$env:ANDROID_HOME = "C:\Android\Sdk"
$env:ANDROID_SDK_ROOT = "C:\Android\Sdk"
```

Required SDK packages:

```text
cmdline-tools;latest
platform-tools
platforms;android-35
build-tools;35.0.0
emulator
```

Install or repair packages with `sdkmanager` after the SDK is present:

```powershell
sdkmanager --licenses
sdkmanager "cmdline-tools;latest" "platform-tools" "platforms;android-35" "build-tools;35.0.0" "emulator"
```

## Git and repo requirements

Use Git for Windows from a trusted source:

- https://git-scm.com/download/win

Minimum expectations:

- `git.exe` is on `PATH`.
- `git version` reports a modern Git for Windows build.
- `core.longpaths` is enabled, at least globally for this user.
- Source paths avoid spaces and very deep nesting.

If this project later uses Android's `repo` tool, install it from the official
source and keep it on `PATH`:

- https://gerrit.googlesource.com/git-repo

On Windows, `repo` requires a working Python 3 installation and is commonly run
from Git Bash or MSYS2. The checker reports whether `repo` is available, but it
does not fail the bootstrap if `repo` is absent unless the current checkout adds
repo manifests.

## Expected environment summary

After bootstrap, a healthy developer shell should resolve these commands:

```powershell
git --version
bazelisk version
clang --version
ninja --version
qemu-system-aarch64 --version
sdkmanager --version
adb version
```

Run `scripts/bootstrap-toolchain.ps1` whenever the machine image changes or a
toolchain issue is suspected.
