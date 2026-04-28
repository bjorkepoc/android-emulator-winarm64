[CmdletBinding()]
param(
    [string]$WorkspaceRoot = "C:\src\emu-dev",
    [ValidateSet("emu-dev", "emu-main-dev", "emu-master-dev")]
    [string]$ManifestBranch = "emu-dev",
    [string]$ManifestRevision,
    [string]$ManifestUrl = "https://android.googlesource.com/platform/manifest",
    [string]$ManifestName = "default.xml",
    [string]$RepoRev = "baa281d99e59dbf1447524e6fd95b384cadbc06e",
    [string]$RepoLauncherPath,
    [string]$Groups = "default,platform-windows",
    [ValidateRange(1, 64)]
    [int]$Jobs = 4,
    [ValidateRange(0, 1000)]
    [int]$Depth = 1,
    [switch]$NoPartialClone,
    [string]$CloneFilter = "blob:none",
    [switch]$NoWorktree,
    [switch]$NoWindowsLinkRepair,
    [switch]$InitOnly,
    [switch]$RunSync,
    [switch]$ValidateWorkspace,
    [switch]$CheckGoldfishPatch,
    [switch]$ApplyGoldfishPatch,
    [switch]$CheckPortPatchset,
    [switch]$ApplyPortPatchset,
    [switch]$RepairWindowsLinks,
    [switch]$ShowBuildCommands,
    [string]$GoldfishPatchPath,
    [string]$PortPatchRoot,
    [switch]$SkipRemoteManifestCheck,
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

$script:Issues = New-Object System.Collections.Generic.List[string]
$script:Warnings = New-Object System.Collections.Generic.List[string]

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

function Write-CheckResult {
    param(
        [string]$Name,
        [ValidateSet("OK", "WARN", "MISSING", "BLOCKED")]
        [string]$Status,
        [string]$Detail,
        [string]$Suggestion
    )

    $color = "Green"
    if ($Status -eq "WARN") {
        $color = "Yellow"
    }
    elseif ($Status -eq "MISSING" -or $Status -eq "BLOCKED") {
        $color = "Red"
    }

    Write-Host ("[{0}] {1}" -f $Status, $Name) -ForegroundColor $color
    if ($Detail) {
        Write-Host ("    {0}" -f $Detail)
    }
    if ($Suggestion) {
        Write-Host ("    Next: {0}" -f $Suggestion)
    }

    if ($Status -eq "WARN") {
        $script:Warnings.Add($Name) | Out-Null
    }
    elseif ($Status -eq "MISSING" -or $Status -eq "BLOCKED") {
        $script:Issues.Add($Name) | Out-Null
    }
}

function Resolve-Tool {
    param([string[]]$Names)

    foreach ($name in $Names) {
        $command = Get-Command $name -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command) {
            return $command.Source
        }
    }

    if ($env:LOCALAPPDATA) {
        $wingetRoot = Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Packages"
        if (Test-Path -LiteralPath $wingetRoot -PathType Container) {
            foreach ($name in $Names) {
                $match = Get-ChildItem -LiteralPath $wingetRoot -Recurse -Filter $name -File -ErrorAction SilentlyContinue |
                    Select-Object -First 1
                if ($match) {
                    return $match.FullName
                }
            }
        }
    }

    return $null
}

function Resolve-FullPath {
    param([string]$Path)

    return [System.IO.Path]::GetFullPath($Path)
}

