[CmdletBinding()]
param(
    [string]$AndroidSdkRoot,
    [string]$Msys2Root = "C:\msys64",
    [int]$MinimumQemuMajor = 11
)

$ErrorActionPreference = "Stop"

$script:Issues = New-Object System.Collections.Generic.List[string]
$script:Warnings = New-Object System.Collections.Generic.List[string]

function Write-Check {
    param(
        [string]$Name,
        [bool]$Ok,
        [string]$Detail,
        [string]$Suggestion
    )

    $status = if ($Ok) { "OK" } else { "MISSING" }
    $color = if ($Ok) { "Green" } else { "Yellow" }
    Write-Host ("[{0}] {1}" -f $status, $Name) -ForegroundColor $color
    if ($Detail) {
        Write-Host ("    {0}" -f $Detail)
    }
    if (-not $Ok -and $Suggestion) {
        Write-Host ("    Suggestion: {0}" -f $Suggestion)
        $script:Issues.Add($Name) | Out-Null
    }
}

function Write-Warn {
    param(
        [string]$Name,
        [string]$Detail
    )

    Write-Host ("[WARN] {0}" -f $Name) -ForegroundColor Yellow
    Write-Host ("    {0}" -f $Detail)
    $script:Warnings.Add($Name) | Out-Null
}

function Resolve-CommandPath {
    param([string]$Command)

    $cmd = Get-Command $Command -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }

    if ($env:LOCALAPPDATA) {
        $wingetRoot = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages"
        if (Test-Path -LiteralPath $wingetRoot) {
            $match = Get-ChildItem -LiteralPath $wingetRoot -Recurse -Filter $Command -ErrorAction SilentlyContinue |
                Select-Object -First 1
            if ($match) {
                return $match.FullName
            }
        }
    }

    return $null
}

function Invoke-Version {
    param(
        [string]$FilePath,
        [string[]]$Arguments = @("--version")
    )

    if (-not $FilePath) {
        return $null
    }

    try {
        $output = & $FilePath @Arguments 2>&1 | Select-Object -First 5
        return ($output -join " ").Trim()
    }
    catch {
        return $_.Exception.Message
    }
}

function Get-FirstVersionNumber {
    param([string]$Text)

    if ($Text -match "(\d+)(?:\.(\d+))?(?:\.(\d+))?") {
        return [version]$matches[0]
    }

    return $null
}

function Test-Command {
    param(
        [string]$Name,
        [string]$Command,
        [string[]]$VersionArguments = @("--version"),
        [string]$Suggestion
    )

    $path = Resolve-CommandPath $Command
    if (-not $path) {
        Write-Check -Name $Name -Ok $false -Detail "$Command was not found on PATH." -Suggestion $Suggestion
        return $null
    }

    $version = Invoke-Version -FilePath $path -Arguments $VersionArguments
    Write-Check -Name $Name -Ok $true -Detail "$path $version" -Suggestion $null
    return @{
        Path = $path
        VersionText = $version
    }
}

function Find-AndroidSdkRoot {
    param([string]$ExplicitRoot)

    $candidates = @()
    if ($ExplicitRoot) {
        $candidates += $ExplicitRoot
    }
    if ($env:ANDROID_HOME) {
        $candidates += $env:ANDROID_HOME
    }
    if ($env:ANDROID_SDK_ROOT) {
        $candidates += $env:ANDROID_SDK_ROOT
    }
    if ($env:LOCALAPPDATA) {
        $candidates += (Join-Path $env:LOCALAPPDATA "Android\Sdk")
    }
    $candidates += "C:\Android\Sdk"

    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    return $null
}

function Test-PathCheck {
    param(
        [string]$Name,
        [string]$Path,
        [string]$Suggestion
    )

    $ok = $Path -and (Test-Path -LiteralPath $Path)
    $detail = if ($Path) { $Path } else { "Path was not resolved." }
    Write-Check -Name $Name -Ok $ok -Detail $detail -Suggestion $Suggestion
    return $ok
}

