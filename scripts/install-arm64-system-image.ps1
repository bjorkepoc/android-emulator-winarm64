[CmdletBinding()]
param(
    [string]$AndroidSdkRoot,
    [string]$Api = "35",
    [string]$Tag = "default",
    [string]$Abi = "arm64-v8a",
    [string]$Revision = "2",
    [string]$Url = "https://dl.google.com/android/repository/sys-img/android/arm64-v8a-35_r02.zip",
    [string]$Sha1 = "2026a06409db630b56711afdbffb457c1dbaed49",
    [string]$Sha256 = "1e6ae4fca6449c07278a333311f0ef29c5101d1e3e18ba48fbe9bd2dc5006926",
    [switch]$Force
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

function New-SystemImagePackageXml {
    param(
        [string]$Destination,
        [string]$Api,
        [string]$Tag,
        [string]$Abi,
        [string]$Revision
    )

    $packageXml = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<ns2:repository
  xmlns:ns2="http://schemas.android.com/repository/android/generic/02"
  xmlns:ns3="http://schemas.android.com/repository/android/common/02"
  xmlns:ns4="http://schemas.android.com/sdk/android/repo/sys-img2/03"
  xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <license id="android-sdk-license" type="text">Android SDK License accepted locally through sdkmanager.</license>
  <localPackage path="system-images;android-$Api;$Tag;$Abi" obsolete="false">
    <type-details xsi:type="ns4:sysImgDetailsType">
      <api-level>$Api</api-level>
      <tag>
        <id>$Tag</id>
        <display>Default Android System Image</display>
      </tag>
      <abi>$Abi</abi>
    </type-details>
    <revision>
      <major>$Revision</major>
    </revision>
    <display-name>ARM 64 v8a System Image</display-name>
    <uses-license ref="android-sdk-license"/>
  </localPackage>
</ns2:repository>
"@

    Set-Content -LiteralPath (Join-Path $Destination "package.xml") -Value $packageXml -Encoding UTF8
}

function Ensure-SystemImagePackageXmlLicense {
    param([string]$PackageXmlPath)

    [xml]$xml = Get-Content -LiteralPath $PackageXmlPath -Raw
    $license = $xml.SelectSingleNode("//*[local-name()='license' and @id='android-sdk-license']")
    if ($license) {
        return
    }

    New-SystemImagePackageXml -Destination (Split-Path -Parent $PackageXmlPath) -Api $Api -Tag $Tag -Abi $Abi -Revision $Revision
}

function Save-VerifiedDownload {
    param(
        [string]$Url,
        [string]$Destination,
        [string]$Sha1,
        [string]$Sha256
    )

    if ($Url -notmatch '^https://dl\.google\.com/android/repository/sys-img/android/[A-Za-z0-9_.-]+-\d+_r\d+\.zip$') {
        throw "Url must be a pinned Android SDK system-image URL from dl.google.com."
    }
    if ($Sha1 -notmatch '^[0-9a-fA-F]{40}$') {
        throw "Sha1 must be a 40-character hex digest."
    }
    if ($Sha256 -notmatch '^[0-9a-fA-F]{64}$') {
        throw "Sha256 must be a 64-character hex digest."
    }

    if (Test-Path -LiteralPath $Destination -PathType Leaf) {
        $existing = Get-Item -LiteralPath $Destination
        if ($existing.Length -gt 0) {
            $existingSha1 = (Get-FileHash -LiteralPath $Destination -Algorithm SHA1).Hash.ToLowerInvariant()
            $existingSha256 = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($existingSha1 -eq $Sha1.ToLowerInvariant() -and $existingSha256 -eq $Sha256.ToLowerInvariant()) {
                Write-Host "Using existing verified download: $Destination"
                return
            }
            Remove-Item -LiteralPath $Destination -Force
        } else {
            Remove-Item -LiteralPath $Destination -Force
        }
    }

    Write-Host "Downloading $Url"
    $systemCurl = if ($env:SystemRoot) { Join-Path $env:SystemRoot "System32\curl.exe" } else { "" }
    if ($systemCurl -and (Test-Path -LiteralPath $systemCurl -PathType Leaf)) {
        & $systemCurl --fail --location --retry 5 --retry-delay 5 --output $Destination $Url
        if ($LASTEXITCODE -ne 0) {
            throw "curl.exe failed with exit code $LASTEXITCODE."
        }
    } else {
        Invoke-WebRequest -Uri $Url -OutFile $Destination
    }

    $actualSha1 = (Get-FileHash -LiteralPath $Destination -Algorithm SHA1).Hash.ToLowerInvariant()
    if ($actualSha1 -ne $Sha1.ToLowerInvariant()) {
        throw "SHA1 mismatch for $Destination. Expected $Sha1, got $actualSha1."
    }
    $actualSha256 = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualSha256 -ne $Sha256.ToLowerInvariant()) {
        throw "SHA256 mismatch for $Destination. Expected $Sha256, got $actualSha256."
    }
}