function Test-IsWindows {
    return [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform(
        [System.Runtime.InteropServices.OSPlatform]::Windows
    )
}

function Assert-UnderRoot {
    param(
        [string]$Path,
        [string]$Root
    )

    $fullRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $prefix = $fullRoot + [System.IO.Path]::DirectorySeparatorChar
    if ($fullPath -ne $fullRoot -and -not $fullPath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Path escapes workspace root. Path=$fullPath Root=$fullRoot"
    }
}

function Resolve-GoldfishPatchPath {
    param([string]$Path)

    if ($Path) {
        return (Resolve-FullPath -Path $Path)
    }

    return (Join-Path (Get-ProjectRoot) "patches\goldfish-windows-arm64.patch")
}

function Resolve-PortPatchRoot {
    param([string]$Path)

    if ($Path) {
        return (Resolve-FullPath -Path $Path)
    }

    return (Join-Path (Get-ProjectRoot) "patches\aosp")
}

function Resolve-RepoInvocation {
    $candidates = @()
    if ($RepoLauncherPath) {
        $candidates += $RepoLauncherPath
    }
    $candidates += (Join-Path (Get-ProjectRoot) "third_party\git-repo\repo")

    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            $python = Resolve-Tool -Names @("python.exe", "python")
            if (-not $python) {
                throw "Python was not found on PATH; it is required to run the local repo launcher at $candidate."
            }

            $resolved = (Resolve-Path -LiteralPath $candidate).Path
            return [pscustomobject]@{
                Command = $python
                PrefixArgs = @($resolved)
                DisplayCommand = "python"
                DisplayPrefixArgs = @($resolved)
            }
        }
    }

    $repo = Resolve-Tool -Names @("repo", "repo.exe", "repo.cmd", "repo.bat")
    if ($repo) {
        return [pscustomobject]@{
            Command = $repo
            PrefixArgs = @()
            DisplayCommand = "repo"
            DisplayPrefixArgs = @()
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

function Format-PowerShellLiteral {
    param([string]$Value)

    return ("'{0}'" -f ($Value -replace "'", "''"))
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

function Invoke-GitCapture {
    param(
        [string]$Git,
        [string]$RepositoryRoot,
        [string[]]$Arguments
    )

    $oldErrorActionPreference = $ErrorActionPreference
    $hadNativeErrorPreference = Test-Path Variable:\PSNativeCommandUseErrorActionPreference
    if ($hadNativeErrorPreference) {
        $oldNativeErrorPreference = $PSNativeCommandUseErrorActionPreference
        $PSNativeCommandUseErrorActionPreference = $false
    }

    try {
        $ErrorActionPreference = "Continue"
        $output = & $Git -C $RepositoryRoot @Arguments 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $oldErrorActionPreference
        if ($hadNativeErrorPreference) {
            $PSNativeCommandUseErrorActionPreference = $oldNativeErrorPreference
        }
    }

    return [pscustomobject]@{
        Ok = ($exitCode -eq 0)
        ExitCode = $exitCode
        Output = (($output | ForEach-Object { $_.ToString() }) -join "`n").Trim()
    }
}

function Get-FirstOutputLine {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return "No command output."
    }

    return (($Text -split "\r?\n") | Select-Object -First 1)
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

function Test-WorkspacePath {
    param(
        [string]$Workspace,
        [string]$Name,
        [string]$RelativePath,
        [string]$Suggestion,
        [switch]$Required
    )

    $fullPath = Join-Path $Workspace $RelativePath
    $ok = Test-Path -LiteralPath $fullPath
    if ($ok) {
        Write-CheckResult -Name $Name -Status "OK" -Detail $fullPath -Suggestion $null
        return $true
    }

    $status = if ($Required) { "MISSING" } else { "WARN" }
    Write-CheckResult -Name $Name -Status $status -Detail $fullPath -Suggestion $Suggestion
    return $false
}

function Test-AnyWorkspacePath {
    param(
        [string]$Workspace,
        [string]$Name,
        [string[]]$RelativePaths,
        [string]$Suggestion
    )

    foreach ($relativePath in $RelativePaths) {
        $fullPath = Join-Path $Workspace $relativePath
        if (Test-Path -LiteralPath $fullPath) {
            Write-CheckResult -Name $Name -Status "OK" -Detail $fullPath -Suggestion $null
            return $true
        }
    }

    Write-CheckResult -Name $Name -Status "MISSING" -Detail ("Checked: {0}" -f ($RelativePaths -join ", ")) -Suggestion $Suggestion
    return $false
}

function Test-WorkspaceGitProject {
    param(
        [string]$Git,
        [string]$Workspace,
        [string]$Name,
        [string]$RelativePath,
        [string]$ExpectedRevision
    )

    $projectPath = Join-Path $Workspace $RelativePath
    if (-not (Test-Path -LiteralPath $projectPath -PathType Container)) {
        Write-CheckResult -Name $Name -Status "MISSING" -Detail $projectPath -Suggestion "Run repo sync with groups that include platform-windows, then re-run validation."
        return $false
    }

    $inside = Invoke-GitCapture -Git $Git -RepositoryRoot $projectPath -Arguments @("rev-parse", "--is-inside-work-tree")
    if (-not $inside.Ok) {
        Write-CheckResult -Name $Name -Status "BLOCKED" -Detail ("Present but not a Git checkout: {0}" -f $projectPath) -Suggestion "Re-sync this project with repo sync."
        return $false
    }

    $head = Invoke-GitCapture -Git $Git -RepositoryRoot $projectPath -Arguments @("rev-parse", "HEAD")
    if (-not $head.Ok) {
        Write-CheckResult -Name $Name -Status "BLOCKED" -Detail (Get-FirstOutputLine -Text $head.Output) -Suggestion "Check the repo checkout state for this project."
        return $false
    }

    $headText = $head.Output.Trim()
    if ($ExpectedRevision -and $headText -ne $ExpectedRevision) {
        Write-CheckResult -Name $Name -Status "BLOCKED" -Detail ("HEAD={0}; expected pinned emu-dev revision {1}" -f $headText, $ExpectedRevision) -Suggestion "Use a separate workspace for other branches, or update this repository's pins intentionally."
        return $false
    }

    Write-CheckResult -Name $Name -Status "OK" -Detail ("{0} at {1}" -f $projectPath, $headText) -Suggestion $null

    $status = Invoke-GitCapture -Git $Git -RepositoryRoot $projectPath -Arguments @("status", "--short")
    if ($status.Ok -and $status.Output) {
        Write-CheckResult -Name ("{0} working tree" -f $Name) -Status "WARN" -Detail "Local changes are present; keep or commit them intentionally before comparing build failures." -Suggestion $null
    }

    return $true
}

function Test-ProjectListEntry {
    param(
        [string[]]$ProjectList,
        [string]$ProjectPath
    )

    return ($ProjectList -contains $ProjectPath)
}

function Test-AospWorkspace {
    param(
        [string]$Git,
        [string]$Workspace,
        [string]$ExpectedManifestRevision
    )

    $startIssues = $script:Issues.Count

    Write-Host ""
    Write-Info "Validating full AOSP emulator workspace checkout"

    if (-not (Test-Path -LiteralPath $Workspace -PathType Container)) {
        Write-CheckResult -Name "Workspace root" -Status "MISSING" -Detail $Workspace -Suggestion "Run this helper with -InitOnly, then -RunSync."
        return $false
    }
    Write-CheckResult -Name "Workspace root" -Status "OK" -Detail $Workspace -Suggestion $null

    $repoDir = Join-Path $Workspace ".repo"
    if (-not (Test-Path -LiteralPath $repoDir -PathType Container)) {
        Write-CheckResult -Name "repo metadata" -Status "MISSING" -Detail $repoDir -Suggestion "Run repo init through this helper before validating the workspace."
        return $false
    }
    Write-CheckResult -Name "repo metadata" -Status "OK" -Detail $repoDir -Suggestion $null

    Test-WorkspacePath -Workspace $Workspace -Name "manifest checkout" -RelativePath ".repo\manifests" -Suggestion "Run repo init through this helper." -Required | Out-Null
    Test-WorkspacePath -Workspace $Workspace -Name "active manifest" -RelativePath ".repo\manifest.xml" -Suggestion "Run repo init, or repair the .repo manifest symlink/file." -Required | Out-Null

    $manifestRepo = Join-Path $Workspace ".repo\manifests"
    if (Test-Path -LiteralPath $manifestRepo -PathType Container) {
        $manifestHead = Invoke-GitCapture -Git $Git -RepositoryRoot $manifestRepo -Arguments @("rev-parse", "HEAD")
        if ($manifestHead.Ok) {
            $manifestHeadText = $manifestHead.Output.Trim()
            if ($ExpectedManifestRevision -and $manifestHeadText -ne $ExpectedManifestRevision) {
                Write-CheckResult -Name "manifest pin" -Status "BLOCKED" -Detail ("HEAD={0}; expected {1}" -f $manifestHeadText, $ExpectedManifestRevision) -Suggestion "Re-run sync against the pinned branch/revision, or update the pin intentionally."
            }
            else {
                Write-CheckResult -Name "manifest pin" -Status "OK" -Detail $manifestHeadText -Suggestion $null
            }
        }
        else {
            Write-CheckResult -Name "manifest pin" -Status "BLOCKED" -Detail (Get-FirstOutputLine -Text $manifestHead.Output) -Suggestion "Check .repo\manifests before building."
        }
    }

    $projectListPath = Join-Path $Workspace ".repo\project.list"
    if (Test-Path -LiteralPath $projectListPath -PathType Leaf) {
        $projectList = Get-Content -LiteralPath $projectListPath -ErrorAction SilentlyContinue
        foreach ($projectPath in @("external/qemu", "hardware/generic/goldfish")) {
            if (Test-ProjectListEntry -ProjectList $projectList -ProjectPath $projectPath) {
                Write-CheckResult -Name ("repo project {0}" -f $projectPath) -Status "OK" -Detail $projectListPath -Suggestion $null
            }
            else {
                Write-CheckResult -Name ("repo project {0}" -f $projectPath) -Status "MISSING" -Detail $projectListPath -Suggestion "Re-run repo init/sync with --groups=default,platform-windows."
            }
        }
    }
    else {
        Write-CheckResult -Name "repo project list" -Status "WARN" -Detail $projectListPath -Suggestion "repo sync usually writes this file; missing project checks will fall back to paths."
    }

    Test-WorkspaceGitProject -Git $Git -Workspace $Workspace -Name "platform/external/qemu" -RelativePath "external\qemu" -ExpectedRevision $KnownProjectPins["platform/external/qemu"] | Out-Null
    Test-WorkspaceGitProject -Git $Git -Workspace $Workspace -Name "platform/hardware/generic/goldfish" -RelativePath "hardware\generic\goldfish" -ExpectedRevision $KnownProjectPins["platform/hardware/generic/goldfish"] | Out-Null

    Test-AnyWorkspacePath -Workspace $Workspace -Name "Bazel workspace marker" -RelativePaths @("WORKSPACE.bazel", "WORKSPACE", "MODULE.bazel") -Suggestion "The checkout does not look like a Bazel-capable emulator workspace." | Out-Null
    Test-WorkspacePath -Workspace $Workspace -Name "Bazel toolchain versions" -RelativePath "build\bazel\toolchains\tool_versions.json" -Suggestion "Re-sync build/bazel projects from the emulator manifest." -Required | Out-Null
    Test-WorkspacePath -Workspace $Workspace -Name "Goldfish release BUILD" -RelativePath "hardware\generic\goldfish\emulator\BUILD.bazel" -Suggestion "Re-sync platform/hardware/generic/goldfish." -Required | Out-Null
    Test-WorkspacePath -Workspace $Workspace -Name "Goldfish launcher BUILD" -RelativePath "hardware\generic\goldfish\emulator\launcher\BUILD.bazel" -Suggestion "Re-sync platform/hardware/generic/goldfish." -Required | Out-Null
    Test-WorkspacePath -Workspace $Workspace -Name "QEMU Bazel export" -RelativePath "external\qemu\BUILD.bazel" -Suggestion "Re-sync platform/external/qemu." -Required | Out-Null
    Test-WorkspacePath -Workspace $Workspace -Name "QEMU Windows x64 platform export" -RelativePath "external\qemu\platform\BUILD.windows-amd64" -Suggestion "The normal Windows export is missing; repo sync may be incomplete." -Required | Out-Null

    $qemuArm64Platform = Join-Path $Workspace "external\qemu\platform\BUILD.windows-arm64"
    if (Test-Path -LiteralPath $qemuArm64Platform -PathType Leaf) {
        Write-CheckResult -Name "QEMU Windows ARM64 platform export" -Status "OK" -Detail $qemuArm64Platform -Suggestion $null
    }
    else {
        Write-CheckResult -Name "QEMU Windows ARM64 platform export" -Status "BLOCKED" -Detail $qemuArm64Platform -Suggestion "Generate and merge external/qemu/platform/BUILD.windows-arm64 before expecting the Windows ARM64 release target to pass."
    }

    Test-WorkspacePath -Workspace $Workspace -Name "Android emulator prebuilts" -RelativePath "prebuilts\android-emulator-build\common" -Suggestion "Re-run repo init/sync with platform-windows groups enabled." -Required | Out-Null

    $bazelisk = Resolve-Tool -Names @("bazelisk.exe", "bazelisk.cmd", "bazelisk")
    $bazel = Resolve-Tool -Names @("bazel.exe", "bazel.cmd", "bazel")
    if ($bazelisk) {
        Write-CheckResult -Name "Bazelisk" -Status "OK" -Detail $bazelisk -Suggestion $null
    }
    elseif ($bazel) {
        Write-CheckResult -Name "Bazel" -Status "WARN" -Detail $bazel -Suggestion "Install Bazelisk so the workspace can honor pinned Bazel versions automatically."
    }
    else {
        Write-CheckResult -Name "Bazelisk or Bazel" -Status "MISSING" -Detail "No bazelisk.exe or bazel.exe was found on PATH." -Suggestion "Install Bazelisk, then open a new shell and re-run validation."
    }

    $repoInvocation = Resolve-RepoInvocation
    if ($repoInvocation) {
        $detail = Format-CommandLine -Command $repoInvocation.DisplayCommand -Arguments $repoInvocation.DisplayPrefixArgs
        Write-CheckResult -Name "repo tool" -Status "OK" -Detail $detail -Suggestion $null
    }
    else {
        Write-CheckResult -Name "repo tool" -Status "MISSING" -Detail "repo was not found on PATH and no local launcher was found." -Suggestion "Fetch pinned git-repo into third_party\git-repo or pass -RepoLauncherPath."
    }

    $longPaths = & $Git config --global --get core.longpaths 2>$null
    if ($LASTEXITCODE -eq 0 -and $longPaths -and $longPaths.Trim() -eq "true") {
        Write-CheckResult -Name "Git core.longpaths" -Status "OK" -Detail "global core.longpaths=true" -Suggestion $null
    }
    else {
        Write-CheckResult -Name "Git core.longpaths" -Status "WARN" -Detail "global core.longpaths is not true." -Suggestion "Run: git config --global core.longpaths true"
    }

    return ($script:Issues.Count -eq $startIssues)
}

function Repair-WindowsWorkspaceLinks {
    param([string]$Workspace)

    if (-not (Test-IsWindows)) {
        Write-Info "Windows link repair skipped on non-Windows host."
        return
    }

    Write-Host ""
    Write-Info "Repairing repo-managed Windows links without symlink privileges"

    $fileLinks = @(
        @{ Link = "MODULE.bazel"; Target = "build\bazel\toplevel.MODULE.bazel" },
        @{ Link = "MODULE.bazel.lock"; Target = "build\bazel\toplevel.MODULE.bazel.lock" },
        @{ Link = "WORKSPACE"; Target = "build\bazel\toplevel.WORKSPACE" },
        @{ Link = ".bazelrc"; Target = "build\bazel\toplevel.bazelrc" },
        @{ Link = ".bazelversion"; Target = "build\bazel\toplevel.bazelversion" },
        @{ Link = "emu-dev.code-workspace"; Target = "hardware\generic\goldfish\development\emu-dev.code-workspace" }
    )

    foreach ($entry in $fileLinks) {
        $linkPath = Join-Path $Workspace $entry.Link
        $targetPath = Join-Path $Workspace $entry.Target
        Assert-UnderRoot -Path $linkPath -Root $Workspace
        Assert-UnderRoot -Path $targetPath -Root $Workspace
        if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
            Write-CheckResult -Name ("repair file {0}" -f $entry.Link) -Status "MISSING" -Detail $targetPath -Suggestion "Re-run repo sync before repairing links."
            continue
        }
        Copy-Item -LiteralPath $targetPath -Destination $linkPath -Force
        Write-CheckResult -Name ("repair file {0}" -f $entry.Link) -Status "OK" -Detail $linkPath -Suggestion $null
    }

    $directoryCopies = @(
        @{ Link = ".vscode"; Target = "hardware\generic\goldfish\development\.vscode" }
    )

    foreach ($entry in $directoryCopies) {
        $linkPath = Join-Path $Workspace $entry.Link
        $targetPath = Join-Path $Workspace $entry.Target
        Assert-UnderRoot -Path $linkPath -Root $Workspace
        Assert-UnderRoot -Path $targetPath -Root $Workspace
        if (-not (Test-Path -LiteralPath $targetPath -PathType Container)) {
            Write-CheckResult -Name ("repair directory {0}" -f $entry.Link) -Status "MISSING" -Detail $targetPath -Suggestion "Re-run repo sync before repairing links."
            continue
        }
        if (-not (Test-Path -LiteralPath $linkPath)) {
            Copy-Item -LiteralPath $targetPath -Destination $linkPath -Recurse
        }
        Write-CheckResult -Name ("repair directory {0}" -f $entry.Link) -Status "OK" -Detail $linkPath -Suggestion $null
    }

    $repoFileCopies = @(
        @{ Link = "external\pcre2\src\pcre2_chartables.c"; Target = "external\pcre2\src\pcre2_chartables.c.dist" },
        @{ Link = "external\keycodemapdb\tools\keymap-gen.py"; Target = "external\keycodemapdb\tools\keymap-gen" }
    )

    foreach ($entry in $repoFileCopies) {
        $linkPath = Join-Path $Workspace $entry.Link
        $targetPath = Join-Path $Workspace $entry.Target
        Assert-UnderRoot -Path $linkPath -Root $Workspace
        Assert-UnderRoot -Path $targetPath -Root $Workspace
        if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
            Write-CheckResult -Name ("repair repo file {0}" -f $entry.Link) -Status "MISSING" -Detail $targetPath -Suggestion "Re-run repo sync before repairing links."
            continue
        }
        Copy-Item -LiteralPath $targetPath -Destination $linkPath -Force
        Write-CheckResult -Name ("repair repo file {0}" -f $entry.Link) -Status "OK" -Detail $linkPath -Suggestion $null
    }

    $clangBin = "prebuilts\clang\host\windows-x86\clang-r530567\bin"
    $clangExeCopies = @(
        @{ Link = "clang++.exe"; Target = "clang.exe" },
        @{ Link = "clang-cl.exe"; Target = "clang.exe" },
        @{ Link = "ld.lld.exe"; Target = "lld.exe" },
        @{ Link = "ld64.lld.exe"; Target = "lld.exe" },
        @{ Link = "lld-link.exe"; Target = "lld.exe" },
        @{ Link = "llvm-addr2line.exe"; Target = "llvm-symbolizer.exe" },
        @{ Link = "llvm-dlltool.exe"; Target = "llvm-ar.exe" },
        @{ Link = "llvm-lib.exe"; Target = "llvm-ar.exe" },
        @{ Link = "llvm-ranlib.exe"; Target = "llvm-ar.exe" },
        @{ Link = "llvm-readelf.exe"; Target = "llvm-readobj.exe" },
        @{ Link = "llvm-strip.exe"; Target = "llvm-objcopy.exe" },
        @{ Link = "llvm-windres.exe"; Target = "llvm-rc.exe" },
        @{ Link = "wasm-ld.exe"; Target = "lld.exe" }
    )

    foreach ($entry in $clangExeCopies) {
        $linkPath = Join-Path $Workspace (Join-Path $clangBin $entry.Link)
        $targetPath = Join-Path $Workspace (Join-Path $clangBin $entry.Target)
        Assert-UnderRoot -Path $linkPath -Root $Workspace
        Assert-UnderRoot -Path $targetPath -Root $Workspace
        if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
            Write-CheckResult -Name ("repair clang exe {0}" -f $entry.Link) -Status "MISSING" -Detail $targetPath -Suggestion "Re-run repo sync before repairing links."
            continue
        }
        Copy-Item -LiteralPath $targetPath -Destination $linkPath -Force
        Write-CheckResult -Name ("repair clang exe {0}" -f $entry.Link) -Status "OK" -Detail $linkPath -Suggestion $null
    }

    $junctions = @(
        @{ Link = "prebuilts\tools\bazel"; Target = "prebuilts\bazel\windows-x86_64" },
        @{ Link = "prebuilts\tools\clang"; Target = "prebuilts\clang\host\windows-x86" },
        @{ Link = "external\qemu\subprojects\keycodemapdb"; Target = "external\keycodemapdb" }
    )

    foreach ($entry in $junctions) {
        $linkPath = Join-Path $Workspace $entry.Link
        $targetPath = Join-Path $Workspace $entry.Target
        Assert-UnderRoot -Path $linkPath -Root $Workspace
        Assert-UnderRoot -Path $targetPath -Root $Workspace
        if (-not (Test-Path -LiteralPath $targetPath -PathType Container)) {
            Write-CheckResult -Name ("repair junction {0}" -f $entry.Link) -Status "MISSING" -Detail $targetPath -Suggestion "Re-run repo sync before repairing links."
            continue
        }
        if (-not (Test-Path -LiteralPath (Split-Path -Parent $linkPath) -PathType Container)) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $linkPath) -Force | Out-Null
        }
        if ((Test-Path -LiteralPath $linkPath -PathType Leaf)) {
            Remove-Item -LiteralPath $linkPath -Force
        }
        if (-not (Test-Path -LiteralPath $linkPath)) {
            New-Item -ItemType Junction -Path $linkPath -Target $targetPath | Out-Null
        }
        Write-CheckResult -Name ("repair junction {0}" -f $entry.Link) -Status "OK" -Detail $linkPath -Suggestion $null
    }
}

