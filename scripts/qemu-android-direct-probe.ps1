[CmdletBinding()]
param(
    [string]$AndroidSdkRoot,
    [string]$QemuPath = "C:\msys64\clangarm64\bin\qemu-system-aarch64.exe",
    [string]$QemuImgPath = "C:\msys64\clangarm64\bin\qemu-img.exe",
    [string]$PythonPath = "python",
    [string]$Mke2fsPath,
    [string]$Api = "35",
    [string]$Tag = "default",
    [string]$Abi = "arm64-v8a",
    [string]$LogDir,
    [int]$BootSeconds = 90,
    [ValidateSet("pipe", "virtio-gpu-pipe")]
    [string]$GlTransport = "pipe",
    [ValidateSet("", "angle")]
    [string]$HardwareEgl = "",
    [ValidateSet("virtio-gpu-pci", "virtio-gpu-gl-pci")]
    [string]$GpuDevice = "virtio-gpu-pci",
    [switch]$GpuBlob,
    [switch]$GpuVenus,
    [switch]$EglHeadlessDisplay
)

$ErrorActionPreference = "Stop"

function Find-AndroidSdkRoot {
    param([string]$ExplicitRoot)

    $candidates = @()
    if ($ExplicitRoot) { $candidates += $ExplicitRoot }
    if ($env:ANDROID_HOME) { $candidates += $env:ANDROID_HOME }
    if ($env:ANDROID_SDK_ROOT) { $candidates += $env:ANDROID_SDK_ROOT }
    if ($env:LOCALAPPDATA) { $candidates += (Join-Path $env:LOCALAPPDATA "Android\Sdk") }

    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Container)) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    throw "Android SDK root was not found. Pass -AndroidSdkRoot."
}

function New-RawImageIfMissing {
    param(
        [string]$Path,
        [string]$Size
    )

    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        return
    }

    & $QemuImgPath create -f raw $Path $Size | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "qemu-img failed while creating $Path."
    }
}

function Join-ProcessArguments {
    param([string[]]$Arguments)

    return (($Arguments | ForEach-Object {
        if ($_ -notmatch '[\s"]') {
            $_
        } else {
            $escaped = $_ -replace '(\\*)"', '$1$1\"'
            $escaped = $escaped -replace '(\\+)$', '$1$1'
            '"' + $escaped + '"'
        }
    }) -join ' ')
}

function Format-Ext4Image {
    param(
        [string]$Path,
        [string]$Label,
        [string]$OffsetBytes = "",
        [string]$Blocks = ""
    )

    $formatArgs = @("-q", "-t", "ext4", "-F", "-L", $Label)
    if (-not [string]::IsNullOrWhiteSpace($OffsetBytes)) {
        $formatArgs += @("-E", "offset=$OffsetBytes")
    }
    $formatArgs += $Path
    if (-not [string]::IsNullOrWhiteSpace($Blocks)) {
        $formatArgs += $Blocks
    }

    & $Mke2fsPath @formatArgs | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "mke2fs failed while formatting $Path."
    }
}

function Assert-SafeSystemImageInputs {
    param(
        [string]$Api,
        [string]$Tag,
        [string]$Abi
    )

    if ($Api -notmatch '^\d+$') {
        throw "Api must be numeric."
    }
    foreach ($entry in @(@("Tag", $Tag), @("Abi", $Abi))) {
        if ($entry[1] -notmatch '^[A-Za-z0-9_.-]+$') {
            throw "$($entry[0]) contains unsafe path characters."
        }
    }
}

function Assert-QemuOptionValue {
    param(
        [string]$Name,
        [string]$Value
    )

    if ($Value -match ',') {
        throw "$Name contains a comma, which would be parsed as a QEMU option separator: $Value"
    }
}

