# Direct QEMU Android Probe

Date: 2026-04-28

This is a diagnostic bridge, not the final emulator architecture.

`scripts/qemu-android-direct-probe.ps1` boots the official Android 35
`default;arm64-v8a` system image with MSYS2 CLANGARM64 QEMU 11 and WHPX. It now
reaches Android userspace, starts `adbd`, starts `zygote`, starts
`system_server`, mounts `/data`, and initializes metadata encryption.

Key fixed issue:

- Android's ranchu fstab hard-codes `/dev/block/vdc` for `/data`.
- QEMU `virt` enumerates the block devices in address order, so the probe keeps
  the metadata drive at `a003c00.virtio_mmio` and arranges the CLI block-device
  order so userdata becomes `/dev/block/vdc`.
- The metadata drive is copied from the SDK image's `encryptionkey.img`.

Current blocker:

- `surfaceflinger` aborts because guest EGL uses the emulator `QemuPipeStream`
  path and cannot connect to a host OpenGL/gfxstream pipe.
- `vendor.sensors-hal-multihal` aborts because ranchu sensors transport is not
  opened.
- These are Android Emulator host-service gaps, not WHPX or early boot gaps.

Additional probes on 2026-04-28 made this sharper:

- `-GlTransport virtio-gpu-pipe -HardwareEgl angle -GpuDevice virtio-gpu-pci`
  still reached `adbd`, but SurfaceFlinger aborted before boot completion.
- `-GlTransport virtio-gpu-pipe -HardwareEgl angle -GpuDevice virtio-gpu-gl-pci
  -GpuBlob -GpuVenus -EglHeadlessDisplay` also reached `adbd`, but did not
  reach boot completion.
- The failure moved from the legacy `QemuPipeStream`/goldfish pipe path to
  ANGLE/Vulkan host connection failure, which confirms the guest can see the
  alternate properties but upstream QEMU still lacks the Android emulator
  gfxstream/rutabaga host side needed by the system image.

Representative log signatures:

```text
surfaceflinger: both vsock and goldfish_pipe paths failed
EGL_emulation: Failed to establish connection with the host
MESA: vulkan: Failed to get host connection
ANGLE: Display::initialize error
libEGL: eglInitialize(...) failed (EGL_NOT_INITIALIZED)
RenderEngine: no suitable EGLConfig found, giving up
MultihalSensors:64: sensors transport is not opened
```

Conclusion:

- Plain upstream QEMU `virt` is useful for proving WHPX, kernel boot, disk
  ordering, metadata encryption, and Android userspace progress.
- A boot-complete developer emulator still needs Android Emulator fork devices
  and host services such as gfxstream/rutabaga, qemud/boot-properties, sensors,
  and emulator ADB transport.
- Direct-QEMU is now a diagnostic fallback only. The MVP path is the Android
  Emulator fork build with Windows ARM64 host support, not more flag-tuning on
  stock MSYS2 QEMU.