function Get-GoldfishPatchState {
    param(
        [string]$Git,
        [string]$Workspace,
        [string]$PatchPath
    )

    $goldfishRoot = Join-Path $Workspace "hardware\generic\goldfish"
    if (-not (Test-Path -LiteralPath $PatchPath -PathType Leaf)) {
        Write-CheckResult -Name "Goldfish Windows ARM64 patch file" -Status "MISSING" -Detail $PatchPath -Suggestion "Run from this repository, or pass -GoldfishPatchPath explicitly."
        return [pscustomobject]@{ State = "Missing"; GoldfishRoot = $goldfishRoot }
    }
    Write-CheckResult -Name "Goldfish Windows ARM64 patch file" -Status "OK" -Detail $PatchPath -Suggestion $null

    if (-not (Test-Path -LiteralPath $goldfishRoot -PathType Container)) {
        Write-CheckResult -Name "Goldfish project checkout" -Status "MISSING" -Detail $goldfishRoot -Suggestion "Run repo sync before checking or applying the patch."
        return [pscustomobject]@{ State = "Missing"; GoldfishRoot = $goldfishRoot }
    }

    $inside = Invoke-GitCapture -Git $Git -RepositoryRoot $goldfishRoot -Arguments @("rev-parse", "--is-inside-work-tree")
    if (-not $inside.Ok) {
        Write-CheckResult -Name "Goldfish project checkout" -Status "BLOCKED" -Detail "Path exists but is not a Git checkout." -Suggestion "Repair or re-sync hardware/generic/goldfish."
        return [pscustomobject]@{ State = "Blocked"; GoldfishRoot = $goldfishRoot }
    }

    $forward = Invoke-GitCapture -Git $Git -RepositoryRoot $goldfishRoot -Arguments @("apply", "--check", $PatchPath)
    if ($forward.Ok) {
        Write-CheckResult -Name "Goldfish patch status" -Status "OK" -Detail "Patch is not applied and is cleanly applicable." -Suggestion $null
        return [pscustomobject]@{ State = "Applicable"; GoldfishRoot = $goldfishRoot }
    }

    $reverse = Invoke-GitCapture -Git $Git -RepositoryRoot $goldfishRoot -Arguments @("apply", "--reverse", "--check", $PatchPath)
    if ($reverse.Ok) {
        Write-CheckResult -Name "Goldfish patch status" -Status "OK" -Detail "Patch is already applied." -Suggestion $null
        return [pscustomobject]@{ State = "Applied"; GoldfishRoot = $goldfishRoot }
    }

    $detail = "Forward check: {0}; reverse check: {1}" -f (Get-FirstOutputLine -Text $forward.Output), (Get-FirstOutputLine -Text $reverse.Output)
    Write-CheckResult -Name "Goldfish patch status" -Status "BLOCKED" -Detail $detail -Suggestion "Inspect local Goldfish changes or upstream drift before applying this patch."
    return [pscustomobject]@{ State = "Blocked"; GoldfishRoot = $goldfishRoot }
}

