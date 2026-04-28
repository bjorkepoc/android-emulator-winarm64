# QEMU/WHPX host gate for Windows ARM64

This gate decides whether a Windows ARM64 host is ready to run QEMU with the
Windows Hypervisor Platform accelerator (`whpx`). It has two supported modes:

- reference host gate with upstream/MSYS2 QEMU `11.0.0+`;
- port gate with the AOSP Android Emulator QEMU fork after the local Windows
  ARM64/WHPX patchset is applied.

The base host decision does not require guest images. Guest boot is a second
gate.

## Primary sources

- QEMU WHPX documentation at tag `v11.0.0`: https://gitlab.com/qemu-project/qemu/-/blob/v11.0.0/docs/system/whpx.rst
- QEMU invocation options at tag `v11.0.0`: https://gitlab.com/qemu-project/qemu/-/blob/v11.0.0/docs/system/invocation.rst
- QEMU direct Linux boot at tag `v11.0.0`: https://gitlab.com/qemu-project/qemu/-/blob/v11.0.0/docs/system/linuxboot.rst
- QEMU 11.0.0 release announcement: https://www.qemu.org/2026/04/22/qemu-11-0-0/
- MSYS2 ARM64 notes: https://www.msys2.org/docs/arm64/
- MSYS2 CLANGARM64 QEMU package: https://packages.msys2.org/packages/mingw-w64-clang-aarch64-qemu
- Microsoft Windows Hypervisor Platform API: https://learn.microsoft.com/en-us/virtualization/api/hypervisor-platform/hypervisor-platform
- Microsoft KB5055627, Windows 11 24H2 build 26100.3915: https://support.microsoft.com/en-us/topic/april-25-2025-kb5055627-os-build-26100-3915-preview-9324a361-965a-4496-8fd8-ba8a9de9fc38
- Microsoft KB5058411, Windows 11 24H2 build 26100.4061: https://support.microsoft.com/en-us/topic/may-13-2025-kb5058411-os-build-26100-4061-356568c2-c730-469e-819d-b680d43b1265

## Expected host

- Hardware/OS architecture: Windows on ARM64.
- OS floor: Windows 11 version 24H2 with the April 25, 2025 preview update
  (OS build `26100.3915`) or the May 13, 2025 security update
  (OS build `26100.4061`) or newer. QEMU documents this as the minimum supported
  WHPX API level for ARM64.
- Windows optional feature: `HypervisorPlatform` enabled.
- Hypervisor launch: not disabled in boot configuration.
- QEMU reference path: MSYS2 CLANGARM64
  `mingw-w64-clang-aarch64-qemu`, version `11.0.0` or newer, with
  `/clangarm64/bin/qemu-system-aarch64.exe`.
- QEMU port path: AOSP `external/qemu` from the pinned `emu-dev` workspace, with
  this repository's Windows ARM64 patchset applied. This binary reports QEMU
  `8.2.0` because it is Android's fork, so the smoke script requires
  `-AllowAndroidEmulatorFork` for this mode.

## Manual probe commands

Run these from PowerShell. Adjust `$Qemu` if MSYS2 is installed elsewhere.

```powershell
$Qemu = 'C:\msys64\clangarm64\bin\qemu-system-aarch64.exe'

& $Qemu --version
& $Qemu -accel help
& $Qemu -machine help
& $Qemu -cpu help
```

Equivalent commands from an MSYS2 CLANGARM64 shell:

```sh
pacman -Q mingw-w64-clang-aarch64-qemu
/clangarm64/bin/qemu-system-aarch64.exe --version
/clangarm64/bin/qemu-system-aarch64.exe -accel help
/clangarm64/bin/qemu-system-aarch64.exe -machine help
/clangarm64/bin/qemu-system-aarch64.exe -cpu help
```

Expected findings:

- `--version` reports QEMU `11.0.0` or newer.
- `-accel help` lists `whpx`.
- `-machine help` lists the ARM `virt` machine.
- `-cpu help` completes successfully; the operational boot line uses `-cpu host`
  with WHPX on ARM64.

## Scripted host gate

Use the local smoke-test script:

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File .\scripts\qemu-smoke.ps1
```

For Windows PowerShell:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\qemu-smoke.ps1
```

Optional explicit QEMU path:

```powershell
.\scripts\qemu-smoke.ps1 -QemuPath 'C:\msys64\clangarm64\bin\qemu-system-aarch64.exe'
```

