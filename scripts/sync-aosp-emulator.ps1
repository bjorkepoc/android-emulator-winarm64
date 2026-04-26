[CmdletBinding()]
param(
    [string]$WorkspaceRoot = "C:\src\emu-dev",
    [ValidateSet("emu-dev", "emu-main-dev", "emu-master-dev")]
    [string]$ManifestBranch = "emu-dev",
    [string]$ManifestRevision,
    [string]$ManifestUrl = "https://android.googlesource.com/platform/manifest",
    [string]$ManifestName = "default.xml",
    [string]$Groups = "default,platform-windows",
    [ValidateRange(1, 64)]
    [int]$Jobs = 4,
    [ValidateRange(0, 1000)]
    [int]$Depth = 1,
    [switch]$NoPartialClone,
    [string]$CloneFilter = "blob:none",
    [switch]$InitOnly,
    [switch]$RunSync,
    [switch]$Force
)

$ErrorActionPreference = "Stop"

$KnownManifestPins = @{
    "emu-dev" = "55bcc498d76d03f4c1850f7d34b6a69bfdb85eac"
    "emu-main-dev" = "2692acc620f6563b21995540656674faeb536cdc"
    "emu-master-dev" = "1a75ee5c54d3b3161516ae27b6769a70e0ffcfca"
}

$KnownProjectPins = @{
    "platform/external/qemu" = "64c344e4a28bbe2e04c9f6c58966bbadc962645b"
    "platform/hardware/generic/goldfish" = "fa9fa135289860ecb70eba6fe0c138763675b83c"
}

if (-not $ManifestRevision) {
    $ManifestRevision = $KnownManifestPins[$ManifestBranch]
}

function Write-Info {
    param([string]$Message)
    Write-Host ("[INFO] {0}" -f $Message) -ForegroundColor Cyan
}

function Write-Warn {
    param([string]$Message)
    Write-Host ("[WARN] {0}" -f $Message) -ForegroundColor Yellow
}

function Resolve-Tool {
    param([string[]]$Names)

    foreach ($name in $Names) {
        $command = Get-Command $name -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command) {
            return $command.Source
        }
    }

    return $null
}

function Format-CommandLine {
    param(
        [string]$Command,
        [string[]]$Arguments
    )

    $parts = @($Command)
    foreach ($argument in $Arguments) {
        if ($argument -match "[\s`"]") {
            $parts += ('"{0}"' -f ($argument -replace '"', '\"'))
        }
        else {
            $parts += $argument
        }
    }

    return ($parts -join " ")
}

function Invoke-Logged {
    param(
        [string]$Command,
        [string[]]$Arguments,
        [string]$WorkingDirectory
    )

    Write-Host (Format-CommandLine -Command $Command -Arguments $Arguments)
    Push-Location -LiteralPath $WorkingDirectory
    try {
        & $Command @Arguments
        if ($LASTEXITCODE -ne 0) {
            throw ("Command failed with exit code {0}: {1}" -f $LASTEXITCODE, $Command)
        }
    }
    finally {
        Pop-Location
    }
}

function Get-GitRemoteHead {
    param(
        [string]$Git,
        [string]$Url,
        [string]$Branch
    )

    $ref = "refs/heads/$Branch"
    $output = & $Git ls-remote $Url $ref 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw ("Unable to query {0} {1}: {2}" -f $Url, $ref, ($output -join " "))
    }

    $line = $output | Select-Object -First 1
    if (-not $line) {
        throw ("Remote branch was not found: {0} {1}" -f $Url, $ref)
    }

    return ($line -split "\s+")[0]
}