$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$defaultLogRoot = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "android-emulator-winarm64\logs" } else { Join-Path ([System.IO.Path]::GetTempPath()) "android-emulator-winarm64\logs" }
if ([string]::IsNullOrWhiteSpace($LogDir)) {
    $LogDir = $defaultLogRoot
}
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null

Assert-SafeSystemImageInputs -Api $Api -Tag $Tag -Abi $Abi
if (-not (Test-Path -LiteralPath $QemuPath -PathType Leaf)) {
    throw "Missing QEMU at $QemuPath"
}
if (-not (Test-Path -LiteralPath $QemuImgPath -PathType Leaf)) {
    throw "Missing qemu-img at $QemuImgPath"
}
$sdkRoot = Find-AndroidSdkRoot -ExplicitRoot $AndroidSdkRoot
if ([string]::IsNullOrWhiteSpace($Mke2fsPath)) {
    $Mke2fsPath = Join-Path $sdkRoot "platform-tools\mke2fs.exe"
}
if (-not (Test-Path -LiteralPath $Mke2fsPath -PathType Leaf)) {
    throw "Missing mke2fs at $Mke2fsPath"
}

$imageDir = Join-Path $sdkRoot "system-images\android-$Api\$Tag\$Abi"
$kernel = Join-Path $imageDir "kernel-ranchu"
$ramdisk = Join-Path $imageDir "ramdisk.img"
$system = Join-Path $imageDir "system.img"
$vendor = Join-Path $imageDir "vendor.img"
$initEncryptionKey = Join-Path $imageDir "encryptionkey.img"

foreach ($required in @($kernel, $ramdisk, $system, $vendor, $initEncryptionKey)) {
    if (-not (Test-Path -LiteralPath $required -PathType Leaf)) {
        throw "Missing required Android image artifact: $required"
    }
}

$stateRoot = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "android-emulator-winarm64\direct-qemu" } else { Join-Path ([System.IO.Path]::GetTempPath()) "android-emulator-winarm64\direct-qemu" }
New-Item -ItemType Directory -Force -Path $stateRoot | Out-Null
$userdata = Join-Path $stateRoot "userdata-$Api-$Tag-$Abi.img"
$cache = Join-Path $stateRoot "cache-$Api-$Tag-$Abi.img"
$metadata = Join-Path $stateRoot "encryptionkey-$Api-$Tag-$Abi.img"
New-RawImageIfMissing -Path $userdata -Size "6G"
New-RawImageIfMissing -Path $cache -Size "128M"
if (-not (Test-Path -LiteralPath $metadata -PathType Leaf)) {
    Copy-Item -LiteralPath $initEncryptionKey -Destination $metadata -Force
}
Format-Ext4Image -Path $userdata -Label userdata
Format-Ext4Image -Path $cache -Label cache

$stdout = Join-Path $LogDir "qemu-android-direct.stdout.log"
$stderr = Join-Path $LogDir "qemu-android-direct.stderr.log"
$logcat = Join-Path $LogDir "qemu-android-direct.logcat.log"
Remove-Item -LiteralPath $stdout, $stderr, $logcat -Force -ErrorAction SilentlyContinue

foreach ($qemuPathValue in @(
    @{ Name = "kernel"; Value = $kernel },
    @{ Name = "ramdisk"; Value = $ramdisk },
    @{ Name = "system"; Value = $system },
    @{ Name = "metadata"; Value = $metadata },
    @{ Name = "vendor"; Value = $vendor },
    @{ Name = "userdata"; Value = $userdata },
    @{ Name = "cache"; Value = $cache },
    @{ Name = "logcat"; Value = $logcat },
    @{ Name = "GlTransport"; Value = $GlTransport },
    @{ Name = "HardwareEgl"; Value = $HardwareEgl },
    @{ Name = "GpuDevice"; Value = $GpuDevice }
)) {
    Assert-QemuOptionValue -Name $qemuPathValue.Name -Value $qemuPathValue.Value
}