function Assert-SafeSystemImageInputs {
    param(
        [string]$Api,
        [string]$Tag,
        [string]$Abi,
        [string]$Revision
    )

    if ($Api -notmatch '^\d+$') {
        throw "Api must be numeric."
    }
    if ($Revision -notmatch '^\d+$') {
        throw "Revision must be numeric."
    }
    foreach ($entry in @(@("Tag", $Tag), @("Abi", $Abi))) {
        if ($entry[1] -notmatch '^[A-Za-z0-9_.-]+$') {
            throw "$($entry[0]) contains unsafe path characters."
        }
    }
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

function Assert-NoReparsePoints {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        return
    }

    $rootItem = Get-Item -LiteralPath $Path -Force
    if (($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to operate on reparse point: $Path"
    }

    $reparsePoint = Get-ChildItem -LiteralPath $Path -Force -Recurse -Attributes ReparsePoint -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($reparsePoint) {
        throw "Refusing to operate on tree containing reparse point: $($reparsePoint.FullName)"
    }
}

function Remove-DirectoryTreeSafely {
    param(
        [string]$Path,
        [string]$Root
    )

    Assert-UnderRoot -Path $Path -Root $Root
    $fullRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $fullPath = [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    if ($fullPath -eq $fullRoot) {
        throw "Refusing to remove root directory: $fullPath"
    }
    if (Test-Path -LiteralPath $Path) {
        Assert-NoReparsePoints -Path $Path
        Remove-Item -LiteralPath $Path -Recurse -Force
    }
}

Assert-SafeSystemImageInputs -Api $Api -Tag $Tag -Abi $Abi -Revision $Revision
$sdkRoot = Find-AndroidSdkRoot -ExplicitRoot $AndroidSdkRoot
$root = Split-Path -Parent $PSScriptRoot
$cacheRoot = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "android-emulator-winarm64" } else { Join-Path ([System.IO.Path]::GetTempPath()) "android-emulator-winarm64" }
$downloadDir = Join-Path $cacheRoot "downloads"
$tempRoot = Join-Path $cacheRoot "system-image-expand"
$tempDir = Join-Path $tempRoot ([System.Guid]::NewGuid().ToString("N"))
$systemImagesRoot = Join-Path $sdkRoot "system-images"
$destination = Join-Path $systemImagesRoot "android-$Api\$Tag\$Abi"
$zipPath = Join-Path $downloadDir ("{0}-{1}_r{2}.zip" -f $Abi, $Api, $Revision.PadLeft(2, '0'))

Assert-UnderRoot -Path $destination -Root $systemImagesRoot
Assert-UnderRoot -Path $tempDir -Root $tempRoot
Assert-UnderRoot -Path $zipPath -Root $downloadDir

New-Item -ItemType Directory -Force -Path $downloadDir, $tempRoot | Out-Null

if ((Test-Path -LiteralPath $destination) -and -not $Force) {
    Write-Host "System image already exists: $destination"
    exit 0
}

Save-VerifiedDownload -Url $Url -Destination $zipPath -Sha1 $Sha1 -Sha256 $Sha256
$actualSha1 = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA1).Hash.ToLowerInvariant()
$actualSha256 = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()

New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
Expand-Archive -LiteralPath $zipPath -DestinationPath $tempDir -Force

$source = Get-ChildItem -LiteralPath $tempDir -Directory |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "source.properties") } |
    Select-Object -First 1

if (-not $source) {
    throw "Expanded system image did not contain an expected source.properties root."
}

if (Test-Path -LiteralPath $destination) {
    Remove-DirectoryTreeSafely -Path $destination -Root $systemImagesRoot
}

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destination) | Out-Null
Move-Item -LiteralPath $source.FullName -Destination $destination

if (-not (Test-Path -LiteralPath (Join-Path $destination "package.xml"))) {
    New-SystemImagePackageXml -Destination $destination -Api $Api -Tag $Tag -Abi $Abi -Revision $Revision
} else {
    Ensure-SystemImagePackageXmlLicense -PackageXmlPath (Join-Path $destination "package.xml")
}

Remove-DirectoryTreeSafely -Path $tempDir -Root $tempRoot

Write-Host "Installed verified system image:"
Write-Host "  $destination"
Write-Host "  SHA1 $actualSha1"
Write-Host "  SHA256 $actualSha256"