function Test-VisualStudio {
    $programFilesX86 = ${env:ProgramFiles(x86)}
    if (-not $programFilesX86) {
        $programFilesX86 = Join-Path $env:SystemDrive "Program Files (x86)"
    }

    $vswhere = Join-Path $programFilesX86 "Microsoft Visual Studio\Installer\vswhere.exe"
    if (-not (Test-Path -LiteralPath $vswhere)) {
        Write-Check -Name "Visual Studio 2022 Build Tools" -Ok $false -Detail "vswhere.exe was not found." -Suggestion "Install Visual Studio 2022 Build Tools with C++ ARM64 tooling and Windows 11 SDK."
        return
    }

    $installation = (& $vswhere -products * -version "[17.0,18.0)" -property installationPath 2>$null | Select-Object -First 1)
    if ($installation) {
        $installation = $installation.Trim()
    }
    if (-not $installation) {
        Write-Check -Name "Visual Studio 2022 Build Tools" -Ok $false -Detail "No VS 2022 installation was found." -Suggestion "Install Visual Studio 2022 Build Tools with C++ ARM64 tooling and Windows 11 SDK."
        return
    }

    $cl = Get-ChildItem -LiteralPath (Join-Path $installation "VC\Tools\MSVC") -Recurse -Filter "cl.exe" -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match "\\bin\\Host(arm64|x64)\\arm64\\cl\.exe$" } |
        Select-Object -First 1
    $windowsKit = Get-ChildItem -LiteralPath "${env:ProgramFiles(x86)}\Windows Kits\10\Lib" -Directory -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ge "10.0.26100.0" } |
        Select-Object -First 1

    if ($cl -and $windowsKit) {
        Write-Check -Name "Visual Studio 2022 Build Tools" -Ok $true -Detail "$installation; ARM64 cl.exe=$($cl.FullName); Windows SDK=$($windowsKit.Name)" -Suggestion $null
        return
    }

    $missing = @()
    if (-not $cl) { $missing += "ARM64 cl.exe" }
    if (-not $windowsKit) { $missing += "Windows 11 SDK 10.0.26100.0+" }
    Write-Check -Name "Visual Studio 2022 Build Tools" -Ok $false -Detail "$installation; missing: $($missing -join ', ')" -Suggestion "Open Visual Studio Installer and add VCTools, MSVC v143 ARM64/ARM64EC, Windows 11 SDK, CMake tools, and MSBuild."
}

Write-Host "Trusted toolchain bootstrap check" -ForegroundColor Cyan
Write-Host "This script checks and suggests fixes only; it does not install tools or elevate privileges."
Write-Host ""

$osInfo = Get-CimInstance Win32_OperatingSystem
$cpuInfo = Get-CimInstance Win32_Processor | Select-Object -First 1
$runtimeOsArch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
$isArm64Host = ($osInfo.OSArchitecture -match "ARM\s*64") -or ($cpuInfo.Architecture -eq 12)
if ($isArm64Host) {
    Write-Check -Name "Host architecture" -Ok $true -Detail "Windows $($osInfo.OSArchitecture), CPU Architecture=$($cpuInfo.Architecture), runtime reports $runtimeOsArch" -Suggestion $null
}
else {
    Write-Warn -Name "Host architecture" -Detail "Detected Windows $($osInfo.OSArchitecture), CPU Architecture=$($cpuInfo.Architecture), runtime reports $runtimeOsArch. This project is intended for Windows ARM64 hosts."
}

$msysClang = Join-Path $Msys2Root "clangarm64\bin\clang.exe"
$msysNinja = Join-Path $Msys2Root "clangarm64\bin\ninja.exe"
$msysQemu = Join-Path $Msys2Root "clangarm64\bin\qemu-system-aarch64.exe"

Test-PathCheck -Name "MSYS2 root" -Path $Msys2Root -Suggestion "Install MSYS2 from https://www.msys2.org/ to C:\msys64, then install CLANGARM64 packages." | Out-Null
Test-PathCheck -Name "MSYS2 CLANGARM64 clang" -Path $msysClang -Suggestion "In MSYS2 CLANGARM64: pacman -S --needed mingw-w64-clang-aarch64-clang" | Out-Null
Test-PathCheck -Name "MSYS2 CLANGARM64 ninja" -Path $msysNinja -Suggestion "In MSYS2 CLANGARM64: pacman -S --needed mingw-w64-clang-aarch64-ninja" | Out-Null

$qemuPath = $null
if (Test-Path -LiteralPath $msysQemu) {
    $qemuPath = $msysQemu
}
else {
    $qemuPath = Resolve-CommandPath "qemu-system-aarch64.exe"
}

if ($qemuPath) {
    $qemuVersionText = Invoke-Version -FilePath $qemuPath -Arguments @("--version")
    $qemuVersion = Get-FirstVersionNumber $qemuVersionText
    $qemuOk = $qemuVersion -and $qemuVersion.Major -ge $MinimumQemuMajor
    Write-Check -Name "QEMU $MinimumQemuMajor+" -Ok $qemuOk -Detail "$qemuPath $qemuVersionText" -Suggestion "Install or put a trusted QEMU $MinimumQemuMajor+ Windows ARM64 build earlier on PATH."
}
else {
    Write-Check -Name "QEMU $MinimumQemuMajor+" -Ok $false -Detail "qemu-system-aarch64.exe was not found." -Suggestion "Install mingw-w64-clang-aarch64-qemu in MSYS2 CLANGARM64, or add a trusted QEMU $MinimumQemuMajor+ build to PATH."
}

Test-VisualStudio