$appendItems = @(
    "8250.nr_uarts=1",
    "loglevel=7",
    "printk.devkmsg=on",
    "console=ttyAMA0",
    "earlycon=pl011,0x9000000",
    "androidboot.hardware=ranchu",
    "androidboot.serialno=WINARM64DIRECT",
    "androidboot.qemu=1",
    "androidboot.console=ttyAMA0",
    "androidboot.boot_devices=a003e00.virtio_mmio",
    "androidboot.first_stage_console=1",
    "androidboot.init_fatal_panic=1",
    "androidboot.force_normal_boot=1",
    "androidboot.verifiedbootstate=orange",
    "androidboot.vbmeta.size=6720",
    "androidboot.vbmeta.hash_alg=sha256",
    "androidboot.vbmeta.digest=836f26adcab3883794ba405c6bf019f74afbdc3c9d76bdb26cb1ea1672ffa8e8",
    "androidboot.hardware.vulkan=ranchu",
    "androidboot.qemu.cpuvulkan.version=4202496",
    "androidboot.qemu.settings.system.screen_off_timeout=2147483647",
    "androidboot.veritymode=enforcing",
    "androidboot.qemu.vsync=60",
    "androidboot.qemu.gltransport.name=$GlTransport",
    "androidboot.hardware.gltransport=$GlTransport",
    "androidboot.qemu.gltransport.drawFlushInterval=800",
    "androidboot.opengles.version=131072",
    "androidboot.debug.hwui.renderer=skiagl",
    "androidboot.debug.sf.nobootanimation=1",
    "androidboot.logcat=*:V",
    "androidboot.dalvik.vm.heapsize=192m",
    "androidboot.qemu.camera_protocol_ver=1",
    "androidboot.qemu.virtiowifi=0",
    "androidboot.qemu.hwcodec.avcdec=2",
    "androidboot.qemu.hwcodec.hevcdec=2",
    "androidboot.qemu.hwcodec.vpxdec=2",
    "androidboot.qemu.avd_name=winarm64_direct",
    "androidboot.config.low_ram=false",
    "qemu=1"
)
if (-not [string]::IsNullOrWhiteSpace($HardwareEgl)) {
    $appendItems += "androidboot.hardwareegl=$HardwareEgl"
}
$append = $appendItems -join " "

$displayArgs = if ($EglHeadlessDisplay) {
    @("-display", "egl-headless,gl=on", "-serial", "stdio", "-monitor", "none")
} else {
    @("-nographic")
}

$gpuOptions = @($GpuDevice, "xres=1080", "yres=1920", "hostmem=256M")
if ($GpuBlob) {
    $gpuOptions += "blob=on"
}
if ($GpuVenus) {
    $gpuOptions += "venus=on"
}
$gpuDeviceArg = $gpuOptions -join ","

$args = @(
    "-accel", "whpx",
    "-machine", "virt",
    "-cpu", "host",
    "-smp", "4",
    "-m", "2048M",
    "-no-reboot",
    "-kernel", $kernel,
    "-initrd", $ramdisk,
    "-append", $append,
    "-drive", "if=none,id=system,file=$system,format=raw,readonly=on",
    "-device", "virtio-blk-device,drive=system,serial=system",
    "-drive", "if=none,id=metadata,file=$metadata,format=raw",
    "-device", "virtio-blk-device,drive=metadata,serial=metadata",
    # The Android 35 arm64 fstab hard-codes /dev/block/vdc for /data on ranchu.
    # On QEMU's virt machine, CLI order maps to descending virtio-mmio addresses,
    # while Linux enumerates those devices in ascending address order. With five
    # block devices, the third CLI device becomes /dev/block/vdc.
    "-drive", "if=none,id=userdata,file=$userdata,format=raw",
    "-device", "virtio-blk-device,drive=userdata,serial=userdata",
    "-drive", "if=none,id=vendor,file=$vendor,format=raw,readonly=on",
    "-device", "virtio-blk-device,drive=vendor,serial=vendor",
    "-drive", "if=none,id=cache,file=$cache,format=raw",
    "-device", "virtio-blk-device,drive=cache,serial=cache",
    "-device", $gpuDeviceArg,
    "-device", "virtio-serial-pci,ioeventfd=off",
    "-chardev", "null,id=forhvc0",
    "-device", "virtconsole,chardev=forhvc0,nr=0",
    "-chardev", "file,id=forhvc1,path=$logcat",
    "-device", "virtconsole,chardev=forhvc1,nr=1",
    "-device", "virtio-keyboard-pci",
    "-device", "virtio-rng-pci",
    "-netdev", "user,id=mynet,restrict=on,hostfwd=tcp:127.0.0.1:5555-:5555",
    "-device", "virtio-net-pci,netdev=mynet"
)
$args = $args[0..9] + $displayArgs + $args[10..($args.Count - 1)]

