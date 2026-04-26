param(
    [string]$QemuPath = "",
    [switch]$Json
)

$ErrorActionPreference = "Stop"

$scriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = (Resolve-Path (Join-Path $scriptDirectory "..")).Path
$smoke = Join-Path $scriptDirectory "qemu-smoke.ps1"
$artifactDir = Join-Path $root "artifacts"
$reportPath = Join-Path $artifactDir "host-gate.json"

New-Item -ItemType Directory -Force -Path $artifactDir | Out-Null

$arguments = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $smoke)
if (-not [string]::IsNullOrWhiteSpace($QemuPath)) {
    $arguments += @("-QemuPath", $QemuPath)
}

& powershell.exe @arguments
$exitCode = $LASTEXITCODE

$report = [ordered]@{
    timestamp = (Get-Date).ToString("o")
    gate = "qemu-smoke.ps1"
    qemuPath = $QemuPath
    exitCode = $exitCode
    decision = $(if ($exitCode -eq 0) { "GO_FOR_QEMU_WHPX" } else { "NO_GO" })
}

$report | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $reportPath -Encoding UTF8

if ($Json) {
    $report | ConvertTo-Json -Depth 4
} else {
    "Host gate decision: $($report.decision)"
    "Canonical gate: $smoke"
    "Report: $reportPath"
}

exit $exitCode