function Invoke-GoldfishPatchAction {
    param(
        [string]$Git,
        [string]$Workspace,
        [string]$PatchPath,
        [switch]$Apply
    )

    Write-Host ""
    Write-Info "Checking Goldfish Windows ARM64 patch state"
    $state = Get-GoldfishPatchState -Git $Git -Workspace $Workspace -PatchPath $PatchPath

    if (-not $Apply) {
        return ($state.State -eq "Applied" -or $state.State -eq "Applicable")
    }

    if ($state.State -eq "Applied") {
        Write-Info "Apply requested, but the patch is already present; leaving the tree unchanged."
        return $true
    }

    if ($state.State -ne "Applicable") {
        return $false
    }

    $applyResult = Invoke-GitCapture -Git $Git -RepositoryRoot $state.GoldfishRoot -Arguments @("apply", $PatchPath)
    if ($applyResult.Ok) {
        Write-CheckResult -Name "Goldfish patch apply" -Status "OK" -Detail "Patch applied to hardware/generic/goldfish." -Suggestion $null
        return $true
    }

    Write-CheckResult -Name "Goldfish patch apply" -Status "BLOCKED" -Detail (Get-FirstOutputLine -Text $applyResult.Output) -Suggestion "Inspect the Goldfish working tree before retrying."
    return $false
}

