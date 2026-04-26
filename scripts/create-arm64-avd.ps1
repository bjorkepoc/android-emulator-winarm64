[CmdletBinding()]
param(
    [string]$SdkRoot,
    [string]$Name = "winarm64_api35",
    [string]$Package = "system-images;android-35;default;arm64-v8a",
    [string]$Device = "pixel_6",
    [switch]$Create,
    [switch]$Force
)

$ErrorActionPreference = "Stop"

function Write-Step {
    param([string]$Message)
    Write-Host "==> $Message"
}

function Resolve-SdkRoot {
    param([string]$ExplicitSdkRoot)

    if ($ExplicitSdkRoot) {
        return (Resolve-Path -LiteralPath $ExplicitSdkRoot).Path
    }

    if ($env:ANDROID_SDK_ROOT) {
        return (Resolve-Path -LiteralPath $env:ANDROID_SDK_ROOT).Path
    }

    if ($env:ANDROID_HOME) {
        return (Resolve-Path -LiteralPath $env:ANDROID_HOME).Path
    }

    throw "Set ANDROID_SDK_ROOT or pass -SdkRoot. This script does not install Android SDK tools."
}

function Resolve-Tool {
    param(
        [string]$Root,
        [string]$RelativePath,
        [string]$ToolName
    )

    $candidate = Join-Path $Root $RelativePath
    if (Test-Path -LiteralPath $candidate) {
        return $candidate
    }

    throw "Missing $ToolName at $candidate"
}

function Resolve-CmdlineTool {
    param(
        [string]$Root,
        [string]$FileName,
        [string]$ToolName
    )

    $latest = Join-Path $Root "cmdline-tools\latest\bin\$FileName"
    if (Test-Path -LiteralPath $latest) {
        return $latest
    }

    $cmdlineRoot = Join-Path $Root "cmdline-tools"
    if (Test-Path -LiteralPath $cmdlineRoot) {
        $match = Get-ChildItem -LiteralPath $cmdlineRoot -Directory |
            ForEach-Object { Join-Path $_.FullName "bin\$FileName" } |
            Where-Object { Test-Path -LiteralPath $_ } |
            Select-Object -First 1

        if ($match) {
            return $match
        }
    }

    throw "Missing $ToolName under $cmdlineRoot. This script does not install command-line tools."
}

function Read-SourceProperties {
    param([string]$Path)

    $values = @{}
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ($line -match "^\s*([^#][^=]+?)\s*=\s*(.*)\s*$") {
            $values[$matches[1].Trim()] = $matches[2].Trim()
        }
    }

    return $values
}

function Test-EmulatorMetadata {
    param([string]$Root)

    $emulatorDir = Join-Path $Root "emulator"
    $sourcePropertiesPath = Join-Path $emulatorDir "source.properties"
    $packageXmlPath = Join-Path $emulatorDir "package.xml"

    Resolve-Tool -Root $Root -RelativePath "emulator\emulator.exe" -ToolName "emulator.exe" | Out-Null
    Resolve-Tool -Root $Root -RelativePath "emulator\source.properties" -ToolName "emulator source.properties" | Out-Null
    Resolve-Tool -Root $Root -RelativePath "emulator\package.xml" -ToolName "emulator package.xml" | Out-Null

    $sourceProperties = Read-SourceProperties -Path $sourcePropertiesPath
    foreach ($requiredKey in @("Pkg.Path", "Pkg.Desc", "Pkg.Revision")) {
        if (-not $sourceProperties.ContainsKey($requiredKey)) {
            throw "Missing $requiredKey in $sourcePropertiesPath"
        }
    }

    if ($sourceProperties["Pkg.Path"] -ne "emulator") {
        throw "Expected Pkg.Path=emulator in $sourcePropertiesPath"
    }

    [xml]$packageXml = Get-Content -LiteralPath $packageXmlPath -Raw
    $localPackage = $packageXml.SelectSingleNode("//*[local-name()='localPackage' and @path='emulator']")
    if (-not $localPackage) {
        throw "Expected package.xml to contain a localPackage with path='emulator'"
    }

    Write-Host "emulator metadata: Pkg.Path=$($sourceProperties["Pkg.Path"]); Pkg.Revision=$($sourceProperties["Pkg.Revision"])"
}

function Test-SystemImage {
    param(
        [string]$Root,
        [string]$PackagePath
    )

    $parts = $PackagePath -split ";"
    if ($parts.Length -ne 4 -or $parts[0] -ne "system-images") {
        throw "Unexpected system image package format: $PackagePath"
    }

    $systemImageDir = Join-Path $Root (Join-Path $parts[0] (Join-Path $parts[1] (Join-Path $parts[2] $parts[3])))
    if (-not (Test-Path -LiteralPath $systemImageDir)) {
        throw "Missing system image directory: $systemImageDir"
    }

    Write-Host "system image: $PackagePath"
}

$resolvedSdkRoot = Resolve-SdkRoot -ExplicitSdkRoot $SdkRoot
$sdkManager = Resolve-CmdlineTool -Root $resolvedSdkRoot -FileName "sdkmanager.bat" -ToolName "sdkmanager"
$avdManager = Resolve-CmdlineTool -Root $resolvedSdkRoot -FileName "avdmanager.bat" -ToolName "avdmanager"
$emulator = Resolve-Tool -Root $resolvedSdkRoot -RelativePath "emulator\emulator.exe" -ToolName "emulator.exe"
Resolve-Tool -Root $resolvedSdkRoot -RelativePath "platform-tools\adb.exe" -ToolName "adb.exe" | Out-Null

Write-Step "Validating Android SDK layout"
Write-Host "SDK root: $resolvedSdkRoot"
Write-Host "sdkmanager: $sdkManager"
Write-Host "avdmanager: $avdManager"
Write-Host "emulator: $emulator"

Write-Step "Checking emulator package metadata"
Test-EmulatorMetadata -Root $resolvedSdkRoot

Write-Step "Checking Android 35 ARM64 system image"
Test-SystemImage -Root $resolvedSdkRoot -PackagePath $Package

$createArgs = @("create", "avd", "-n", $Name, "-k", $Package, "--device", $Device)
if ($Force) {
    $createArgs += "--force"
}

Write-Step "Planned avdmanager command"
Write-Host "`"no`" | & `"$avdManager`" $($createArgs -join " ")"

Write-Step "Installed SDK package visibility"
Write-Host "Run this read-only check if needed:"
Write-Host "& `"$sdkManager`" --list_installed"

if (-not $Create) {
    Write-Host "Dry run only. Re-run with -Create to create AVD '$Name'."
    exit 0
}

Write-Step "Creating AVD '$Name'"
"no" | & $avdManager @createArgs

Write-Step "AVD list"
& $avdManager list avd
