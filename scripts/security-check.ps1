# Passive security checks for android-emulator-winarm64.
# This script reads repository files only. It does not install tools or modify state.

[CmdletBinding()]
param(
    [string]$Root = '',
    [switch]$IncludeThirdParty
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Root)) {
    $scriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Path
    $Root = (Resolve-Path (Join-Path $scriptDirectory '..')).Path
}

$issues = New-Object System.Collections.Generic.List[string]
$warnings = New-Object System.Collections.Generic.List[string]

function Add-Issue {
    param([string]$Message)
    $issues.Add($Message) | Out-Null
}

function Add-Warning {
    param([string]$Message)
    $warnings.Add($Message) | Out-Null
}

function Get-RelativePath {
    param([string]$Path)
    $rootPath = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    if ($fullPath.StartsWith($rootPath, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $fullPath.Substring($rootPath.Length).TrimStart('\', '/')
    }
    return $fullPath
}

function Test-TextFile {
    param([string]$Path)
    $binaryExtensions = @(
        '.7z', '.apk', '.apks', '.appx', '.bin', '.cab', '.dat', '.dll', '.dmg',
        '.drv', '.exe', '.img', '.iso', '.jar', '.lib', '.msi', '.nupkg', '.pak',
        '.so', '.sys', '.tar', '.tgz', '.vhd', '.vhdx', '.whl', '.wim', '.zip'
    )
    return $binaryExtensions -notcontains ([System.IO.Path]::GetExtension($Path).ToLowerInvariant())
}

$resolvedRoot = Resolve-Path $Root
$repoDownloadDir = Join-Path $resolvedRoot "artifacts\downloads"
if (Test-Path -LiteralPath $repoDownloadDir -PathType Container) {
    $repoSdkDownloads = Get-ChildItem -LiteralPath $repoDownloadDir -Recurse -File -Include *.zip -Force |
        Where-Object { $_.Name -match '(sys-img|system|arm64-v8a|x86|google_apis|playstore)' }
    foreach ($download in $repoSdkDownloads) {
        Add-Issue ("SDK/system-image download cache is inside the repo: {0}. Keep non-redistributable SDK downloads under LOCALAPPDATA or TEMP." -f (Get-RelativePath $download.FullName))
    }
}

$artifactDir = Join-Path $resolvedRoot "artifacts"
if (Test-Path -LiteralPath $artifactDir -PathType Container) {
    $blockedArtifactExtensions = @('.apk', '.apks', '.dll', '.dtb', '.exe', '.img', '.log', '.msi', '.xml', '.zip')
    $blockedArtifacts = Get-ChildItem -LiteralPath $artifactDir -Recurse -File -Force |
        Where-Object { $blockedArtifactExtensions -contains $_.Extension.ToLowerInvariant() }
    foreach ($artifact in $blockedArtifacts) {
        Add-Issue ("Generated runtime artifact must not live in the repository tree: {0}. Move logs/images to LOCALAPPDATA or TEMP before release." -f (Get-RelativePath $artifact.FullName))
    }
}

$manifestCandidates = @(
    'SBOM.md',
    'sbom.md',
    'docs/SBOM.md',
    'docs/sbom.md',
    'docs/provenance.md',
    'docs/third-party.md',
    'third_party/provenance.json',
    'third_party/SBOM.spdx.json',
    'third_party/sbom.spdx.json'
)

$existingManifests = foreach ($candidate in $manifestCandidates) {
    $path = Join-Path $resolvedRoot $candidate
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $path
    }
}

if (-not $existingManifests) {
    Add-Issue 'Missing SBOM/provenance inventory. Add pinned sources, checksums, licenses, and redistribution status before release.'
}

$allFiles = Get-ChildItem -LiteralPath $resolvedRoot -Recurse -File -Force |
    Where-Object {
        $_.FullName -notmatch '[\\/]\.git[\\/]' -and
        $_.FullName -notmatch '[\\/]artifacts[\\/]' -and
        ($IncludeThirdParty -or $_.FullName -notmatch '[\\/]third_party[\\/]')
    }

$binaryExtensions = @(
    '.7z', '.apk', '.apks', '.appx', '.bin', '.cab', '.dat', '.dll', '.dmg',
    '.drv', '.exe', '.img', '.iso', '.jar', '.lib', '.msi', '.nupkg', '.pak',
    '.so', '.sys', '.tar', '.tgz', '.vhd', '.vhdx', '.whl', '.wim', '.zip'
)

$binaryFiles = $allFiles | Where-Object {
    $binaryExtensions -contains $_.Extension.ToLowerInvariant()
}

if ($binaryFiles) {
    if (-not $existingManifests) {
        foreach ($file in $binaryFiles) {
            Add-Issue ("Binary without provenance inventory: {0}" -f (Get-RelativePath $file.FullName))
        }
    } else {
        $manifestText = ($existingManifests | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
        foreach ($file in $binaryFiles) {
            $relative = Get-RelativePath $file.FullName
            if ($manifestText -notmatch [regex]::Escape($relative) -and $manifestText -notmatch [regex]::Escape($file.Name)) {
                Add-Issue ("Binary not referenced by provenance inventory: {0}" -f $relative)
            }
        }
    }
}

$policyFiles = @(
    'docs/security.md',
    'scripts/security-check.ps1'
)

$textFiles = $allFiles | Where-Object {
    $relative = (Get-RelativePath $_.FullName).Replace('\', '/')
    (Test-TextFile $_.FullName) -and ($policyFiles -notcontains $relative)
}
$combinedText = ''
foreach ($file in $textFiles) {
    try {
        $combinedText += "`n# FILE: $(Get-RelativePath $file.FullName)`n"
        $combinedText += Get-Content -LiteralPath $file.FullName -Raw
    } catch {
        Add-Warning ("Could not read text candidate: {0}" -f (Get-RelativePath $file.FullName))
    }
}

$sourcePinPatterns = @(
    'https?://[^\s"'']*/(latest|main|master)([/?#\s"'']|$)',
    'https?://[^\s"'']+/(releases/latest)([/?#\s"'']|$)',
    'git\s+clone\s+(?![^\r\n]*(--branch|--revision)\s+[0-9A-Za-z._/-]+)',
    'git\s+clone\s+[^\r\n]*(--branch|--revision)\s+(main|master|latest)(\s|$)',
    'Invoke-WebRequest\s+[^`r`n]*(latest|main|master)',
    'curl(\.exe)?\s+[^`r`n]*(latest|main|master)'
)

foreach ($pattern in $sourcePinPatterns) {
    if ($combinedText -match $pattern) {
        Add-Issue ("Potential unpinned source reference matched pattern: {0}" -f $pattern)
    }
}

if ($combinedText -match 'adb\s+tcpip|adb\s+connect\s+(?!127\.0\.0\.1|localhost|\[::1\])') {
    Add-Issue 'ADB remote networking appears to be documented or scripted. Keep ADB loopback-only unless separately approved.'
}

if ($combinedText -match '0\.0\.0\.0.*(5037|555[4-9]|556[0-9])|ListenAddress\s+0\.0\.0\.0|LocalPort\s+(5037|555[4-9]|556[0-9]).*RemoteAddress\s+\*') {
    Add-Issue 'ADB/emulator firewall or listener pattern may expose control ports beyond loopback.'
}

if ($combinedText -match 'hostfwd=tcp:(?!(127\.0\.0\.1|localhost|\[::1\]):)[^,\s]*:555[4-9]-') {
    Add-Issue 'QEMU hostfwd for emulator/ADB ports must bind explicitly to 127.0.0.1, localhost, or [::1].'
}

if ($combinedText -match '#Requires\s+-RunAsAdministrator|Start-Process\s+[^`r`n]*-Verb\s+RunAs|netsh\s+advfirewall|New-NetFirewallRule|Set-ExecutionPolicy\s+|schtasks\s+|New-Service\s+') {
    Add-Issue 'Runtime or project script appears to require elevation or machine-wide changes. Keep normal runtime non-admin.'
}

if ($combinedText -match 'system-images;android-[^`r`n"'']*;(google_apis|google_apis_playstore|playstore)|google_apis|google_apis_playstore|com\.google\.android') {
    Add-Issue 'Potential Google image or SDK package redistribution reference found. Releases must not include Google images.'
}

if ($existingManifests) {
    $manifestText = ($existingManifests | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
    foreach ($required in @('sha256', 'license', 'redistribution', 'source', 'version')) {
        if ($manifestText -notmatch $required) {
            Add-Issue ("Provenance/SBOM inventory is missing required field text: {0}" -f $required)
        }
    }
}

if (Test-Path -LiteralPath (Join-Path $resolvedRoot 'third_party\aosp\goldfish\development\windows\setup_dev_machine.ps1')) {
    Add-Warning 'Vendored AOSP Windows setup script is quarantined by policy; do not run it for this project without a separate reviewed wrapper.'
}

Write-Host 'Security check: android-emulator-winarm64'
Write-Host ("Root: {0}" -f $resolvedRoot)

if ($warnings.Count -gt 0) {
    Write-Host ''
    Write-Host 'Warnings:'
    foreach ($warning in $warnings) {
        Write-Host ("- {0}" -f $warning)
    }
}

if ($issues.Count -gt 0) {
    Write-Host ''
    Write-Host 'Issues:'
    foreach ($issue in $issues) {
        Write-Host ("- {0}" -f $issue)
    }
    exit 1
}

Write-Host ''
Write-Host 'No blocking security issues found by passive checks.'
exit 0
