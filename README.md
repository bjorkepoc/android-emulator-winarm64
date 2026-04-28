# Windows ARM64 Android Emulator Port

This workspace tracks the native Windows ARM64 Android Emulator MVP for this
Snapdragon X Elite machine.

## Target MVP

- Native Windows ARM64 emulator package installed at `%ANDROID_SDK_ROOT%\emulator`.
- CLI/headless first: no Android Studio UI requirement for MVP.
- Guest ABI: `arm64-v8a` only.
- Acceleration: WHPX only for MVP acceptance.
- Developer loop: `adb devices`, `flutter devices`, and `flutter run -d emulator-5554`.

## Current Gate

The first hard gate is QEMU/WHPX, before any Android Emulator launcher or SDK
packaging work:

1. Windows ARM64 host is new enough for QEMU 11 WHPX ARM64 support.
2. Windows Hypervisor Platform is enabled.
3. Native ARM64 `qemu-system-aarch64.exe` is available.
4. `qemu-system-aarch64.exe -accel help` lists `whpx`.
5. An ARM64 Linux guest boots with `-accel whpx -M virt -cpu host`.

If this gate fails, stop the Android Emulator port and fix the host/hypervisor
layer first.

Current verified milestone: the AOSP Android Emulator QEMU fork now builds as a
native Windows ARM64 binary in the local `C:\src\emu-dev` workspace, exposes
`whpx`, accepts `-cpu host`, and boots an official Alpine ARM64 Linux netboot
kernel far enough to produce serial console output. The next gate is the
Goldfish/Android Emulator launcher and release package, then an Android AVD
boot visible to `adb` and Flutter.

## Workspace Layout

- `scripts/`: repeatable checks and bootstrap helpers.
- `docs/`: project decisions, research, runbooks, security notes.
- `patches/`: patchsets to apply to pinned upstream AOSP checkouts.
- `third_party/`: local source checkouts and external tooling, intentionally not
  committed here.
- `artifacts/`: local generated output, intentionally not committed here.

Large AOSP trees, Android SDK images, QEMU disk images, and boot logs are local
state. The public repository carries repeatable scripts, docs, and patchsets
only.

## Trusted Sources

- Android Emulator/AOSP: https://android.googlesource.com/
- Android SDK packages: https://dl.google.com/android/repository/
- QEMU: https://www.qemu.org/ and https://gitlab.com/qemu-project/qemu
- MSYS2 packages: https://packages.msys2.org/
- Microsoft WHP/WHPX docs: https://learn.microsoft.com/en-us/virtualization/api/hypervisor-platform/

Do not promote binaries from random forums, mirrors, or unsigned CI artifacts
into the runtime path.
