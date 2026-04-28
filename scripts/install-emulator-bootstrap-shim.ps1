[CmdletBinding()]
param(
    [string]$AndroidSdkRoot,
    [string]$ClangPath = "C:\msys64\clangarm64\bin\clang.exe",
    [string]$Revision = "99.0.0",
    [string]$BuildId = "bootstrap-shim",
    [string]$HardwarePropertiesUrl = "https://android.googlesource.com/platform/external/qemu/+/a7c579bdcbe2543472535718d3b637cb864f6f36/android/avd/hardware-properties.ini?format=TEXT",
    [string]$HardwarePropertiesSha256 = "9ccd483d41bb13b7c42cb2e573f9a465acc47cdde4d60d468143fada6d6930f2",
    [switch]$ForceReplaceExistingEmulator,
    [switch]$AllowUntrustedHardwarePropertiesUrl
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

function Assert-UnderRoot {
    param(
        [string]$Path,
        [string]$Root
    )

    $fullRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $prefix = $fullRoot + [System.IO.Path]::DirectorySeparatorChar
    if (-not $fullPath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Resolved path escapes expected root. Path=$fullPath Root=$fullRoot"
    }
}

function Remove-StageDirectory {
    param(
        [string]$Path,
        [string]$Root
    )

    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }

    Assert-UnderRoot -Path $Path -Root $Root
    $item = Get-Item -LiteralPath $Path -Force
    if (($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to remove staged reparse point: $Path"
    }

    Remove-Item -LiteralPath $Path -Recurse -Force
}

$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root "src\emulator-bootstrap-shim\emulator-bootstrap-shim.c"
$sdkRoot = Find-AndroidSdkRoot -ExplicitRoot $AndroidSdkRoot
$emulatorDir = Join-Path $sdkRoot "emulator"
$libDir = Join-Path $emulatorDir "lib"
$out = Join-Path $emulatorDir "emulator.exe"
$stageRoot = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "android-emulator-winarm64\staging" } else { Join-Path ([System.IO.Path]::GetTempPath()) "android-emulator-winarm64\staging" }
$stage = Join-Path $stageRoot ("bootstrap-shim-" + [System.Guid]::NewGuid().ToString("N"))
$stageEmulatorDir = Join-Path $stage "emulator"
$stageLibDir = Join-Path $stageEmulatorDir "lib"
$stageOut = Join-Path $stageEmulatorDir "emulator.exe"
$stageHardwareProperties = Join-Path $stageLibDir "hardware-properties.ini"

if (-not (Test-Path -LiteralPath $ClangPath -PathType Leaf)) {
    throw "Missing clang at $ClangPath"
}
if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
    throw "Missing source at $source"
}

if (-not $AllowUntrustedHardwarePropertiesUrl) {
    if ($HardwarePropertiesUrl -notmatch '^https://android\.googlesource\.com/platform/external/qemu/\+/[0-9a-f]{40}/android/avd/hardware-properties\.ini\?format=TEXT$') {
        throw "HardwarePropertiesUrl must be a pinned HTTPS android.googlesource.com Gitiles URL unless -AllowUntrustedHardwarePropertiesUrl is passed."
    }
}

Assert-UnderRoot -Path $stage -Root $stageRoot
New-Item -ItemType Directory -Force -Path $stageEmulatorDir, $stageLibDir | Out-Null

try {
    $response = Invoke-WebRequest -Uri $HardwarePropertiesUrl -UseBasicParsing
    $b64 = ($response.Content -replace '\s+', '')
    $bytes = [Convert]::FromBase64String($b64)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $actualHardwarePropertiesSha256 = ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').ToLowerInvariant()
    if ($actualHardwarePropertiesSha256 -ne $HardwarePropertiesSha256.ToLowerInvariant()) {
        throw "hardware-properties.ini SHA256 mismatch. Expected $HardwarePropertiesSha256, got $actualHardwarePropertiesSha256."
    }
    [IO.File]::WriteAllBytes($stageHardwareProperties, $bytes)

    & $ClangPath $source -O2 -o $stageOut
    if ($LASTEXITCODE -ne 0) {
        throw "clang failed with exit code $LASTEXITCODE"
    }

    $shimSha256 = (Get-FileHash -LiteralPath $stageOut -Algorithm SHA256).Hash.ToLowerInvariant()
    Set-Content -LiteralPath (Join-Path $stageEmulatorDir "emulator.exe.sha256") -Value $shimSha256 -Encoding ASCII

    $sourceProperties = @"
Pkg.Path=emulator
Pkg.Desc=Android Emulator Windows ARM64 Bootstrap Shim
Pkg.Revision=$Revision
Pkg.BuildId=$BuildId
"@
    Set-Content -LiteralPath (Join-Path $stageEmulatorDir "source.properties") -Value $sourceProperties -Encoding ASCII

    $packageXml = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<ns2:repository
  xmlns:ns2="http://schemas.android.com/repository/android/generic/02"
  xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <license id="android-sdk-license" type="text">Android SDK License accepted locally through sdkmanager.</license>
  <localPackage path="emulator" obsolete="false">
    <type-details xsi:type="ns2:genericDetailsType"/>
    <revision>
      <major>99</major>
      <minor>0</minor>
      <micro>0</micro>
    </revision>
    <display-name>Android Emulator Windows ARM64 Bootstrap Shim</display-name>
    <uses-license ref="android-sdk-license"/>
  </localPackage>
</ns2:repository>
"@
    Set-Content -LiteralPath (Join-Path $stageEmulatorDir "package.xml") -Value $packageXml -Encoding UTF8

    New-Item -ItemType Directory -Force -Path $emulatorDir, $libDir | Out-Null

    if ((Test-Path -LiteralPath $out -PathType Leaf) -and -not $ForceReplaceExistingEmulator) {
        $existingSha256 = (Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash.ToLowerInvariant()
        throw "Refusing to overwrite existing SDK emulator.exe at $out. Existing SHA256: $existingSha256. Re-run with -ForceReplaceExistingEmulator only after backing up or intentionally replacing it."
    }

    if ((Test-Path -LiteralPath $out -PathType Leaf) -and $ForceReplaceExistingEmulator) {
        $timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
        $backup = Join-Path $emulatorDir "emulator.exe.backup-$timestamp"
        Copy-Item -LiteralPath $out -Destination $backup -Force
        $backupSha256 = (Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash.ToLowerInvariant()
        Set-Content -LiteralPath "$backup.sha256" -Value $backupSha256 -Encoding ASCII
        Write-Host "Backed up existing emulator.exe:"
        Write-Host "  $backup"
        Write-Host "  SHA256 $backupSha256"
    }

    Copy-Item -LiteralPath $stageOut -Destination $out -Force
    Copy-Item -LiteralPath (Join-Path $stageEmulatorDir "emulator.exe.sha256") -Destination (Join-Path $emulatorDir "emulator.exe.sha256") -Force
    Copy-Item -LiteralPath (Join-Path $stageEmulatorDir "source.properties") -Destination (Join-Path $emulatorDir "source.properties") -Force
    Copy-Item -LiteralPath (Join-Path $stageEmulatorDir "package.xml") -Destination (Join-Path $emulatorDir "package.xml") -Force
    Copy-Item -LiteralPath $stageHardwareProperties -Destination (Join-Path $libDir "hardware-properties.ini") -Force

    Write-Host "Installed bootstrap shim:"
    Write-Host "  $out"
    Write-Host "  SHA256 $shimSha256"
    Write-Host "  $(Join-Path $libDir "hardware-properties.ini")"
    & $out -version
}
finally {
    Remove-StageDirectory -Path $stage -Root $stageRoot
}