For the locally built AOSP Android Emulator fork:

```powershell
.\scripts\qemu-smoke.ps1 `
  -QemuPath 'C:\src\emu-dev\bazel-bin\external\qemu\qemu-system-aarch64_std.exe' `
  -AllowAndroidEmulatorFork
```

The script:

- checks host architecture and Windows build,
- checks `HypervisorPlatform`,
- checks QEMU version,
- runs `-accel help`, `-machine help`, and `-cpu help`,
- starts a paused minimal `virt` VM with `-accel whpx -cpu host`, waits briefly,
  and terminates it if initialization succeeded.

## Linux boot placeholders

Direct Linux boot is not part of the base host gate because this repo does not
own kernel/initrd artifacts. The current local diagnostic boot uses official
Alpine ARM64 netboot artifacts stored outside the repo at
`C:\src\emu-dev\smoke\alpine-aarch64`. To reproduce that gate:

```powershell
.\scripts\qemu-smoke.ps1 `
  -QemuPath 'C:\src\emu-dev\bazel-bin\external\qemu\qemu-system-aarch64_std.exe' `
  -AllowAndroidEmulatorFork `
  -RunLinuxBoot `
  -KernelPath 'C:\src\emu-dev\smoke\alpine-aarch64\vmlinuz-lts' `
  -InitrdPath 'C:\src\emu-dev\smoke\alpine-aarch64\initramfs-lts' `
  -LinuxBootSeconds 8
```

Expected serial output includes Linux startup text, `GICv3`, `GICv2m`, and CPU
feature detection before the script stops QEMU.

For another known-good ARM64 Linux kernel and initrd, use this shape:

```powershell
$Qemu = 'C:\msys64\clangarm64\bin\qemu-system-aarch64.exe'
$Kernel = 'C:\path\to\Image'
$Initrd = 'C:\path\to\initramfs.cpio.gz'

& $Qemu `
  -accel whpx `
  -machine virt `
  -cpu host `
  -smp cores=2 `
  -m 2048M `
  -nographic `
  -kernel $Kernel `
  -initrd $Initrd `
  -append 'console=ttyAMA0 earlycon=pl011,0x9000000 root=/dev/ram0 rw'
```

For UEFI/disk experiments, keep the same host-gate core and add firmware/disk
assets explicitly:

```powershell
$Qemu = 'C:\msys64\clangarm64\bin\qemu-system-aarch64.exe'
$Bios = 'C:\msys64\clangarm64\share\qemu\edk2-aarch64-code.fd'
$Disk = 'C:\path\to\OS.qcow2'

& $Qemu `
  -accel whpx `
  -machine virt `
  -cpu host `
  -smp cores=2 `
  -m 2048M `
  -bios $Bios `
  -device ramfb `
  -device nec-usb-xhci `
  -device usb-kbd `
  -device usb-tablet `
  -drive if=virtio,format=qcow2,file=$Disk
```

For non-Windows guests on ARM64, QEMU notes that `virtio-gpu-pci` can provide
more functionality than `ramfb`; keep `ramfb` for Windows UEFI GOP experiments.

## Go/no-go criteria

Go when all of these are true:

- Host is Windows ARM64.
- Windows build is at least `26100.3915`, or any later Windows 11 build.
- `HypervisorPlatform` is enabled.
- QEMU executable is found and reports version `11.0.0` or newer, or it is the
  patched AOSP Android Emulator fork and the smoke script is run with
  `-AllowAndroidEmulatorFork`.
- `-accel help` includes `whpx`.
- `-machine help` includes `virt`.
- `-cpu help` exits successfully.
- The paused `-accel whpx -machine virt -cpu host` probe stays alive until the
  script timeout and can be terminated by the script.

No-go when any of these are true:

- Host is not ARM64 Windows.
- Windows is older than Windows 11 24H2 build `26100.3915`.
- `HypervisorPlatform` is disabled or cannot be queried.
- QEMU is missing, not the CLANGARM64 AArch64 system emulator, or older than
  `11.0.0`.
- `whpx` is absent from `-accel help`.
- `virt` is absent from `-machine help`.
- The WHPX initialization probe exits immediately with errors such as
  "No accelerator found", WHPX API/capability failures, or unsupported CPU.

Guest boot is a second gate. It is go only after the host gate passes and a
known ARM64 kernel/initrd or UEFI disk boots far enough to produce expected
console output on `ttyAMA0`.