function Get-PortPatchSpecs {
    return @(
        @{ Project = "build\bazel"; Patch = "build-bazel-windows-arm64.patch" },
        @{ Project = "external\qemu"; Patch = "external-qemu-windows-arm64-whpx.patch" },
        @{ Project = "hardware\generic\goldfish"; Patch = "goldfish-windows-arm64.patch" },
        @{ Project = "hardware\google\aemu"; Patch = "aemu-base-windows-arm64.patch" },
        @{ Project = "external\zlib"; Patch = "zlib-windows-arm64.patch" },
        @{ Project = "external\crashpad"; Patch = "crashpad-windows-arm64.patch" },
        @{ Project = "external\pixman"; Patch = "pixman-windows-arm64.patch" }
    )
}

function Invoke-PortPatchsetAction {
    param(
        [string]$Git,
        [string]$Workspace,
        [string]$PatchRoot,
        [switch]$Apply
    )

    Write-Host ""
    Write-Info "Checking Windows ARM64 AOSP port patchset"

    if (-not (Test-Path -LiteralPath $PatchRoot -PathType Container)) {
        Write-CheckResult -Name "Port patchset root" -Status "MISSING" -Detail $PatchRoot -Suggestion "Run from this repository, or pass -PortPatchRoot explicitly."
        return $false
    }

    $ok = $true
    foreach ($spec in Get-PortPatchSpecs) {
        $projectRoot = Join-Path $Workspace $spec.Project
        $patchPath = Join-Path $PatchRoot $spec.Patch
        $name = "patch {0}" -f $spec.Project

        if (-not (Test-Path -LiteralPath $projectRoot -PathType Container)) {
            Write-CheckResult -Name $name -Status "MISSING" -Detail $projectRoot -Suggestion "Run repo sync before checking or applying patches."
            $ok = $false
            continue
        }
        if (-not (Test-Path -LiteralPath $patchPath -PathType Leaf)) {
            Write-CheckResult -Name $name -Status "MISSING" -Detail $patchPath -Suggestion "Ensure the patchset is present in patches\aosp."
            $ok = $false
            continue
        }

        $inside = Invoke-GitCapture -Git $Git -RepositoryRoot $projectRoot -Arguments @("rev-parse", "--is-inside-work-tree")
        if (-not $inside.Ok) {
            Write-CheckResult -Name $name -Status "BLOCKED" -Detail "Project path exists but is not a Git checkout." -Suggestion "Repair or re-sync this project."
            $ok = $false
            continue
        }

        $forward = Invoke-GitCapture -Git $Git -RepositoryRoot $projectRoot -Arguments @("apply", "--check", $patchPath)
        if ($forward.Ok) {
            if ($Apply) {
                $applyResult = Invoke-GitCapture -Git $Git -RepositoryRoot $projectRoot -Arguments @("apply", $patchPath)
                if ($applyResult.Ok) {
                    Write-CheckResult -Name $name -Status "OK" -Detail "Patch applied." -Suggestion $null
                } else {
                    Write-CheckResult -Name $name -Status "BLOCKED" -Detail (Get-FirstOutputLine -Text $applyResult.Output) -Suggestion "Inspect the project working tree before retrying."
                    $ok = $false
                }
            } else {
                Write-CheckResult -Name $name -Status "OK" -Detail "Patch is cleanly applicable." -Suggestion $null
            }
            continue
        }

        $reverse = Invoke-GitCapture -Git $Git -RepositoryRoot $projectRoot -Arguments @("apply", "--reverse", "--check", $patchPath)
        if ($reverse.Ok) {
            Write-CheckResult -Name $name -Status "OK" -Detail "Patch is already applied." -Suggestion $null
            continue
        }

        $detail = "Forward check: {0}; reverse check: {1}" -f (Get-FirstOutputLine -Text $forward.Output), (Get-FirstOutputLine -Text $reverse.Output)
        Write-CheckResult -Name $name -Status "BLOCKED" -Detail $detail -Suggestion "Inspect local changes or upstream drift before applying this patch."
        $ok = $false
    }

    return $ok
}