function Assert-WorkspacePath {
    param(
        [string]$Path,
        [switch]$AllowExistingNonRepo
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $parent = Split-Path -Parent $fullPath
    if (-not (Test-Path -LiteralPath $parent)) {
        Write-Warn ("Parent directory does not exist yet and will be created for init/sync: {0}" -f $parent)
    }

    if (Test-Path -LiteralPath $fullPath) {
        $repoDir = Join-Path $fullPath ".repo"
        $hasRepo = Test-Path -LiteralPath $repoDir
        $entries = Get-ChildItem -LiteralPath $fullPath -Force -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($entries -and -not $hasRepo -and -not $AllowExistingNonRepo) {
            throw ("WorkspaceRoot is non-empty and is not a repo workspace: {0}. Re-run with -Force only after verifying the path." -f $fullPath)
        }
    }

    return $fullPath
}

function Get-ProjectRoot {
    return (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path
}

function Show-LocalAospHints {
    param([string]$Git)

    $projectRoot = Get-ProjectRoot
    $externalQemu = Join-Path $projectRoot "third_party\aosp\external-qemu"
    $goldfish = Join-Path $projectRoot "third_party\aosp\goldfish"

    Write-Info "Local AOSP reference snapshot:"
    foreach ($item in @(
        @{ Path = $externalQemu; Name = "platform/external/qemu" },
        @{ Path = $goldfish; Name = "platform/hardware/generic/goldfish" }
    )) {
        if (-not (Test-Path -LiteralPath $item.Path)) {
            Write-Warn ("  {0}: not present at {1}" -f $item.Name, $item.Path)
            continue
        }

        $head = (& $Git -C $item.Path rev-parse HEAD 2>$null)
        if ($LASTEXITCODE -ne 0) {
            Write-Warn ("  {0}: present but not a git checkout" -f $item.Name)
            continue
        }

        $head = $head.Trim()
        $expected = $KnownProjectPins[$item.Name]
        $suffix = if ($expected -and $head -eq $expected) { "matches local emu-dev pin" } else { "local pin differs from recorded emu-dev pin" }
        Write-Host ("  {0}: {1} ({2})" -f $item.Name, $head, $suffix)
    }

    $qemuPlatform = Join-Path $externalQemu "platform\BUILD.windows-amd64"
    $qemuArm64Platform = Join-Path $externalQemu "platform\BUILD.windows-arm64"
    if ((Test-Path -LiteralPath $qemuPlatform) -and -not (Test-Path -LiteralPath $qemuArm64Platform)) {
        Write-Warn "  external/qemu has windows-amd64 generated Bazel inputs, but no platform/BUILD.windows-arm64 yet."
    }

    $goldfishStatus = (& $Git -C $goldfish status --short 2>$null)
    if ($LASTEXITCODE -eq 0 -and $goldfishStatus) {
        Write-Warn "  hardware/generic/goldfish has local changes; preserve or port them before expecting a Windows ARM64 release build."
    }
}

function Get-RepoInitArgs {
    $args = @(
        "init",
        "-u", $ManifestUrl,
        "-b", $ManifestBranch,
        "-m", $ManifestName,
        "--repo-url=https://gerrit.googlesource.com/git-repo",
        "--repo-rev=stable",
        "--groups=$Groups",
        "--current-branch",
        "--no-tags"
    )

    if ($Depth -gt 0) {
        $args += "--depth=$Depth"
    }

    if (-not $NoPartialClone) {
        $args += "--partial-clone"
        $args += "--clone-filter=$CloneFilter"
    }

    return $args
}

function Get-RepoSyncArgs {
    $args = @(
        "sync",
        "-c",
        "--no-tags",
        "--optimized-fetch",
        "--prune",
        "-j$Jobs"
    )

    if ($Depth -gt 0) {
        $args += "--depth=$Depth"
    }

    return $args
}

$mode = if ($RunSync) { "sync" } elseif ($InitOnly) { "init" } else { "plan" }
$git = Resolve-Tool -Names @("git.exe", "git")
if (-not $git) {
    throw "git was not found on PATH."
}

$repo = Resolve-Tool -Names @("repo", "repo.exe", "repo.cmd", "repo.bat")
if (-not $repo -and $mode -ne "plan") {
    throw "repo was not found on PATH. Install it from https://gerrit.googlesource.com/git-repo and re-run from Git Bash, MSYS2, or a PowerShell session that can resolve repo."
}

$workspace = Assert-WorkspacePath -Path $WorkspaceRoot -AllowExistingNonRepo:$Force
$remoteHead = Get-GitRemoteHead -Git $git -Url $ManifestUrl -Branch $ManifestBranch
if ($remoteHead -ne $ManifestRevision) {
    throw ("Manifest branch {0} moved. Expected {1}, remote is {2}. Update the pin intentionally before syncing." -f $ManifestBranch, $ManifestRevision, $remoteHead)
}

Show-LocalAospHints -Git $git

Write-Info ("Manifest: {0} branch {1} at pinned commit {2}" -f $ManifestUrl, $ManifestBranch, $ManifestRevision)
Write-Info ("WorkspaceRoot: {0}" -f $workspace)
Write-Info ("Groups: {0}; depth: {1}; partial clone: {2}; clone filter: {3}" -f $Groups, $Depth, (-not $NoPartialClone), $CloneFilter)

$initArgs = Get-RepoInitArgs
$syncArgs = Get-RepoSyncArgs

Write-Host ""
Write-Host "Planned commands:"
Write-Host ("  {0}" -f (Format-CommandLine -Command "repo" -Arguments $initArgs))
Write-Host ("  {0}" -f (Format-CommandLine -Command "repo" -Arguments $syncArgs))
Write-Host "  repo manifest -r -o pinned-manifest.xml"

Write-Host ""
Write-Warn "A first emulator workspace sync is still large. Budget tens of GB of network and disk even with shallow/partial clone. This script does not run repo sync unless -RunSync is present."

if ($mode -eq "plan") {
    Write-Host ""
    Write-Info "Plan only. Re-run with -InitOnly for repo init, or -RunSync for the gated full sync."
    exit 0
}

if (-not (Test-Path -LiteralPath $workspace)) {
    New-Item -ItemType Directory -Path $workspace -Force | Out-Null
}

Invoke-Logged -Command $repo -Arguments $initArgs -WorkingDirectory $workspace

$manifestHead = (& $git -C (Join-Path $workspace ".repo\manifests") rev-parse HEAD 2>$null)
if ($LASTEXITCODE -ne 0) {
    throw "repo init completed, but .repo/manifests HEAD could not be verified."
}

$manifestHead = $manifestHead.Trim()
if ($manifestHead -ne $ManifestRevision) {
    throw ("Initialized manifest HEAD {0} does not match pinned revision {1}." -f $manifestHead, $ManifestRevision)
}

Write-Info "repo init completed and manifest pin was verified."

if ($mode -eq "init") {
    Write-Info "InitOnly requested; sync was not started."
    exit 0
}

Invoke-Logged -Command $repo -Arguments $syncArgs -WorkingDirectory $workspace
Invoke-Logged -Command $repo -Arguments @("manifest", "-r", "-o", "pinned-manifest.xml") -WorkingDirectory $workspace

Write-Host ""
Write-Info "AOSP emulator workspace sync completed."
Write-Info ("Pinned manifest written to {0}" -f (Join-Path $workspace "pinned-manifest.xml"))
