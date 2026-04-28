[CmdletBinding()]
param(
    [string]$QemuPath,
    [version]$MinimumQemuVersion = [version]'11.0.0',
    [switch]$AllowAndroidEmulatorFork,
    [int]$ProbeSeconds = 4,
    [switch]$RunLinuxBoot,
    [string]$KernelPath,
    [string]$InitrdPath,
    [string]$Append = 'console=ttyAMA0 earlycon=pl011,0x9000000 rdinit=/bin/sh',
    [int]$LinuxBootSeconds = 20
)

$ErrorActionPreference = 'Stop'
$checks = New-Object System.Collections.Generic.List[object]
$failures = 0

function Add-Check {
    param(
        [string]$Name,
        [ValidateSet('PASS', 'FAIL', 'WARN', 'INFO')]
        [string]$Status,
        [string]$Detail
    )

    $script:checks.Add([pscustomobject]@{
        Check  = $Name
        Status = $Status
        Detail = $Detail
    })

    if ($Status -eq 'FAIL') {
        $script:failures++
    }
}

function Resolve-QemuPath {
    param([string]$ExplicitPath)

    $candidates = New-Object System.Collections.Generic.List[string]

    if ($ExplicitPath) {
        $candidates.Add($ExplicitPath)
    }

    foreach ($root in @($env:MSYS2_ROOT, 'C:\msys64', 'C:\msys2')) {
        if ($root) {
            $candidates.Add((Join-Path $root 'clangarm64\bin\qemu-system-aarch64.exe'))
        }
    }

    $fromPath = Get-Command -Name 'qemu-system-aarch64.exe' -ErrorAction SilentlyContinue
    if ($fromPath) {
        $candidates.Add($fromPath.Source)
    }

    foreach ($candidate in $candidates | Select-Object -Unique) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    return $null
}

function Invoke-QemuCapture {
    param(
        [string]$FilePath,
        [string[]]$Arguments
    )

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FilePath
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.Arguments = Join-ProcessArguments -Arguments $Arguments

    $process = [System.Diagnostics.Process]::Start($psi)
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()

    return [pscustomobject]@{
        ExitCode = $process.ExitCode
        Output   = ($stdout + "`n" + $stderr)
    }
}

function Stop-ProcessQuietly {
    param([System.Diagnostics.Process]$Process)

    if ($Process -and -not $Process.HasExited) {
        Stop-Process -Id $Process.Id -Force -ErrorAction SilentlyContinue
        $Process.WaitForExit(5000) | Out-Null
    }
}