function Show-WindowsArm64BuildCommands {
    param([string]$Workspace)

    $bazel = "bazelisk"
    if (-not (Resolve-Tool -Names @("bazelisk.exe", "bazelisk.cmd", "bazelisk")) -and (Resolve-Tool -Names @("bazel.exe", "bazel.cmd", "bazel"))) {
        $bazel = "bazel"
    }

    Write-Host ""
    Write-Info "Next Windows ARM64 build commands"
    Write-Host ("  Set-Location -LiteralPath {0}" -f (Format-PowerShellLiteral -Value $Workspace))
    Write-Host "  git -C .repo\manifests rev-parse HEAD"
    Write-Host "  repo manifest -r -o pinned-manifest.xml"
    $commonBuildArgs = @(
        "--nowindows_enable_symlinks",
        "build",
        "--nobuild_runfile_links",
        "--enable_runfiles=no",
        "--config=release",
        "--platforms=//build/bazel/platforms:windows_aarch64",
        "--//hardware/generic/goldfish/emulator:build_id=winarm64-mvp"
    )
    Write-Host ""
    Write-Host "  QEMU/WHPX gate:"
    Write-Host ("  {0}" -f (Format-CommandLine -Command $bazel -Arguments ($commonBuildArgs + @("//external/qemu:qemu-system-aarch64", "--verbose_failures"))))
    Write-Host ""
    Write-Host "  Android Emulator release gate:"
    Write-Host ("  {0}" -f (Format-CommandLine -Command $bazel -Arguments ($commonBuildArgs + @("//hardware/generic/goldfish/emulator:release", "--verbose_failures"))))
    Write-Host ""
    Write-Host "Expected QEMU gate artifact:"
    Write-Host "  bazel-bin\external\qemu\qemu-system-aarch64_std.exe"
    Write-Host ""
    Write-Host "Expected release artifact after the full launcher/package path is ported:"
    Write-Host "  bazel-bin\hardware\generic\goldfish\emulator\sdk-repo-windows_aarch64-emulator-winarm64-mvp.zip"
    Write-Host ""
    Write-Host "Development run target:"
    Write-Host ("  {0}" -f (Format-CommandLine -Command $bazel -Arguments @("--nowindows_enable_symlinks", "run", "--nobuild_runfile_links", "--enable_runfiles=no", "--config", "debug", "--platforms=//build/bazel/platforms:windows_aarch64", "//hardware/generic/goldfish/emulator/launcher:goldfish", "--", "--avd", "winarm64_api35", "--vnc", ":8")))
}