$bazeliskPath = Resolve-CommandPath "bazelisk.exe"
$bazelPath = Resolve-CommandPath "bazel.exe"
if ($bazeliskPath) {
    $bazeliskVersion = Invoke-Version -FilePath $bazeliskPath -Arguments @("version")
    Write-Check -Name "Bazelisk" -Ok $true -Detail "$bazeliskPath $bazeliskVersion" -Suggestion $null
}
elseif ($bazelPath) {
    $bazelVersion = Invoke-Version -FilePath $bazelPath -Arguments @("version")
    Write-Check -Name "Bazel" -Ok $true -Detail "$bazelPath $bazelVersion" -Suggestion $null
    Write-Warn -Name "Bazelisk" -Detail "Bazel is available, but Bazelisk is preferred for project-pinned Bazel versions."
}
else {
    Write-Check -Name "Bazelisk or Bazel" -Ok $false -Detail "Neither bazelisk.exe nor bazel.exe was found on PATH." -Suggestion "Install Bazelisk from winget package Bazel.Bazelisk or https://github.com/bazelbuild/bazelisk/releases."
}

Test-Command -Name "Git for Windows" -Command "git.exe" -VersionArguments @("--version") -Suggestion "Install Git for Windows from https://git-scm.com/download/win." | Out-Null

try {
    $longPaths = (& git.exe config --global --get core.longpaths 2>$null)
    if ($longPaths) {
        $longPaths = $longPaths.Trim()
    }
    if ($longPaths -eq "true") {
        Write-Check -Name "Git core.longpaths" -Ok $true -Detail "global core.longpaths=true" -Suggestion $null
    }
    else {
        Write-Warn -Name "Git core.longpaths" -Detail "Set with: git config --global core.longpaths true"
    }
}
catch {
    Write-Warn -Name "Git core.longpaths" -Detail "Could not query Git config because git is unavailable or failed."
}

$projectRoot = Split-Path -Parent $PSScriptRoot
$localRepoLauncher = Join-Path $projectRoot "third_party\git-repo\repo"
$repoCommand = Resolve-CommandPath "repo"
if ($repoCommand) {
    Write-Check -Name "Android repo tool" -Ok $true -Detail $repoCommand -Suggestion $null
}
elseif (Test-Path -LiteralPath $localRepoLauncher -PathType Leaf) {
    Write-Check -Name "Android repo tool" -Ok $true -Detail "Local pinned launcher: python $localRepoLauncher" -Suggestion $null
}
else {
    Write-Warn -Name "Android repo tool" -Detail "repo was not found. Install from https://gerrit.googlesource.com/git-repo if this checkout uses repo manifests."
}

$sdkRoot = Find-AndroidSdkRoot -ExplicitRoot $AndroidSdkRoot
if ($sdkRoot) {
    Write-Check -Name "Android SDK root" -Ok $true -Detail $sdkRoot -Suggestion $null
}
else {
    Write-Check -Name "Android SDK root" -Ok $false -Detail "ANDROID_HOME, ANDROID_SDK_ROOT, and common SDK paths were not found." -Suggestion "Install Android command-line tools and set ANDROID_HOME or ANDROID_SDK_ROOT."
}

if ($sdkRoot) {
    $sdkManager = Join-Path $sdkRoot "cmdline-tools\latest\bin\sdkmanager.bat"
    $adb = Join-Path $sdkRoot "platform-tools\adb.exe"
    Test-PathCheck -Name "Android sdkmanager" -Path $sdkManager -Suggestion "Install cmdline-tools;latest from https://developer.android.com/tools." | Out-Null
    Test-PathCheck -Name "Android platform-tools adb" -Path $adb -Suggestion "Install platform-tools with sdkmanager." | Out-Null
    Test-PathCheck -Name "Android platform android-35" -Path (Join-Path $sdkRoot "platforms\android-35") -Suggestion 'Run: sdkmanager "platforms;android-35"' | Out-Null
    Test-PathCheck -Name "Android build-tools 35.0.0" -Path (Join-Path $sdkRoot "build-tools\35.0.0") -Suggestion 'Run: sdkmanager "build-tools;35.0.0"' | Out-Null
    Test-PathCheck -Name "Android emulator package" -Path (Join-Path $sdkRoot "emulator\emulator.exe") -Suggestion 'Run: sdkmanager "emulator"' | Out-Null
}

Write-Host ""
if ($script:Issues.Count -gt 0) {
    Write-Host ("Toolchain check completed with {0} missing required item(s)." -f $script:Issues.Count) -ForegroundColor Yellow
    Write-Host "Review docs\toolchain.md for trusted install sources and exact package names."
    exit 1
}

Write-Host "Toolchain check completed successfully." -ForegroundColor Green
if ($script:Warnings.Count -gt 0) {
    Write-Host ("Warnings: {0}" -f ($script:Warnings -join ", ")) -ForegroundColor Yellow
}