Write-Host "Starting direct Android QEMU probe for $BootSeconds seconds."
Write-Host "graphics: gltransport=$GlTransport hardwareegl=$HardwareEgl gpu=$gpuDeviceArg egl-headless=$($EglHeadlessDisplay.IsPresent)"
Write-Host "stdout: $stdout"
Write-Host "stderr: $stderr"
Write-Host "logcat: $logcat"

$psi = [System.Diagnostics.ProcessStartInfo]::new()
$psi.FileName = $QemuPath
$psi.Arguments = Join-ProcessArguments -Arguments $args
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true
$process = [System.Diagnostics.Process]::new()
$process.StartInfo = $psi
$stdoutWriter = [System.IO.StreamWriter]::new($stdout, $false)
$stderrWriter = [System.IO.StreamWriter]::new($stderr, $false)
$process.Start() | Out-Null
$stdoutTask = $process.StandardOutput.BaseStream.CopyToAsync($stdoutWriter.BaseStream)
$stderrTask = $process.StandardError.BaseStream.CopyToAsync($stderrWriter.BaseStream)
try {
    $deadline = (Get-Date).AddSeconds($BootSeconds)
    $initSignal = $false
    $adbSignal = $false
    $bootCompleteSignal = $false
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 2
        if ($process.HasExited) {
            break
        }
        if (Test-Path -LiteralPath $stdout) {
            $tail = Get-Content -LiteralPath $stdout -Tail 80 -ErrorAction SilentlyContinue
            $tailText = $tail -join "`n"
            if ($tailText -match '(?m)^\[[^\r\n]+\]\s+init:|\bueventd\b|\bhealthd\b') {
                $initSignal = $true
            }
            if ($tailText -match '\badbd\b') {
                $adbSignal = $true
            }
            if ($tailText -match 'boot_completed|sys\.boot_completed') {
                $bootCompleteSignal = $true
                break
            }
        }
    }
} finally {
    if ($process -and -not $process.HasExited) {
        Stop-Process -Id $process.Id -Force
        $process.WaitForExit(5000) | Out-Null
    }
    $stdoutTask.Wait(5000) | Out-Null
    $stderrTask.Wait(5000) | Out-Null
    $stdoutWriter.Dispose()
    $stderrWriter.Dispose()
}

if ($bootCompleteSignal) {
    Write-Host "PASS: boot_completed signal observed in direct-QEMU probe."
    exit 0
}
if ($adbSignal) {
    Write-Host "PARTIAL: adbd signal observed, but boot_completed was not reached within the probe window."
    exit 2
}
if ($initSignal) {
    Write-Host "PARTIAL: Android init/userspace started, but ADB/boot completion was not reached within the probe window."
    exit 2
}

Write-Host "NO-GO: No Android userspace signal observed in the direct-QEMU probe."
Write-Host "This likely means upstream QEMU virt is insufficient without Android Emulator ranchu/goldfish device support."
exit 1