function Invoke-WorkspaceActions {
    param(
        [string]$Git,
        [string]$Workspace,
        [string]$PatchPath
    )

    $startIssues = $script:Issues.Count

    if ($RepairWindowsLinks) {
        Repair-WindowsWorkspaceLinks -Workspace $Workspace
    }

    if ($ValidateWorkspace) {
        Test-AospWorkspace -Git $Git -Workspace $Workspace -ExpectedManifestRevision $ManifestRevision | Out-Null
    }

    if ($CheckGoldfishPatch -or $ApplyGoldfishPatch) {
        Invoke-GoldfishPatchAction -Git $Git -Workspace $Workspace -PatchPath $PatchPath -Apply:$ApplyGoldfishPatch | Out-Null
    }

    if ($CheckPortPatchset -or $ApplyPortPatchset) {
        $resolvedPortPatchRoot = Resolve-PortPatchRoot -Path $PortPatchRoot
        Invoke-PortPatchsetAction -Git $Git -Workspace $Workspace -PatchRoot $resolvedPortPatchRoot -Apply:$ApplyPortPatchset | Out-Null
    }

    if ($ShowBuildCommands) {
        Show-WindowsArm64BuildCommands -Workspace $Workspace
    }

    Write-Host ""
    $newIssues = $script:Issues.Count - $startIssues
    if ($newIssues -gt 0) {
        Write-Host ("Workspace checks completed with {0} blocking issue(s)." -f $newIssues) -ForegroundColor Red
        if ($script:Warnings.Count -gt 0) {
            Write-Host ("Warnings: {0}" -f ($script:Warnings -join ", ")) -ForegroundColor Yellow
        }
        return $false
    }

    Write-Host "Workspace checks completed without blocking issues." -ForegroundColor Green
    if ($script:Warnings.Count -gt 0) {
        Write-Host ("Warnings: {0}" -f ($script:Warnings -join ", ")) -ForegroundColor Yellow
    }
    return $true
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
        "--repo-rev=$RepoRev",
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

    if (-not $NoWorktree) {
        $args += "--worktree"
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

    return $args
}

$hasWorkspaceAction = $ValidateWorkspace -or $CheckGoldfishPatch -or $ApplyGoldfishPatch -or $ShowBuildCommands
$mode = if ($RunSync) { "sync" } elseif ($InitOnly) { "init" } elseif ($hasWorkspaceAction) { "workspace" } else { "plan" }
$git = Resolve-Tool -Names @("git.exe", "git")
if (-not $git) {
    throw "git was not found on PATH."
}

$repoInvocation = Resolve-RepoInvocation
if (-not $repoInvocation -and ($mode -eq "init" -or $mode -eq "sync")) {
    throw "repo was not found on PATH and no local repo launcher was found at third_party\git-repo\repo. Fetch pinned git-repo first or pass -RepoLauncherPath."
}

$workspace = if ($mode -eq "workspace") { Resolve-FullPath -Path $WorkspaceRoot } else { Assert-WorkspacePath -Path $WorkspaceRoot -AllowExistingNonRepo:$Force }
$resolvedGoldfishPatchPath = Resolve-GoldfishPatchPath -Path $GoldfishPatchPath

if ($mode -eq "workspace") {
    if (-not (Invoke-WorkspaceActions -Git $git -Workspace $workspace -PatchPath $resolvedGoldfishPatchPath)) {
        exit 1
    }
    exit 0
}

if (-not $SkipRemoteManifestCheck) {
    $remoteHead = Get-GitRemoteHead -Git $git -Url $ManifestUrl -Branch $ManifestBranch
    if ($remoteHead -ne $ManifestRevision) {
        throw ("Manifest branch {0} moved. Expected {1}, remote is {2}. Update the pin intentionally before syncing." -f $ManifestBranch, $ManifestRevision, $remoteHead)
    }
}
else {
    Write-Warn "Skipping remote manifest pin check by request."
}

Show-LocalAospHints -Git $git

Write-Info ("Manifest: {0} branch {1} at pinned commit {2}" -f $ManifestUrl, $ManifestBranch, $ManifestRevision)
Write-Info ("WorkspaceRoot: {0}" -f $workspace)
Write-Info ("Groups: {0}; depth: {1}; partial clone: {2}; clone filter: {3}" -f $Groups, $Depth, (-not $NoPartialClone), $CloneFilter)

$initArgs = Get-RepoInitArgs
$syncArgs = Get-RepoSyncArgs

Write-Host ""
Write-Host "Planned commands:"
if ($repoInvocation) {
    Write-Host ("  {0}" -f (Format-CommandLine -Command $repoInvocation.DisplayCommand -Arguments ($repoInvocation.DisplayPrefixArgs + $initArgs)))
    Write-Host ("  {0}" -f (Format-CommandLine -Command $repoInvocation.DisplayCommand -Arguments ($repoInvocation.DisplayPrefixArgs + $syncArgs)))
}
else {
    Write-Host ("  {0}" -f (Format-CommandLine -Command "repo" -Arguments $initArgs))
    Write-Host ("  {0}" -f (Format-CommandLine -Command "repo" -Arguments $syncArgs))
}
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

Invoke-Logged -Command $repoInvocation.Command -Arguments ($repoInvocation.PrefixArgs + $initArgs) -WorkingDirectory $workspace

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
    if ($hasWorkspaceAction) {
        if (-not (Invoke-WorkspaceActions -Git $git -Workspace $workspace -PatchPath $resolvedGoldfishPatchPath)) {
            exit 1
        }
    }
    exit 0
}

Invoke-Logged -Command $repoInvocation.Command -Arguments ($repoInvocation.PrefixArgs + $syncArgs) -WorkingDirectory $workspace
if ((Test-IsWindows) -and -not $NoWindowsLinkRepair) {
    Repair-WindowsWorkspaceLinks -Workspace $workspace
}
Invoke-Logged -Command $repoInvocation.Command -Arguments ($repoInvocation.PrefixArgs + @("manifest", "-r", "-o", "pinned-manifest.xml")) -WorkingDirectory $workspace

Write-Host ""
Write-Info "AOSP emulator workspace sync completed."
Write-Info ("Pinned manifest written to {0}" -f (Join-Path $workspace "pinned-manifest.xml"))

if ($hasWorkspaceAction) {
    if (-not (Invoke-WorkspaceActions -Git $git -Workspace $workspace -PatchPath $resolvedGoldfishPatchPath)) {
        exit 1
    }
}