function Read-TempFile {
    param([string]$Path)

    if ($Path -and (Test-Path -LiteralPath $Path)) {
        return (Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue)
    }

    return ''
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

$isWindows = [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform(
    [System.Runtime.InteropServices.OSPlatform]::Windows
)

if ($isWindows) {
    Add-Check 'OS platform' 'PASS' 'Windows detected.'
} else {
    Add-Check 'OS platform' 'FAIL' 'This WHPX gate must run on Windows.'
}

$osInfo = Get-CimInstance Win32_OperatingSystem
$cpuInfo = Get-CimInstance Win32_Processor | Select-Object -First 1
$runtimeOsArch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
$processorArch = $env:PROCESSOR_ARCHITECTURE
$isArm64Host = ($osInfo.OSArchitecture -match 'ARM\s*64') -or ($cpuInfo.Architecture -eq 12)
if ($isArm64Host) {
    Add-Check 'Host architecture' 'PASS' "OSArchitecture=$($osInfo.OSArchitecture) CPUArchitecture=$($cpuInfo.Architecture) RuntimeOSArchitecture=$runtimeOsArch PROCESSOR_ARCHITECTURE=$processorArch"
} else {
    Add-Check 'Host architecture' 'FAIL' "Expected ARM64 Windows, got OSArchitecture=$($osInfo.OSArchitecture) CPUArchitecture=$($cpuInfo.Architecture) RuntimeOSArchitecture=$runtimeOsArch PROCESSOR_ARCHITECTURE=$processorArch"
}

if ($isWindows) {
    try {
        $currentVersion = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $build = [int]$currentVersion.CurrentBuildNumber
        $ubr = [int]$currentVersion.UBR
        $displayVersion = $currentVersion.DisplayVersion
        $fullBuild = "$build.$ubr"

        if ($build -gt 26100 -or ($build -eq 26100 -and $ubr -ge 3915)) {
            Add-Check 'Windows build' 'PASS' "DisplayVersion=$displayVersion Build=$fullBuild"
        } else {
            Add-Check 'Windows build' 'FAIL' "Need Windows 11 24H2 build 26100.3915 or newer; found DisplayVersion=$displayVersion Build=$fullBuild"
        }
    } catch {
        Add-Check 'Windows build' 'FAIL' "Unable to read Windows build: $($_.Exception.Message)"
    }

    try {
        $featureOutput = & dism.exe /Online /Get-FeatureInfo /FeatureName:HypervisorPlatform 2>&1 | Out-String
        if ($LASTEXITCODE -ne 0) {
            Add-Check 'HypervisorPlatform feature' 'WARN' "DISM failed with exit code $LASTEXITCODE, usually because the shell is not elevated. WHPX usability is decided by the QEMU init probe."
        } elseif ($featureOutput -match '(?im)^\s*State\s*:\s*Enabled\s*$') {
            Add-Check 'HypervisorPlatform feature' 'PASS' 'Windows optional feature HypervisorPlatform is enabled.'
        } else {
            Add-Check 'HypervisorPlatform feature' 'FAIL' 'Windows optional feature HypervisorPlatform is not enabled.'
        }
    } catch {
        Add-Check 'HypervisorPlatform feature' 'FAIL' "Unable to query HypervisorPlatform: $($_.Exception.Message)"
    }

    try {
        $bcdOutput = & bcdedit.exe /enum '{current}' 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0 -and $bcdOutput -match '(?im)^\s*hypervisorlaunchtype\s+Off\s*$') {
            Add-Check 'Hypervisor launch' 'FAIL' 'Boot configuration has hypervisorlaunchtype Off.'
        } elseif ($LASTEXITCODE -eq 0) {
            Add-Check 'Hypervisor launch' 'PASS' 'Boot configuration does not disable the hypervisor.'
        } else {
            Add-Check 'Hypervisor launch' 'WARN' 'Unable to query bcdedit; continuing with QEMU probe.'
        }
    } catch {
        Add-Check 'Hypervisor launch' 'WARN' "Unable to query bcdedit: $($_.Exception.Message)"
    }
}

$qemu = Resolve-QemuPath -ExplicitPath $QemuPath
if (-not $qemu) {
    Add-Check 'QEMU path' 'FAIL' 'qemu-system-aarch64.exe not found in PATH, MSYS2_ROOT, C:\msys64, or C:\msys2.'
} else {
    Add-Check 'QEMU path' 'PASS' $qemu
}

if ($qemu) {
    try {
        $versionResult = Invoke-QemuCapture -FilePath $qemu -Arguments @('--version')
        if ($versionResult.ExitCode -ne 0) {
            Add-Check 'QEMU version' 'FAIL' "qemu --version exited with $($versionResult.ExitCode)."
        } else {
            $match = [regex]::Match($versionResult.Output, 'QEMU emulator version\s+([0-9]+(?:\.[0-9]+){1,3})')
            if (-not $match.Success) {
                Add-Check 'QEMU version' 'FAIL' "Unable to parse QEMU version from: $($versionResult.Output.Trim())"
            } else {
                $qemuVersion = [version]$match.Groups[1].Value
                if ($qemuVersion -ge $MinimumQemuVersion) {
                    Add-Check 'QEMU version' 'PASS' "Version $qemuVersion meets minimum $MinimumQemuVersion."
                } elseif ($AllowAndroidEmulatorFork -and $qemuVersion -ge [version]'8.2.0') {
                    Add-Check 'QEMU version' 'WARN' "Android Emulator fork reports $qemuVersion; accepting because -AllowAndroidEmulatorFork is set and WHPX runtime probes are authoritative."
                } else {
                    Add-Check 'QEMU version' 'FAIL' "Version $qemuVersion is older than minimum $MinimumQemuVersion."
                }
            }
        }
    } catch {
        Add-Check 'QEMU version' 'FAIL' "Unable to run qemu --version: $($_.Exception.Message)"
    }

    try {
        $accelResult = Invoke-QemuCapture -FilePath $qemu -Arguments @('-accel', 'help')
        if ($accelResult.ExitCode -eq 0 -and $accelResult.Output -match '(?im)^\s*whpx\b') {
            Add-Check 'QEMU -accel help' 'PASS' 'whpx accelerator is listed.'
        } elseif ($accelResult.ExitCode -eq 0) {
            Add-Check 'QEMU -accel help' 'FAIL' 'whpx accelerator is not listed.'
        } else {
            Add-Check 'QEMU -accel help' 'FAIL' "Command exited with $($accelResult.ExitCode)."
        }
    } catch {
        Add-Check 'QEMU -accel help' 'FAIL' "Unable to run -accel help: $($_.Exception.Message)"
    }

    try {
        $machineResult = Invoke-QemuCapture -FilePath $qemu -Arguments @('-machine', 'help')
        if ($machineResult.ExitCode -eq 0 -and $machineResult.Output -match '(?im)^\s*virt(?:\s|-)') {
            Add-Check 'QEMU -machine help' 'PASS' 'ARM virt machine is listed.'
        } elseif ($machineResult.ExitCode -eq 0) {
            Add-Check 'QEMU -machine help' 'FAIL' 'ARM virt machine is not listed.'
        } else {
            Add-Check 'QEMU -machine help' 'FAIL' "Command exited with $($machineResult.ExitCode)."
        }
    } catch {
        Add-Check 'QEMU -machine help' 'FAIL' "Unable to run -machine help: $($_.Exception.Message)"
    }

    try {
        $cpuResult = Invoke-QemuCapture -FilePath $qemu -Arguments @('-cpu', 'help')
        if ($cpuResult.ExitCode -eq 0) {
            if ($cpuResult.Output -match '(?im)^\s*host\b') {
                Add-Check 'QEMU -cpu help' 'PASS' 'Command completed and host CPU is listed.'
            } else {
                Add-Check 'QEMU -cpu help' 'PASS' 'Command completed; host CPU acceptance is verified by the WHPX init probe.'
            }
        } else {
            Add-Check 'QEMU -cpu help' 'FAIL' "Command exited with $($cpuResult.ExitCode)."
        }
    } catch {
        Add-Check 'QEMU -cpu help' 'FAIL' "Unable to run -cpu help: $($_.Exception.Message)"
    }

    $stdoutPath = [System.IO.Path]::GetTempFileName()
    $stderrPath = [System.IO.Path]::GetTempFileName()
    $probeArgs = @(
        '-accel', 'whpx',
        '-machine', 'virt',
        '-cpu', 'host',
        '-smp', '1',
        '-m', '256M',
        '-S',
        '-display', 'none',
        '-nodefaults',
        '-monitor', 'none',
        '-serial', 'none'
    )

    try {
        $process = Start-Process -FilePath $qemu -ArgumentList (Join-ProcessArguments -Arguments $probeArgs) -PassThru -WindowStyle Hidden -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
        Start-Sleep -Seconds $ProbeSeconds

        if ($process.HasExited) {
            $stderr = (Read-TempFile -Path $stderrPath).Trim()
            $stdout = (Read-TempFile -Path $stdoutPath).Trim()
            $detail = "Probe exited with $($process.ExitCode)."
            if ($stderr) {
                $detail = "$detail stderr: $stderr"
            } elseif ($stdout) {
                $detail = "$detail stdout: $stdout"
            }

            Add-Check 'WHPX init probe' 'FAIL' $detail
        } else {
            Add-Check 'WHPX init probe' 'PASS' "Paused WHPX virt VM stayed alive for $ProbeSeconds seconds."
        }
    } catch {
        Add-Check 'WHPX init probe' 'FAIL' "Unable to start WHPX probe: $($_.Exception.Message)"
    } finally {
        if ($process) {
            Stop-ProcessQuietly -Process $process
        }

        Remove-Item -LiteralPath $stdoutPath, $stderrPath -Force -ErrorAction SilentlyContinue
    }

    if ($RunLinuxBoot) {
        if (-not $KernelPath -or -not (Test-Path -LiteralPath $KernelPath -PathType Leaf)) {
            Add-Check 'Linux boot placeholder' 'FAIL' 'RunLinuxBoot requires -KernelPath pointing to an ARM64 Linux Image.'
        } else {
            $bootOut = [System.IO.Path]::GetTempFileName()
            $bootErr = [System.IO.Path]::GetTempFileName()
            $bootArgs = @(
                '-accel', 'whpx',
                '-machine', 'virt,gic-version=3',
                '-cpu', 'host',
                '-smp', '1',
                '-m', '512M',
                '-nodefaults',
                '-display', 'none',
                '-monitor', 'none',
                '-serial', 'stdio',
                '-no-reboot',
                '-kernel', (Resolve-Path -LiteralPath $KernelPath).Path,
                '-append', $Append
            )

            if ($InitrdPath) {
                if (Test-Path -LiteralPath $InitrdPath -PathType Leaf) {
                    $bootArgs += @('-initrd', (Resolve-Path -LiteralPath $InitrdPath).Path)
                } else {
                    Add-Check 'Linux initrd' 'FAIL' "Initrd path does not exist: $InitrdPath"
                }
            }

            try {
                $bootProcess = Start-Process -FilePath $qemu -ArgumentList (Join-ProcessArguments -Arguments $bootArgs) -PassThru -WindowStyle Hidden -RedirectStandardOutput $bootOut -RedirectStandardError $bootErr
                Start-Sleep -Seconds $LinuxBootSeconds

                $combinedOutput = ((Read-TempFile -Path $bootOut) + "`n" + (Read-TempFile -Path $bootErr)).Trim()
                if ($combinedOutput -match '(?im)Linux version|Kernel command line|Freeing unused kernel memory|Run /init') {
                    Add-Check 'Linux boot placeholder' 'PASS' 'Kernel-like console output observed.'
                } elseif ($bootProcess.HasExited) {
                    Add-Check 'Linux boot placeholder' 'FAIL' "QEMU exited with $($bootProcess.ExitCode) before expected Linux console output."
                } else {
                    Add-Check 'Linux boot placeholder' 'WARN' "No Linux signature observed within $LinuxBootSeconds seconds; host gate may still be valid."
                }
            } catch {
                Add-Check 'Linux boot placeholder' 'FAIL' "Unable to start Linux boot probe: $($_.Exception.Message)"
            } finally {
                if ($bootProcess) {
                    Stop-ProcessQuietly -Process $bootProcess
                }

                Remove-Item -LiteralPath $bootOut, $bootErr -Force -ErrorAction SilentlyContinue
            }
        }
    } else {
        Add-Check 'Linux boot placeholder' 'INFO' 'Skipped. Pass -RunLinuxBoot with -KernelPath when guest artifacts exist.'
    }
}

$checks | Format-Table -AutoSize | Out-String | Write-Host

if ($failures -gt 0) {
    Write-Host "NO-GO: $failures required check(s) failed."
    exit 1
}

Write-Host 'GO: required QEMU/WHPX host checks passed.'
exit 0
